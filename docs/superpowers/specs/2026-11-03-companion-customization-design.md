# Utyan customization screen — design

Status: draft for review. Branch `companion`. Feature is behind Debug Settings ▸ "Chat: companion".

## Intent

Utyan, the 3D duck that lives in the top-right corner of private chats
(`submodules/TelegramUI/Components/Chat/ChatCompanion`, renderer in `submodules/CompanionRenderer`), gets a
settings screen where the user picks what their duck looks like: a boy or a girl, a figure, and a hairstyle, from
the variants the animator already made in `utyan_animations8.blend`. The point of the prototype is to feel how
personal the duck can become and how the screen opens and closes around the duck itself, not to ship a store of
cosmetics.

## The experience (decided with the user)

- **Open:** a spreading (zoom-out) pinch on Utyan in a chat opens the screen.
- **Flight in:** as the sheet slides up, Utyan flies from his corner of the chat to the top of the sheet, growing
  on the way, so he can be seen well.
- **Choose:** at the top of the sheet the large, live Utyan (breathing, blinking); below it a Boy / Girl switch and
  two rows of choices, Figure and Hairstyle. Every tap changes the duck at the top at once and is remembered; there
  is no Save button.
- **Close:** by the close button or by swiping the sheet down. The updated Utyan flies back to his place in the
  chat, shrinking on the way, and the chat's duck now has the new look.
- **One look for all chats** (not per chat, not per contact).
- **All UI text is in English.**

Mockup shown to and accepted by the user (a 300 pt-wide phone frame): a partial-height sheet with a title and a
close button; the hero duck about 55% of the sheet's width (about 220 pt on a 402 pt-wide phone); a segmented
Boy/Girl control; a "Figure" row and a "Hairstyle" row of thumbnail cards (about 76 pt wide: picture plus name),
the selected one outlined. Each card shows its item alone: a figure card is that figure without hair, a hairstyle
card is that hairstyle on a plain duck of its gender; cards do not change with the current look.

On the sheet the hero duck has idle life only (breathing, blinks, glances) and a short reaction when a choice is
made; it does not yawn or sleep, and touches on it do nothing (my call).

## Variants

Choices depend on Boy / Girl (decided with the user):

| | Figures | Hairstyles |
|---|---|---|
| Boy | regular (`DUCK_HEY`, today's duck), chubby (`DUCK_fat`), muscular (`DUCK_blv_CHAD`) | the tuft (today's, from `DUCK_HEY`: `hair2.006`, `hair3.003`), `HAIR_BOY_001` |
| Girl | `DUCK_CHMOKE` (taller, eyelashes), baby (`DUCK_CHMOKE_baby`, big head, eyelashes) | `HAIR_GIRL_001`, `HAIR_GIRL_002`, `HAIR_obs.001`, `HAIR_009_soft_sweep`, `HAIR_013_double_buns` |

**Figures keep their real proportions to one another** (decided with the user): the taller and muscular ducks are
larger than the regular one, the baby is smaller, all drawn with the same camera scale. The regular figure stays
exactly today's size in the chat (108 pt frame); larger figures may grow beyond it, but must never be cut off (the
render layer around the frame is 2× its size) and their touch area follows the figure, not the frame.

Switching Boy/Girl selects that side's first figure and first hairstyle (my call). The default, and what everyone
has before touching the screen, is Boy · regular · tuft: exactly today's Utyan.

Display names (my call, English): Regular, Chubby, Muscular (boys), Classic, Baby (girls); hairstyles Tuft, Spiky
(`HAIR_BOY_001`), Ponytail (`GIRL_001`), Side swept (`GIRL_002`), Side ponytail (`obs`), Soft sweep, Double buns.
The builder may rename after seeing them rendered.

## What the blend and the code tell us (facts the plan rests on)

- **Rigs.** All five duck copies have the same bone names and the same rest positions as `DUCK_HEY`, except: the
  muscular one's body bones sit higher (`body1` differs by 0.92 units), and `DUCK_CHMOKE` / baby lack the
  `eye.L` / `eye.R` bones.
- **A clip plays only on a model with exactly the same rig string** (`CharacterInstance.cpp` `bindTracks`; the
  string is a SHA-256 of a contract with every node's parent, rest TRS and morphs, made in `export_utyan.py`).
  So each figure needs its own exported model and its own idle, wave ("hey") and kiss clips (and the hearts and
  tuft item clips keep their local rigs, so they stay shared). Clips from other copies are already retargeted onto
  HEY by bone and shape-key name in the exporter; the same retargeting can produce per-figure clips.
- **Hair.** Every copy has a one-bone `hair` armature parented to its `beak` bone at the same offset, and the hair
  collections are skinned to it (most to `DUCK_CHMOKE`'s, the girls' to the baby's). An item with `attachment:
  "hair"` and only a `localRig` (like today's tuft) attaches to any model with a `hair` socket. Whether a hairstyle
  fits the baby's bigger head has to be looked at; a hairstyle that visibly does not fit a girl figure may be
  scaled or offset for it in the exporter, or the combination may be left out (builder's call; tell the user which).
- **Curves.** `HAIR_obs.001` and `HAIR_009_soft_sweep` are made of curves; `HAIR_obs.001` also has its own small
  armature. They must be converted to meshes on export. If one cannot be made to look right, drop it and say so.
- **Renderer swapping.** `CompanionRenderer` swaps components atomically (`setComponentAtURL:kind:socket:`,
  `CharacterInstance::setModel` / `attach` / `detach`); a failed swap leaves the current character untouched.
  The `hair` socket takes one item.
- **The beak.** The exporter now bases mirrored meshes on their Basis and the idle clip holds `closed` at 1; the
  same must hold for every figure.
- **Sheets.** `SheetComponent` (`submodules/Components/SheetComponent`) has only its own slide/dim animation; no
  existing sheet flies a source view into itself. `ArchiveInfoScreen` and `ChatRankInfoScreen` are the simplest
  examples of a `ViewControllerComponentContainer` + `SheetComponent` screen pushed with `.flatModal`.
- **Settings storage.** App-wide UI preferences live in accountManager shared data
  (`TelegramUIPreferences/Sources/PostboxKeys.swift`, `ApplicationSpecificSharedDataKeys`); `NewsFeedSettings`
  is the model for a small Codable entry with an `update…Interactively` function and a `sharedData(keys:)`
  signal. Decoding must tolerate missing fields (`decodeIfPresent` with defaults).

## Goals

1. Export the four new figures and six new hairstyles from the blend, each figure with its own idle, wave and kiss
   clips, all looking right with every behavior the duck already has (blinks, glances, typing looks, reactions,
   yawn, sleep, touch).
2. A stored, app-wide companion look (gender, figure, hairstyle) that every chat's Utyan uses, defaulting to
   today's look.
3. The settings sheet as described above, opened by the pinch, with the flight in and out.
4. Choosing applies immediately on the sheet's duck; the chat's duck has the new look when the sheet closes.

## Non-goals

- A look per chat or per contact.
- Colors, materials, accessories, other items, or anything not in the table above.
- Localization (`PresentationStrings`); strings are hardcoded English for the prototype.
- Syncing the look across the user's devices (shared data is local to the device).
- New animation clips beyond retargeting the existing idle, wave and kiss onto each figure.

## Anti-goals (would make it a failure even if it works)

- **Opening a chat or the sheet gets slower or hitches.** No heavy work on the main thread: models, clips, items
  and thumbnails load off the main thread, as the chat's duck already does (`ChatCompanionView.load`). Switching a
  figure or hairstyle on the sheet must not stall the UI; if a load takes time, the duck keeps the old look until
  the new one is ready.
- **Today's Utyan changes for someone who never opens the screen.**
- **The flight looks like two ducks** (one fading in the sheet while another stays in the chat) or jumps at
  either end.
- **The pinch fights other gestures:** it must not start the chat's back swipe, scroll the chat, or trigger the
  duck's tap/pet/tuck reactions when it is clearly a pinch; and a tap, pet or tuck swipe must not open the sheet.

## Constraints

- Build and verify per the repo's `CLAUDE.md`: full `Make.py build`, install onto the iPhone 17 Pro simulator
  (EA95FB21) only, verify visual changes and the flight from recorded frames.
- Behavior tests stay host-runnable (`CompanionBehavior.swift` is Foundation-only); add tests for anything new
  in the behavior or the settings model that can be tested without UIKit.
- Re-export through `Tools/export_utyan.py` so a new file from the animator regenerates everything.
- TelegramCore is not touched; the new preference belongs in `TelegramUIPreferences`.

## Left to the builder

- How the exporter is restructured to emit per-figure models and clips, file naming, and how the app finds the
  files (a small manifest is fine).
- Whether the sheet's hero duck is the chat's own renderer handed over for the flight or a second renderer, as long
  as the anti-goals hold (one duck visible during the flight, no main-thread loading, nothing doubled in memory for
  long).
- The exact flight curve and timing, matched to the sheet's slide; the pinch's threshold.
- How the thumbnails are made (pre-rendered images shipped as resources are expected; live mini-renderers are not
  needed).
- How a duck already loaded in another chat, or the spare renderer kept for the next chat, picks up a changed look.
- A short reaction from the duck when a choice is made (e.g. a wave) — nice to have.
