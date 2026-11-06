import Model.Server

/-! `Model.Server`'s mutations against `TruthWorld.swift`'s rules (`TruthWorldTests`). A failing `#guard` fails the
build of `ModelLeanTests`. -/

open Model

namespace Model.Tests.ServerTests

def B : Nat := 1700000000
def w0 : Server := Server.make Shape.small B

def after (r : Server × Option LogEntry) : Server := r.1
def entry (r : Server × Option LogEntry) : Option LogEntry := r.2
def ids (s : Server) (p : Peer) : List Nat := (s.existing p).toList.map (·.id)
def message? : Option LogEntry → Option Message
  | some { event := .newMessage m, .. } => some m
  | some { event := .edit m, .. } => some m
  | _ => none
def channel (s : Server) (id : Nat) : Option ChannelSummary := s.summary.channels.toList.find? (·.channelId == id)
def ptsCounts (r : Server × Option LogEntry) : Option (Nat × Nat) := (entry r).map fun e => (e.pts, e.ptsCount)

-- idsAndPtsShared
def shared : Server :=
  after ((after ((after (w0.receive (.user 201) none)).receive (.chat 801) none)).receive (.channel 301) none)
#guard ids shared (.user 201) == [1] && ids shared (.chat 801) == [2] && ids shared (.channel 301) == [1]
#guard shared.pts == 3 && (channel shared 301).map (·.pts) == some 2 && (channel shared 302).map (·.pts) == some 1

-- authorRotation
def r1 := w0.receive (.chat 801) none
#guard (message? (entry r1)).map (·.author) == some (some 203)
#guard (message? (entry r1)).map (·.date) == some (B + 1)
#guard (message? (entry ((after r1).receive (.chat 801) none))).map (·.author) == some (some 201)
#guard (message? (entry (w0.receive (.user 201) none))).map (·.author) == some (some 201)
#guard (message? (entry (w0.receive (.channel 301) (some 202)))).map (·.author) == some none
#guard (message? (entry (w0.receive (.channel 302) (some 202)))).map (·.author) == some (some 202)

-- otherDevice
#guard (message? (entry (w0.sendFromOtherDevice (.user 201)))).map (fun m => (m.outgoing, m.author)) ==
  some (true, some 1000)
#guard (message? (entry (w0.sendFromOtherDevice (.channel 301)))).map (fun m => (m.outgoing, m.author)) ==
  some (false, none)

-- editAdvancesTheClock
def e0 := after (w0.receive (.user 201) none)
def e1 := e0.edit (.user 201) 1
#guard ptsCounts e1 == some (3, 1)
#guard (message? (entry e1)).map (·.editDate) == some (some (B + 2))
#guard (after e1).date == B + 2
def h0 := after ((w0.setHoldsClock true).receive (.user 201) none)
#guard h0.date == B && (h0.existing (.user 201)).toList.map (·.date) == [B]
#guard (after (h0.edit (.user 201) 1)).date == B + 1
#guard (entry (e0.edit (.user 201) 9)).isNone && (after (e0.edit (.user 201) 9)).pts == e0.pts

-- deleteCountsIds
def d0 := after ((after ((after (w0.receive (.user 201) none)).receive (.user 201) none)).receive (.user 201) none)
#guard d0.pts == 4
def d1 := d0.delete (.user 201) #[1, 3]
#guard ptsCounts d1 == some (6, 2) && ids (after d1) (.user 201) == [2]
#guard (entry ((after d1).delete (.user 201) #[2, 9])).isNone
#guard ids (after ((after d1).delete (.user 201) #[2, 9])) (.user 201) == [2]
#guard (entry ((after d1).delete (.user 201) #[])).isNone

-- clearHistoryKeepsTheTop
def c0 := after ((after (w0.receive (.user 201) none)).receive (.user 201) none)
def c1 := c0.clearHistory (.user 201)
#guard entry c1 == some { pts := 5, ptsCount := 2, event := .delete (.user 201) #[1, 2] }
#guard ids (after c1) (.user 201) == [] && (after c1).clearedTop (.user 201) == some { id := 2, date := B + 2 }
#guard ((after ((after c1).receive (.user 201) none)).clearedTop (.user 201)).isNone
#guard (entry ((after c1).clearHistory (.user 201))).isNone && (entry (w0.clearHistory (.channel 301))).isNone

-- outsideTheShape
#guard (entry (w0.receive .selfUser none)).isNone && (entry (w0.receive (.user 999) none)).isNone
#guard (after (w0.receive (.user 999) none)).summary == w0.summary

-- deliveredRises
#guard (channel ((w0.noteDelivered 301 5).noteDelivered 301 3) 301).map (·.delivered) == some 5

-- orderKeys
#guard (Peer.user 201).orderKey == 201 && (Peer.chat 801).orderKey == 4294968097 &&
  (Peer.channel 301).orderKey == 8589934893 && Peer.selfUser.orderKey == 1000

end Model.Tests.ServerTests
