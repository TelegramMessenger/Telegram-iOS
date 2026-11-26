# Dictation in a chat that doesn't accept voice messages — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** In a chat whose user doesn't accept voice messages, a long press on the greyed mic starts a locked recording
with the live card when the composer can dictate; stopping takes the text into the field and drops the audio, send
sends the text.

**Architecture:** Two pure decisions in the panel's live model (when a greyed mic may record, what each exit does), a
flag on the mic button for recording while greyed, and the input panel wiring: start audio, lock when the recorder
arrives, route stop/send to the live card's text paths (`takeLiveIntoField`, `sendLiveText`).

**Tech Stack:** Swift, ASDK/UIKit, the legacy `TGModernConversationInputMicButton` base, XCTest (ChatTextInputPanelNodeTests).

**Spec:** `docs/superpowers/specs/2026-11-26-dictation-in-voice-forbidden-chats-design.md`

## Global Constraints

- Only where `voiceMessagesAvailable == false` **and** the composer can dictate (the panel's own `canDictate`:
  `!sendingTextDisabled && dictation.canDictate(interfaceState:) && ChatInputDictationModels.isAvailable`); everywhere
  else today's behaviour, the tooltip included.
- A tap keeps the tooltip; no audio/video mode switch on a greyed mic.
- Voice is never sent in such a chat: every path that would (`endRecording(true)`) goes to the text.
- Warnings are errors; Swift 6.4: no `[weak x]` in a local non-escaping closure that also captures a `var`.

## Review Focus

1. The finger lifts before the recorder arrives (slow microphone start): the recording must still lock, not record
   unlocked with no finger — Task 2, the lock is keyed on the recorder's arrival, not on the touch.
2. Stop with nothing heard yet: the recording is discarded and the card goes — Task 1 test (`.discard`).
3. The send arrow of the locked recording: text, never voice — Task 1 test plus Task 2's `endRecording` route.
4. Round-video mode on the mic: the long press records audio — Task 2 (`beginMediaRecording(false)`).
5. The greyed look returns when the recording ends — Task 2 (`mediaInputDisabled` keyed on no recording).

---

### Task 1: The two decisions

**Files:**
- Modify: `submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelDictationLiveModel.swift`
- Test: `submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Tests/ChatInputDictationLiveModelTests.swift`

**Interfaces:**
- Produces: `func chatInputDictationRecordsWhileVoiceForbidden(voiceMessagesAvailable: Bool, canDictate: Bool) -> Bool`
  (`!voiceMessagesAvailable && canDictate`).
- Produces: `enum ChatInputDictationForbiddenVoiceExit { case stop, send }`,
  `enum ChatInputDictationForbiddenVoiceAction: Equatable { case takeIntoField, sendText, discard }`,
  `func chatInputDictationForbiddenVoiceAction(_ exit: ChatInputDictationForbiddenVoiceExit, hasText: Bool) -> ChatInputDictationForbiddenVoiceAction`
  (no text → `.discard`; `.stop` → `.takeIntoField`; `.send` → `.sendText`).

- [ ] **Step 1: Write the failing tests**
```swift
func testAGreyedMicRecordsOnlyWhereVoiceIsForbiddenAndDictationIsOn() {
    XCTAssertTrue(chatInputDictationRecordsWhileVoiceForbidden(voiceMessagesAvailable: false, canDictate: true))
    XCTAssertFalse(chatInputDictationRecordsWhileVoiceForbidden(voiceMessagesAvailable: false, canDictate: false))
    XCTAssertFalse(chatInputDictationRecordsWhileVoiceForbidden(voiceMessagesAvailable: true, canDictate: true))
}
func testAForbiddenVoiceRecordingEndsInTextOrNothing() {
    XCTAssertEqual(chatInputDictationForbiddenVoiceAction(.stop, hasText: true), .takeIntoField)
    XCTAssertEqual(chatInputDictationForbiddenVoiceAction(.send, hasText: true), .sendText)
    XCTAssertEqual(chatInputDictationForbiddenVoiceAction(.stop, hasText: false), .discard)
    XCTAssertEqual(chatInputDictationForbiddenVoiceAction(.send, hasText: false), .discard)
}
```
- [ ] **Step 2: Run, see them fail** — `zsh .superpowers/sdd/designer-port/squash/make.sh test <log> --target //submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode:ChatTextInputPanelNodeTests`. Expected: build fails, the names not found.
- [ ] **Step 3: Implement the three Produces** beside `chatInputDictationLiveStarts`.
- [ ] **Step 4: Run, see them pass** (same command). Expected: 123/123.
- [ ] **Step 5: Commit.**

### Task 2: The mic button and the panel

**Files:**
- Modify: `submodules/TelegramUI/Components/ChatTextInputMediaRecordingButton/Sources/ChatTextInputMediaRecordingButton.swift`
- Modify: `submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift`
- Modify: `submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelDictationLive.swift`

**Interfaces:**
- Consumes: Task 1's three functions.
- Produces: `ChatTextInputMediaRecordingButton.recordsWhileDisabled: Bool` (public var, default false);
  `ChatTextInputPanelDictation.forbiddenVoiceRecordingEnded(_ exit: ChatInputDictationForbiddenVoiceExit)` (internal).

- [ ] **Step 1: The mic button.** `micButtonInteractionBegan`: greyed and not `recordsWhileDisabled` → `recordingDisabled()`
  as today; otherwise the 0.19 s timer as for an enabled button. `micButtonInteractionCompleted` with the timer still
  pending: greyed → `recordingDisabled()` (the tap's tooltip), else `switchMode()` as today.
- [ ] **Step 2: The panel.**
  - Where `mediaInputDisabled` is computed: a voice-forbidden chat is disabled only while nothing records
    (`mediaRecordingState == nil`); set `micButton.recordsWhileDisabled` from
    `chatInputDictationRecordsWhileVoiceForbidden(voiceMessagesAvailable:canDictate:)` with the panel's `canDictate`.
  - `micButton.beginRecording`: in a voice-forbidden chat set `locksRecordingOnStart = true` (new private var) and call
    `beginMediaRecording(false)` (audio whatever the mode).
  - The `.audio(recorder, isLocked)` branch that sees a new recorder: when `locksRecordingOnStart` and not locked, clear
    it and `DispatchQueue.main.async { micButton.lock() }` (as a resumed locked recording does; the base's
    `_commitLocked` calls `updateLocked` → `lockMediaRecording`). Clear it too when the recording state goes nil.
  - `micButton.endRecording(sendMedia: true)` and `micButton.stopRecording` in a voice-forbidden chat with a recording:
    `dictation.forbiddenVoiceRecordingEnded(.send / .stop)` instead of `finishMediaRecording(.send)` /
    `stopMediaRecording()`.
- [ ] **Step 3: The dictation.** `forbiddenVoiceRecordingEnded`: `hasText` = the card's kept text is non-empty
  (`chatInputDictationKeptText(live.transcript, trimRange: live.trimRange)`); `.takeIntoField` →
  `takeLiveIntoField(enhancing: false)`; `.sendText` → `sendLiveText()`; `.discard` or no card →
  `liveRecordingWillFinish()` then `finishMediaRecording(.dismiss)`.
- [ ] **Step 4: Verify.** ChatTextInputPanelNodeTests (as Task 1) and the app build
  (`zsh .superpowers/sdd/designer-port/squash/make.sh build <log> --continueOnError --buildNumber=1 --configuration=debug_sim_arm64`).
  Expected: 123/123, `Build completed successfully`, `exit 0`. The flow itself needs a chat with a user who doesn't
  accept voice messages: a device check by the user (say so in the report).
- [ ] **Step 5: Commit.**
