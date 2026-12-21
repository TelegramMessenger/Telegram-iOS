# Video messages v2 (dual round video messages)

A round video message recorded with both cameras at once and drawn at playback. Design:
`docs/superpowers/specs/2026-12-09-video-message-v2-design.md` (revision 2), plan
`docs/superpowers/plans/2026-12-10-video-message-v2-stage1-rev2.md`, research and device results
`docs/superpowers/2026-12-08-video-message-v2-research.md`. The layout as the server's display metadata (layer 239):
`docs/superpowers/specs/2026-12-16-video-message-display-metadata-design.md`.

## Modules

- `DualRoundVideoModel`: the layout (circle, picture-in-picture, shapes, flips) as a pure function of the recorded
  inputs; `DualRoundVideoMetadata`, the recording's layout; `DualRoundVideoDisplayEvents`, the same layout as the
  server's display metadata (`DualRoundVideoDisplayEncoding` from a recording, `DualRoundVideoDisplayDecoding` back to
  inputs, with the check a received list must pass); `DualRoundVideoMessageLayout`, what a message plays from.
- `DualRoundVideoMessageData`: between TelegramCore and the model. `dualRoundVideoMessageLayout(of:)` is the one lookup
  the chat, the chat list and the floating player use: a round video whose `.Video` attribute carries display metadata
  that passes its check; otherwise an older message's derived-data entry; otherwise metadata that failed its check,
  played plain (`.failed`, below); otherwise a plain round video. A failed check is logged once a message
  ("DualRoundVideo").
- `DualRoundVideoFile`: the file. Both cameras side by side in one square 848×848 frame (main left, the other smaller
  on the right, white below), plus an mp4 side track of what was on screen. **A camera off screen is never recorded**:
  the other side is white while the layout does not draw that camera (`DualRoundVideoLayout.drawsPicture(of:)`,
  `renderSides`), though a phone that runs both cameras keeps both running. The server makes its thumbnails of the
  whole frame and older clients show it whole. Playback draws a camera whose side the frame shown left white (the
  second camera coming on, a flip's first refreshes) from the main side until a frame holds it (`frameHasSecondary`).
- `DualRoundVideoRendering`: the compositor, masks and glass shared by recording and playback.
- `DualRoundVideoPlayback`: render-time playback in Core Animation layers (the warp, the page-curl flip with cached
  faces computed off main), used by the chat's round video node and the floating player.
- `DualVideoMessageCamera`: the recording screen (iOS 17 and later) and its capture, writer, trim and send.
- Outside this directory: `ChatMessageInteractiveInstantVideoNode` (the chat's node; `DualRoundVideoPlaybackSwitch`),
  `MediaPlayer`'s `MediaPlayerFrameOutput` (decoded frames for an owner that draws them), TelegramCore's
  `TelegramMediaVideoDisplayMetadata` (the `.Video` attribute's `displayMetadata`) and `DerivedDataMessageAttribute`
  (where messages sent before layer 239 keep their layout entry, on the sending device only; forwards keep it).
- A message's shapes draw past its circle's square (a hexagon's corners by about 2.6% of the diameter), into the
  canvas around it. The chat's round video block (`ChatMessageInstantVideoBubbleContentNode`, which lays out every
  round video message; `ChatMessageItemImpl` never picks `ChatMessageInstantVideoItemNode`) keeps that room above and below the
  circle (`dualRoundVideoRoom`, from `DualRoundVideoMessageLayout.overhang`), or the shapes draw over the messages around
  it.

## Switches

- `ExperimentalUISettings.dualVideoMessages`, on by default. Debug Settings ▸ "Video Messages v2 (Dual)", item id 130.
  Off, every shared path behaves as before the feature.
- Recording: `DualVideoMessageAvailability`, the switch, iOS 17 or later and no `ios_killswitch_disable_dual_video_messages`
  (any value turns it off).
- Playback: `ios_killswitch_disable_dual_video_playback` (any value) plays stored dual messages plain, the main
  camera's side in the circle. Latched once when the app's context opens, so a change takes effect at the next launch.

## Letting go, stopping, signs

- The finger's two ends are two commands from the chat: `sendHeldRecording()` (let go: the message goes at once, with no
  preview) and `stopHeldRecording()` (the chat ends the take without sending: the preview). Locked, both do nothing.
  `DualVideoMessageTakeEnd` says where a take that has ended goes.
- A held take locks by sliding up to the lock, or by a tap on the lock with another finger (`lockTapLocks`); then the
  chat locks its mic button too (`onLockedByTap`, `lockEndingTouch()`), so the finger still on it sends nothing when
  lifted. The chat's button doesn't take every touch (`isExclusiveTouch` off), so the screen gets the second finger.
- A message is at least a second long (`DualVideoMessageStopOutcome.minimumDuration`): a take let go or stopped before
  that goes back into the button, and the paywall's pause waits for it. A part recorded on after "continue recording"
  needs only 0.3 s (`minimumPartDuration`), since the message has its second already.
- "Continue recording" is in the preview only while the message, as trimmed, is under 59 s (`offersToContinue`; the old
  recorder's rule too, there for the whole message). At a minute the stop goes instead of turning into it, and "play
  once" comes down into its place; a trim below that brings it back.
- The chat's button takes a hold right after the tap that switched it to video (`MediaRecordingButtonPress`): within
  0.4 s of a press only a second tap is dropped, and any press right after one that recorded.
- Held, the preview's Send opens the chat's send menu (Send Without Sound, Schedule or Set a Reminder, Send When
  Online, effects), as the old recorder's did: once the message plays and the bar has its Send, not under the paywall
  or a trim handle (`opensSendMenu`). The menu shows the preview's own circle, lent to it (`DualVideoMessageCircleLoan`,
  `DualVideoMessageSendMenuPreview`) and given back where it is on screen for a send, else at its place; it takes the
  bar's Send through `DualVideoMessageSendButtonSource`, where and as large as it is drawn: the bar's live glass swells
  under the holding finger without changing a frame, so only the presentation layers show it (a plain view's copy
  would start pressed in, at 0.75). The recorder keeps the chat's keyboard up, and the menu's `.videoMessage` layout
  keeps above it. Schedule and the Premium screen are presented below the keyboard, so they put it down first
  (`dismissKeyboardUnderDualVideoRecorder`), and the recorder's bar moves down with the chat's input panel
  (`followInputPanel`, `Host.movedWithInputPanel`). The menu, dismissed by the layout that lowers the keyboard, must
  stay removed: `NavigationController` re-inserts no overlay its controller removed during that pass. The choice
  comes back with the message as `DualVideoMessageSendOptions`
  (`chatMessageDisplayDualVideoSendMessageOptions` in the chat); an effect goes through the chat's interface state, as
  the old recorder's did.
- `DualRoundVideoReaction.Kind.offered` are the signs the bar shows and the camera looks for. Signs are seen only while
  recording: display metadata has no place for them, and a sent message plays none (an older message's entry is read
  with its signs dropped). 🤯 is not offered any more, but stays in `Kind` so that older entries still decode.

## Premium

Dual, the shapes (all but the circle) and the effects need Telegram Premium. Playback never does. Design:
`docs/superpowers/specs/2026-12-16-video-message-v2-premium-design.md`.

- `Premium/DualVideoMessageFeatures`: each is open, locked (a lock on its button, a tap opens the paywall) or absent (no
  button). In this order: the server's `ios_killswitch_disable_dual_video_premium` (any value) opens all three for
  everybody; an account with Premium has them open; where Premium cannot be bought they are absent; otherwise locked.
  While the screen is up they only open.
- `Premium/PremiumPaywallView` is a view of the recording screen, not a controller, so the cameras and the circle stay
  the recorder's own. Its button opens the app's Premium screen above it (`DualVideoMessagePremiumScreen`).
- **Under the paywall the recording is paused, and only closing the paywall ends it** (`DualVideoMessagePaywallPause`,
  `DualVideoMessageEndRequest.isTaken`): the part so far is finished into its file, the cameras go on, and a camera
  interruption, the time limit or a failed writer wait until it has gone (also when it closed before the pause took and
  the recording went on: `gone()`). Closed, the take is in its preview, from where "continue recording" goes on; until
  the pause has its file, no lock opens the paywall again (`offersPaywall`).
- The circle in the phone (`PaywallLiveCircle`) is a second view of the same pipeline with an animator of its own, fed
  through `DualRoundVideoPreviewFanOut`; the screen's own circle is neither shown nor drawn while it is away. What the
  demo does to it is never recorded.

## The recorder's opening and speed on older phones

Measured on an iPhone XS (A12, the oldest phone that runs both cameras). What keeps it fast, none of it visible in a
build or on a new phone:

- **Everything drawn is compiled ahead**, by `DualRoundVideoWarmUp`, once per launch, when the chat appears with its
  button on video (`prepareDualVideoRecorder`). Core Image compiles one program per *graph*: a stretch, a shadow, the
  blur size of a turn, even a dissolve's first step or another kind of source bitmap is a new one. The preview and the
  file share one `CIContext`, so a compile in either stops both, and the cameras' frames are lost meanwhile (370 ms at
  the first change of cameras). A new drawing in the compositor goes into the warm-up; its test counts the layouts, not
  the programs. To see what it misses, record a Metal System Trace of a recording and read
  `graphics-compiler-activity-intervals`: a pipeline the app sets up after the button is pressed is a missed one.
- Pictures that stand in for a camera are all made by `CameraLastFrames.plain`, so they are of the kind warmed up.
- **The preview's usual frame, one camera's circle at rest, is one Metal pass straight from the camera's buffer**
  (`DualRoundVideoDirectRenderer`), not Core Image's three (the picture scaled into a copy, the glass on it, that into
  the drawable): 0.75 ms of the XS's GPU a frame against 5.7. Both run the same glass shader (`glassColor`). The pass
  draws only what the compositor would draw as just that circle from the camera's own picture
  (`camera(drawing:images:frames:)`: no second circle, turn, jelly, mask or stand-in; the pipeline keeps a camera's
  frame only while its picture is the frame's own, and the preview reads the two together, `latestPictures()`). Its
  tests hold the two drawings to 3 levels a channel in all eight orientations and every shape, except where the outline
  meets the picture's edge, which Core Image fades a little. A new drawing in the compositor for a single circle at
  rest has to go into the pass, or into its rule.
- **The file's frame is drawn the same way** (`DualRoundVideoDirectRenderer.renderSides`, one pass into the writer's
  buffer) whenever each side is its camera's own picture (`sides(of:images:frames:)`); any other picture goes to
  `DualRoundVideoCompositor.renderSides`. It samples as Core Image does on a phone: bilinearly at any scale, and past
  the picture's edge (`clampedToExtent()`) at the edge rounded out to whole pixels, so an edge between two pixels fades
  towards white as it does in Core Image (`clampBox`). Its tests hold the two to a level a channel everywhere, margins
  included. **On the Mac the compositor's context turns high-quality downsampling off**, as it is by default on a phone
  (`CIContext.h`): on the Mac Core Image would shrink a picture under about 0.44 with a filter of its own, and its tests
  would not draw what a phone draws.
- The glass leaves out its rim's work where the rim does nothing (`GlassDisc.plainRegion`): deep inside the outline a
  pixel is the picture's own, far outside it clear. That halved its GPU time on the XS.
- A camera's first frames are skipped while it starts up (`DualCameraStartUp`): while they get much brighter from one
  to the next, and while they are nearly black until three in a row stop getting brighter (then the dark is the room's,
  and waiting for light would hold the first picture up to its half-second cap). The debug log names each camera's
  start-up frames ("taken … after its first frame").
- **The microphone has a capture session of its own.** The app's audio session takes about 0.3 s to become active, and
  the cameras don't wait for it. The microphone cannot join them later: adding it to a running
  `AVCaptureMultiCamSession` hung the session on the XS (iOS 18.7). Its sound is put on the cameras' clock, and the
  file's first frame waits for the first sound (at most 2 s).
- The chat's own recording button is hidden under the screen; its lock (two Lottie animations drawn on main) and blob are
  not made or played then (`suppressesRecordingVisuals`). They took half of the main thread's time while recording.
- **Under the blur the chat is a still picture of itself** (`DualVideoMessageChatStandIn`, `ViewStandIn`; the host is
  `ChatController.updateDualVideoChatStandIn`). The blur is a backdrop: the compositor draws the whole chat under it
  (its pills' and bar's own blurs, masked round videos) again for every frame it composites, 60 a second while the
  preview runs, even when nothing in the chat changes. On the XS during a locked take, backboardd's GPU went from
  665-730 ms a second to about 100 with the picture in daylight, and to about 300 in the evening (2026-12-20, one build
  back to back each time). The evening's 300 is the recorder's own: with the chat hidden altogether it is the same, and
  that was 93 in daylight; why the compositor then costs three times as much was not found (not the heat, not the
  camera's rate). The chat coming back costs a frame: backboardd prepares its layers anew, and the screen holds one
  frame for 50-67 ms (four runs) as it starts to go, where a cancel without the picture held none longer than 33 ms
  (one run). It is taken half a second after the blur is in
  and the finger no longer holds the take (a held take's touch is the chat's); the chat is live again before the blur
  clears, before a sent message flies into it, while the app is away, and for good once it is laid out anew or its
  theme changes. Secret and copy-protected chats stay live. So what moves in the chat (a message coming in, a sticker)
  stands still under the blur during a locked take.
- **The compositor fills every shape layer's path again for every frame it composites**, changed or not, 60 a second
  during a take, at a cost that grows with the path's points. The shape button's glyph goes through 240 points a turn
  (`DualRoundVideoShapeProfile.glyphPointsPerTurn`), not the 720 of a message's outline: its tests hold the two
  drawings within what the renderer's own noise makes of one outline, and 120 fails them. On the XS that took
  backboardd's path filling during a locked take from about 98 to 74 ms a second, but not its CPU time as a whole: the
  rest of each composite took about as much longer, on the same cores (probably their clock going down with the work;
  a sampling profile counts time, not cycles), so judge such a change by the work it removes and the composites it
  saves, not by CPU time alone. With the whole screen still, backboardd composited nothing at all: during a take it
  composites 60 times a second because something on the screen moves.
- **The timer is not typeset for every tick** (`RecordingTimerTextView`): each place of its value (a digit, the colon,
  the comma) is a view of its own for each character it has shown, drawn once by the text view's own drawing clipped to
  the place, and a tick hides one and shows another. Its places draw in `draw(_:)` as the text view does: a picture of
  our own (a `CGImage`, or a bare layer's backing store) came out a level or two off on the glyphs' edges, since UIKit
  keeps grey text in a grey backing store; drawn this way, the XS's screenshots match today's timer place for place.
  Each place's view also covers the cut after it, empty in every value shown from places, so a timer moved by part of a
  pixel (the lock's spring) samples every pixel beside a cut from one view, as the text view would (at 2x a digit's ink
  can reach the column before a cut). **For a tick, neither the timer nor the progress arc opens a `CATransaction` of
  its own** (the arc's shape layers carry `NSNull` actions instead; its flights and morphs, driven by display links of
  its own, still commit their own): one opened before anything else in a run loop pass touched a layer is a top-level
  transaction and commits on its own, a message of its own to the render server. The arc's was nested only because the
  old timer's layout opened the pass's transaction first; once the timer stopped doing so, both committed apart, 34 ms a
  second of the main thread and 10 of backboardd's render server. With neither, the XS's main thread during a locked
  take went from about 132 to about 90 ms a second (two builds alternated, two runs each), backboardd unchanged. A tick
  hides and shows the places' layers, not their views: a view's `isHidden` also asks the scene, focus and motion effects
  about the change, 6 of the 8 ms a second it took. The arc keeps its distance from the outline through the outline's
  tightest curves (`DualRoundVideoShapeProfile.tightestDent`, `tightestBulge`), which the shapes' own profiles have
  worked out ahead: worked out for every tick, they took 3.4 ms a second.
- What a recording needs only later (dust, fire, masks) gets ready a second after the first live picture, and the Vision
  models with the first frame offered to the gesture detector.

Each part of a recording leaves one line in the app's log, release builds too (`DualVideoMessageCamera`, "recorded …",
`DualRoundVideoRecordingStats`): frames per camera and dropped ones by reason, the preview's rate and longest
main-thread refresh, every stage's average and worst time, CPU, the opening's moments, thermal state, Low Power Mode and
the model. Ask for it first when somebody says that recording is slow. A capture session interrupted or failed says
which (the cameras' or the microphone's), the system's reason or the error's domain and code, and the thermal state: an
interruption at the opening ends a take under a second as a cancel, so the screen closes. A screen whose circle still
shows no camera 3 s after it opened says what the capture and the preview were doing ("no live picture": the same
numbers, whether each session runs or is interrupted, the preview's display link, window, drawable and which cameras'
pictures it has); a press the chat ignores because it thinks a screen is still up says so ("recorder requested while one
is up", `requestDualVideoRecorder`). Ask for those when the camera did not show: why it sometimes does not until the app
restarts was not found (no repro on the XS; 2026-12-21: a take through the background and back, deleted from its
preview, then a new one, showed the camera; a press in the 0.2 s after a cancel lands on the closing screen and never
reaches the chat, 24 times of 24 with the log on, and the next press opens it; one press in about 50 opened nothing, why
not seen).

## The server's copy and display metadata

The file is the same 848×848 side-by-side picture as before; the layout travels with it, in the `.Video` attribute's
`display_metadata` (layer 239), and the server keeps `round_message` at that size for a video that carries it (its
limit is 640 px otherwise). Every device draws such a message from the attribute, the sending one included. Clients
that do not read display metadata show the file as one round video of the side-by-side picture.

- Rects are in tenths of a pixel of the file's frame. Each is a camera's circle inside the margin the file keeps around
  it for the rim warp, a tenth of the rect's side on each side, which a reader grows back
  (`DualRoundVideoLayout.canvas(around:)`): main `(480, 480, 4800, 4800)` for the picture at `(0, 0, 576, 576)`.
- Times are `pts` in ticks of the video track's timescale, which only the file has: until it is read, a received
  message draws its start (`startLayout`, the overlays, the chat list's cut) and nothing timed. It is read from the
  file's start as it arrives (`DualRoundVideoFileHead`: the index, `moov`, which our copies and the server's keep at
  the front), in reads of 32 KB doubled up to 256 KB, each given once all of it is here, so that the first is here with
  the first part the player plays; else from the complete file (`DualRoundVideoFileReader.videoTimescale`, off main). The player
  plays the file as it arrives (`ChunkMediaPlayerV2`'s direct fetch, whatever the attribute's `supports_streaming`), so
  a message timed only from the complete file would turn dual partway through its take. A file whose timescale cannot
  be read plays plain, and so does one whose events run more than a second past its length (or past ten minutes,
  whatever length it claims): received times and the length are both the sender's word, and a drag is followed 60
  times a second.
- Until its video plays, a message being sent shows the sender's drawn start (the message drawn at its start,
  `DualRoundVideoPreviewImage`), under a key of its own (`CachedDualRoundVideoStartRepresentation`) on the local file
  only: TelegramCore carries no picture but the first frame to the sent file's cloud id (`applyMediaResourceChanges`),
  so the drawn start is never stored as the first frame, which would be cut as a whole frame there. Any other copy, the
  sender's once sent included, shows its stripped thumbnail, blurred, then the file's first frame once the file's start
  is here. **The server keeps a round video's stripped thumbnail and a 150 px video
  of it** (`video_thumbs`, type "v"), both made from the file, both sides on white, **and no picture thumbnail** (the
  320 px drawn start we upload is dropped; seen on the test server 2026-12-17). So a picture of the whole frame is cut
  to the camera in the big circle at the start with the canvas around it
  (`DualRoundVideoMessageLayout.startPictureContentsRect`; `dualRoundVideoPreviewImage` in `DualRoundVideoMessageData`,
  for the chat and the chat list alike; a message that plays plain shows the circle it plays). A picture thumbnail is never read: it could be the sender's drawn start. The
  video's first frame (`CachedVideoFirstFrameRepresentation`, which any device makes from the file) is that picture of
  the whole frame, cut (`wholeFrameRepresentation`), except for an older entry, whose builds kept the drawn start only
  there: it is read as the drawn start, and nothing is cut from it. An older entry plays dual once its whole file is here
  (its side track is read from it); display metadata, once the file's head is.
- **A small picture of a round video must go through `dualRoundVideoThumbnail`** when
  `dualRoundVideoMessageLayout(of:in:)` finds a layout: `PhotoResources`' pictures (`chatMessageVideoThumbnail`,
  `mediaGridMessageVideo`) are of the whole frame, so they show both cameras side by side on white. It draws the message
  at its start, each camera in its own circle (`dualRoundVideoStartPicture`), in the shape it starts in, as large as the
  box. The reply header, the input's reply panel and the rows of voice and video messages (`ListMessageFileItemNode`)
  use it; the chat list has a cut of its own (`ChatListDualRoundVideoThumbnail`). The pinned bar shows no picture for
  any video message.
  A trimmed message is a passthrough cut whose file starts with frames that are decoded and never shown; the reader of
  its first frame (`UniversalSoftwareVideoSource.readImage`) must not count them as tries, or the picture stays blurred.
- At most 1024 events (`DualRoundVideoDisplayEncoding.maxEvents`): the small circle's drags are thinned to within half
  a pixel, more coarsely for a take over the budget, which then also loses swaps and shape changes that the next one
  interrupted within half a second.
- `DualRoundVideoDisplayEvents.check()` refuses a list the model cannot play (no TrackMap at 0, rects that leave the
  frame or match neither of its two sides, times that go back, more than 1024 events, …); the message then plays from
  an older entry if it has one, else plain: a round video of its first TrackMap's primary rect
  (`DualRoundVideoMessageLayout.failed`, one camera in a circle), or of the whole frame when that rect is the frame.
- A take whose side track or timescale cannot be read when it is sent goes without display metadata (logged): a plain
  round video everywhere.

## Tests

`ios_unit_test` targets, each through `Make.py test --target`:
`//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel:DualRoundVideoModelTests`,
`…/DualRoundVideoFile:DualRoundVideoFileTests`, `…/DualRoundVideoRendering:DualRoundVideoRenderingTests`,
`…/DualRoundVideoPlayback:DualRoundVideoPlaybackTests`, `…/DualVideoMessageCamera:DualVideoMessageCameraTests`, and
outside this directory `ChatMessageInteractiveInstantVideoNodeTests`, `//submodules/MediaPlayer:UniversalMediaPlayerTests`
(the frame output), `//submodules/ChatListUI:ChatListUITests` (the chat list's cut of a shaped message) and
`//submodules/TelegramCore:TelegramCoreTests --testFilter
DerivedDataMergeTests,ReenqueuedMessageAttributesTests,VideoDisplayMetadataTests` (`--testFilter` applies to every
target of a run, so TelegramCore's goes in a run of its own). `DualRoundVideoModelTests` is a host `swift_test` (it
runs on the Mac): its `--testFilter` takes one `Class` or `Class/test`, never a comma list, which matches nothing there
and fails the target with "No tests were discovered".

- The recording screen's controller has no test of its own. Its decisions are static functions beside it
  (`offersViewOnceHint`, `circleSides`, `Host.inputRow`, `DualVideoMessageTrim`, …), and a new decision goes the same way.
- A test process has no app bundle (`UIImage(bundleImageName:)` is nil) and no `Logger.shared`: a test that reaches
  logging installs a quiet logger first (as `MediaPlayerFrameOutputTests` does).

## DEBUG launch arguments

All are DEBUG-only and read from `UserDefaults`, so they are passed as `-Key value`:

- `-DVMDebugScript 1`: the recording screen's `[DVM]` log lines on stdout, with times, and the recording's numbers once a
  second. On a device `xcrun devicectl device process launch --console … -- ph.telegra.Telegraph -DVMDebugScript 1` shows
  them.
- `-DVMDebugSingleCamera 1`: records as a phone that cannot run both cameras at once.
- `-DVMDebugWriterFailsAfter <s>`, `-DVMDebugWriterFailsAtFinish 1`: a part's writer fails, to see the lost-take path.
- `-DVMDebugStall <s>` (capture hitch at a camera change), `-DVMDebugNoAudio 1`, `-DVMDebugWideBack 1` (plain wide
  back camera), `-DVMDebugVoice 1` (a synthetic voice on the simulator), `-DVMSlowCamera 1`, `-DVMDebugFold 1`,
  `-DVMDebugFoldToggle 1`, `-DVMDebugGestures 1` (the sign detector logs what it sees).
- `-DVMDebugPremium 0|1`: an account without Premium, or with it; `-DVMDebugPremiumBlocked 1`: it cannot be bought.
  `-DVMDebugPremiumArrives <s>`: Premium comes that long after "subscribe" is tapped. `-DVMDebugSign <s>`: a 👍 is "seen"
  every `<s>` seconds while the paywall's effects page looks for signs (the simulator's cameras show none).
- No scripted sessions: the prototype's (`runDebugScript`, `-DVMDebugDemo`, `-DVMDebugTrim`, …) had no caller here and
  sent messages, so they were removed. Check the screen through real touches and recorded frames.
- Environment `TG_DUAL_ROUND_VIDEO_NO_WARP=1`: playback without the rim warp; a flip is a rigid turn.

Kept in `UserDefaults` across launches: `DVMViewOnceHints` (the "Play Once" hint, at most 3), `DVMLastShape`,
`DVMGestureReactionsOn`, `DVMFlashLevel`.

## Measuring

- Flip faces must never be computed on main. Re-measure after any change to `DualRoundVideoFlipFaceCache` by
  scrolling through every dual message in a chat; a per-message LRU once thrashed at three flips.
- Playback skips refreshes where nothing changed, so `simctl recordVideo` intervals cannot show dropped refreshes.
  Log the shared display link's target-timestamp gaps instead, in a temporary DEBUG log, and read them only while
  the Mac is quiet.
