import Foundation
import SwiftSignalKit
import NetworkPrimitives

/// Wraps an account network's engine so that its launch timeline counts every request by method until the chat list's
/// title first clears (`LaunchSyncTimeline.noteRequest`). Installed only when the environment has
/// `TG_LAUNCH_SYNC_REQUESTS=1` (a measurement launch, `tools/launch_sync_timeline.py`), so the default request path has
/// none of it. The method is named as `NetworkTelemetry` names it, never from the request's description.
final class LaunchRequestCountingNetworkEngine: NetworkEngine {
    let inner: NetworkEngine
    private let timeline: LaunchSyncTimeline

    init(engine: NetworkEngine, timeline: LaunchSyncTimeline) {
        self.inner = engine
        self.timeline = timeline
    }

    var kind: NetworkEngineKind {
        return self.inner.kind
    }

    func activate() {
        self.inner.activate()
    }

    func deactivate() {
        self.inner.deactivate()
    }

    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession {
        let session = self.inner.makeSession(datacenterId: datacenterId, role: role, usageCalculationInfo: usageCalculationInfo, delegate: delegate)
        return LaunchRequestCountingSession(session: session, timeline: self.timeline)
    }
}

private final class LaunchRequestCountingSession: NetworkEngineSession {
    private let session: NetworkEngineSession
    private let service: LaunchRequestCountingRequestService

    init(session: NetworkEngineSession, timeline: LaunchSyncTimeline) {
        self.session = session
        self.service = LaunchRequestCountingRequestService(service: session.requestService, timeline: timeline)
    }

    var datacenterId: Int {
        return self.session.datacenterId
    }

    var requestService: NetworkEngineRequestService {
        return self.service
    }

    func setPaused(_ paused: Bool) {
        self.session.setPaused(paused)
    }

    func setOnline(_ online: Bool) {
        self.session.setOnline(online)
    }

    func awaitLaunchLead() {
        self.session.awaitLaunchLead()
    }

    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {
        self.session.addUpdateSink(sink)
    }

    func stop() {
        self.session.stop()
    }

    func observeConnectionDrops(_ observer: @escaping (NetworkEngineConnectionDrop) -> Void) {
        self.session.observeConnectionDrops(observer)
    }

}

/// Keeps the inner service and never the session or the engine (as `NetworkEngineRequestService` requires).
private final class LaunchRequestCountingRequestService: NetworkEngineRequestService {
    private let service: NetworkEngineRequestService
    private let timeline: LaunchSyncTimeline

    init(service: NetworkEngineRequestService, timeline: LaunchSyncTimeline) {
        self.service = service
        self.timeline = timeline
    }

    func add(_ request: NetworkEngineRequest) -> Disposable {
        self.timeline.noteRequest(method: networkTelemetryMethodName(request.shortMetadata))
        return self.service.add(request)
    }
}
