#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <mutex>
#include <string>
#include <vector>

namespace tgcalls_captions {

// The audio of live captions in a group call (telegram-ios docs/superpowers/specs/2026-12-07-group-call-captions-tinyasr-design.md):
// each speaker's decoded audio, keyed by their SSRC, and the user's microphone under key 0, kept as 16 kHz mono floats
// in a ring of the latest 8 s per key, which the captions worker drains every 60 ms.
//
// `write` runs on WebRTC's real-time playout and capture threads: it never blocks (the lock is only tried; a frame that
// finds it taken is dropped and counted), never allocates (the rings are allocated when the tap is enabled) and never
// logs. Off, it costs one atomic load.
//
// Rings go to keys that make sound. A call's receivers write every 10 ms whether anyone speaks (the reference engine
// keeps a receiver for every SSRC it has heard, and WebRTC hands a silent receiver's frames to the sink), so a frame
// below `kAudiblePeak` never takes a ring, and a ring is given to a new key only once its own key has made no sound for
// `kReclaimMilliseconds` (whether it wrote silence or nothing at all). Key 0 has a ring of its own, never given away.
class CaptionAudioTap {
public:
    static constexpr uint32_t kMicrophoneKey = 0;
    static constexpr int kSampleRate = 16000;
    static constexpr int kMaxKeys = 16;
    static constexpr int kRingSeconds = 8;
    // A frame whose loudest sample stays below this (16-bit) is silence: about -54 dBFS, under any speech.
    static constexpr int kAudiblePeak = 64;
    static constexpr int64_t kReclaimMilliseconds = 8000;

    // `nowMilliseconds`: a monotonic clock (tests); the steady clock by default.
    explicit CaptionAudioTap(std::function<int64_t()> nowMilliseconds = nullptr);
    ~CaptionAudioTap();

    CaptionAudioTap(const CaptionAudioTap &) = delete;
    CaptionAudioTap &operator=(const CaptionAudioTap &) = delete;

    // Any thread but an audio thread: enabling allocates the rings, disabling frees them and forgets every key.
    void setEnabled(bool enabled);
    bool isEnabled() const;

    // Any thread: while muted, key 0's frames are skipped (the user's own speech is not captioned).
    void setMicrophoneMuted(bool muted);

    // Audio threads. 16-bit interleaved PCM, mixed to mono and brought to 16 kHz: a multiple of 16 kHz by a box filter,
    // any other rate (a headset's 8 or 24 kHz, 44.1 kHz) by linear interpolation, low-passed first when it is higher.
    void write(uint32_t key, const int16_t *samples, size_t framesPerChannel, size_t channels, uint32_t sampleRate);

    // The captions worker: every key's samples since the last drain, oldest first, in [-1, 1]. `consume` runs after
    // the lock is released.
    void drain(const std::function<void(uint32_t key, const float *samples, size_t count)> &consume);

    // Frames dropped because the lock was taken or the rate was 0.
    uint64_t droppedFrames() const;
    // Frames of a sounding key dropped because every ring belonged to a key that made sound in the last 8 s.
    uint64_t framesDroppedForWantOfARing() const;
    // Rings given to a key since the tap was made.
    uint64_t slotsClaimed() const;
    // The three counts for a log line.
    std::string statistics() const;

    // Tests: runs `body` while holding the lock the writers try, so a write meanwhile is dropped.
    void holdLockForTesting(const std::function<void()> &body);

private:
    struct Slot {
        bool used = false;
        uint32_t key = 0;
        int64_t lastSoundMilliseconds = 0;
        std::vector<float> ring;
        size_t writeIndex = 0;
        // Unread samples in the ring (at most its size: older ones were overwritten).
        size_t unread = 0;
        uint32_t sampleRate = 0;
        // A box filter's partial sum across writes, and how many input frames it holds.
        float partialSum = 0.0f;
        uint32_t partialCount = 0;
        // Linear interpolation across writes: the previous input sample, where the next output falls after it (in
        // input samples), and the low-pass filter's state.
        bool hasPrevious = false;
        float previous = 0.0f;
        double phase = 0.0;
        float lowPass = 0.0f;
    };

    Slot *findSlot(uint32_t key);
    Slot *claimSlot(uint32_t key, int64_t now);
    void push(Slot &slot, float value);
    void resample(Slot &slot, const int16_t *samples, size_t framesPerChannel, size_t channels, uint32_t sampleRate);
    int64_t now() const;

    std::function<int64_t()> _nowMilliseconds;

    std::atomic<bool> _enabled{false};
    std::atomic<bool> _microphoneMuted{false};
    std::atomic<uint64_t> _dropped{0};
    std::atomic<uint64_t> _droppedForWantOfARing{0};
    std::atomic<uint64_t> _claimed{0};

    std::mutex _mutex;
    // Under `_mutex`. Slot 0 is key 0's.
    std::vector<Slot> _slots;
};

} // namespace tgcalls_captions
