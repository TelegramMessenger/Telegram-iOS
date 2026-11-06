# M3 Task 4: liveness per domain — design notes

## Where the account half stands

`LivenessInvariant`, `LivenessCover`, `LivenessRows`, `LivenessStep` (`terminal_synced` for the account) and
`LivenessExt` build over the M3 world. What changed:

- A quiescent step keeps the server's account part (`Marks`: `AcctSame` and reachability), not the whole server: a
  channel push or answer moves a delivery mark (`next_server`, `quiescent_server`).
- Shape lemmas name what a move leaves of the app's side: `mutated_shape` (`mutatedAs`), `endChain_shape`
  (`endChainAs`: the taken branch moves the owed resets and the channel world), `launched_shape` (`withChan`: the
  channel core starts beside the app's), `chFeed_chan`, `feed_withChan`, `chFeed_fold_eq`.
- `linv_appSame`/`linv_ext`/`linv_extSame`/`linv_lists` ask for the server's account log unchanged, not the server.
- `linv_answerReset`/`linv_commitReset` (and their `linbox_`) are stated for `answerResetW`/`commitResetW`: any server
  with the same account log, any channel world, any store whose account state is the reset's.
- `row_channelResetsEnded` (new): the coordinator's context ended, without events (the world's): the queue and the
  projection stay; a waiting cycle goes idle with an inert status effect.
- The extension's invariant reads `World.extPart` only.
- The account measure reads the app's and the extension's fields, the stored account state and the server's pts
  (`measure_congr`); `measure_item_step`/`extCost_congr` take the stored state, not the store.

## The quiescence ruling (decision 9)

A watched channel's view timer restarts after every poll, so `chFire` (quiescent) would let a quiescent run poll for
ever. Decision 9: view polls are not quiescent steps — a quiescent world watches nothing. The model says so:
`QuiescentStep` takes a quiescent choice only when the world watches nothing, or the choice is an unwatch. The native
runner already unwatches first (`quiescentChoice?`), so its runs are quiescent runs under the new definition.

## The bound

`Φ = (Δ + 1) · A + C + watches`, where

- `A` is the account measure (`World.measure`, unchanged), lowered by every account quiescent step;
- `C` is the channel measure, lowered by every channel quiescent step;
- `Δ` bounds what one account step adds to `C` (a difference's too-long notices become asked resets; the chain's end
  starts them; the reset's write moves channel states and asks polls; a launch resets the owed). `Δ` reads the server's
  channels' pts, which no quiescent step moves.

A channel step changes `A` only by `resetsSettled`: when the app's core awaits the context (`channelResets =
awaiting`), it finishes the cycle with a status effect (+1). Pricing that in `C` is circular (the account step that
starts a context would have to pay more than the scaling). So `A` carries it: `A = World.measure + [awaiting]`. The
chain's end taken (the only move into `awaiting`) is priced at least 3 below the old head (`rowc_chainEnded`: 16
against at most 13), so it still lowers `A`; `resetsSettled` turns the latent 1 into the status effect's 1 and lowers
`C`.

## The channel measure (`Proofs/World/ChannelBound.lean`)

Notation: `S n` the server's channel pts (0 for no channel), `st n` the store's channel state, `sp n` its pts,
`g n = S n - sp n`, `Z n = Q + R + L + Kp · S n` (a stale basis or guard: the rejection's re-poll or re-reset and a
channel left behind). Constants: `T = 8`, `Q = 10`, `R = 10`, `L = 11`, `Kp = 12`, `Hh = 2·Q + L + 20`.

- **Per channel of the server:** `Kp · g n`, and `L` when the channel is behind, its entry idle with no wants and no
  held records, and the account a member (the user opens it).
- **Per core entry `(n, c)`:**
  - flags: wanted poll `Q`, wanted reset `R + Kp · S n`, held records `Hh + Z n`;
  - a read: a reset's reserve `Kp · S n`; `Z n` if its read state (an input with its token) is stale;
  - a request or retry: a dialog's reserve `Kp · S n`; `Z n` if its basis is stale;
  - a commit:
    - `Q` for a push with a gap after it;
    - `Z n` if its effect's guard is stale, or its result is a rejection;
    - `Q` for an applied partial difference;
    - `L` for a write without a continuation that leaves the channel behind.
- **Per item, by kind:**
  - read 7; read state 6; send 5; request 4; committed 1;
  - commit `2 + Kp · S n` for a reset's (the reserve moves there and pays the gap a reset may open), else 2;
  - timers `T + 3/2/1`; `resetsSettled` 1;
  - answer `3 + extra`, where the extra is:
    - `T + 7` for a failure, an answer without a pts or of the other request's kind;
    - `L` for a final difference, too-long answer or dialog below `S n`;
    - `L` for a partial difference at or below the asked pts;
    - `L` for unavailable or no dialog, if the account is a member.
- **Others:** pushes `Kpush n = Q + L + Hh + 2 · Z n + 20` each (by their channel); the context's asked channels
  1 each; watches 1 each. The account's asked and owed resets and the reset's dialogs move only on account steps
  (`Δ` prices them).

## Invariants the channel side needs

- the two cores live together (`w.chan.core.isSome = w.core.isSome`);
- the watchers a channel entry counts are at most the world's watches of it, and the channel core's policy is the
  main app's (`Proofs/Channels/Watch.lean`), so a world no view watches starts no view timer;
- a commit effect goes to its plan's channel, whose entry runs it (`Emit.commits`); a read goes to its channel
  (`Emit.reads`), so a read state and a request's basis are at most the server's pts, and a too-long answer or a dialog
  at least the basis it answers;
- a busy entry has its one item on its way; an idle entry wants nothing and holds nothing; `reachable` stays true;
- a channel request is for a channel of the server, so the server answers it (`chAnswerOf` is some), and only with an
  answer of its kind (no `.tooLong none`, which would retry for ever);
- a running request's basis pts is at most the server's channel pts, so an applied plan never lowers the stored pts.

`terminal_synced` per channel follows from these with `StoreOk`: nothing pending, every entry idle and settled, no
member channel behind (else `openChannel`), so the stored pts is the server's and `Clause` at that pts is agreement.

## What the proofs settled (the measure as proven)

The notes above are the plan; this is what holds, with the changes the proofs (and a random-world checker that tried
every enabled channel step on 250k worlds before each proof) forced.

- **Constants:** `T = 12`, `Q = 12`, `R = 10`, `L = 11`, `Kp = 12`, `Hh = 2Q + L + 20`, `Z n = Q + R + L + Kp · S n`
  (`Model/ChannelCost.lean`). `Q > L` lets an excluded idle channel that wants something pay for being behind once its
  wants are dropped; `T ≥ Q` lets a view timer that fires on a busy channel pay for the poll it wants.
- **A commit run's behind term** reads the stored pts once its result is applied (and the planned pts before), so an
  account reset that moves the channel after the commit applied is priced at that write (`Δ`), not lost.
- **A difference asked from pts 0** carries `L` (`zeroP`) on its send, its request and a retry: it is the one honest
  answer below the server's pts (an empty log, pts 1). A stale read state costs `Z + L`. A channel's stored pts is at
  least 1 on every reachable world (`storePos_of_reachable`), so a read from the store never asks from 0.
- **An applied partial difference** costs `Q` (its continuation), paid by the stored pts moving strictly (`AfterOk`:
  `Emit.commits` and `CM.commits` now say a run continuing a difference writes a plan that moves the pts) and at most
  to the server's (`StoreOk` on the world after). On a channel the server lacks (`S = 0`) the `Q` is prepaid, on the
  run and on the partial answer that starts it; honest answers there are never partial.
- **Honest answers** (`chAnswerOf_honest`): every answer the server gives a channel request costs at most the
  request's own charge, so `chAnswer` lowers the measure by one.
- **The latent unit** is `World.latent` (the app's core awaits the context), `World.acct = measure + latent`
  (`AccountLatent`). Only the chain's end and the context's end change the context (`cr_step`); the chain's end taken
  pays it from its row's slack (`rowc_chainEnded1`: `+ 1`), the context's end spends it on its status
  (`acct_resetsEnded`).
- **`Δ`** is `World.delta = Σ_c dPer c.pts + 2`, `dPer S = 3 (Q + R + L + Kp · S) + 20` (`ChannelDelta`): the chain's
  end taken (resets asked for its channels), a launch (every channel may be behind, the owed resets asked for) and the
  reset's write (each dialog's channel moved, then told) touch one distinct server channel at a time. The dialogs of
  an answered reset name distinct server channels (`dialogsOk_of_reachable`), which needs the server's shape kept
  (`reach_shape`). No quiescent step moves a channel's pts (`pts_quiescent`), so `Δ` stays put.
- **The bound** is `World.bound = (delta + 1) · (acctBound + 1) + chMeasure` (`Model/Bound.lean`), `acctBound` the
  account's `128 (work + 1) (gap + 2)`; `Φ = (delta + 1) · acct + chMeasure` drops on every quiescent step
  (`phi_step`) and is at most the bound (`phi_le_bound`). The measure is computable, so the runs check this bound.
