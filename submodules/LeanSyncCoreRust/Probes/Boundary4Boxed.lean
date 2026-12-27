import SyncCore.Channels.Boundary
import SyncCore.ChatList.Step

open SyncCore

set_option compiler.small 0

private def number (s : String) : Nat := s.toNat?.getD 0

@[noinline, nospecialize]
private def apply {α β : Type} (f : α → β) (x : α) : β := f x

private def hole (n : Nat) : ChatList.Hole := ⟨0, ⟨n, n + 1, n + 2⟩⟩

private def request (name : String) (n : Nat) : Channels.Request :=
  if name == "difference" then .difference ⟨n⟩ (n + 1) 100 else .dialog ⟨n⟩

private def group (name : String) (n : Nat) : Channels.ChannelGroup Nat :=
  if name == "updates" then .updates ⟨n⟩ none true #[] else .tooLong ⟨n⟩ none false (some n)

private def running (name : String) (n : Nat) : ChatList.Running :=
  if name == "request" then .request ⟨n⟩ (hole n) 1 else .commit ⟨n⟩ (hole n)

private def observe (arg : String) : String :=
  match arg.splitOn ":" with
  | ["channel", name, raw] =>
    toString (apply @Channels.Request.channel (request name (number raw))).id
  | ["group", name, raw] =>
    toString (apply (@Channels.ChannelGroup.channel Nat) (group name (number raw))).id
  | ["token", name, raw] =>
    toString (apply @ChatList.Running.token (running name (number raw))).n
  | ["hole", name, raw] =>
    let h := apply @ChatList.Running.hole (running name (number raw))
    s!"{h.folder},{h.index.timestamp},{h.index.messageId},{h.index.peer}"
  | _ => "unknown"

def main (args : List String) : IO Unit := do
  for arg in args do
    IO.println (observe arg)
