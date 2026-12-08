#include "PCMBuffer.h"
#include <CoreAudio/AudioHardware.h>
#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CFPlugInCOM.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <signal.h>
#include <string.h>

enum {
    PlugIn = kAudioObjectPlugInObject,
    Microphone = 2,
    InputStream = 3,
    PCMProperty = 'psm1',
    ReadersProperty = 'psmr',
    VersionProperty = 'psmv',
    DriverProtocolVersion = 2,
    TimestampPeriod = 16384,
};

#define DeviceUID CFSTR("com.qx0657.phonestation.microphone")
#define DriverID CFSTR("com.qx0657.phonestation.microphone.driver")
#define AppBundleID CFSTR("com.qx0657.phonestation")
#define DefaultDeviceName CFSTR("手机工位麦克风")

static AudioServerPlugInDriverInterface interface;
static AudioServerPlugInDriverInterface *driver = &interface;
static AudioServerPlugInHostRef host;
static _Atomic ULONG references;
static pthread_mutex_t controlLock = PTHREAD_MUTEX_INITIALIZER;
static PCMBuffer pcm;
static _Atomic UInt32 running;
static _Atomic UInt32 streamActive = 1;
static _Atomic UInt32 ioBufferFrames = MicDefaultIOFrames;
static _Atomic UInt64 anchor;
static _Atomic UInt64 seed;
static double hostTicksPerFrame;
static UInt64 staleTicks;
static UInt64 writerLeaseTicks;
static pid_t writerPid;
static UInt64 writerLastTick;
static struct {
    UInt32 id;
    pid_t pid;
    bool attached;
    bool running;
    bool isStation;
} clients[128];

static const AudioStreamBasicDescription format = {
    .mSampleRate = MicSampleRate,
    .mFormatID = kAudioFormatLinearPCM,
    .mFormatFlags = kAudioFormatFlagsNativeFloatPacked,
    .mBytesPerPacket = sizeof(float),
    .mFramesPerPacket = 1,
    .mBytesPerFrame = sizeof(float),
    .mChannelsPerFrame = 1,
    .mBitsPerChannel = 32,
};

static OSStatus copyValue(UInt32 capacity, UInt32 *size, void *out, const void *value, UInt32 length) {
    if (size == NULL) { return kAudioHardwareIllegalOperationError; }
    if (out != NULL && capacity < length) { return kAudioHardwareBadPropertySizeError; }
    *size = length;
    if (out != NULL && length > 0) { memcpy(out, value, length); }
    return noErr;
}

static OSStatus number(UInt32 capacity, UInt32 *size, void *out, UInt32 value) {
    return copyValue(capacity, size, out, &value, sizeof(value));
}

static OSStatus string(UInt32 capacity, UInt32 *size, void *out, CFStringRef value) {
    OSStatus result = copyValue(capacity, size, out, &value, sizeof(value));
    if (result == noErr && out != NULL) { CFRetain(value); }
    return result;
}

static OSStatus localizedDeviceName(UInt32 capacity, UInt32 *size, void *out) {
    if (size == NULL) { return kAudioHardwareIllegalOperationError; }
    if (out == NULL) {
        *size = sizeof(CFStringRef);
        return noErr;
    }
    if (capacity < sizeof(CFStringRef)) { return kAudioHardwareBadPropertySizeError; }
    CFStringRef name = NULL;
    CFBundleRef bundle = CFBundleGetBundleWithIdentifier(DriverID);
    if (bundle != NULL) {
        name = CFBundleCopyLocalizedString(bundle, CFSTR("PhoneStationMicrophone"), DefaultDeviceName, NULL);
    }
    if (name == NULL) {
        name = DefaultDeviceName;
        CFRetain(name);
    }
    *size = sizeof(CFStringRef);
    memcpy(out, &name, sizeof(name));
    return noErr;
}

static void notifyStreamActive(void *unused) {
    const AudioObjectPropertyAddress addr = {
        kAudioStreamPropertyIsActive, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
    };
    if (host != NULL) { host->PropertiesChanged(host, InputStream, 1, &addr); }
}

static void notifyBufferSize(void *unused) {
    const AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
    };
    if (host != NULL) { host->PropertiesChanged(host, Microphone, 1, &addr); }
}

static OSStatus property(AudioObjectID object, const AudioObjectPropertyAddress *address,
                         UInt32 qualifierSize, const void *qualifier, UInt32 capacity, UInt32 *size, void *out) {
    if (object != PlugIn && object != Microphone && object != InputStream) { return kAudioHardwareBadObjectError; }
    if (address->mElement != kAudioObjectPropertyElementMain) { return kAudioHardwareUnknownPropertyError; }
    bool input = address->mScope != kAudioObjectPropertyScopeOutput;
    switch (address->mSelector) {
        case kAudioObjectPropertyBaseClass:
            return number(capacity, size, out, kAudioObjectClassID);
        case kAudioObjectPropertyClass:
            return number(capacity, size, out, object == PlugIn ? kAudioPlugInClassID :
                          object == Microphone ? kAudioDeviceClassID : kAudioStreamClassID);
        case kAudioObjectPropertyOwner:
            return number(capacity, size, out, object == PlugIn ? kAudioObjectSystemObject :
                          object == Microphone ? PlugIn : Microphone);
        case kAudioObjectPropertyName:
            return localizedDeviceName(capacity, size, out);
        case kAudioObjectPropertyManufacturer:
            return string(capacity, size, out, CFSTR("Phone Station"));
        case kAudioObjectPropertyOwnedObjects:
            if (object == PlugIn) { return number(capacity, size, out, Microphone); }
            if (object == Microphone && input) { return number(capacity, size, out, InputStream); }
            return copyValue(capacity, size, out, NULL, 0);
        default:
            break;
    }
    if (object == PlugIn) {
        switch (address->mSelector) {
            case kAudioPlugInPropertyBundleID: return string(capacity, size, out, DriverID);
            case kAudioPlugInPropertyDeviceList: return number(capacity, size, out, Microphone);
            case kAudioPlugInPropertyTranslateUIDToDevice: {
                if (out == NULL) { return number(capacity, size, out, kAudioObjectUnknown); }
                if (qualifierSize != sizeof(CFStringRef) || qualifier == NULL) { return kAudioHardwareBadPropertySizeError; }
                CFStringRef uid = *(const CFStringRef *)qualifier;
                return number(capacity, size, out, uid != NULL && CFEqual(uid, DeviceUID) ? Microphone : kAudioObjectUnknown);
            }
            case kAudioPlugInPropertyResourceBundle: return string(capacity, size, out, CFSTR(""));
            case kAudioPlugInPropertyBoxList:
            case kAudioPlugInPropertyClockDeviceList: return copyValue(capacity, size, out, NULL, 0);
            default: return kAudioHardwareUnknownPropertyError;
        }
    }
    if (object == Microphone) {
        switch (address->mSelector) {
            case kAudioDevicePropertyDeviceUID:
            case kAudioDevicePropertyModelUID: return string(capacity, size, out, DeviceUID);
            case kAudioDevicePropertyTransportType: return number(capacity, size, out, kAudioDeviceTransportTypeVirtual);
            case kAudioDevicePropertyRelatedDevices: return number(capacity, size, out, Microphone);
            case kAudioDevicePropertyDeviceIsAlive: return number(capacity, size, out, 1);
            case kAudioDevicePropertyIsHidden:
            case kAudioDevicePropertyClockDomain:
            case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
            case kAudioDevicePropertySafetyOffset: return number(capacity, size, out, 0);
            case kAudioDevicePropertyDeviceCanBeDefaultDevice: return number(capacity, size, out, input);
            case kAudioDevicePropertyDeviceIsRunning:
            case kAudioDevicePropertyDeviceIsRunningSomewhere:
                return number(capacity, size, out, atomic_load_explicit(&running, memory_order_acquire) != 0);
            case kAudioDevicePropertyLatency: return number(capacity, size, out, input ? MicTargetFrames : 0);
            case kAudioDevicePropertyBufferFrameSize:
                return number(capacity, size, out, atomic_load_explicit(&ioBufferFrames, memory_order_relaxed));
            case kAudioDevicePropertyBufferFrameSizeRange: {
                AudioValueRange range = { MicMinIOFrames, MicMaxIOFrames };
                return copyValue(capacity, size, out, &range, sizeof(range));
            }
            case kAudioDevicePropertyStreams:
                return input ? number(capacity, size, out, InputStream) : copyValue(capacity, size, out, NULL, 0);
            case kAudioObjectPropertyControlList: return copyValue(capacity, size, out, NULL, 0);
            case kAudioDevicePropertyNominalSampleRate: {
                Float64 value = MicSampleRate;
                return copyValue(capacity, size, out, &value, sizeof(value));
            }
            case kAudioDevicePropertyAvailableNominalSampleRates: {
                AudioValueRange value = { MicSampleRate, MicSampleRate };
                return copyValue(capacity, size, out, &value, sizeof(value));
            }
            case kAudioDevicePropertyPreferredChannelLayout: {
                if (!input) { return kAudioHardwareUnknownPropertyError; }
                AudioChannelLayout layout = { .mChannelLayoutTag = kAudioChannelLayoutTag_Mono };
                return copyValue(capacity, size, out, &layout, offsetof(AudioChannelLayout, mChannelDescriptions));
            }
            case kAudioDevicePropertyZeroTimeStampPeriod: return number(capacity, size, out, TimestampPeriod);
            case kAudioObjectPropertyCustomPropertyInfoList: {
                const AudioServerPlugInCustomPropertyInfo info[] = {
                    { PCMProperty, kAudioServerPlugInCustomPropertyDataTypeCFPropertyList, kAudioServerPlugInCustomPropertyDataTypeNone },
                    { ReadersProperty, kAudioServerPlugInCustomPropertyDataTypeCFPropertyList, kAudioServerPlugInCustomPropertyDataTypeNone },
                    { VersionProperty, kAudioServerPlugInCustomPropertyDataTypeCFPropertyList, kAudioServerPlugInCustomPropertyDataTypeNone },
                };
                return copyValue(capacity, size, out, info, sizeof(info));
            }
            case ReadersProperty: {
                CFBooleanRef active = atomic_load(&running) ? kCFBooleanTrue : kCFBooleanFalse;
                OSStatus result = copyValue(capacity, size, out, &active, sizeof(active));
                if (result == noErr && out != NULL) { CFRetain(active); }
                return result;
            }
            case VersionProperty: {
                CFNumberRef version = NULL;
                if (out != NULL && capacity >= sizeof(version)) {
                    int32_t value = DriverProtocolVersion;
                    version = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &value);
                    if (version == NULL) { return kAudioHardwareUnspecifiedError; }
                }
                return copyValue(capacity, size, out, &version, sizeof(version));
            }
            case PCMProperty: {
                CFDataRef data = NULL;
                if (out != NULL && capacity >= sizeof(data)) {
                    data = CFDataCreate(kCFAllocatorDefault, NULL, 0);
                    if (data == NULL) { return kAudioHardwareUnspecifiedError; }
                }
                return copyValue(capacity, size, out, &data, sizeof(data));
            }
            default: return kAudioHardwareUnknownPropertyError;
        }
    }
    switch (address->mSelector) {
        case kAudioStreamPropertyIsActive: return number(capacity, size, out, atomic_load(&streamActive));
        case kAudioStreamPropertyDirection:
        case kAudioStreamPropertyStartingChannel: return number(capacity, size, out, 1);
        case kAudioStreamPropertyTerminalType: return number(capacity, size, out, kAudioStreamTerminalTypeMicrophone);
        case kAudioStreamPropertyLatency: return number(capacity, size, out, 0);
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat: return copyValue(capacity, size, out, &format, sizeof(format));
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats: {
            AudioStreamRangedDescription ranged = { format, { MicSampleRate, MicSampleRate } };
            return copyValue(capacity, size, out, &ranged, sizeof(ranged));
        }
        default: return kAudioHardwareUnknownPropertyError;
    }
}

static ULONG retain(void *unused) {
    return atomic_fetch_add(&references, 1) + 1;
}

static ULONG release(void *unused) {
    ULONG count = atomic_load(&references);
    while (count != 0 && !atomic_compare_exchange_weak(&references, &count, count - 1)) {}
    return count == 0 ? 0 : count - 1;
}

static HRESULT queryInterface(void *unused, REFIID id, LPVOID *out) {
    if (out == NULL) { return E_POINTER; }
    *out = NULL;
    CFUUIDRef uuid = CFUUIDCreateFromUUIDBytes(kCFAllocatorDefault, id);
    bool supported = uuid != NULL && (CFEqual(uuid, IUnknownUUID) || CFEqual(uuid, kAudioServerPlugInDriverInterfaceUUID));
    if (uuid != NULL) { CFRelease(uuid); }
    if (!supported) { return E_NOINTERFACE; }
    *out = &driver;
    retain(unused);
    return S_OK;
}

static OSStatus initialize(AudioServerPlugInDriverRef ref, AudioServerPlugInHostRef value) {
    host = value;
    mach_timebase_info_data_t timebase;
    if (mach_timebase_info(&timebase) != KERN_SUCCESS) { return kAudioHardwareUnspecifiedError; }
    hostTicksPerFrame = 1.0e9 * timebase.denom / timebase.numer / MicSampleRate;
    staleTicks = (UInt64)(hostTicksPerFrame * MicSampleRate / 4);
    writerLeaseTicks = (UInt64)(hostTicksPerFrame * MicSampleRate);
    return noErr;
}

static OSStatus createDevice(AudioServerPlugInDriverRef ref, CFDictionaryRef description,
                             const AudioServerPlugInClientInfo *client, AudioObjectID *out) {
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus destroyDevice(AudioServerPlugInDriverRef ref, AudioObjectID object) {
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus addClient(AudioServerPlugInDriverRef ref, AudioObjectID object, const AudioServerPlugInClientInfo *client) {
    if (object != Microphone) { return kAudioHardwareBadObjectError; }
    if (client == NULL) { return kAudioHardwareIllegalOperationError; }
    bool isStation = client->mBundleID != NULL && CFEqual(client->mBundleID, AppBundleID);
    pthread_mutex_lock(&controlLock);
    size_t slot = sizeof(clients) / sizeof(clients[0]);
    for (size_t index = 0; index < sizeof(clients) / sizeof(clients[0]); ++index) {
        if (clients[index].attached && clients[index].id == client->mClientID) {
            clients[index].pid = client->mProcessID;
            clients[index].isStation = isStation;
            pthread_mutex_unlock(&controlLock);
            return noErr;
        }
        if (!clients[index].attached && !clients[index].running && slot == sizeof(clients) / sizeof(clients[0])) {
            slot = index;
        }
    }
    if (slot == sizeof(clients) / sizeof(clients[0])) {
        pthread_mutex_unlock(&controlLock);
        return kAudioHardwareIllegalOperationError;
    }
    clients[slot].id = client->mClientID;
    clients[slot].pid = client->mProcessID;
    clients[slot].attached = true;
    clients[slot].running = false;
    clients[slot].isStation = isStation;
    pthread_mutex_unlock(&controlLock);
    return noErr;
}

static OSStatus configurationChange(AudioServerPlugInDriverRef ref, AudioObjectID object, UInt64 action, void *info) {
    return kAudioHardwareUnsupportedOperationError;
}

static Boolean hasProperty(AudioServerPlugInDriverRef ref, AudioObjectID object, pid_t pid, const AudioObjectPropertyAddress *addr) {
    UInt32 size;
    return property(object, addr, 0, NULL, 0, &size, NULL) == noErr;
}

static OSStatus isSettable(AudioServerPlugInDriverRef ref, AudioObjectID object, pid_t pid,
                           const AudioObjectPropertyAddress *addr, Boolean *out) {
    UInt32 size;
    OSStatus result = property(object, addr, 0, NULL, 0, &size, NULL);
    if (result == noErr) {
        *out = (object == Microphone && (addr->mSelector == PCMProperty ||
                                         addr->mSelector == kAudioDevicePropertyBufferFrameSize)) ||
               (object == InputStream && addr->mSelector == kAudioStreamPropertyIsActive);
    }
    return result;
}

static OSStatus getSize(AudioServerPlugInDriverRef ref, AudioObjectID object, pid_t pid,
                        const AudioObjectPropertyAddress *addr, UInt32 qualifierSize, const void *qualifier, UInt32 *out) {
    return property(object, addr, qualifierSize, qualifier, 0, out, NULL);
}

static OSStatus getData(AudioServerPlugInDriverRef ref, AudioObjectID object, pid_t pid,
                        const AudioObjectPropertyAddress *addr, UInt32 qualifierSize, const void *qualifier,
                        UInt32 capacity, UInt32 *size, void *out) {
    return property(object, addr, qualifierSize, qualifier, capacity, size, out);
}

static bool pidRejectedAsForeignClientLocked(pid_t pid) {
    bool seen = false;
    for (size_t index = 0; index < sizeof(clients) / sizeof(clients[0]); ++index) {
        if (!clients[index].attached || clients[index].pid != pid) { continue; }
        seen = true;
        if (clients[index].isStation) { return false; }
    }
    return seen;
}

static bool writerExpiredLocked(UInt64 now) {
    if (writerPid <= 0) { return true; }
    if (now > writerLastTick && now - writerLastTick > writerLeaseTicks) { return true; }
    if (kill(writerPid, 0) == -1 && errno == ESRCH) { return true; }
    return false;
}

static OSStatus setData(AudioServerPlugInDriverRef ref, AudioObjectID object, pid_t pid,
                        const AudioObjectPropertyAddress *addr, UInt32 qualifierSize, const void *qualifier,
                        UInt32 size, const void *in) {
    Boolean writable = false;
    OSStatus result = isSettable(ref, object, pid, addr, &writable);
    if (result != noErr) { return result; }
    if (!writable) { return kAudioHardwareIllegalOperationError; }
    if (object == InputStream) {
        if (size != sizeof(UInt32)) { return kAudioHardwareBadPropertySizeError; }
        UInt32 active = *(const UInt32 *)in != 0;
        if (atomic_exchange(&streamActive, active) != active) {
            dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), NULL, notifyStreamActive);
        }
        return noErr;
    }
    if (addr->mSelector == kAudioDevicePropertyBufferFrameSize) {
        if (size != sizeof(UInt32)) { return kAudioHardwareBadPropertySizeError; }
        UInt32 frames = *(const UInt32 *)in;
        if (frames < MicMinIOFrames || frames > MicMaxIOFrames) { return kAudioHardwareIllegalOperationError; }
        if (atomic_exchange(&ioBufferFrames, frames) != frames) {
            dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), NULL, notifyBufferSize);
        }
        return noErr;
    }
    if (pid <= 0) { return kAudioHardwareIllegalOperationError; }
    if (size != sizeof(CFPropertyListRef)) { return kAudioHardwareBadPropertySizeError; }
    CFDataRef data = *(const CFDataRef *)in;
    if (data == NULL || CFGetTypeID(data) != CFDataGetTypeID()) { return kAudioHardwareIllegalOperationError; }
    CFIndex count = CFDataGetLength(data);
    if (count % 2 != 0 || count > MicPacketFrames * 2) { return kAudioHardwareBadPropertySizeError; }

    UInt64 now = mach_absolute_time();
    pthread_mutex_lock(&controlLock);
    if (pidRejectedAsForeignClientLocked(pid)) {
        pthread_mutex_unlock(&controlLock);
        return kAudioHardwareIllegalOperationError;
    }
    if (writerPid != 0 && writerPid != pid) {
        if (!writerExpiredLocked(now)) {
            pthread_mutex_unlock(&controlLock);
            return kAudioHardwareIllegalOperationError;
        }
        writerPid = 0;
        writerLastTick = 0;
    }
    if (count == 0) {
        PCMBufferClear(&pcm);
        if (writerPid == pid) {
            writerPid = 0;
            writerLastTick = 0;
        }
    } else if (atomic_load(&running) != 0) {
        writerPid = pid;
        writerLastTick = now;
        PCMBufferPush(&pcm, CFDataGetBytePtr(data), (size_t)count / 2, now);
    }
    pthread_mutex_unlock(&controlLock);
    return noErr;
}

static void notifyRunning(void *unused) {
    const AudioObjectPropertyAddress addresses[] = {
        { kAudioDevicePropertyDeviceIsRunning, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain },
        { kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain },
        { ReadersProperty, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain },
    };
    if (host != NULL) {
        host->PropertiesChanged(host, Microphone, sizeof(addresses) / sizeof(addresses[0]), addresses);
    }
}

static OSStatus startIO(AudioServerPlugInDriverRef ref, AudioObjectID object, UInt32 id) {
    if (object != Microphone) { return kAudioHardwareBadObjectError; }
    pthread_mutex_lock(&controlLock);
    size_t slot = sizeof(clients) / sizeof(clients[0]);
    for (size_t index = 0; index < sizeof(clients) / sizeof(clients[0]); ++index) {
        if ((clients[index].attached || clients[index].running) && clients[index].id == id) {
            if (clients[index].running) {
                pthread_mutex_unlock(&controlLock);
                return noErr;
            }
            slot = index;
            break;
        }
        if (!clients[index].attached && !clients[index].running && slot == sizeof(clients) / sizeof(clients[0])) {
            slot = index;
        }
    }
    if (slot == sizeof(clients) / sizeof(clients[0])) {
        pthread_mutex_unlock(&controlLock);
        return kAudioHardwareIllegalOperationError;
    }
    clients[slot].id = id;
    clients[slot].running = true;
    bool first = atomic_load(&running) == 0;
    if (first) {
        PCMBufferClear(&pcm);
        atomic_store(&anchor, mach_absolute_time());
        atomic_fetch_add(&seed, 1);
    }
    atomic_fetch_add(&running, 1);
    pthread_mutex_unlock(&controlLock);
    if (first) { dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), NULL, notifyRunning); }
    return noErr;
}

static OSStatus stopIO(AudioServerPlugInDriverRef ref, AudioObjectID object, UInt32 id) {
    if (object != Microphone) { return kAudioHardwareBadObjectError; }
    bool last = false;
    pthread_mutex_lock(&controlLock);
    for (size_t index = 0; index < sizeof(clients) / sizeof(clients[0]); ++index) {
        if (clients[index].running && clients[index].id == id) {
            clients[index].running = false;
            last = atomic_fetch_sub(&running, 1) == 1;
            if (last) {
                PCMBufferClear(&pcm);
                writerPid = 0;
                writerLastTick = 0;
            }
            break;
        }
    }
    pthread_mutex_unlock(&controlLock);
    if (last) { dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), NULL, notifyRunning); }
    return noErr;
}

static OSStatus removeClient(AudioServerPlugInDriverRef ref, AudioObjectID object, const AudioServerPlugInClientInfo *client) {
    if (object != Microphone) { return kAudioHardwareBadObjectError; }
    if (client == NULL) { return kAudioHardwareIllegalOperationError; }
    bool last = false;
    pthread_mutex_lock(&controlLock);
    pid_t removedPid = client->mProcessID;
    for (size_t index = 0; index < sizeof(clients) / sizeof(clients[0]); ++index) {
        if ((clients[index].attached || clients[index].running) && clients[index].id == client->mClientID) {
            if (removedPid == 0) { removedPid = clients[index].pid; }
            if (clients[index].running) {
                clients[index].running = false;
                last = atomic_fetch_sub(&running, 1) == 1;
            }
            clients[index].attached = false;
            clients[index].pid = 0;
            clients[index].isStation = false;
            break;
        }
    }
    if (last) {
        PCMBufferClear(&pcm);
        writerPid = 0;
        writerLastTick = 0;
    } else if (removedPid > 0 && writerPid == removedPid) {
        bool stillAttached = false;
        for (size_t index = 0; index < sizeof(clients) / sizeof(clients[0]); ++index) {
            if (clients[index].attached && clients[index].pid == removedPid) {
                stillAttached = true;
                break;
            }
        }
        if (!stillAttached) {
            PCMBufferClear(&pcm);
            writerPid = 0;
            writerLastTick = 0;
        }
    }
    pthread_mutex_unlock(&controlLock);
    if (last) { dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), NULL, notifyRunning); }
    return noErr;
}

static OSStatus timestamp(AudioServerPlugInDriverRef ref, AudioObjectID object, UInt32 client,
                          Float64 *sample, UInt64 *ticks, UInt64 *stampSeed) {
    if (object != Microphone) { return kAudioHardwareBadObjectError; }
    UInt64 base = atomic_load(&anchor);
    UInt64 now = mach_absolute_time();
    UInt64 elapsed = now > base ? now - base : 0;
    double period = hostTicksPerFrame * TimestampPeriod;
    UInt64 index = (UInt64)((double)elapsed / period);
    *sample = (double)index * TimestampPeriod;
    *ticks = base + (UInt64)((double)index * period);
    *stampSeed = atomic_load(&seed);
    return noErr;
}

static OSStatus willIO(AudioServerPlugInDriverRef ref, AudioObjectID object, UInt32 client,
                       UInt32 operation, Boolean *will, Boolean *inPlace) {
    if (object != Microphone) { return kAudioHardwareBadObjectError; }
    *will = operation == kAudioServerPlugInIOOperationReadInput;
    *inPlace = true;
    return noErr;
}

static OSStatus ioBoundary(AudioServerPlugInDriverRef ref, AudioObjectID object, UInt32 client,
                           UInt32 operation, UInt32 frames, const AudioServerPlugInIOCycleInfo *cycle) {
    return object == Microphone ? noErr : kAudioHardwareBadObjectError;
}

static OSStatus doIO(AudioServerPlugInDriverRef ref, AudioObjectID object, AudioObjectID stream, UInt32 client,
                     UInt32 operation, UInt32 frames, const AudioServerPlugInIOCycleInfo *cycle, void *out, void *secondary) {
    if (object != Microphone || stream != InputStream) { return kAudioHardwareBadObjectError; }
    if (operation == kAudioServerPlugInIOOperationReadInput && out != NULL) {
        if (atomic_load(&running) != 0 && atomic_load(&streamActive)) {
            PCMBufferRead(&pcm, out, frames, mach_absolute_time(), staleTicks);
        } else {
            memset(out, 0, frames * sizeof(float));
        }
    }
    return noErr;
}

static AudioServerPlugInDriverInterface interface = {
    .QueryInterface = queryInterface, .AddRef = retain, .Release = release,
    .Initialize = initialize, .CreateDevice = createDevice, .DestroyDevice = destroyDevice,
    .AddDeviceClient = addClient, .RemoveDeviceClient = removeClient,
    .PerformDeviceConfigurationChange = configurationChange, .AbortDeviceConfigurationChange = configurationChange,
    .HasProperty = hasProperty, .IsPropertySettable = isSettable,
    .GetPropertyDataSize = getSize, .GetPropertyData = getData, .SetPropertyData = setData,
    .StartIO = startIO, .StopIO = stopIO, .GetZeroTimeStamp = timestamp,
    .WillDoIOOperation = willIO, .BeginIOOperation = ioBoundary, .DoIOOperation = doIO, .EndIOOperation = ioBoundary,
};

__attribute__((visibility("default")))
void *PhoneStationMicrophone_Create(CFAllocatorRef allocator, CFUUIDRef type) {
    if (type == NULL || !CFEqual(type, kAudioServerPlugInTypeUUID)) { return NULL; }
    retain(NULL);
    return &driver;
}
