# Profile v2: the gifts' motion baked on the render server

Status: draft for approval (2026-11-18). Worktree `.claude/worktrees/profile-v2`, branch `profile-suction-squash`.

## Intent

The gifts orbiting a profile's avatar (`ProfileGiftOrbitsView`, ProfileScreen/CLAUDE.md "Gifts on open") should move
from the profile's first frames, and should stay with the avatar while the page flies, whatever the main thread does.

Today, two things fall short (the user, 2026-11-18):

- **The open.** The drops spring in as render-server scale keyframes with their positions and time frozen, and only
  start orbiting at the hand-off, when the open looks landed: about 0.39 s into a push, about 0.7 s into the chat-title
  expansion.
- **A fling.** The two containers (behind the avatar, in front of it) ride the page's baked flight, but everything inside
  them is computed per tick on the main thread: each drop's place on its ring, the pull's spread, the photo's scatter,
  the scroll's suck-in spiral toward the avatar, the melt and the fade. A main-thread hitch during a fling shows as drops
  lagging the avatar's suck-in, while the avatar and the containers are on time.

The user chose to precompute the drops' motion as keyframes (over starting the live orbit earlier on the main thread),
for both the open and the fling suck-in.

## Goals

1. During the open (a push, or the chat-title expansion), the drops orbit and spring in from their first frame, on the
   render server.
2. During every page motion the header is baked on (a fling, a settle, a snap, a programmatic scroll, the photo's
   expand spring; ProfileScreen/CLAUDE.md "The header baked on the page's motion"), each drop's position, size and
   opacity are baked on the same timeline as the header: the suck-in spiral, the fade into the avatar, the spread, the
   scatter and the melt play in phase with the avatar, also under the stall proof.
3. Every hand-off between baked and live motion is seamless: the open's landing, a flight's end, a brake, a re-bake (a
   layout, gifts arriving or leaving). No drop jumps, freezes or pops at any of them.
4. The drops look as they do today.

## Non-goals

- The orbit at rest (the cruise around the rings, the music's groove) stays per tick on the main thread. The same bake
  could later cover it; not now.
- The drop's surface stays per tick: the liquid's flow and wobble, the pull and the dent, the glow and the night club's
  neon, the snow globe's stars, the sticker's sway and playback, the lens's displacement map. So do the avatar's rim
  light, the buttons' glints, VoiceOver's frames, touches (grab, spin) and haptics.
- No change to the orbit's physics, the drops' look, or the open's timing (`ProfileGiftIntroTiming`).

## Anti-goals

- A slower open. The bake's work stays out of the open's first main-thread turn (as `scheduleBake` does today).
- A drop that jumps, freezes or pops at a hand-off, or that shows on the wrong side of the avatar for more than a frame
  with the main thread idle.
- A second physics: the bake runs the same orbit model and the same placement math as the live orbit, not an
  approximation of them.

## How it works today (what this changes)

- `ProfileOrbit` (ProfileMotion) is a deterministic step function: `step(dt:now:pulse:)` over satellites (angle, speed,
  offset, presence, grow, pull, jelly…), with inputs `center`, `avatarRadius`, `bounds`, `cruise`, `reduceMotion` and
  a music pulse. It returns moments (position, z, radius, pull, squash, glow, liquid, presence, ring).
- `ProfileGiftOrbitsView.layoutDrops(dt:)` turns moments into drops: per-drop springs for the pull's spread and the
  photo's scatter (`Flight`), the suck-in spiral and its fade (`gates.suck`), the melt (`vanish`), the edit/search fade
  (`shownFade`), the radius, the shader's parameters, the container by the sign of z and the depth order, and the
  lights.
- `ProfileGiftDropView` draws at a fixed layer side (16 pt steps), with the drop's radius, the pixel fraction of its
  centre (`frac`) and the time as shader parameters; its `center`, `alpha` and `bounds` are written per tick.
- The header's per-tick pass (`applyHeaderMotion`) is recorded at every vertex of a flight's timeline
  (`ProfileHeaderBake`, CoreList's `MotionRecording`): `.record` per vertex, `.events` per tick, `.apply` at rest. The
  orbit containers' frames are recorded there; `applyGiftOrbits` returns before the drops when recording, and lays them
  out per tick otherwise.
- The open's bake (`ProfileGiftOrbitsView.bake`): each drop drawn once at full size with the time frozen, then
  `transform.scale` keyframes of the presence spring from its origin (`profileGiftBakeOrigin`); `handOff()` gives the
  live orbit the spring's exact value and velocity a frame ahead (`profileGiftHandOffSpringTime`), removes the keyframes
  and fades the lens and the lights in.

## Approaches considered

1. **Start the live orbit at the open's first frame**, lens still off until landing. A small change, but every
   main-thread hitch during the open (the page's own layouts, the gifts' arrival 26–73 ms in) becomes a gift hitch, and
   it does nothing for the fling. Not chosen.
2. **Bake the drops' motion** (chosen): simulate the orbit and the placement forward on the motion's timeline, install
   each drop's position, size and opacity as keyframes, and keep the surface per tick. Immune to main-thread hitches
   for everything that moves a drop across the screen. Bigger: a drop cannot be animated from one container to the
   other, and every hand-off needs the simulated state.

Within 2, for the drop crossing between the back and front containers mid-bake:

- (a) **Move the layer between containers on the main thread** at the tick that sees the crossing in the bake's samples;
  both containers share one coordinate space, so its keyframes keep playing. One layer per drop; a crossing is late by
  a main-thread stall. **My call.** Crossings are rare inside one motion (a ring's half turn takes about 9 s at the
  cruise, flights last about a second), and a late crossing costs a frame or two of a drop on the wrong side of the
  avatar during a stall.
- (b) A second layer per drop in the other container, switched by discrete opacity keyframes at the crossing. Exact
  under any stall, but every drop's surface (two Metal layers and a lens) would be drawn twice. Not chosen.

## The design

### One simulation, shared by the live orbit and the bake

- **The placement becomes a model function.** The math of `layoutDrops` that turns a moment into a drop (spread and
  scatter springs, suck-in spiral and fade, melt, radius, alpha, the side of the avatar) moves to a pure function over
  values (ProfileModel or ProfileMotion), used by both the live tick and the bake. Its springs (Display's
  `NavigationTransitionSpring` today) move with it in a form the model module can use.
- **A bake is a forward simulation.** From the live orbit's current state, it steps a copy of the orbit and the
  placement on the motion's vertices (the vertex times give `dt`; the vertex's page state gives the inputs: the scroll,
  the suction and the avatar's centre from the collapse, the pull's stretch, the photo's `expand`). Per vertex and drop
  it keeps: the position, the radius, the alpha, z, and the surface's values (pull, squash, glow, liquid, beat,
  presence).
- **It keeps the orbit's state at every vertex.** A brake re-simulates from the last vertex it shares with the running
  bake; a re-bake re-simulates from the bake's first vertex; a hand-off gives the live orbit the state at the hand-off's
  time (the nearest vertex at or before it, stepped on to that time). The orbit needs a value snapshot of its state and
  a restore (`ProfileOrbit` holds its satellites as classes today).

### What is keyframed, and what stays per tick

- **Keyframed, per drop**: its layer's `position` (unsnapped), its size as `transform.scale` over a reference radius,
  and its `opacity`.
  - **The reference radius** is the largest radius the drop reaches in the bake. The layer's side and the shader's radius
    stay fixed at it for the bake, so the scale never exceeds 1 and nothing is drawn larger than it was rendered.
  - **The surface draws at the reference radius with no pixel fraction** while baked (`frac` zero). A moving drop may be
    a little softer for the motion's duration; at rest it is snapped as today. (My call: accepted.)
- **Per tick, from the bake's sample at the tick's time** (interpolated between vertices): the surface's parameters,
  the sparkles, the sticker's sway, the lens, the rim light and the glints, the container (front or back by z) and the
  depth order among drops, VoiceOver's frames. A tick never writes a baked drop's `center`, `alpha` or `bounds`.
- **The music**: the bake runs the orbit with the pulse's slow part as it is when the bake starts (the groove's
  speed), without beats. The beat stays live on the surface: glow, liquid, and the radius's beat ripple applied as the
  shader's radius inside the layer (a drop drawn up to 14% larger within its fixed side; the side has room: it is sized
  for the pull's rubber band). At the bake's end the live orbit takes the live pulse again. (My call: geometry cannot
  follow a live beat; the beat's look on the surface stays.)

### The open

- The bake starts when it does today: the next main-thread turn after the open starts, at the origin
  `profileGiftBakeOrigin` gives (the open's spring start, or the bake's own time when it comes later than 0.12 s).
- It covers the open's window from that origin to the expected hand-off (`ProfileGiftIntroTiming`) plus a margin, so a
  hand-off delayed by the main thread finds the drops still moving, not frozen at the bake's last frame. (The margin's
  length is the builder's; it covers the latest hand-off measured on K2.)
- Inputs are those of the page at rest at its opening offset; the orbit cruises, the presence spring brings each drop in
  from its origin (as today: a drop baked within 0.12 s of the open's start springs from the open's origin, a later one
  from its own bake), and the crowd's scale is the one for the drops present.
- **The surface during the open stays as today**: drawn once at the start, the time frozen, no lens, no rim or glints;
  they come alive at the hand-off as today (the lens and the lights fade in over 0.2 s). (My call: a live surface means
  a Metal pass per drop per frame during the open, the cost the intro was built to keep off it. The drops' motion is
  what was missing.)
- Gifts known mid-open (the network's late gifts): a re-bake from now with the new set, so the formation's spacing and
  the crowd's scale change together; drops already in keep their origin.
- Under Reduce Motion nothing changes (the intro is held, the drops spring in live as today).

### The page's motions

- When the header bakes a motion (`ProfileHeaderBake.bake`, `brake`, `rebake`), the drops are recorded on the same
  vertices into the same `MotionRecording` (the pass's `.record` mode reaches `applyGiftOrbits`, which records the
  drops' keys after the containers' frames), so they install, truncate on a brake and come off together with the header.
- Per tick of a baked motion (`.events`), the orbits read the bake's sample at the tick's time (above).
- At the motion's end (`settle`, `end`), the live orbit takes the bake's state at the end's time and goes on per tick;
  the drops' models are parked at the final vertex by `install`, so nothing jumps when the keyframes come off.
- A motion with no drops shown (no gifts, edit mode, search) records nothing for them.
- **Gifts arriving or leaving mid-motion** re-bake the drops from now, as a layout re-bakes the header.

### Hand-offs the bake must also take (my calls, from the builder check)

- **A finger on the drops during a bake**: a touch does not stop the photo's spring, and in its closing tail
  (`expand < 0.02`) the drops take touches again; a touch right after a catch lands while the braked cut still plays.
  A grab or a spin ends the drops' bake there (the live orbit takes the state at the touch's time, the drops' keyframes
  come off); the header keeps its own bake.
- **An open whose landing is held past the bake's window** (a swipe back that holds the push): the open's bake is
  extended (re-baked on from its last state) while the landing is held, so the drops never freeze at its last frame.
- **Sparse vertices**: the orbit clamps a step to 1/30 s; a bake substeps between vertices further apart than that, so
  its result does not depend on the timeline's spacing.
- **A drop that melts or is drawn in to nothing** (alpha 0) is hidden and drops its lens as today, also mid-bake.

### Size on the render server is a scale

The drop's sublayers (body, front, sticker, lens) and the shader's radius are written by `ProfileGiftDropView.update`
on the main thread, so a `bounds` keyframe on the drop would resize nothing that is drawn: the size is keyframed as the
drop layer's `transform.scale` over the reference radius (this settles the "scale or bounds" item below).

## Verification

- **Model tests** (ProfileModelTests or ProfileMotionTests):
  - a snapshot restored steps exactly as the orbit it was taken from;
  - a bake's per-vertex values equal live stepping with the same `dt` sequence and inputs;
  - the placement function reproduces today's `layoutDrops` values on recorded cases (spread, scatter, suck-in, melt,
    fade, the side of the avatar);
  - a brake's re-simulation from the shared vertex equals a bake of the braked timeline.
- **K2, recorded frames** (`tools/animation_sheet.py`, per-drop tracks):
  - a push and the chat-title expansion with gifts known before the open: the drops orbit from their first frame;
  - the hand-off: no jump or freeze;
  - a fling up and down through the suck-in, plain and under the stall proof (`SIMCTL_CHILD_TG_PROFILE_STALL_MS=60`):
    the drops stay on their spiral toward the avatar in every frame;
  - a fling caught mid-way;
  - gifts known mid-open (`TG_PROFILE_GIFTS_DELAY_MS=250`);
  - a drop crossing behind the avatar during a fling.
- **Cost**: the bake's main-thread time with and without drops (`TG_PROFILE_BAKE_LOG`); the header's bake costs
  2.8–5.9 ms at `-Onone` on K2 today.

## Left to the builder

- The open bake's sample rate and margin.
- The snapshot's form.
- The placement function's signature and module.
- How samples are looked up per tick.
- Where the reference radius is chosen.
- The logs.

## Risks to check early

- **A layer moved between superlayers mid-animation must keep its keyframes playing** (approach (a)). Check on K2
  before building on it; if CA drops them, fall back to (b) for the crossing drop only.
- **The lens under a scale transform** stays inside the scaled drop: its refraction is Core Animation's (a backdrop
  layer and a displacement-map filter), which follows the layer's transform (the user, 2026-11-18: "it should work
  just fine"). Confirmed by eye on K2 with the first scaled drop; no fallback is planned.
- **A brake's re-simulation must match the header's truncated vertices exactly** (`MotionRecording.truncated`).
