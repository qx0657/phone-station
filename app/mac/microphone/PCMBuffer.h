#pragma once

#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum {
    MicSampleRate = 48000,
    MicBufferFrames = 8192,
    MicTargetFrames = 1920,
    MicMaxDelayFrames = 3840,
    MicPacketFrames = 2048,
    MicMinIOFrames = 16,
    MicDefaultIOFrames = 512,
    MicMaxIOFrames = 1024,
    MicFadeFrames = 64,
};

// One producer (serialized by the driver) and one Core Audio IO thread.
typedef struct {
    _Atomic uint64_t written;
    _Atomic uint64_t consumed;
    _Atomic uint64_t clearAt;
    _Atomic uint64_t generation;
    _Atomic uint64_t lastPacket;
    float samples[MicBufferFrames];
    uint64_t readerGeneration;
    double phase;
    float lastSample;
    bool primed;
    bool needFadeIn;
} PCMBuffer;

void PCMBufferClear(PCMBuffer *buffer);
void PCMBufferPush(PCMBuffer *buffer, const uint8_t *pcm, size_t frames, uint64_t now);
void PCMBufferRead(PCMBuffer *buffer, float *out, uint32_t frames, uint64_t now, uint64_t maxAge);
