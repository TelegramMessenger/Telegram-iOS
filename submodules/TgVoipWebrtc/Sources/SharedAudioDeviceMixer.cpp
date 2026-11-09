#include "SharedAudioDeviceMixer.h"

#include <algorithm>
#include <cstring>

namespace tgcalls_ios {

void SharedAudioDeviceMixer::updateTransport(webrtc::AudioTransport *previous, webrtc::AudioTransport *current, bool isActive) {
    webrtc::MutexLock lock(&_mutex);
    if (previous && previous != current) {
        _transports.erase(std::remove_if(_transports.begin(), _transports.end(), [previous](Entry const &entry) {
            return entry.transport == previous;
        }), _transports.end());
    }
    if (current) {
        // Kept whether active or not: an inactive transport joins the mix when it is activated.
        for (auto &entry : _transports) {
            if (entry.transport == current) {
                entry.isActive = isActive;
                return;
            }
        }
        _transports.push_back(Entry{current, isActive});
    }
}

void SharedAudioDeviceMixer::setTransportActive(webrtc::AudioTransport *transport, bool isActive) {
    webrtc::MutexLock lock(&_mutex);
    for (auto &entry : _transports) {
        if (entry.transport == transport) {
            entry.isActive = isActive;
        }
    }
}

int32_t SharedAudioDeviceMixer::needMorePlayData(size_t nSamples, size_t nBytesPerSample, size_t nChannels, uint32_t samplesPerSec, void *audioSamples, size_t &nSamplesOut, int64_t *elapsed, int64_t *ntp) {
    webrtc::MutexLock lock(&_mutex);
    if (_transports.empty()) {
        nSamplesOut = 0;
        return 0;
    }

    Entry *lastActive = nullptr;
    size_t activeCount = 0;
    for (auto &entry : _transports) {
        if (entry.isActive) {
            lastActive = &entry;
            activeCount++;
        }
    }

    if (activeCount == 1) {
        return lastActive->transport->NeedMorePlayData(nSamples, nBytesPerSample, nChannels, samplesPerSec, audioSamples, nSamplesOut, elapsed, ntp);
    }

    // `nBytesPerSample` is the size of a frame (all channels), so the block is nSamples × nBytesPerSample bytes and
    // nSamples × nChannels samples.
    const size_t sampleCount = nSamples * nChannels;
    memset(audioSamples, 0, nSamples * nBytesPerSample);
    nSamplesOut = nSamples;
    if (activeCount == 0) {
        if (elapsed) {
            *elapsed = -1;
        }
        if (ntp) {
            *ntp = -1;
        }
        return 0;
    }

    if (_mixSamples.size() < sampleCount) {
        _mixSamples.resize(sampleCount);
    }
    int16_t *result = (int16_t *)audioSamples;
    for (auto &entry : _transports) {
        if (!entry.isActive) {
            continue;
        }
        int64_t localElapsed = 0;
        int64_t localNtp = 0;
        size_t localSamplesOut = 0;
        entry.transport->NeedMorePlayData(nSamples, nBytesPerSample, nChannels, samplesPerSec, _mixSamples.data(), localSamplesOut, &localElapsed, &localNtp);
        const size_t mixed = std::min(localSamplesOut, nSamples) * nChannels;
        for (size_t j = 0; j < mixed; j++) {
            const int32_t sum = (int32_t)result[j] + (int32_t)_mixSamples[j];
            result[j] = (int16_t)std::clamp(sum, (int32_t)INT16_MIN, (int32_t)INT16_MAX);
        }
        if (&entry == lastActive) {
            if (elapsed) {
                *elapsed = localElapsed;
            }
            if (ntp) {
                *ntp = localNtp;
            }
        }
    }
    return 0;
}

} // namespace tgcalls_ios
