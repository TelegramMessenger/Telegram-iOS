# tgcalls: a private call's sender reports its camera paused (#298)

Not applied: tgcalls is its own repository (`submodules/TgVoipWebrtc/tgcalls`), shared with Desktop and Android. This
is the change it needs so that a 1:1 call's receiver can show the other party's video as paused (the app side, in this
repository, already does: `PrivateCallScreen.State.isRemoteVideoPaused`).

## What happens today

When the sender's camera stops (the app in the background with its picture-in-picture swiped off screen, the camera
taken by another app) or the app pauses it (`OngoingCallVideoCapturer.setIsVideoEnabled(false)`), the iOS capturer
reports it: `VideoCameraCapturer.updateIsActiveValue` → `VideoCapturerInterfaceImpl` maps it to `VideoState::Paused`
→ `VideoCaptureInterfaceObject::_stateUpdated` (and `_onIsActiveUpdated`, which the app's `OngoingCallVideoCapturer`
takes; group calls send it as `video_paused` through `phone.editGroupCallParticipant`).

No private-call engine since the legacy one listens. `MediaManager` (2.7.7 / 5.0.0) does (`setStateUpdated` →
`setOutgoingVideoState`), but every V2 engine builds its `MediaStateMessage` from whether a capture is attached:

- `v2/InstanceV2Impl.cpp` `sendMediaState()` (7/8/9/12/13): `videoState` is `Active` whenever
  `_outgoingVideoChannel->videoCapture()` is set, `Inactive` otherwise.
- `v2/InstanceV2ReferenceImpl.cpp` `sendMediaState()` (10/11): `Active` whenever `_videoCapture` is set.
- `v2/InstanceV2CompatImpl.cpp` `sendMediaState()` (14): the same.
- `v2wasm/ReferenceCallCore.cpp` `sendMediaState()` (18/19, the core behind `CallCoreHost`): `"active"` whenever it
  has a track and a capture.

So the receiver keeps getting `active`, and shows the last frame, frozen. The receiving side of every engine already
maps the wire's `suspended` to `VideoState::Paused` (`InstanceV2*Impl` `MediaStateMessage` handling,
`ReferenceCallCore::handleMediaStateMessage`, `CallCoreHost` `emit_remote_media_state`), and the app maps that to
`.paused` (`OngoingCallContext`, `PresentationCallImpl`). Nothing new goes on the wire: `MediaStateMessage::VideoState::
Suspended` (`"suspended"`) exists and is parsed by every client.

## The change

In each V2 engine, follow the capture's state and send `Suspended` while it is paused, as `MediaManager` does:

```cpp
// member
VideoState _outgoingVideoCaptureState = VideoState::Inactive;
std::shared_ptr<bool> _videoCaptureStateGuard;

// setVideoCapture(videoCapture), on the engine's thread, for a camera capture (not a screencast):
if (_videoCapture) {
    _videoCaptureStateGuard = nullptr;
    GetVideoCaptureAssumingSameThread(_videoCapture.get())->setStateUpdated(nullptr);
}
// ... existing assignment of _videoCapture ...
_outgoingVideoCaptureState = videoCapture ? VideoState::Active : VideoState::Inactive;
if (auto videoCaptureImpl = GetVideoCaptureAssumingSameThread(videoCapture.get())) {
    _videoCaptureStateGuard = std::make_shared<bool>(true);
    const auto guard = std::weak_ptr<bool>(_videoCaptureStateGuard);
    const auto weak = std::weak_ptr<InstanceV2ImplInternal>(shared_from_this());
    const auto threads = _threads;
    videoCaptureImpl->setStateUpdated([weak, guard, threads](VideoState state) {
        threads->getMediaThread()->PostTask([weak, guard, state] {
            // The guard drops a state posted for a capture that has since been replaced.
            const auto strong = weak.lock();
            if (!strong || !guard.lock() || strong->_outgoingVideoCaptureState == state) {
                return;
            }
            strong->_outgoingVideoCaptureState = state;
            strong->sendMediaState();
        });
    });
}

// sendMediaState():
data.videoState = _outgoingVideoCaptureState == VideoState::Paused
    ? signaling::MediaStateMessage::VideoState::Suspended
    : signaling::MediaStateMessage::VideoState::Active;   // where it sends Active today
```

A capture attached while already paused (video turned on with the app in the background) reports nothing until its
state next changes, so seed `_outgoingVideoCaptureState` from the capture's current state where the platform capturer
exposes it, rather than assuming `Active`.

`setStateUpdated` is the capture object's second callback slot; the app keeps `setOnIsActiveUpdated` for itself
(`OngoingCallVideoCapturer.isActive`), so the two do not displace each other. Clear the callback in the engine's
destructor as well.

For 18/19 `ReferenceCallCore` is not edited (see `v2wasm/CLAUDE.md`); `CallCoreHost` owns the capture, so it follows
the capture's state as above and, in its `dc_send` handler, rewrites `"videoState":"active"` to `"suspended"` in a
`MediaState` message while the capture is paused (and re-sends the last `MediaState` when the state changes).

## Worth doing alongside

`VideoCameraCapturer.mm` marks the capture inactive only on `AVCaptureSessionDidStopRunningNotification`;
`handleCaptureSessionInterruption:` only logs. If an interruption ever leaves the session running in name, nothing
reports the pause. Setting `_inForegroundValue = false; [self updateIsActiveValue];` in the interruption handler (and
`true` on `…InterruptionEnded`, or leaving that to `DidStartRunning`) makes it independent of that ordering. Group
calls depend on the same signal.

## Checking it

`tgcalls_cli --mode p2p --version V --duration 10 --video` for every version, pausing the sender's capture
(`setState(VideoState::Paused)`) half way: the receiver's `remoteMediaStateUpdated` must report `Paused`, then `Active`
after `setState(VideoState::Active)`. On devices: a 1:1 video call, the sender backgrounds the app and swipes its
picture-in-picture off screen; the receiver's video turns blurred with "Video is paused", and sharp again once the
sender's video returns.
