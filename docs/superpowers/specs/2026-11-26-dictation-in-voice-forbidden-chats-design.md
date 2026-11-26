# Dictation in a chat that doesn't accept voice messages (2026-11-26)

## Intent

The user, 2026-11-26: "If a user forbids sending voice messages to them, and we have speech to text available, long
pressing the mic button should work the same way as pinning a recording". Their answers: when the recording stops, "the
text drops into the message field and the audio is thrown away"; built as the pinned recording, "the live card over the
chat, merging into the field at the end". So someone can dictate a text message to a person who can't receive voice.

## Today

In such a chat (`ChatPresentationInterfaceState.voiceMessagesAvailable == false`) the mic button is greyed
(`fadeDisabled`) and any touch shows the "… restricts receiving voice messages" tooltip at once
(`micButtonInteractionBegan` → `recordingDisabled`). Elsewhere, a held mic records after 0.19 s; sliding it to the lock
locks the recording, and a locked recording writes its words out live on the card over the chat
(`ChatTextInputPanelDictation.startLive`); stopping leaves a voice draft with the card over it.

## Goals

- In such a chat, when the composer can dictate (`ChatTextInputPanelDictation.canDictate` and the models' availability,
  as for the live card elsewhere): a tap still shows the tooltip; a press held past the mic's 0.19 s starts an audio
  recording **already locked**, so the live card writes the words out over the chat as when pinning.
- The recording's ways out, in such a chat:
  - **Stop** (and **Pause**, which has no voice draft to pause into): the card's text goes down into the message field
    (the card's existing path into the field, `takeLiveIntoField`, which drops the recording as dictation does) and the
    audio is thrown away. Nothing heard: the recording is discarded and the card goes.
  - **Send**: sends the text (the card's `sendLiveText`), never voice.
  - **Cancel** (the bin, slide to cancel): as today, everything goes.
- No voice draft ever appears in such a chat, so Record More, the trim handles and the draft's buttons don't either.

## Non-goals

- Chats that accept voice: unchanged.
- Where the composer can't dictate (dictation off, the language not covered, editing a message, a draft already there,
  the "Input V3" editor, the killswitch or `speech_to_text` gate): the tooltip as today.
- Group/channel bans on voice (`banSendVoice`): unchanged (they are a different restriction).

## Approaches

1. **Picked (the user, 2026-11-26).** The pinned recording: the long press starts a locked recording with the live
   card, and in such a chat its ways out (stop, pause, send) are redirected to the card's text paths. Medium: the mic
   button's long press while greyed, and three exits.
2. The existing drag-to-dictate mode (words straight into the field, its own stop button): smaller, reusing a finished
   path, but no card over the chat — not "the same way as pinning".

## Calls made (the builder's, stated to the user)

- A tap still shows the tooltip; a long press in round-video mode still dictates (audio).
- ~~The greyed look of the mic button stays until the press begins recording.~~ Superseded by the user, 2026-11-26:
  "when we can send dictation but not voice messages, keep the mic button in the 'enabled' state" (greyed only where the
  composer can't dictate; a tap still shows why).
- The user, 2026-11-26: nothing recognized → no card; in such a chat the recording is simply dismissed.

## Left to the builder

- How the mic button learns it may record while greyed (a flag set by the input panel from `canDictate` and
  `voiceMessagesAvailable`), and how the recording locks at once (`lockMediaRecording` then the button's `lock()`, as a
  resumed locked recording does).
- Where each exit is intercepted (the panel's stop/send handlers or the dictation's), and tests for the decisions that
  are pure (which exit does what, when the long press may record).
