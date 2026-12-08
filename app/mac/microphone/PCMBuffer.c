#include "PCMBuffer.h"
#include <string.h>

static void fadeOut(float *out, uint32_t frames, PCMBuffer *buffer) {
    if (buffer->lastSample != 0.0f && frames > 0) {
        uint32_t fade = frames < MicFadeFrames ? frames : MicFadeFrames;
        for (uint32_t frame = 0; frame < fade; ++frame) {
            float weight = (float)(fade - frame - 1) / (float)fade;
            out[frame] = buffer->lastSample * weight;
        }
        buffer->lastSample = 0.0f;
    }
    buffer->needFadeIn = true;
}

void PCMBufferClear(PCMBuffer *buffer) {
    uint64_t gen = atomic_load_explicit(&buffer->generation, memory_order_relaxed);
    // Odd generation marks a clear in progress so the IO thread never mixes
    // clearAt and written across two clears.
    atomic_store_explicit(&buffer->generation, gen + 1, memory_order_release);
    atomic_store_explicit(&buffer->clearAt, atomic_load_explicit(&buffer->written, memory_order_relaxed), memory_order_relaxed);
    atomic_store_explicit(&buffer->lastPacket, 0, memory_order_relaxed);
    atomic_store_explicit(&buffer->generation, gen + 2, memory_order_release);
}

void PCMBufferPush(PCMBuffer *buffer, const uint8_t *pcm, size_t frames, uint64_t now) {
    if (frames == 0 || frames > MicPacketFrames) { return; }
    uint64_t write = atomic_load_explicit(&buffer->written, memory_order_relaxed);
    uint64_t read = atomic_load_explicit(&buffer->consumed, memory_order_acquire);
    if (write < read || write - read + frames > MicBufferFrames) {
        atomic_store_explicit(&buffer->lastPacket, now, memory_order_relaxed);
        return;
    }
    for (size_t frame = 0; frame < frames; ++frame) {
        uint16_t word = (uint16_t)pcm[2 * frame] | ((uint16_t)pcm[2 * frame + 1] << 8);
        buffer->samples[(write + frame) % MicBufferFrames] = (float)(int16_t)word / 32768.0f;
    }
    atomic_store_explicit(&buffer->lastPacket, now, memory_order_relaxed);
    atomic_store_explicit(&buffer->written, write + frames, memory_order_release);
}

void PCMBufferRead(PCMBuffer *buffer, float *out, uint32_t frames, uint64_t now, uint64_t maxAge) {
    memset(out, 0, frames * sizeof(float));
    if (frames == 0) { return; }

    uint64_t gen1 = atomic_load_explicit(&buffer->generation, memory_order_acquire);
    if ((gen1 & 1u) != 0) {
        fadeOut(out, frames, buffer);
        buffer->phase = 0;
        buffer->primed = false;
        return;
    }
    uint64_t clear = atomic_load_explicit(&buffer->clearAt, memory_order_relaxed);
    uint64_t write = atomic_load_explicit(&buffer->written, memory_order_acquire);
    uint64_t last = atomic_load_explicit(&buffer->lastPacket, memory_order_relaxed);
    uint64_t gen2 = atomic_load_explicit(&buffer->generation, memory_order_acquire);
    if (gen1 != gen2) {
        fadeOut(out, frames, buffer);
        buffer->phase = 0;
        buffer->primed = false;
        return;
    }

    uint64_t read = atomic_load_explicit(&buffer->consumed, memory_order_relaxed);
    if (buffer->readerGeneration != gen1) {
        if (clear > read) { read = clear; }
        if (read > write) { read = write; }
        buffer->readerGeneration = gen1;
        buffer->phase = 0;
        buffer->primed = false;
        buffer->needFadeIn = true;
    }
    if (read > write) { read = write; }

    if (last == 0 || (now > last && now - last > maxAge)) {
        atomic_store_explicit(&buffer->consumed, write, memory_order_release);
        fadeOut(out, frames, buffer);
        buffer->phase = 0;
        buffer->primed = false;
        return;
    }

    uint64_t minNeeded = (uint64_t)(buffer->phase + (double)frames * 1.002) + 2;
    uint64_t primeTarget = MicTargetFrames > minNeeded ? MicTargetFrames : minNeeded;
    if (primeTarget >= MicBufferFrames) {
        atomic_store_explicit(&buffer->consumed, write, memory_order_release);
        fadeOut(out, frames, buffer);
        buffer->phase = 0;
        buffer->primed = false;
        return;
    }

    uint64_t available = write - read;
    uint64_t maxDelay = MicMaxDelayFrames > primeTarget + frames ? MicMaxDelayFrames : primeTarget + frames;
    if (available > maxDelay && write >= primeTarget + frames) {
        read = write - primeTarget - frames;
        available = write - read;
        buffer->phase = 0;
        buffer->needFadeIn = true;
    }
    if (!buffer->primed && available < primeTarget) {
        atomic_store_explicit(&buffer->consumed, read, memory_order_release);
        fadeOut(out, frames, buffer);
        return;
    }

    // Adjust the read rate by at most 0.2% to follow the Android audio clock.
    double offset = ((double)available - (double)primeTarget) * 0.0000007;
    double step = 1.0 + (offset < -0.002 ? -0.002 : offset > 0.002 ? 0.002 : offset);
    uint64_t needed = (uint64_t)(buffer->phase + (double)frames * step) + 2;
    if (available < needed) {
        atomic_store_explicit(&buffer->consumed, read, memory_order_release);
        fadeOut(out, frames, buffer);
        buffer->primed = false;
        return;
    }

    bool fadeIn = !buffer->primed || buffer->needFadeIn;
    double phase = buffer->phase;
    for (uint32_t frame = 0; frame < frames; ++frame) {
        uint64_t index = (uint64_t)phase;
        float fraction = (float)(phase - (double)index);
        float first = buffer->samples[(read + index) % MicBufferFrames];
        float second = buffer->samples[(read + index + 1) % MicBufferFrames];
        out[frame] = first + (second - first) * fraction;
        phase += step;
    }
    if (atomic_load_explicit(&buffer->generation, memory_order_acquire) != gen1) {
        memset(out, 0, frames * sizeof(float));
        fadeOut(out, frames, buffer);
        buffer->phase = 0;
        buffer->primed = false;
        return;
    }
    if (fadeIn) {
        uint32_t fade = frames < MicFadeFrames ? frames : MicFadeFrames;
        for (uint32_t frame = 0; frame < fade; ++frame) {
            out[frame] *= (float)(frame + 1) / (float)fade;
        }
        buffer->needFadeIn = false;
    }
    buffer->primed = true;
    buffer->lastSample = out[frames - 1];
    uint64_t used = (uint64_t)phase;
    buffer->phase = phase - (double)used;
    atomic_store_explicit(&buffer->consumed, read + used, memory_order_release);
}
