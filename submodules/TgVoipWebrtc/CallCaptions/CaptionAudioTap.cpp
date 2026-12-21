#include "CaptionAudioTap.h"

#include <chrono>
#include <cmath>
#include <cstdlib>

namespace tgcalls_captions {

namespace {

constexpr size_t kRingSamples = (size_t)CaptionAudioTap::kSampleRate * (size_t)CaptionAudioTap::kRingSeconds;
// The low-pass filter before interpolating a higher rate down: one pole near 7 kHz, under the 8 kHz the result keeps.
constexpr double kLowPassHz = 7000.0;

} // namespace

CaptionAudioTap::CaptionAudioTap(std::function<int64_t()> nowMilliseconds) :
_nowMilliseconds(std::move(nowMilliseconds)) {
}

CaptionAudioTap::~CaptionAudioTap() = default;

int64_t CaptionAudioTap::now() const {
    if (_nowMilliseconds) {
        return _nowMilliseconds();
    }
    return std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

void CaptionAudioTap::setEnabled(bool enabled) {
    if (enabled) {
        if (_enabled.load(std::memory_order_acquire)) {
            return;
        }
        std::vector<Slot> slots(kMaxKeys);
        for (auto &slot : slots) {
            slot.ring.assign(kRingSamples, 0.0f);
        }
        {
            std::lock_guard<std::mutex> lock(_mutex);
            _slots.swap(slots);
        }
        _enabled.store(true, std::memory_order_release);
    } else {
        if (!_enabled.load(std::memory_order_acquire)) {
            return;
        }
        _enabled.store(false, std::memory_order_release);
        std::vector<Slot> slots;
        {
            // A writer that saw the tap enabled holds or tries this lock and checks again inside it, so the rings it
            // could still touch are swapped out only here, and freed after the lock is let go.
            std::lock_guard<std::mutex> lock(_mutex);
            _slots.swap(slots);
        }
    }
}

bool CaptionAudioTap::isEnabled() const {
    return _enabled.load(std::memory_order_acquire);
}

void CaptionAudioTap::setMicrophoneMuted(bool muted) {
    _microphoneMuted.store(muted, std::memory_order_release);
}

CaptionAudioTap::Slot *CaptionAudioTap::findSlot(uint32_t key) {
    for (auto &slot : _slots) {
        if (slot.used && slot.key == key) {
            return &slot;
        }
    }
    return nullptr;
}

CaptionAudioTap::Slot *CaptionAudioTap::claimSlot(uint32_t key, int64_t now) {
    Slot *slot = nullptr;
    if (key == kMicrophoneKey) {
        // Key 0's own ring.
        slot = &_slots[0];
    } else {
        Slot *free = nullptr;
        Slot *quietest = nullptr;
        for (size_t index = 1; index < _slots.size(); index++) {
            Slot &candidate = _slots[index];
            if (!candidate.used) {
                if (!free) {
                    free = &candidate;
                }
            } else if (now - candidate.lastSoundMilliseconds >= kReclaimMilliseconds) {
                if (!quietest || candidate.lastSoundMilliseconds < quietest->lastSoundMilliseconds) {
                    quietest = &candidate;
                }
            }
        }
        slot = free ? free : quietest;
    }
    if (!slot) {
        return nullptr;
    }
    slot->used = true;
    slot->key = key;
    slot->lastSoundMilliseconds = now;
    slot->writeIndex = 0;
    slot->unread = 0;
    slot->sampleRate = 0;
    _claimed.fetch_add(1, std::memory_order_relaxed);
    return slot;
}

void CaptionAudioTap::push(Slot &slot, float value) {
    slot.ring[slot.writeIndex] = value;
    slot.writeIndex = (slot.writeIndex + 1) % slot.ring.size();
    if (slot.unread < slot.ring.size()) {
        slot.unread++;
    }
}

void CaptionAudioTap::resample(Slot &slot, const int16_t *samples, size_t framesPerChannel, size_t channels, uint32_t sampleRate) {
    if (slot.sampleRate != sampleRate) {
        slot.sampleRate = sampleRate;
        slot.partialSum = 0.0f;
        slot.partialCount = 0;
        slot.hasPrevious = false;
        slot.phase = 0.0;
    }
    const float channelScale = 1.0f / (32768.0f * (float)channels);
    if (sampleRate % kSampleRate == 0) {
        // Means of `factor` frames (48 kHz: of 3).
        const uint32_t factor = sampleRate / kSampleRate;
        const float scale = channelScale / (float)factor;
        for (size_t frame = 0; frame < framesPerChannel; frame++) {
            int32_t mixed = 0;
            const int16_t *frameSamples = samples + frame * channels;
            for (size_t channel = 0; channel < channels; channel++) {
                mixed += frameSamples[channel];
            }
            slot.partialSum += (float)mixed;
            slot.partialCount++;
            if (slot.partialCount == factor) {
                push(slot, slot.partialSum * scale);
                slot.partialSum = 0.0f;
                slot.partialCount = 0;
            }
        }
        return;
    }
    // Linear interpolation: each output sample falls `phase` input samples after `previous`, the outputs `step` apart.
    const double step = (double)sampleRate / (double)kSampleRate;
    const bool lowPasses = step > 1.0;
    const float lowPassAlpha = lowPasses ? (float)(1.0 - std::exp(-2.0 * M_PI * kLowPassHz / (double)sampleRate)) : 1.0f;
    for (size_t frame = 0; frame < framesPerChannel; frame++) {
        int32_t mixed = 0;
        const int16_t *frameSamples = samples + frame * channels;
        for (size_t channel = 0; channel < channels; channel++) {
            mixed += frameSamples[channel];
        }
        float value = (float)mixed * channelScale;
        if (!slot.hasPrevious) {
            slot.hasPrevious = true;
            slot.previous = value;
            slot.lowPass = value;
            slot.phase = 0.0;
            continue;
        }
        if (lowPasses) {
            slot.lowPass += lowPassAlpha * (value - slot.lowPass);
            value = slot.lowPass;
        }
        while (slot.phase < 1.0) {
            push(slot, slot.previous + (value - slot.previous) * (float)slot.phase);
            slot.phase += step;
        }
        slot.phase -= 1.0;
        slot.previous = value;
    }
}

void CaptionAudioTap::write(uint32_t key, const int16_t *samples, size_t framesPerChannel, size_t channels, uint32_t sampleRate) {
    if (!_enabled.load(std::memory_order_acquire)) {
        return;
    }
    if (key == kMicrophoneKey && _microphoneMuted.load(std::memory_order_acquire)) {
        return;
    }
    if (!samples || framesPerChannel == 0 || channels == 0) {
        return;
    }
    if (sampleRate == 0) {
        _dropped.fetch_add(framesPerChannel, std::memory_order_relaxed);
        return;
    }
    std::unique_lock<std::mutex> lock(_mutex, std::try_to_lock);
    if (!lock.owns_lock()) {
        _dropped.fetch_add(framesPerChannel, std::memory_order_relaxed);
        return;
    }
    if (!_enabled.load(std::memory_order_acquire) || _slots.empty()) {
        return;
    }
    // Sound or silence: the loudest sample of the frame.
    int peak = 0;
    const size_t count = framesPerChannel * channels;
    for (size_t i = 0; i < count; i++) {
        const int magnitude = std::abs((int)samples[i]);
        if (magnitude > peak) {
            peak = magnitude;
        }
    }
    const bool isAudible = peak >= kAudiblePeak;
    Slot *slot = findSlot(key);
    if (!slot) {
        if (!isAudible) {
            // Silence takes no ring.
            return;
        }
        slot = claimSlot(key, now());
        if (!slot) {
            _droppedForWantOfARing.fetch_add(framesPerChannel, std::memory_order_relaxed);
            return;
        }
    } else if (isAudible) {
        slot->lastSoundMilliseconds = now();
    }
    // A key's silence is written too: the captions hear their speakers' pauses.
    resample(*slot, samples, framesPerChannel, channels, sampleRate);
}

void CaptionAudioTap::drain(const std::function<void(uint32_t key, const float *samples, size_t count)> &consume) {
    std::vector<std::pair<uint32_t, std::vector<float>>> drained;
    {
        std::lock_guard<std::mutex> lock(_mutex);
        for (auto &slot : _slots) {
            if (!slot.used || slot.unread == 0) {
                continue;
            }
            std::vector<float> samples(slot.unread);
            const size_t size = slot.ring.size();
            size_t start = (slot.writeIndex + size - slot.unread) % size;
            for (size_t i = 0; i < slot.unread; i++) {
                samples[i] = slot.ring[(start + i) % size];
            }
            slot.unread = 0;
            drained.emplace_back(slot.key, std::move(samples));
        }
    }
    for (auto const &entry : drained) {
        consume(entry.first, entry.second.data(), entry.second.size());
    }
}

uint64_t CaptionAudioTap::droppedFrames() const {
    return _dropped.load(std::memory_order_relaxed);
}

uint64_t CaptionAudioTap::framesDroppedForWantOfARing() const {
    return _droppedForWantOfARing.load(std::memory_order_relaxed);
}

uint64_t CaptionAudioTap::slotsClaimed() const {
    return _claimed.load(std::memory_order_relaxed);
}

std::string CaptionAudioTap::statistics() const {
    return "rings claimed " + std::to_string(slotsClaimed()) + ", frames dropped " + std::to_string(droppedFrames()) + " (busy lock or no rate), " + std::to_string(framesDroppedForWantOfARing()) + " (no ring free)";
}

void CaptionAudioTap::holdLockForTesting(const std::function<void()> &body) {
    std::lock_guard<std::mutex> lock(_mutex);
    body();
}

} // namespace tgcalls_captions
