import Foundation
@testable import TelegramAudio

/// Records every `AVAudioSession` operation `ConcurrentManagedAudioSession` performs.
final class RecordingAudioSessionBackend: AudioSessionBackend {
    private let lock = NSLock()
    private var _log: [String] = []

    var log: [String] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self._log
    }

    func clearLog() {
        self.lock.lock()
        self._log.removeAll()
        self.lock.unlock()
    }

    private func append(_ entry: String) {
        self.lock.lock()
        self._log.append(entry)
        self.lock.unlock()
    }

    func setConfiguration(_ configuration: AudioSessionConfiguration) throws {
        self.append("configure \(configuration.category) \(configuration.mode) options=\(configuration.options.rawValue)")
    }

    private var _failsActivation = false

    /// `setActive(true)` throws, as it does when a non-mixable session cannot interrupt another app.
    var failsActivation: Bool {
        get {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self._failsActivation
        }
        set {
            self.lock.lock()
            self._failsActivation = newValue
            self.lock.unlock()
        }
    }

    func setActive(_ active: Bool, notifyOthersOnDeactivation: Bool) throws {
        if active && self.failsActivation {
            self.append("activate failed")
            throw NSError(domain: NSOSStatusErrorDomain, code: 0x21696E74)
        }
        self.append(active ? "activate" : (notifyOthersOnDeactivation ? "deactivate notify" : "deactivate"))
    }

    func applyOutputMode(_ outputMode: AudioSessionOutputMode, type: ManagedAudioSessionType, isHeadsetPluggedIn: Bool) throws {
        self.append("route \(type) \(outputMode)")
    }

    func clearRouteSelection() throws {
        self.append("clear route")
    }

    func isHeadsetConnected() -> Bool {
        return false
    }

    func readOutputs(hasLoudspeaker: Bool) -> (available: [AudioSessionOutput], current: AudioSessionOutput) {
        return ([.builtin, .speaker], .speaker)
    }

    var outputVolume: Float {
        return 1.0
    }

    var isOtherAudioPlaying: Bool {
        return false
    }
}
