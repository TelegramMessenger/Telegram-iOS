# CLAUDE.md

This file provides guidance to AI assistants when working with code in this repository. It holds what applies
anywhere in the codebase: building, testing, driving the simulators, and the rules any change can trip. Each
subsystem's own notes are in a `CLAUDE.md` beside its code, which Claude Code loads when files under that directory
are read; "Subsystem guides" below lists them. **Put a new subsystem's notes there, not here.**

## Build

The app is built using Bazel via the `Make.py` wrapper. There is no selective per-module build — the only supported invocation builds the full `Telegram/Telegram` target.

**Command:**

```sh
python3 build-system/Make/Make.py --overrideXcodeVersion \
 --cacheDir ~/telegram-bazel-cache \
 build \
 --configurationPath build-system/appstore-configuration.json \
 --gitCodesigningRepository "$SIGNING_REPOSITORY" \
 --gitCodesigningType development --gitCodesigningUseCurrent --buildNumber=1 --configuration=debug_sim_arm64
```

Add `--continueOnError` after `build` (forwards to bazel's `--keep_going`) when verifying changes that may surface errors in many files at once — it lets the full set of errors land in one pass instead of stopping at the first failing target.

For signed builds supply your own signing repository and credentials through the environment.

**Running tests.** `Make.py test` runs Bazel tests (same config + codesigning as `build`, forced `debug_sim_arm64`), iOS
and host (macOS) tests in one bazel run that builds only tests and runs every one even after another failed. With no
option it runs every test of the workspace (`--suite all`: `//...` but what `.bazelignore` leaves out, vendored trees
with Bazel files of their own and symlinked second copies of packages; wildcards skip `manual` tests), about 80 minutes
on a warm cache, 40 of them `ComposerHarnessTests`.
`--suite sync` runs state sync's: the four TelegramCore targets (old path, Lean core path, one machine, and the old
path on Postbox's Swift index rules, the killswitch's), the Lean core's proofs (which every app build checks too) and
`#guard`s and the Lean runtime's tests, about 45 minutes on a warm cache (45 on 2026-12-10), mostly the four
TelegramCore targets side by side (a class that reads none of the three variants' switches skips itself on them:
`TELEGRAM_CORE_TESTS_VARIANT`, `TelegramCore/BUILD`). **Every change to state sync or the Lean core runs it**
(`Sources/State/`, `TelegramCore/SyncCore/`, `Tests/StateSync/`, `third-party/lean-runtime/`); no CI job does. The suites
are `TEST_SUITES` in `Make.py`; a suite runs four tests at a time (`TEST_SUITE_JOBS`), since more at once timed tests
out and filled the disk, and those tagged `exclusive` (timed checks that broke beside other tests) alone after the rest.
`--target <label>` runs one test instead (or one package's, `//<package>:all`); repeated, it runs several side by
side in one bazel run, e.g.:

```sh
python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache \
 test --configurationPath build-system/appstore-configuration.json \
 --gitCodesigningRepository "$SIGNING_REPOSITORY" \
 --gitCodesigningType development --gitCodesigningUseCurrent --target //submodules/TextFormat:TextFormatTests
```

An `ios_unit_test` here needs an `ios_test_runner` pinned to a real device/OS (e.g. `iPhone 17` / `26.5`) — the default runner picks an invalid device and the test process exits 15.

**A failing iOS test run must not sit in `simctl diagnose`** for up to 10 minutes after its last test:
`MODULE.bazel` patches xctestrunner so that it does not (why, and what the patch changes:
`build-system/bazel-patches/CLAUDE.md`). **If a failing run still
stalls after its `Test Suite … failed` line:** `pgrep -fl "simctl diagnose"`. A hit means the patch is not in effect;
killing that process is safe (it only collects logs) and the run returns at once with its real result. Scripts that call
xcodebuild themselves pass `-collect-test-diagnostics never`, as two arguments.

Pure C++ units have host `cc_test`s that bypass Make.py entirely (macOS build, no codesigning):
`./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TgVoipWebrtc:broadcast_audio_core_test --test_output=all`
(likewise `:mtproto_dtls_transport_test`, the AV1 ones `:svt_av1_encoder_test`, `:av1_round_trip_test`,
`:av1_videotoolbox_decoder_test`, `:av1_platform_factories_test`, `:av1_send_codec_test`, `:av1_encoder_fallback_test`, the 1:1 call's
`:video_stats_log_test`, the debug playout recording's `:call_playout_recorder_test` (`TG_CALL_PLAYOUT_WAV=1`), the iOS camera capturer's frame rotation `:camera_frame_rotation_test`, group calls' live captions'
`:caption_audio_tap_test` and `:group_reference_audio_sink_test`, group AV1's
`:group_video_payload_types_test`, `:av1_top_stream_encoder_test`, `:av1_top_layer_factory_test`,
`:group_av1_decision_test` and
`//third-party/svt-av1:svt_av1_api_test`, group video's frame timing `:video_frame_timing_stats_test` and steady timing model
`:steady_video_jitter_timing_test`, and outside tgcalls `//third-party/libprisma:SyntaxHighlighterTests` and
`//third-party/webrtc:neteq_normal_test`, NetEq in our WebRTC fork, whose header gives the ASan flags it needs; Opus
DRED in group calls: `//third-party/opus:opus_dred_smoke_test`, `//third-party/webrtc:opus_dred_encoder_test`,
`:opus_dred_decoder_test`, `:neteq_dred_test`, `//submodules/TgVoipWebrtc:group_opus_dred_test` (and
`:group_opus_dred_unavailable_test`, the same against a build without DRED; libopus is built without its neural
weights, which these read from the blob `//third-party/opus:opus_dnn_weights`), and the quality report
`bazel run //third-party/webrtc:opus_dred_quality`, design `docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md`). The
tgcalls ones follow a plain `CHECK_TRUE` + `main()` pattern, are listed
explicitly in `submodules/TgVoipWebrtc/BUILD` (group sources are not globbed), and must be added to the
`exclude:` list in `tgcalls/Package.swift` so SwiftPM does not compile their `main()`. The first run compiles
WebRTC for the host (~2.5 min); later runs take seconds. The binary is version-stamped and
arch-suffixed (`bazel-9.2.0-darwin-arm64`), not the bare `bazel-8.4.2` the tgcalls CLAUDE.md names; `versions.json`
is the single pin.

Host `swift_test`s run the same way (`… bazel-9.2.0-darwin-arm64 test //submodules/MetalEngine:MetalPipelineCacheTests`; one test
via `--test_filter=MetalPipelineCacheTests/<name>`, comma lists are not supported): `MetalPipelineCacheTests` (runs
on the Mac's GPU), `//submodules/MTProtoRustEngine:MTProtoRustEngineMappingTests`,
`//submodules/UrlWhitelist:UrlWhitelistTests`, `//submodules/MosaicLayout:MosaicLayoutTests` (the album mosaic engine),
`//third-party/widget-sandbox:WidgetSandboxIntlTests`,
`//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngineTests` (tinyasr + tinylid with
their real models: the dictation's language choice, coordinator and replayed clips, and group calls' live captions),
`//submodules/TelegramUI/Components/Chat/ChatInputDictationGPU:ChatInputDictationGPUTests` (tinyasr's encoder and
tinylid's classifier on the Mac's GPU, Metal 4: their shaders, the `.tzf` and tinylid weight readers, the encoder in file
passes against every pack, tinylid's verdicts against its CPU on every clip and prefix) and
`:ChatInputDictationGPUFloatTests` (its frames against tinyasr's float kernel, `TINYASR_KERNEL=f32`),
`//submodules/TelegramUI/Components/StreamingTextReveal:StreamingTextRevealTests` (the streamed-message reveal pace),
`//Tests/WatchAppModel:WatchAppModelTests` (the embedded watch app's message model, `Telegram/CLAUDE.md`),
`//submodules/TelegramUI/Components/ChatList/ChatListV2Model:ChatListV2ModelTests` (chat list v2's rules),
`//submodules/TelegramUI/Components/MediaEditor/StoryCaptionsModel:StoryCaptionsModelTests` (story captions' phrasing and wrapping),
`//submodules/TelegramAudio:AudioSessionConcurrencyPolicyTests` (the concurrent audio session's policy),
`//submodules/TelegramUI/Components/GridPinchZoom:GridPinchZoomTests` (the media panel's pinch zoom math; `EntityKeyboard/CLAUDE.md`).
`//submodules/TelegramUI/Components/Form/FormLayout:FormLayoutTests` (the form screens' spacing table and margins) and
`//submodules/TelegramUI/Components/Settings/PrivacyAndSecurityModel:PrivacyAndSecurityModelTests` (Privacy and
Security's row rules; both `submodules/TelegramUI/Components/Form/CLAUDE.md`).
`//submodules/TelegramUI/Components/Settings/SimBindingModel:SimBindingModelTests` (SIM binding's frozen screen: its text,
its Hindi, when it shows; `submodules/TelegramCore/Sources/Network/CLAUDE.md`).
`//submodules/SimBindRules:SimBindRulesTests` (SIM binding's rules: the iOS check's report, sequence numbers, when a
report, the sheet or the notice goes, which action a screen offers, the server's errors, the diagnostics queue).
`//submodules/TelegramUI/Components/Calls/CallVideoFilter:CallVideoFilterTests` (call video's sharpening and upscaler:
the shaders on the Mac's GPU, Apple's upscaler on its VideoToolbox; `submodules/TelegramCallsUI/CLAUDE.md`).
`//submodules/DatabaseKey:DatabaseKeyTests` (the database key: its resolution, file, keychain item, the main app's move
and the login-key sealer, on a fake keychain; `submodules/DatabaseKey/CLAUDE.md`).

**App-side `ios_unit_test` targets**, each run via `--target` (what each one pins, and what app code can and cannot do
in a test process: [`docs/app-unit-tests.md`](docs/app-unit-tests.md)): `//submodules/TextFormat:TextFormatTests`,
`//submodules/Postbox:PostboxTests` (add new Postbox regression tests under `submodules/Postbox/Tests/`),
`//submodules/TelegramCallsUI:TelegramCallsUITests`, `//submodules/TelegramVoip:TelegramVoipTests`,
`//submodules/TelegramAudio:TelegramAudioTests`,
`//submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode:ChatTextInputPanelNodeTests`,
`//submodules/TelegramUI/Components/Chat/ChatInputMessageAccessoryPanel:ChatInputMessageAccessoryPanelTests`,
`//submodules/TelegramUI/Components/Chat/ChatMessageTextBubbleContentNode:ChatMessageTextBubbleContentNodeTests`,
`//submodules/TelegramUI/Components/PeerInfo/PeerInfoPaneNode:PeerInfoPaneNodeTests`,
`//submodules/TelegramUI/Components/PeerInfo/ProfileModel:ProfileModelTests`,
`//submodules/TelegramUI/Components/PeerInfo/ProfileMotion:ProfileMotionTests`,
`//Telegram/NotificationService:NotificationServiceTests`, `//Telegram:IntentsExtensionTests`,
`//submodules/TelegramIntents:TelegramIntentsTests`,
`//Telegram:WidgetExtensionTests`,
`//submodules/TelegramUI/Components/Chat/EditableTokenListNode:EditableTokenListNodeTests`,
`//submodules/PeerAvatarGalleryUI:PeerAvatarGalleryUITests`, `//submodules/GalleryUI:GalleryUITests`,
`//submodules/MediaPlayer:UniversalMediaPlayerTests`,
`//submodules/UndoUI:UndoUITests`, `//submodules/SearchBarNode:SearchBarNodeTests`,
`//submodules/AttachmentUI:AttachmentUITests`,
`//submodules/WebUI:WebUITests`,
`//submodules/UrlHandling:UrlHandlingTests`,
`//submodules/ListSectionHeaderNode:ListSectionHeaderNodeTests`,
`//submodules/TelegramUI/Components/ButtonComponent:ButtonComponentTests`,
`//submodules/ShareItems:ShareItemsTests`,
`//submodules/ContactsPeerItem:ContactsPeerItemTests`,
`//submodules/ContactListUI:ContactListUITests`,
`//submodules/PeerInfoUI:PeerInfoUITests`,
`//submodules/TelegramUI/Components/ChatControllerInteraction:ChatControllerInteractionTests`,
`//submodules/ReactionSelectionNode:ReactionContextGeometryTests`,
`//submodules/TelegramUI/Components/ContextControllerImpl:ContextControllerImplTests`,
`//submodules/PasswordSetupUI:PasswordSetupUITests`,
`//submodules/ItemListUI:ItemListUITests`,
`//submodules/ItemListPeerActionItem:ItemListPeerActionItemTests`,
`//submodules/LegacyMediaPickerUI:LegacyMediaPickerUITests`,
`//submodules/TelegramUI/Components/ChatTitleView:ChatTitleViewTests`,
`//submodules/TelegramUI/Components/Chat/ChatEmptyNode:ChatEmptyNodeTests`,
`//submodules/TelegramUI/Components/Chat/ChatMessageInteractiveInstantVideoNode:ChatMessageInteractiveInstantVideoNodeTests`,
`//submodules/TelegramUI/Components/Chat/ChatMessageInteractiveFileNode:ChatMessageInteractiveFileNodeTests`,
`//submodules/TelegramUI/Components/Chat/ChatHistoryListViewBackend:ChatHistoryListViewBackendTests`,
`//submodules/TelegramUI/Components/InteractiveTextComponent:InteractiveTextComponentTests`,
`//submodules/TelegramUI/Components/Chat/ChatSendStarsScreen:ChatSendStarsScreenTests`,
`//submodules/TelegramUI/Components/Stories/StoryContainerScreen:StoryContainerScreenTests`,
`//submodules/TelegramUI/Components/PeerAllowedReactionsScreen:PeerAllowedReactionsScreenTests`,
`//submodules/TelegramUI/Components/PeerInfo/PeerInfoRatingComponent:PeerInfoRatingComponentTests`,
`//submodules/TelegramUI/Components/LegacyMessageInputPanel:LegacyMessageInputPanelTests`,
`//submodules/TelegramUI/Components/VideoMessageCameraScreen:VideoMessageCameraScreenTests`,
`//submodules/TelegramUI/Components/EntityKeyboard:EntityKeyboardTests`,
`//submodules/TelegramUI/Components/MediaGrid:MediaGridAccessibilityTests`,
`//submodules/SparseItemGrid:SparseItemGridTests`,
`//submodules/TelegramUI/Components/DCTMultiAnimationRendererImpl:DCTMultiAnimationRendererImplTests`,
`//submodules/TelegramPresentationData:TelegramPresentationDataTests`,
`//submodules/TranslateUI:TranslateUITests`,
`//submodules/TelegramUI/Components/TextProcessingScreen:TextProcessingScreenTests`,
`//submodules/TelegramUI/Components/ShareScreen:ShareScreenTests`,
`//submodules/TelegramUI/Components/Chat/ChatCompanion:ChatCompanionTests`,
`//submodules/TelegramUI/Components/GlassBackgroundComponent:GlassBackgroundComponentTests`,
`//submodules/TelegramUI/Components/Chat/ChatSideListPanel:ChatSideListPanelTests`,
`//submodules/TelegramUI/Components/PeerInfo/AccountPeerContextItem:AccountPeerContextItemTests`,
`//submodules/TelegramUI/Components/Stories/StoryFooterPanelComponent:StoryFooterPanelComponentTests`,
`//submodules/TelegramUI/Components/MediaScrubberComponent:MediaScrubberComponentTests`,
`//submodules/TelegramUI/Components/ChatList/ChatListV2ListHost:ChatListV2ListHostTests`,
`//submodules/TelegramUI/Components/MotionBake:MotionBakeTests` (a layer subtree recorded onto a flight: the chat list's and
News's headers),
`//submodules/TelegramUI/Components/ListViewItemCoreListHost:ListViewItemCoreListHostTests`,
`//submodules/TelegramUI/Components/Form/FormScreen:FormScreenTests` (the ComponentFlow form screen's blocks and list),
`//submodules/TelegramUI/Components/Form/FormScreen:FormSliderTests` (its slider row, hosted: a native slider traps a
hostless test process), `//submodules/SettingsUI:SettingsUITests`, `//submodules/ComponentFlow:ComponentFlowTests`,
`//submodules/MtProtoKit:MtProtoKitTests` (also `swift test` in `submodules/MtProtoKit` on macOS), and the targets the
subsystem guides name. `PresentationStrings` cannot be built in a test process (it asserts without the app bundle's
`PresentationStrings.data`), so keep a decision under test strings-free. The RichTextEditor SwiftPM package keeps its
own suite (`swift test` / `Scripts/iostest.sh`). Most modules still have no tests.

### Verification runs: minutes, and no release build for compiler crashes

A change is verified with the debug build and the tests, not with a local `release_sim_arm64`, `-Osize`/WMO or
`release_arm64` build whose only purpose is to catch a release-only compiler crash (such as the SimplifyCFG one
below): CI's release build catches those, and a local one costs 15-25 minutes. Build release locally when the change
is itself release-only: the framework export lists (a new extension, app library or framework; `Telegram/CLAUDE.md`),
per-module `-O` code or anything measured at release optimization (size, timing), or a signed build for a device.
Gates are sized to finish in minutes (seed counts of hundreds, not thousands; a 20-run loop only for an ordering
change), and anything that needs no iOS runs natively on the Mac.

### Updating the running simulator after a rebuild (whole-`.app` copy)

`simctl install` will NOT replace an already-installed app when the build number is unchanged (installd keeps a hard-link cache), so a rebuilt binary silently doesn't take effect. **Preferred fix: copy the whole freshly-built `.app` over the installed bundle in place.** This is more robust than swapping only the `Frameworks/TelegramUIFramework` binary (no risk of app↔framework version skew), and it preserves the account/login because the **data container is a separate path** (`.../data/Containers/Data/Application/<uuid>/`, keyed by bundle id) — only the **bundle** container is replaced, and the install-DB entry stays valid since the path + bundle id are unchanged.

```sh
UDID="${UDID:?Select a simulator UDID}"
BUNDLE=ph.telegra.Telegraph
# Fresh build output: go through `bazel-bin`, which bazel repoints at the LAST build's configuration.
# Never `find` under `bazel-out`: it keeps every configuration ever built, so `… | head -1` can return a
# stale *device* archive, which copies fine and then refuses to launch ("request was denied by service
# delegate (SBMainWorkspace)"); `lipo -archs` can't tell device from simulator arm64.
# Source the .ipa, never `Telegram_archive-root/` (see below): the .ipa is rewritten every build.
STAGE=$(mktemp -d)
unzip -q -o bazel-bin/Telegram/Telegram.ipa -d "$STAGE"
SRC="$STAGE/Payload/Telegram.app"
DEST="$(xcrun simctl get_app_container "$UDID" "$BUNDLE" app)"   # installed bundle path
# GUARD before the destructive rm: never rm the installed app unless SRC actually resolved,
# or a failed cp leaves the sim with NO app installed (relaunch then fails).
[ -x "$SRC/Telegram" ] || { echo "no fresh bundle at SRC=$SRC — aborting"; exit 1; }
xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null            # terminate before replacing the running binary
rm -rf "$DEST" && cp -Rp "$SRC" "$DEST"                        # replace bundle in place; data container untouched
rm -rf "$STAGE"   # every staging left behind keeps ~580 MB in $TMPDIR
xcrun simctl launch "$UDID" "$BUNDLE"
```

The sim ignores code signing, so the unsigned bundle runs fine.

**`Telegram_archive-root/` goes stale silently — do not install from it.** It is written by the
Make.py wrapper's post-build packaging, which re-runs only when the packaging action is not a cache hit, so after an
incremental build it still holds a PREVIOUS build's binaries while `bazel-bin/Telegram/Telegram.ipa` is rewritten.
Nothing shows it: bazel stamps `Jan 1 1980` on everything there (mtime is useless), and the stale bundle launches and
behaves normally, as older code than the source you are reading. If you ever do copy from archive-root, verify first:
`md5 -q .../Telegram_archive-root/Payload/Telegram.app/Frameworks/TelegramUIFramework.framework/TelegramUIFramework`
against the same path unzipped out of the `.ipa`, and treat a mismatch as stale.

(The older framework-only `cp` of `TelegramUIFramework` still works and is faster, but prefer the
whole-`.app` copy to avoid version skew.)

### Driving the simulator UI: use the Xcode MCP server

**XcodeBuildMCP is configured for this project** (`~/.claude.json` → `projects["…/telegram-ios"].mcpServers.XcodeBuildMCP`, run as `npx -y xcodebuildmcp@latest mcp`). Its tools appear as `mcp__XcodeBuildMCP__*` and are the way to **interact with** a running simulator — screenshots, `describe_ui` accessibility dumps, taps/swipes/typing, log capture. Reach for it whenever a change needs verification that a build alone can't give: flipping a Debug Settings flag, opening a chat, scrolling a list, checking that something rendered.

Do **not** fall back to `cliclick` / `osascript` / `screencapture -R` for this. Those need macOS Accessibility and Screen Recording privileges that the terminal running Claude Code does not have (`cliclick` reports "Accessibility privileges not enabled"; `screencapture -R` fails with "could not create image from rect"), and with several simulators booted at once there is no way to identify the right Simulator window anyway. `xcrun simctl io <udid> screenshot` **does** work without extra privileges and is fine for a passive look, but it cannot drive anything.

If the `mcp__XcodeBuildMCP__*` tools are absent from a session's tool list (the server can be configured without its tools being exposed), say so and hand the interactive checks to the user rather than attempting the privilege-blocked fallbacks.

**Simulators get slow with time and need periodic restarts.** After hours of use (installs, test runs, recordings) a
simulator's input path slows down: on 2026-11-16 every axe simulator event took about a second, so a scripted 60 Hz drag
arrived as one move per second and a "fling" as a slow drag, while nothing on screen looked wrong. Restart it
(`xcrun simctl shutdown <udid>; xcrun simctl boot <udid>`, after checking that nobody is using it) before gesture or
timing checks and whenever a single `axe touch` takes more than a fraction of a second (`time axe touch …`), and read a
gesture check's recorded frames, not only where the content came to rest.

### Streaming a connected device's log

Telegram's log files (app and call logs) live in the app group container, which `xcrun devicectl device copy from`
cannot read (it allows only `Library`, `Documents` and `tmp`). A debug build launched with `TG_LOG_TO_CONSOLE=1` prints
the app log and the calls' WebRTC log to stdout instead, which `devicectl` streams:
`xcrun devicectl device process launch --console --terminate-existing --device <udid> -e '{"TG_LOG_TO_CONSOLE":"1"}'
ph.telegra.Telegraph > log.txt` (debug builds only: `AppDelegate`, `installConsoleCallLogSinkIfRequested`).

### Visual features and animations: verify from recorded frames

Any visual change, and always an animated one, is verified by recording the simulator and reading its frames, not by
a green build: [`AGENTS.md`](AGENTS.md), "Visual features and animations" (`simctl io recordVideo`, then
`tools/animation_sheet.py` for labelled frame sheets, per-frame numbers and per-element tracks in points).

**Never animate a text view's size.** A text that changes inside an animated update gets its new bounds at once, and
only its position animates, about an anchor point at the edge it is aligned to. `VStack` and `HStack` animate their
children's bounds, so such a text must not sit in one. The technique and where ComponentFlow does it for you:
[`AGENTS.md`](AGENTS.md), "Animated text: anchor it, never animate its size".

### CI builds and external downloads

**Every external download must carry a checksum.**
bazel-remote serves an archive from its store only when the request names its sha256; without one every ephemeral VM
downloads it again from the internet and misses the 60s `--remote_timeout` (the build log fills with
`Remote Cache: DEADLINE_EXCEEDED`, which reads like the VM cannot reach the cache). rules_rust 0.74.0 knows checksums
only up to Rust 1.98.0, so `MODULE.bazel` supplies 1.98.1's in
`rust.toolchain(sha256s = …)`. **Bumping the Rust version means updating that dict** (each archive's checksum is at
`static.rust-lang.org/dist/<archive>.sha256`), or dropping it once rules_rust's `known_shas.bzl` covers the version.

## Code Style Guidelines
- **Naming**: PascalCase for types, camelCase for variables/methods
- **Imports**: Group and sort imports at the top of files
- **Error Handling**: Properly handle errors with appropriate redaction of sensitive data
- **Formatting**: Use standard Swift/Objective-C formatting and spacing
- **Types**: Prefer strong typing and explicit type annotations where needed
- **Documentation**: Document public APIs with comments

## Project Structure
- Core launch and application extensions code is in `Telegram/` directory
- Most code is organized into libraries in `submodules/`
- External code is located in `third-party/`
- App-side tests: "Running tests" above

## RichTextEditor editor & the `ChatInputContent` composer

The from-scratch WYSIWYG rich-text editor (`submodules/TelegramUI/Components/RichTextEditor`, with its own guides) is
the native chat-composer backend. By default the composer is a **dual-field switch**: the legacy input, latching to the
native editor only when content becomes legacy-non-representable. `ios_rich_input_mode = 1` makes it always native on
the legacy editor; Debug Settings ▸ "Input V3" (`useInputDecEngine`, iOS 18.4+) always native on the engine editor.
`ChatInputContent` (a TelegramCore value model), not `NSAttributedString`, is the composer currency. The app-side
integration is [`docs/richtext-composer.md`](docs/richtext-composer.md): the model and its invariants, composer ↔ editor
wiring, the formatting / custom-emoji / mention / date / code-block / inline-media round-trips, rich-message send / edit
/ pending display, the long-press-Send preview, **media pre-upload** (attached media uploads at once and is promoted to
cloud media, surviving the editor closing and reopening) and draft persistence (local, cross-device media sync,
re-login restore). Both editor hosts (composer, article editor) lay text out pixel-identically to the InstantPage V2
renderer with the chat-message metrics (`RichTextRenderMetrics`), and libprisma highlights code blocks in both through a
host seam (the package cannot depend on the highlighter). Message rendering:
[`docs/instantpage-richtext.md`](docs/instantpage-richtext.md).

## Subsystem guides

A nested guide loads by itself once a file under its directory is read; read it first when planning a change to that
subsystem from elsewhere.

- **Embedded watch app** (`--embedWatchApp`): `Telegram/CLAUDE.md`. `Telegram/WatchApp/` is a synced snapshot of
  `tgwatch`: never hand-edit it.
- **InputDec engine and kernel**: this repo owns `RichTextEditor/Sources/RichTextInputDecUpstream/` and
  `RichTextInputDecObjC/` (edit them here; their own tests are in `RichTextEditor/Host/Engine/`). Guides there and in
  `Sources/RichTextEngineEditor/` (the "Input V3" editor) and `Sources/RichTextEditorUIKit/InputBackend/`.
- **TelegramApi** (generated from `swift_scheme.tl`): `submodules/TelegramApi/CLAUDE.md`. Only TelegramCore may
  `import TelegramApi`; elsewhere it would still compile. The news feed, agent, bot profile widget and page block group
  APIs sit behind `#if` conditions there ("Parking an API"): at layer 239 (2026-12-15) all four are on; News, an agent
  bot's provider rows and model chip, and a bot's widget page follow them.
- **Chat history list, send animation, a non-contact's unaccepted chat**: `submodules/TelegramUI/Sources/CLAUDE.md`;
  the CoreList backend: `submodules/TelegramUI/Components/CoreList/CLAUDE.md`,
  [`docs/chat/corelist-chat-history-backend.md`](docs/chat/corelist-chat-history-backend.md).
- **News tab** (its CoreList feeds and header, Compact / Expanded posts):
  `submodules/TelegramUI/Components/News/CLAUDE.md`.
- **Opening chats, history fills** (holes, poll gate, forum topics and skeletons, News feed opens, non-member read
  state): `submodules/TelegramCore/Sources/State/CLAUDE.md`; a post's comments:
  `submodules/TelegramCore/Sources/TelegramEngine/Messages/CLAUDE.md`.
- **Account state sync** (`AccountStateManager`, `Sources/State/Sync/`: updates, getDifference, the
  `differenceTooLong` reset, history fills confirming stored messages; `Tests/StateSync`): the same
  `submodules/TelegramCore/Sources/State/CLAUDE.md`, and the map [`docs/state-sync.md`](docs/state-sync.md). **The
  rule is that nothing in it gives up on an error** (logout aside; the guide names today's exceptions), and the
  notification extension never resets the account.
- **Lean sync core** (Lean 4 compiled to C and linked into TelegramCore; its proofs, bindings generator, stdlib
  shaker and vendored runtime): `submodules/TelegramCore/SyncCore/CLAUDE.md`; the design is
  [`docs/superpowers/specs/2026-10-26-lean-sync-core-design.md`](docs/superpowers/specs/2026-10-26-lean-sync-core-design.md).
  Every app build checks its proofs and its size budget; the first build downloads the pinned Lean release (562 MB).
- **Rich-text messages, InstantPage V2**: `submodules/InstantPageUI/CLAUDE.md`,
  [`docs/instantpage-richtext.md`](docs/instantpage-richtext.md).
- **Message widgets** (incl. `ChatMessageWidgetBubbleContentNode`):
  `submodules/TelegramUI/Components/MessageWidget/CLAUDE.md`,
  [`docs/message-widgets-native-runtime.md`](docs/message-widgets-native-runtime.md),
  [`Tests/WidgetHarness/CLAUDE.md`](Tests/WidgetHarness/CLAUDE.md). `build-system/Make/QuickJSImportCheck.py` (every
  `Make.py build`/`test`) confines QuickJS to the widget runtime's backend (`WidgetRuntime/Sources/Engine/QuickJS/`).
- **Audio session** (`ManagedAudioSession`: the concurrent session, the default, and the stack it replaced, which
  Debug Settings ▸ "Concurrent Audio Session [Restart App]" or the server's killswitch bring back; the shared route
  code, the restart after CallKit): `submodules/TelegramAudio/CLAUDE.md`.
- **Native HLS player** (incl. `TelegramUniversalVideoContent/Sources/HLSNative/`): `submodules/HLSPlayback/CLAUDE.md`.
- **Broadcast playback** (group-call broadcast, played by the app since it left tgcalls: the controller and its lab):
  `submodules/BroadcastPlayback/CLAUDE.md`; the app-side player's listener platform inside the group call context:
  `submodules/TelegramVoip/CLAUDE.md`.
- **Broadcast audio core** (the C++ player that replaces a call's playout with broadcast audio, and the shared call
  audio device's mixer): `submodules/TgVoipWebrtc/BroadcastAudio/CLAUDE.md`.
- **Broadcast decoders** (part headers, listener audio and video decoding for the app-side broadcast player):
  `submodules/TgVoipWebrtc/BroadcastMedia/CLAUDE.md`.
- **Broadcast runner** (the new player in the tgcalls testbench): `Tests/BroadcastRunner/CLAUDE.md`.
- **Rust MTProto engine**: `submodules/MTProtoRustEngine/CLAUDE.md`. **A false logout is the worst outcome there is**:
  read it before touching logout, permanent-key or authorization code in TelegramCore, MtProtoKit or the engine, and
  never loosen the gates it lists.
- **Database key** (in the keychain, `.tempkey` only under the kill switch; the main app's move, the sealed login keys
  outside the databases): `submodules/DatabaseKey/CLAUDE.md`. **A failed read never creates a key**: a new key loses
  every encrypted database.
- **Network telemetry**: `submodules/TelegramCore/Sources/Network/CLAUDE.md`. **WEB proxy carrier**:
  `submodules/WebProxyTransport/CLAUDE.md`.
- **SIM binding (India)**: a frozen session's requests wait at the network's gate (a `401 SIM_BIND_REQUIRED` is never
  a logout), and so does each request refused as `limited` (`403 SIM_BIND_LIMITED`) until the server lifts it; the
  state is saved per account, and the frozen screen covers the app while the server says `restricted`. The main iPhone
  reports its SIM (iOS 27's check, one `seq` lineage per account), binds and verifies from SIM Verification (native,
  SMS or code), the server's prompts show as a sheet and a chat-list notice, and it records diagnostics for the server's
  cohort, sent before a logout too (Debug Settings ▸ SIM BINDING simulates all of it):
  `submodules/TelegramCore/Sources/Network/CLAUDE.md`.
- **Postbox** (`SqliteValueBox` self-heal, shared-media tombstones): `submodules/Postbox/CLAUDE.md`. Upgrading
  SQLCipher / FFmpeg: `submodules/sqlcipher/CLAUDE.md`, `submodules/ffmpeg/CLAUDE.md`.
- **CI VMs, CI compiler-crash repro**: `build-system/Make/CLAUDE.md`; xctestrunner patch: `build-system/bazel-patches/`.
- **Composer harness** (`Tests/ComposerHarness`, a loginless app hosting the real chat composer, for regression
  tests): [`Tests/ComposerHarness/CLAUDE.md`](Tests/ComposerHarness/CLAUDE.md).
- **MediaGrid** (`submodules/TelegramUI/Components/MediaGrid`, the layer-based photo grid on CoreList's scroll engine,
  with its demo app): `submodules/TelegramUI/Components/MediaGrid/CLAUDE.md`.
- **Framework export lists** (`TelegramUIFramework`, `TelegramCoreFramework` and `WidgetRuntimeFramework` export only
  what their clients use, in release builds only): `Telegram/CLAUDE.md`. A new extension, app library or framework
  must be added to the rule's lists or the *release* link fails; nothing may look up the app's own symbols by name at
  runtime (`dlsym`).
- **Screen sharing in calls** (ScreenCaptureKit on iOS 27, ReplayKit before; device-only framework, weakly linked):
  `submodules/TelegramCallsUI/CLAUDE.md`. So are **group call captions** (Live Captions: each speaker on tinyasr in
  the language tinylid finds, off by default, in the call's More menu; scripted bubbles in a debug build launched with
  `TG_GROUP_CALL_CAPTIONS_SCRIPTED=1`).
- **Media panel pinch zoom** (emoji, stickers and GIFs in the chat's media panel: passes, controllers, ladder, kill
  switch): `submodules/TelegramUI/Components/EntityKeyboard/CLAUDE.md`.
- **Photo picker grid (MediaGrid v2)**: the layer grid `submodules/TelegramUI/Components/MediaGrid/CLAUDE.md` (its
  PhotoKit stack `MediaGridPhotoLibrary` is described there too); the picker seam and killswitch
  `submodules/MediaPickerUI/CLAUDE.md`.
- **Chat list v2** (`ChatListV2Screen` on CoreList, hosting the old screen's rows; the server killswitch, the Debug
  Settings opt-out and the launch latch): `submodules/TelegramUI/Components/ChatList/ChatListV2Screen/CLAUDE.md`. **The
  default since 2026-11-25**: the server's `ios_killswitch_disable_chat_list_v2` (any value) keeps the old screen for
  everybody, Debug Settings ▸ "Chat list: legacy screen [Restart App]" for one device.
- **Profile v2's page scroll** (on CoreList's engine: the pull as its drag mapping, the release rule, the tab
  hand-over): `submodules/TelegramUI/Components/PeerInfo/ProfileScreen/CLAUDE.md`. **Profile v2 is the default since
  2026-12-09**: the server's `ios_killswitch_disable_profile_v2` (any value) brings today's screen back for everybody,
  Debug Settings ▸ "Profile: legacy screen" for one device (a bot whose profile is its widget page opens on v2 either
  way, but not under the killswitch).
- **Settings v2** (the Settings tab on profile v2's page core, its flag, killswitch and launch latch, what it shares
  with profile v2): `submodules/TelegramUI/Components/PeerInfo/ProfileScreen/CLAUDE.md` ("Settings v2"). Off by
  default: Debug Settings ▸ "Settings v2 [Restart App]".
- **Form screens** (`FormScreen`, the ComponentFlow screen that replaces ItemList's screens one by one; Privacy and
  Security and eighteen more screens are on it, with a DEBUG gallery of its row kinds; how to port a screen):
  `submodules/TelegramUI/Components/Form/CLAUDE.md`.
- **Profile Media tab on MediaGrid** (levels 3/5/15, sparse history holes, killswitch):
  `submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/CLAUDE.md`.
- **Theme settings and the bubble-free mode** (what older builds read, the per-mode accessors):
  `submodules/TelegramUIPreferences/CLAUDE.md`.
- **On-device speech** (dictation, voice-message transcription and group calls' Live Captions, aligned with the
  integration guide `docs/superpowers/specs/2026-11-17-speech-on-device-guide.md` and being aligned with its successor of 2026-11-24,
  `docs/superpowers/specs/2026-11-24-speech-guide-v2-alignment-design.md`: tinyasr for the languages the server's packs list,
  tinylid's verdicts and routes, Settings ▸ Data and Storage ▸ Transcription; the models download from
  `messages.getTranscriptionModels` on use; whole-file passes encode on the GPU, Metal 4, where the phone runs it, and a
  message's tinylid verdict is classified there, `ChatInputDictationGPU`, killswitch `ios_killswitch_disable_speech_gpu`;
  tinyasr and tinylid build with our patches):
  `submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/CLAUDE.md`, the libraries' `third-party/tinyasr/` and
  `third-party/tinylid/`.
- **Chat companion** (Utyan in private chats, its behavior, renderer and asset exporter; off since 2026-11-19, its
  resources not shipped): `submodules/TelegramUI/Components/Chat/ChatCompanion/CLAUDE.md`.
- **Story captions** (word-timed subtitles in stories: asset-time timings, one renderer for preview and export, the
  transcription job, the DEBUG fixture): `submodules/TelegramUI/Components/MediaEditor/CLAUDE.md`.
- **Live captions in the video player** (audio read apart from the player, recognized in chunks; the footer hosts the line):
  `submodules/TelegramUI/Components/VideoCaptions/CLAUDE.md`.
- **Video messages v2** (dual round video messages: both cameras, drawn at playback; on by default, Debug Settings id
  130, three server switches; its test targets and DEBUG launch arguments):
  `submodules/TelegramUI/Components/DualVideoMessage/CLAUDE.md`.
- **Smaller ones**: the generated strings' plural lookup order (`build-system/GenerateStrings/`), links with a login part (`submodules/UrlWhitelist/`), the code-block highlighter's recursion bound
  (`third-party/libprisma/`), an Apple Metal binary-archive bug (`submodules/MetalEngine/`), wallpaper soft light
  (`submodules/GradientBackground/`), app-side tests ([`docs/app-unit-tests.md`](docs/app-unit-tests.md)), VoiceOver
  screen status and how to check a screen ([`docs/accessibility/voiceover-inventory.md`](docs/accessibility/voiceover-inventory.md)).

## The system ICU: only the SDK's headers are public

`libicucore` ships with iOS, but only the functions `$SDK/usr/include/unicode/*.h` declare (character properties, case
mapping, UTF, IDNA, regex) are public API. Any other (`unumf_*`, `udat_*`, `ucol_*`, `ubidi_*`, `uloc_*`, …) links,
since the SDK's `libicucore.tbd` exports it, and App Store review then rejects the build ("Non-public API usage"). Never
declare an ICU function by hand: locale formatting goes through Foundation, as message widgets' Intl does.
`build-system/Make/ICUImportCheck.py` fails `Make.py build` on any libicucore import of the built `.ipa` that the
SDK's headers do not declare.

## iOS 26/27 windows and touch delivery

Three measured facts that are invisible from the code
([`docs/ios27-windows-and-touches.md`](docs/ios27-windows-and-touches.md) has the evidence):

- **Never call `+[UIRemoteKeyboardWindow remoteKeyboardWindowForScreen:create:]`** — it traps
  (`brk #0`) when the binary is linked against the iOS 27 SDK, which this project is. Get the keyboard
  window via `-[UIApplication internalGetKeyboardForScene:]`, which goes through the window scene's
  `keyboardSceneDelegate`. It legitimately returns nil (keyboard never created, or keyboard UI hosted
  out of process), so nil must mean "no keyboard surface", never a missing window.
- **An app can never place a window above the keyboard.** `UIRemoteKeyboardWindow` is at level
  `1e7 + 1` and `-[UIWindow _adjustedWindowLevelFromLevel:]` clamps app windows to `1e7`. Content that
  must appear over the keyboard has to be parented *into* the keyboard window — which is what
  `NavigationController`'s `globalOverlayContainerParent` and `GlobalOverlayPresentationContext` do.
- **A layer that renders nothing receives no real touches**, although `-hitTest:` still returns it:
  `backgroundColor` unassigned (`layer.backgroundColor == nil`) and no `contents` means taps never
  arrive. Transparent `layer.contents` fixes it; a near-zero background alpha only works above an
  undocumented threshold. Watch for `NavigationBackgroundNode(color: .clear)`, whose `updateColor`
  early-return means the colour is never assigned even once.

## iPhone Duo layout (reserved corners)

`ContainerViewLayout.reservedCorners` carries iPhone Duo's corner blocks (the status corner: clock, camera), additional
to `safeInsets`. Both take the system's sizes (occlusion regions, safe area) whenever the system's report fits the
window's posture; a per-posture table names the posture and stands in with its settled sizes for the up to 0.65s after
every rotation and fold that the report is transitional (`iPhoneDuoReservedArea`). Never hardcode the island's size: read
`reservedCorners`. The rules, the layout API and how to check a screen are in
[`docs/iphone-duo-layout.md`](docs/iphone-duo-layout.md); the all-screens audit is
[`docs/superpowers/duo-screen-audit-2026-10.md`](docs/superpowers/duo-screen-audit-2026-10.md). None of this shows up
as a build error:

- **Folded portrait has a side inset** (right 84, the camera block only at the top). Code that assumes "portrait has
  no side insets" is the main hazard. Use `mainWindowScreenBounds`, not `UIScreen.main`: on the simulator
  `UIScreen.main` is the cover screen while unfolded (on a device launched unfolded it is unmeasured). Unfolded
  landscape is a regular-width phone, not an iPad.
- **Content keeps to the band; bottom buttons and panels span the strip** with `bottomEdgeSideInsets()`, keeping
  clear only of folded landscape-left's bottom block. Exceptions keep the band: small centred controls on the axis of
  band-centred content, tall sheets that scroll up to the top, panels that grow upward, draggable captions.
- **Every Duo fix must reduce to the old expression** with equal side insets and no reserved corners, which is also
  why every bug shape is invisible on other devices. Verify on the Duo simulator (deep links + lldb rotation), not by
  build and review alone: the node a fix changes may not be the one on screen.

## Swift 6.4: `[weak]` in a local closure that also captures a `var`

Swift 6.4 (Xcode 27) miscompiles this shape, at `-Onone` as well as `-O`: a closure literal stored in
a local `let`, with a `[weak x]`/`[unowned x]` capture list, that **also captures a mutable local** and
never escapes (only called directly). `MandatoryAllocBoxToStack` moves the capture box to the stack and
destroys it right after the closure is formed, before the closure is ever called. For an NSObject-derived
`x` the load then reads a dead slot (a crash in `objc_msgSend` on device; macOS 27 traps "not in the weak references
table"); for a native Swift class it silently returns nil, so `guard let x else { return }` skips the work. Closures passed straight to a
non-escaping parameter, or a declared `weak var w = x` captured instead, are compiled correctly.

Write such a closure with a strong capture (`{ [self] i in`), which cannot cycle because it never
escapes (as `processPollOptionItem` in ComposePollScreen and `processTodoItemItem` in ComposeTodoScreen do). In a
binary the fingerprint is a weak/unowned `…Init` whose stack slot gets `…Destroy`ed before the first call to a closure
specialized as `Arg[n] = Stack Promoted from Box`.

## Swift 6.4: SimplifyCFG crash in release builds only

`BorrowUtils.swift:551: Fatal error: cannot get borrow introducers for unknown guaranteed value`,
in pass `SimplifyCFG` (jump threading), crashes `swift-frontend` at `-Osize` while debug builds of the
same source compile, so it first shows up on CI. The known trigger, in `QrStudioCodePaths.init`: a nested
function called from loops, with the cross-module-inlined `QrCodeMatrix.isEye(x:y:)` (an `&&`/`||` chain reading
`self.size` of the borrowed matrix, a struct holding an array). Calling a static `QrCodeMatrix.isEye(x:y:size:)` with a
local `size` avoids it; removing other constructs of the function did not.

Replaying the crashing frontend command from a CI log, without corrupting bazel's module cache:
`build-system/Make/CLAUDE.md`.

## Per-module `-O` and pixel loops

Almost every submodule builds `-Onone` under `--configuration=debug_*`. Exactly **three** override it with
`copts = ["-O"]`: `submodules/GradientBackground`, `submodules/AnimatedStickerNode` and
`submodules/TelegramUI/Components/Chat/ChatInputDictationGPU` (tinyasr's GPU encoder: the weights' per-value loops on
the CPU). Nothing about a
call site reveals which side of that line it is on. (Third-party C/C++ that runs inside a chat layout pass is
`-O2` in every configuration too: `third-party/quickjs-ng` and twidget's LiteHTML (`OPTIMIZE` in
`third-party/twidget/BUILD`); `-O0` doubles a message widget's boot.)

This matters whenever per-pixel work is written in Swift. Measured over 1.41 Mpx, the wallpaper
soft-light blend runs **3.4 ms at `-O` and 1083 ms at `-Onone`** — the same source, a factor of ~300,
no build error, no symptom but a hitch. A hand-written loop that replaces a CoreGraphics call can
therefore be *much* faster in release and *much* slower in debug, which is the one direction a
release-only benchmark cannot show you.

Consequences:

- **Benchmark at the optimization level the module actually builds at.** `swiftc -O` numbers are
  meaningless for an `-Onone` module.
- `composeSoftLightOverBackground` lives in `GradientBackground` **only** because of that copt, and is
  called from `WallpaperBackgroundNode` (which is `-Onone`). Moving it "back where it belongs" for
  tidiness silently reintroduces the 1083 ms. The function comment says so; keep it.
- Swift's wide-SIMD lowering is poor at `-Onone` — `SIMD4`/`SIMD16` arithmetic there is *slower* than
  scalar (measured 1083 ms vs 448 ms for the same blend). SIMD only pays inside an `-O` module.
- Bulk `SIMD` conversions (`loadUnaligned` into `SIMD4<UInt8>`, `SIMD16<UInt8>(floatVector)`) lower
  badly even at `-O`: per-lane element access beat a 32-bit word load 3.3 ms vs 28.6 ms on the same
  kernel. Measure the load shape; do not assume the "vectorized-looking" one wins.

Reimplementing a CoreGraphics operation (CoreGraphics' soft light, `vImageScale_ARGB8888`) and the transparent
wallpaper pattern that a compose must keep: `submodules/GradientBackground/CLAUDE.md`.

## Neighbor descriptors

A `ListViewItem` does not see its neighbors. It sees `ListViewItemNeighbors` — two `AnyEquatable`
descriptors that the adjacent items published via `neighborDescriptor`, read through facet protocols
(`ItemListNeighborFacet`, `HeaderNeighborFacet`, and module-local ones); `nodeConfiguredForParams`, `updateNode`
and `ListViewItemNode.layoutForParams` take no `previousItem:`/`nextItem:`.

**A descriptor must encode everything a neighbor reads.** `ListViewImpl` relayouts a row exactly
when its `ListViewItemNeighbors` value changes (`ListViewItemNode.appliedNeighbors` vs
`ListView.neighbors(at:)`), so a fact omitted from a descriptor goes stale on screen. When adding a
neighbor-dependent behavior, add the fact to the neighbor's payload — never widen the API back to
passing items.

`neighborDescriptor` has **no default implementation**, deliberately: a conservative default would compile
everywhere and silently make such items relayout on every transaction. `AnyEquatable.noNeighborInfluence` is the one-line answer
for items whose neighbors read nothing about them.

`nil` on a side means *no neighbor*; a non-nil descriptor whose facet does not resolve means *a
neighbor that publishes nothing relevant*. Several items depend on that distinction
(`ContactsPeerItem` renders `first` and `firstWithHeader` differently).

**Header families.** "Does this neighbor take part in my header run" is a `ListViewItemHeaderFamily` tag on
`HeaderNeighborFacet`, never a concrete-type cast: consumers that group with any header-bearing neighbor ignore it,
narrow ones compare it (`ContactListActionItem` checks `.contactList` rather than importing `ContactsPeerItem`).

**Neighbor reads hide behind more than `previousItem as?`**: `is <Type>`, helper parameters named `(top:bottom:)`,
bare `== nil` presence checks. `previousItem` is also an overloaded name: `let previousItem = self.item` inside a node's
`asyncLayout` is the node's *previous item state*, nothing to do with neighbors.

Types: `Display/AnyEquatable.swift`, `Display/ListViewItemNeighbors.swift`,
`ItemListUI/ItemListNeighborFacet.swift`,
`ChatMessageItemCommon/{ChatHistoryItemNeighbors,ChatMessageMergeFingerprint}.swift`.

## View frame ownership

A view does not control its own `frame`. The parent (or a layout system) sets the frame; the view positions its own subviews against `self.bounds` in response.

This matters in two places specifically:

- **Reusable components (`UIView`/`ASDisplayNode` subclasses).** Public methods like `update(...)` / `apply(...)` rebuild internal state, mutate child frames, and read `self.bounds` to lay them out — but they do not write `self.frame`. The caller has already chosen the frame; mutating it from inside the component overrides that choice and fights the parent's next layout pass.
- **`asyncLayout`-style content nodes.** The measure pass runs off-main and returns a size; the apply step runs on main and the chat layout system positions the node. A child view that writes `self.frame` from `update()` corrupts the size the parent just measured.

Rare exceptions: top-level view-controller views integrating with the system's first-responder/inset model. If you find yourself wanting `self.frame = …` from inside a child view, refactor so the parent positions it instead.

## Postbox → TelegramEngine refactor (in progress)

A gradual migration removes direct `import Postbox` from consumer submodules in favour of `TelegramEngine`, in waves.
Wave outcomes, the tally of Postbox-free modules, wave-selection guidance, the typealias/wrapper reference and the
`TelegramEngine.Resources` facade inventory (authoritative: `TelegramEngine/Resources/TelegramEngineResources.swift`) are
in [`docs/superpowers/postbox-refactor-log.md`](docs/superpowers/postbox-refactor-log.md); the current wave count and the
open migration candidates are in the `project_postbox_refactor_next_wave.md` memory file.

### Rules that apply to every wave

1. `TelegramCore` does **not** `@_exported import Postbox`. Once a consumer drops `import Postbox`, every remaining Postbox-type reference must use an engine-typealiased equivalent.
2. **Never typealias `Postbox`, `Account`, or `MediaBox`.** These umbrella types rename without encapsulating. Narrow utility typealiases (`MemoryBuffer`, `PostboxDecoder`, `PostboxEncoder`, `AdaptedPostboxDecoder`, `MediaResource`, …) remain allowed and expected.
3. No new engine wrapper **structs** unless the wave's spec explicitly allows — only typealiases and thin forwarding methods.
4. **Discovery first:** before adding any new engine wrapper/typealias, grep `submodules/TelegramCore/Sources/TelegramEngine/` for existing equivalents. Record the search result in the commit message.
5. **Abandonment protocol:** if a module can only be refactored by violating rule 2 or by editing a module outside the current wave's list, mark the task Abandoned with a recorded reason. Do NOT substitute a new module mid-wave.
6. Full project build per wave (`Make.py build --continueOnError`). When a wave touches a module that has an `ios_unit_test` target, run it too (`Make.py test --target <label>`).
7. **TelegramCore never imports UIKit/Display.** `TelegramCore` is shared with the Telegram-Mac codebase; its Bazel `deps` and source files must not reference UIKit, Display, or any Apple-UI framework. UIKit-needing helpers (image scaling, rendering, etc.) stay in consumer-side submodules.
8. **Never substitute Postbox protocols (`Media`, `Peer`, `Message`) with `Any` / `AnyObject`** in code that previously used them. Type erasure throws away the domain semantics that the next reader expects. Use the matching engine wrapper (`EngineMedia`, `EnginePeer`, `EngineMessage`) — extending it as needed (e.g. add a missing case-init or convenience). If neither typealias nor wrapper covers the use site, restore the original Postbox import + type for now and flag the case for a future facade. Existing `Any`/`AnyObject` parameters predating the refactor are not in scope for this rule.
9. **Functionality must not change.** Converting between types is allowed (wrap/unwrap, typealias swaps, retyping to a wrapper); behaviour is not. A green build is not proof: review the diff for equality and identity (`EngineMessage` is a class with field-wise `==`; two wrappers of one message are not `===`), hashing, overload resolution after an import is dropped, signal emission (optional vs `.never()`), default arguments and lifetimes. Record how equivalence was checked in the wave's log entry.
10. **TelegramCore's public API changes in place**, model types included: no additive accessor, init or overload is kept beside the raw one, and nothing is kept for Telegram-Mac (it follows the same refactor). Persisted encodings (PostboxCoding, FlatBuffers) stay byte-identical; keeping raw storage internal behind a retyped public surface is the default shape for model types.
11. Every wave appends its outcome to `docs/superpowers/postbox-refactor-log.md` in its own commit.
12. **The guard only shrinks.** `build-system/Make/PostboxImportCheck.py` runs before every `Make.py build`/`test` and fails when an in-scope Swift file imports Postbox without being listed in `submodules/Postbox/AllowedImporters.txt`, or a listed file no longer does. Bazel `visibility` on `//submodules/Postbox:Postbox` (`clients`, `test_clients` in its BUILD) fails a dep from any other package. A wave that frees files or packages removes them from both lists in the same commit; adding to either is a deliberate exception, made in review. The same check guards `.postbox` access:
    - An in-scope file whose code contains `.postbox` must be listed in `submodules/Postbox/AllowedPostboxAccess.txt`, and every listed file must still use it. Comments and strings don't count; code inside string interpolation does.
    - A wave that removes a file's last `.postbox` use deletes its line in the same commit.
    - `python3 build-system/Make/PostboxImportCheck.py --report` prints the access measures each wave records.

    Tests: `python3 -m unittest discover -s build-system/Make/tests`.

### Engine typealias cheat sheet, forwarders, `MediaResource` migration

The typealias cheat sheet (`PeerId` → `EnginePeer.Id`, …), TelegramCore's free-function forwarders and the
`MediaResource` → `EngineMediaResource` consumer migration are in the refactor log, before its wrapper inventory.
`grep -rh 'public typealias Engine' submodules/TelegramCore/Sources` lists every alias. Prefer non-`EngineRaw*` ones.
A `TelegramEngine.<Area>` facade that leaks raw `MediaResource` changes its signature in place to
`EngineMediaResource`; do **not** add opt-in `EngineMediaResource` overloads beside it.

### Engine wrapper cheat sheet

Postbox types that have an engine wrapper. Prefer these to `EngineRaw*` aliases; the full table, with unwrap methods, is in the log's "Engine wrapper inventory". Not all of them are value types: `EngineMessage`, `EngineRenderedPeer` and `EngineMediaResource` are classes, so two wrappers of one raw object are not `===` (rule 9).

```
Peer → EnginePeer (_asPeer())             RenderedPeer → EngineRenderedPeer
Message → EngineMessage (_asMessage())     Media → EngineMedia (_asMedia())
MediaResource → EngineMediaResource (_asResource()); .Id, .ResourceData, .FetchStatus for its id/data/status
PeerPresence → EnginePeer.Presence         CombinedPeerReadState → EnginePeerReadCounters
ChatListTotalUnreadState → EngineTotalReadCounters   PeerGroupId → EngineChatList.Group
```

`EngineMedia.init(_:)` has a `preconditionFailure()` for any `Media` class outside its cases. Each TelegramCore media class has a case. An app-side pseudo-media class must conform to `EngineCustomMedia`, and wraps as `.custom`; today that is the three link-preview placeholders in `WallpaperPreviewMedia`. `build-system/Make/PostboxImportCheck.py` enforces this on every `Make.py build`/`test`: it fails on any in-scope class, struct, enum, protocol or extension whose inheritance list names `Media` (or `EngineRawMedia`) anywhere without also naming `EngineCustomMedia` (a grep for `: Media` misses `: EngineRawMedia` conformers).

## tgcalls Testbench

This repo includes a tgcalls testbench (CLI tool, Go/Pion SFU, Docker build) layered on top of the iOS source. All testbench code, build instructions, and architecture docs live inside the tgcalls submodule:

- `submodules/TgVoipWebrtc/tgcalls/CLAUDE.md` — top-level testbench overview, build/run commands
- `submodules/TgVoipWebrtc/tgcalls/tools/cli/CLAUDE.md` — CLI test tool architecture
- `submodules/TgVoipWebrtc/tgcalls/tools/go_sfu/CLAUDE.md` — Go SFU internals
- `submodules/TgVoipWebrtc/CLAUDE.md` — tgcalls library internals + macOS/Linux build patches
- `submodules/TgVoipWebrtc/tgcalls/tgcalls/v2wasm/CLAUDE.md` — pump-boundary call core: `InstanceV2ReferenceImpl`'s control logic behind a C ABI, runnable natively or as a WASM module in the vendored WAMR interpreter. **Ships as call versions `18.0.0` (native core) and `19.0.0` (the same source as wasm embedded in the binary)** so a server-side A/B can measure the substrate alone; the client advertises both and the server reconciles. `customParameters.wasm_core_path` and the filesystem module loader are compiled out of the app (`TGCALLS_ALLOW_EXTERNAL_WASM_CORE`, CLI target only) — never add that define to the `TgVoipWebrtc` objc_library.

Build the test binary from this directory with:

`./build-input/bazel-9.2.0-darwin-arm64 build //submodules/TgVoipWebrtc/tgcalls/tools/cli:tgcalls_cli`
