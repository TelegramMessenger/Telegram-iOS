// The device thread must not allocate: this binary replaces the global allocation functions with counting ones and
// renders with counting on. A binary of its own, since the replacement covers everything linked into it.
// Run: ./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TgVoipWebrtc:broadcast_audio_allocation_test --test_output=errors

#include "BroadcastAudioCore.h"
#include "BroadcastPlayoutObserver.h"

#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <new>
#include <vector>

// The host webrtc build leaves out audio_device_impl.cc; audio_device_data_observer.cc references its factory from an
// overload this test never calls. Every host binary supplies the stub.
namespace webrtc {
rtc::scoped_refptr<AudioDeviceModule> AudioDeviceModule::Create(AudioDeviceModule::AudioLayer, TaskQueueFactory *) {
    return nullptr;
}
} // namespace webrtc

namespace {

thread_local bool g_tracking = false;
std::atomic<int> g_allocations{0};
std::atomic<int> g_deallocations{0};

void *allocate(size_t size) {
    if (g_tracking) {
        g_allocations++;
    }
    void *result = std::malloc(size == 0 ? 1 : size);
    if (!result) {
        throw std::bad_alloc();
    }
    return result;
}

void *allocateAligned(size_t size, std::align_val_t alignment) {
    if (g_tracking) {
        g_allocations++;
    }
    void *result = nullptr;
    if (posix_memalign(&result, std::max(sizeof(void *), (size_t)alignment), size == 0 ? 1 : size) != 0) {
        throw std::bad_alloc();
    }
    return result;
}

void release(void *pointer) {
    if (pointer && g_tracking) {
        g_deallocations++;
    }
    std::free(pointer);
}

} // namespace

void *operator new(size_t size) { return allocate(size); }
void *operator new[](size_t size) { return allocate(size); }
void *operator new(size_t size, std::align_val_t alignment) { return allocateAligned(size, alignment); }
void *operator new[](size_t size, std::align_val_t alignment) { return allocateAligned(size, alignment); }
void operator delete(void *pointer) noexcept { release(pointer); }
void operator delete[](void *pointer) noexcept { release(pointer); }
void operator delete(void *pointer, size_t) noexcept { release(pointer); }
void operator delete[](void *pointer, size_t) noexcept { release(pointer); }
void operator delete(void *pointer, std::align_val_t) noexcept { release(pointer); }
void operator delete[](void *pointer, std::align_val_t) noexcept { release(pointer); }
void operator delete(void *pointer, size_t, std::align_val_t) noexcept { release(pointer); }
void operator delete[](void *pointer, size_t, std::align_val_t) noexcept { release(pointer); }

namespace {

int g_failures = 0;

#define CHECK_TRUE(cond)                                                  \
    do {                                                                  \
        if (!(cond)) {                                                    \
            std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);   \
            g_failures++;                                                 \
        }                                                                 \
    } while (0)

// Six 1-second segments of `ssrcCount` channels, played back to back from 0; 500 tracked renders after one warm-up,
// `phaseUs` after each 10 ms mark (a phase makes blocks straddle segments). With `alternateSsrcs`, odd segments carry
// other ssrcs, so a straddling block mixes twice `ssrcCount`.
void renderTracked(size_t ssrcCount, size_t channels, uint32_t rate, bool withGains, int64_t phaseUs = 0, bool alternateSsrcs = false) {
    int64_t now = 0;
    broadcast_audio::Core core([&now] { return now; });
    core.setActive(true);
    std::vector<std::vector<int16_t>> samples(ssrcCount, std::vector<int16_t>(48000));
    for (size_t channel = 0; channel < ssrcCount; channel++) {
        for (size_t i = 0; i < 48000; i++) {
            samples[channel][i] = (int16_t)(3000.0 * std::sin(2.0 * 3.14159265358979 * (300.0 + 200.0 * (double)channel) * (double)i / 48000.0));
        }
        if (withGains) {
            core.setVolume((uint32_t)(10 + channel), 0.5f + 0.1f * (float)channel);
        }
    }
    for (int segment = 0; segment < 6; segment++) {
        std::vector<broadcast_audio::ChannelSamples> list;
        const uint32_t firstSsrc = (alternateSsrcs && segment % 2 == 1) ? 100 : 10;
        for (size_t channel = 0; channel < ssrcCount; channel++) {
            list.push_back(broadcast_audio::ChannelSamples{(uint32_t)(firstSsrc + channel), samples[channel].data(), samples[channel].size()});
        }
        CHECK_TRUE(core.enqueueSegment(1000 + 1000 * segment, list.data(), list.size()));
        CHECK_TRUE(core.play(1000 + 1000 * segment, (int64_t)segment * 1000000, 0));
    }
    std::vector<int16_t> block(rate / 100 * channels);
    now = phaseUs;
    core.render(block.data(), rate / 100, channels, rate);

    g_allocations = 0;
    g_deallocations = 0;
    g_tracking = true;
    for (int i = 1; i <= 500; i++) {
        now = (int64_t)i * 10000 + phaseUs;
        core.render(block.data(), rate / 100, channels, rate);
    }
    g_tracking = false;
    std::printf("%zu ssrcs%s, %zu channels at %u Hz, phase %lld us: %d allocations, %d deallocations\n", ssrcCount, alternateSsrcs ? " (alternating)" : "", channels, rate, (long long)phaseUs, g_allocations.load(), g_deallocations.load());
    CHECK_TRUE(g_allocations == 0);
    CHECK_TRUE(g_deallocations == 0);
}

void TestRenderingAllocatesNothingAfterWarmUp() {
    renderTracked(3, 1, 48000, false);
    renderTracked(8, 2, 44100, true);
    renderTracked(8, 1, 48000, true, 3000, true);
    // Twelve entries a segment, other ssrcs in odd segments: 24 in a straddling block, the most a block takes.
    renderTracked(12, 1, 48000, true, 3000, true);
}

// The device's path in the app: the observer renders the core, active and inactive.
void TestTheObserverAllocatesNothing() {
    int64_t now = 0;
    auto core = std::make_shared<broadcast_audio::Core>([&now] { return now; });
    std::vector<int16_t> pcm(48000);
    for (size_t i = 0; i < pcm.size(); i++) {
        pcm[i] = (int16_t)(3000.0 * std::sin(2.0 * 3.14159265358979 * 440.0 * (double)i / 48000.0));
    }
    for (int segment = 0; segment < 4; segment++) {
        broadcast_audio::ChannelSamples channel{10, pcm.data(), pcm.size()};
        CHECK_TRUE(core->enqueueSegment(1000 + 1000 * segment, &channel, 1));
        CHECK_TRUE(core->play(1000 + 1000 * segment, (int64_t)segment * 1000000, 0));
    }
    broadcast_audio::PlayoutObserver observer(core);
    std::vector<int16_t> block(480 * 2, 100);
    core->setActive(true);
    observer.OnRenderData(block.data(), 480, 4, 2, 48000);

    g_allocations = 0;
    g_deallocations = 0;
    g_tracking = true;
    for (int i = 1; i <= 300; i++) {
        now = (int64_t)i * 10000;
        if (i == 150) {
            core->setActive(false);
        }
        observer.OnRenderData(block.data(), 480, 4, 2, 48000);
    }
    g_tracking = false;
    std::printf("observer: %d allocations, %d deallocations\n", g_allocations.load(), g_deallocations.load());
    CHECK_TRUE(g_allocations == 0);
    CHECK_TRUE(g_deallocations == 0);
}

// The control: the counters do see an allocation made while tracking, so a zero above means something.
void TestTheCounterSeesAnAllocation() {
    g_allocations = 0;
    g_deallocations = 0;
    g_tracking = true;
    std::vector<int16_t> *probe = new std::vector<int16_t>(480);
    delete probe;
    g_tracking = false;
    CHECK_TRUE(g_allocations == 2);
    CHECK_TRUE(g_deallocations == 2);
}

} // namespace

int main() {
    TestTheCounterSeesAnAllocation();
    TestRenderingAllocatesNothingAfterWarmUp();
    TestTheObserverAllocatesNothing();
    if (g_failures != 0) {
        std::printf("%d failure(s)\n", g_failures);
        return 1;
    }
    std::printf("the render path allocates nothing\n");
    return 0;
}
