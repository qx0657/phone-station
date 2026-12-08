#include "PCMBuffer.h"
#include <CoreAudio/AudioHardware.h>
#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CFPlugInCOM.h>
#include <assert.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <string.h>
#include <unistd.h>

void *PhoneStationMicrophone_Create(CFAllocatorRef allocator, CFUUIDRef type);

static OSStatus changed(AudioServerPlugInHostRef host, AudioObjectID object,
                        UInt32 count, const AudioObjectPropertyAddress *addresses) {
    return noErr;
}

static AudioServerPlugInHostInterface fakeHost = { .PropertiesChanged = changed };
static const AudioObjectPropertyAddress audio = { 'psm1', kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
static const AudioObjectPropertyAddress demand = { 'psmr', kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
static const AudioObjectPropertyAddress versionAddr = { 'psmv', kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
static const AudioObjectPropertyAddress bufSizeAddr = { kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
static const AudioObjectPropertyAddress bufRangeAddr = { kAudioDevicePropertyBufferFrameSizeRange, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };

static bool reading(AudioServerPlugInDriverRef driver, AudioObjectID input) {
    CFBooleanRef value = NULL;
    UInt32 size = 0;
    assert((*driver)->GetPropertyData(driver, input, 0, &demand, 0, NULL, sizeof(value), &size, &value) == noErr);
    assert(size == sizeof(value));
    bool result = CFBooleanGetValue(value);
    CFRelease(value);
    return result;
}

static int32_t protocolVersion(AudioServerPlugInDriverRef driver, AudioObjectID input) {
    CFNumberRef value = NULL;
    UInt32 size = 0;
    assert((*driver)->GetPropertyData(driver, input, 0, &versionAddr, 0, NULL, sizeof(value), &size, &value) == noErr);
    assert(size == sizeof(value) && value != NULL);
    int32_t result = 0;
    assert(CFNumberGetValue(value, kCFNumberSInt32Type, &result));
    CFRelease(value);
    return result;
}

static void sendFrom(AudioServerPlugInDriverRef driver, AudioObjectID input, pid_t pid,
                     const UInt8 *bytes, CFIndex count, OSStatus expected) {
    CFDataRef data = CFDataCreate(NULL, bytes, count);
    assert((*driver)->SetPropertyData(driver, input, pid, &audio, 0, NULL, sizeof(data), &data) == expected);
    CFRelease(data);
}

static void renderBlock(AudioServerPlugInDriverRef driver, AudioObjectID input, AudioObjectID stream,
                        UInt32 client, float *samples, UInt32 count) {
    AudioServerPlugInIOCycleInfo cycle = {0};
    memset(samples, 0xff, count * sizeof(float));
    assert((*driver)->DoIOOperation(driver, input, stream, client, kAudioServerPlugInIOOperationReadInput,
                                    count, &cycle, samples, NULL) == noErr);
}

typedef struct {
    PCMBuffer *buffer;
    _Atomic bool stop;
} RaceContext;

static void *raceWriter(void *arg) {
    RaceContext *ctx = (RaceContext *)arg;
    UInt8 block[480 * 2];
    for (size_t i = 0; i < sizeof(block); i += 2) {
        block[i] = 0x00;
        block[i + 1] = 0x40;
    }
    uint64_t tick = 1000;
    for (int iter = 0; iter < 40000; ++iter) {
        PCMBufferPush(ctx->buffer, block, 480, tick);
        if ((iter & 7) == 0) {
            PCMBufferClear(ctx->buffer);
        }
        tick += 1;
    }
    atomic_store_explicit(&ctx->stop, true, memory_order_release);
    return NULL;
}

int main(void) {
    assert(PhoneStationMicrophone_Create(NULL, IUnknownUUID) == NULL);
    AudioServerPlugInDriverRef driver = PhoneStationMicrophone_Create(NULL, kAudioServerPlugInTypeUUID);
    assert(driver != NULL && (*driver)->Initialize(driver, &fakeHost) == noErr);

    AudioObjectPropertyAddress devices = { kAudioPlugInPropertyDeviceList, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectID input = 0, stream = 0;
    UInt32 size = 0;
    assert((*driver)->GetPropertyData(driver, kAudioObjectPlugInObject, 0, &devices, 0, NULL, sizeof(input), &size, &input) == noErr);
    assert(protocolVersion(driver, input) == 2);

    // UID translation
    AudioObjectPropertyAddress translate = { kAudioPlugInPropertyTranslateUIDToDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFStringRef uid = CFSTR("com.qx0657.phonestation.microphone");
    AudioObjectID translated = 0;
    assert((*driver)->GetPropertyData(driver, kAudioObjectPlugInObject, 0, &translate, sizeof(uid), &uid, sizeof(translated), &size, &translated) == noErr);
    assert(translated == input);

    // Buffer frame size and range
    AudioValueRange range = {0, 0};
    assert((*driver)->GetPropertyData(driver, input, 0, &bufRangeAddr, 0, NULL, sizeof(range), &size, &range) == noErr);
    assert(range.mMinimum == MicMinIOFrames && range.mMaximum == MicMaxIOFrames);
    UInt32 frames = 256;
    assert((*driver)->SetPropertyData(driver, input, getpid(), &bufSizeAddr, 0, NULL, sizeof(frames), &frames) == noErr);
    UInt32 readFrames = 0;
    assert((*driver)->GetPropertyData(driver, input, 0, &bufSizeAddr, 0, NULL, sizeof(readFrames), &size, &readFrames) == noErr);
    assert(readFrames == 256);
    UInt32 tooBig = 4096;
    assert((*driver)->SetPropertyData(driver, input, getpid(), &bufSizeAddr, 0, NULL, sizeof(tooBig), &tooBig) == kAudioHardwareIllegalOperationError);

    AudioObjectPropertyAddress streams = { kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput, kAudioObjectPropertyElementMain };
    assert((*driver)->GetPropertyData(driver, input, 0, &streams, 0, NULL, sizeof(stream), &size, &stream) == noErr);
    assert(size == sizeof(stream));
    streams.mScope = kAudioObjectPropertyScopeOutput;
    assert((*driver)->GetPropertyDataSize(driver, input, 0, &streams, 0, NULL, &size) == noErr && size == 0);

    // Client tracking and writer authentication / exclusivity
    pid_t stationPid = getpid();
    pid_t foreignPid = stationPid + 1;
    AudioServerPlugInClientInfo stationClient = { .mClientID = 10, .mProcessID = stationPid, .mBundleID = CFSTR("com.qx0657.phonestation") };
    AudioServerPlugInClientInfo foreignClient = { .mClientID = 11, .mProcessID = foreignPid, .mBundleID = CFSTR("com.example.browser") };
    assert((*driver)->AddDeviceClient(driver, input, &stationClient) == noErr);
    assert((*driver)->AddDeviceClient(driver, input, &foreignClient) == noErr);

    assert(!reading(driver, input));
    assert((*driver)->StartIO(driver, input, 10) == noErr && reading(driver, input));
    assert((*driver)->StartIO(driver, input, 10) == noErr);
    assert((*driver)->StartIO(driver, input, 11) == noErr && reading(driver, input));

    float samples[256];
    renderBlock(driver, input, stream, 10, samples, 256);
    for (size_t i = 0; i < 256; ++i) { assert(samples[i] == 0.0f); }

    UInt8 bytes[2 * MicTargetFrames];
    for (size_t i = 0; i < sizeof(bytes); i += 2) { bytes[i] = 0; bytes[i + 1] = 0x40; }

    // Reject pid=0, odd byte count, and attached foreign client
    sendFrom(driver, input, 0, bytes, sizeof(bytes), kAudioHardwareIllegalOperationError);
    sendFrom(driver, input, stationPid, bytes, 1, kAudioHardwareBadPropertySizeError);
    sendFrom(driver, input, foreignPid, bytes, sizeof(bytes), kAudioHardwareIllegalOperationError);

    // Station pid writes successfully and claims exclusive writer lease
    sendFrom(driver, input, stationPid, bytes, sizeof(bytes), noErr);
    // Another unattached pid cannot inject or clear while stationPid owns the stream
    sendFrom(driver, input, stationPid + 2, bytes, sizeof(bytes), kAudioHardwareIllegalOperationError);
    sendFrom(driver, input, stationPid + 2, NULL, 0, kAudioHardwareIllegalOperationError);

    // First block fades in smoothly from >0 to 0.5f after MicFadeFrames
    renderBlock(driver, input, stream, 10, samples, 256);
    assert(samples[0] > 0.0f && samples[0] < 0.02f);
    assert(samples[MicFadeFrames - 1] == 0.5f);
    for (size_t i = MicFadeFrames; i < 256; ++i) { assert(samples[i] == 0.5f); }

    // Second client keeps reading after first stops
    assert((*driver)->StopIO(driver, input, 10) == noErr && reading(driver, input));
    renderBlock(driver, input, stream, 11, samples, 256);
    for (size_t i = 0; i < 256; ++i) { assert(samples[i] == 0.5f); }

    // Stream inactive mutes output
    AudioObjectPropertyAddress activeAddr = { kAudioStreamPropertyIsActive, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    UInt32 off = 0, on = 1;
    assert((*driver)->SetPropertyData(driver, stream, stationPid, &activeAddr, 0, NULL, sizeof(off), &off) == noErr);
    renderBlock(driver, input, stream, 11, samples, 256);
    for (size_t i = 0; i < 256; ++i) { assert(samples[i] == 0.0f); }
    assert((*driver)->SetPropertyData(driver, stream, stationPid, &activeAddr, 0, NULL, sizeof(on), &on) == noErr);

    // Owner clears buffer -> smooth fade out then silence
    sendFrom(driver, input, stationPid, NULL, 0, noErr);
    renderBlock(driver, input, stream, 11, samples, 256);
    assert(samples[0] > 0.0f && samples[0] < 0.5f);
    for (size_t i = MicFadeFrames; i < 256; ++i) { assert(samples[i] == 0.0f); }

    // Zero timestamp monotonicity
    Float64 sampleTime = -1;
    UInt64 hostTicks = 0, tsSeed = 0;
    assert((*driver)->GetZeroTimeStamp(driver, input, 11, &sampleTime, &hostTicks, &tsSeed) == noErr);
    assert(sampleTime >= 0 && hostTicks > 0 && tsSeed >= 1);

    assert((*driver)->RemoveDeviceClient(driver, input, &foreignClient) == noErr && !reading(driver, input));
    assert((*driver)->RemoveDeviceClient(driver, input, &stationClient) == noErr);

    // Direct PCMBuffer unit tests: ramp resampling, timeout fadeout, overflow keepalive, large frames, clear
    PCMBuffer buffer = {0};
    UInt8 ramp[2 * 2048];
    for (size_t i = 0; i < 2048; ++i) {
        int16_t v = (int16_t)(i * 8);
        ramp[2 * i] = (UInt8)(v & 0xff);
        ramp[2 * i + 1] = (UInt8)((v >> 8) & 0xff);
    }
    float rendered[2048];
    PCMBufferPush(&buffer, ramp, 2048, 100);
    PCMBufferRead(&buffer, rendered, 512, 101, 10);
    assert(rendered[MicFadeFrames] > 0.0f && rendered[511] > rendered[MicFadeFrames]);

    // Timeout triggers smooth fadeout to 0
    PCMBufferRead(&buffer, rendered, 512, 111, 10);
    assert(rendered[MicFadeFrames] == 0.0f && rendered[511] == 0.0f);

    // Overflow keepalive: pushing into a full buffer updates lastPacket so reader does not false-timeout
    PCMBufferClear(&buffer);
    for (int p = 0; p < 5; ++p) { PCMBufferPush(&buffer, bytes, MicTargetFrames, 200 + (uint64_t)p * 5); }
    PCMBufferRead(&buffer, rendered, 512, 222, 10);
    assert(rendered[MicFadeFrames] == 0.5f);

    // Large IO frame size (2048 > MicTargetFrames) never underflows or stalls
    PCMBufferClear(&buffer);
    PCMBufferPush(&buffer, bytes, 2048, 300);
    PCMBufferPush(&buffer, bytes, 2048, 301);
    PCMBufferRead(&buffer, rendered, 2048, 302, 10);
    assert(rendered[MicFadeFrames] == 0.5f && rendered[2047] == 0.5f);

    // Concurrent Push+Clear vs Read stress test (regression for clearAt > written unsigned underflow)
    PCMBuffer raceBuf = {0};
    RaceContext race = { .buffer = &raceBuf, .stop = false };
    pthread_t thread;
    assert(pthread_create(&thread, NULL, raceWriter, &race) == 0);
    uint64_t readTick = 1000;
    while (!atomic_load_explicit(&race.stop, memory_order_acquire)) {
        PCMBufferRead(&raceBuf, rendered, 256, readTick, 100000);
        for (size_t i = 0; i < 256; ++i) {
            assert(isfinite(rendered[i]) && rendered[i] >= -1.0f && rendered[i] <= 1.0f);
        }
        uint64_t w = atomic_load_explicit(&raceBuf.written, memory_order_acquire);
        uint64_t c = atomic_load_explicit(&raceBuf.consumed, memory_order_acquire);
        assert(c <= w + MicBufferFrames);
        readTick += 1;
    }
    assert(pthread_join(thread, NULL) == 0);
    assert(atomic_load(&raceBuf.consumed) <= atomic_load(&raceBuf.written));
    return 0;
}
