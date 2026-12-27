import SyncCore.One.Host

open SyncCore SyncCore.One

namespace Step4HostProbe

private instance : Nonempty (Config → State Handle) := ⟨SyncCore.One.Host.oneInitial⟩

@[extern "lp_SyncCore_SyncCore_One_Host_oneInitial"]
private opaque exportedInitial : Config → State Handle

@[extern "lp_SyncCore_SyncCore_One_Host_oneHead"]
private opaque exportedHead (s : @& State Handle) : Option (Head Handle)

@[extern "lp_SyncCore_SyncCore_Priority_Host_outboxEntryHeld"]
private opaque exportedHeld : Outbox.Tag → Bool → Bool

private def tag : String → Option Outbox.Tag
  | "pinned" => some .pinnedChats
  | "saved" => some .pinnedSavedChats
  | "grouped" => some .groupedPeers
  | "stickers" => some .installedStickers
  | "masks" => some .installedMasks
  | "emoji" => some .installedEmoji
  | "featured" => some .featuredSeen
  | "favs" => some .savedStickers
  | "gifs" => some .savedGifs
  | "recent" => some .recentStickers
  | "consume" => some .consumeContents
  | "drafts" => some .drafts
  | "cloud" => some .cloudRemove
  | "stories" => some .viewedStories
  | "filters" => some .chatListFilters
  | "log" => some .appLog
  | "peerstories" => some .peerStories
  | "locale" => some .localization
  | "keywords" => some .emojiKeywords
  | _ => none

private def flag : String → Option Bool
  | "1" => some true
  | "0" => some false
  | _ => none

private def config (s : String) : Option Config := do
  let [kind, gap, limit, cap, scale] := s.splitOn ":" | none
  let kind ← match kind with
    | "main" => some Account.PolicyKind.mainApp
    | "ext" => some Account.PolicyKind.notificationExtension
    | _ => none
  return ⟨kind, ← gap.toNat?, ← limit.toNat?, ← cap.toNat?, ← scale.toNat?⟩

private def bit (b : Bool) : String := if b then "1" else "0"

private def domain (d : Domain) : String :=
  (((repr d).pretty 1000000).splitOn ".").getLastD ""

private def headText : Option (Head Handle) → String
  | none => "none"
  | some (.posted _) => "posted"
  | some .launched => "launched"
  | some (.made d) => s!"made {domain d}"
  | some (.fired d t) => s!"fired {domain d} {t.n}"

private def phase (p : Priority.Status) : String :=
  match p with
  | .catchingUp => "catchingUp"
  | .chatListCurrent => "chatListCurrent"
  | .idle => "idle"

private def apply (s : State Handle) : String → Option (State Handle)
  | "launched" => some (SyncCore.One.Host.oneStep s ⟨0, 0, 0⟩ (.host .launched)).1
  | "run" => some (SyncCore.One.Host.oneStep s ⟨0, 0, 0⟩ .run).1
  | _ => none

private def observed (native : Bool) (s : State Handle) : String :=
  let probe := SyncCore.One.Host.oneProbe s
  let head := if native then exportedHead s else SyncCore.One.Host.oneHead s
  s!"held={bit probe.held} phase={phase probe.phase} empty={bit probe.pendingEmpty} " ++
    s!"kept={probe.keptChannelEffects} settle={probe.settleTimers} started={bit probe.started} " ++
    s!"page={probe.pageChannels.size} head={headText head}"

private def observe (native : Bool) : List String → Option String
  | ["held", t, pull] => do
    let t ← tag t
    let pull ← flag pull
    return bit (if native then exportedHeld t pull else SyncCore.Priority.Host.outboxEntryHeld t pull)
  | "state" :: header :: steps => do
    let c ← config header
    let mut s := if native then exportedInitial c else SyncCore.One.Host.oneInitial c
    let mut trace := #[observed native s]
    for step in steps do
      s ← apply s step
      trace := trace.push (observed native s)
    return String.intercalate "; " trace.toList
  | _ => none

end Step4HostProbe

def main (args : List String) : IO Unit := do
  let native := (← IO.appPath).fileName != some "lean"
  for arg in args do
    match Step4HostProbe.observe native (arg.splitOn "|") with
    | some out => IO.println out
    | none => throw (IO.userError s!"invalid {arg}")
