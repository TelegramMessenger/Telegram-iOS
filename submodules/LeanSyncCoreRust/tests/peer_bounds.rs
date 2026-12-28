mod common;

const A: u32 = 7;
const B: u32 = 8;
const LIMIT: u32 = 73;
const CHANNELS: &str = "SyncCore.Channels";

#[derive(Default)]
struct History {
    events: Vec<String>,
    expected: Vec<String>,
}

impl History {
    fn check_all(prefix: &str, histories: &[Self]) {
        for batch in histories.chunks(24) {
            let inputs: Vec<_> = batch
                .iter()
                .map(|history| format!("{prefix};{}", history.events.join(";")))
                .collect();
            let args: Vec<_> = inputs.iter().map(String::as_str).collect();
            for ((input, history), actual) in inputs
                .iter()
                .zip(batch)
                .zip(common::run("PeerBounds", &args))
            {
                let frames: Vec<_> = actual.split('\t').collect();
                assert_eq!(frames.len(), history.events.len(), "{input}");
                for (index, (expected, actual)) in history.expected.iter().zip(frames).enumerate() {
                    let event = &history.events[index];
                    assert_eq!(actual, expected, "frame {index}, {event}, in {input}");
                }
            }
        }
    }
}

fn interleavings<T: Copy>(lanes: &[&[T]]) -> Vec<Vec<T>> {
    fn visit<T: Copy>(lanes: &[&[T]], path: &mut Vec<T>, result: &mut Vec<Vec<T>>) {
        if lanes.iter().all(|lane| lane.is_empty()) {
            result.push(path.clone());
            return;
        }
        for (index, lane) in lanes.iter().enumerate() {
            if let Some((&move_, tail)) = lane.split_first() {
                let mut next = lanes.to_vec();
                next[index] = tail;
                path.push(move_);
                visit(&next, path, result);
                path.pop();
            }
        }
    }
    let mut result = Vec::new();
    visit(lanes, &mut Vec::new(), &mut result);
    result
}

fn id(id: u32) -> String {
    format!("{{ id := {id} }}")
}

fn token(token: u32) -> String {
    format!("{{ n := {token} }}")
}

fn some(value: Option<String>) -> String {
    value.map_or_else(|| "none".into(), |value| format!("some {value}"))
}

fn position(pts: u32, invalidated: u32) -> String {
    format!("{{ pts := {pts}, invalidated := some {invalidated} }}")
}

fn difference(peer: u32, pts: u32) -> String {
    format!("{CHANNELS}.Request.difference {} {pts} {LIMIT}", id(peer))
}

fn effect(name: &str, arguments: impl std::fmt::Display) -> String {
    format!("{CHANNELS}.Effect.{name} {arguments}")
}

fn timer(number: u32, millis: u32) -> String {
    effect("startTimer", format_args!("{} {millis}", token(number)))
}

#[derive(Default)]
struct Row {
    stored: Option<String>,
    running: Option<String>,
    held_push: bool,
    want_reset: bool,
    watchers: u32,
    view_want: bool,
    view_only: bool,
    timeout: Option<u32>,
    view_timer: Option<u32>,
    excluded: bool,
}

impl Row {
    fn running(&mut self, case: &str, number: u32, fields: impl std::fmt::Display) {
        self.running = Some(format!(
            "({CHANNELS}.Running.{case} {} {fields})",
            token(number)
        ));
    }

    fn wire(&self) -> String {
        let (held, sources) = if self.held_push {
            ("#[{ span := some { last := 44, count := 1 }, kind := SyncCore.UpdateKind.other, content := 905 }]", "#[906]")
        } else {
            ("#[]", "#[]")
        };
        format!(
            "{{ stored := {}, running := {}, held := {held}, sources := {sources}, \
             wantPoll := false, wantReset := {}, reachable := true, watchers := {}, viewWant := {}, \
             viewOnly := {}, timeout := {}, viewTimer := {}, excluded := {} }}",
            some(self.stored.clone()), some(self.running.clone()), self.want_reset, self.watchers,
            self.view_want, self.view_only, self.timeout.unwrap_or(30),
            some(self.view_timer.map(token)), self.excluded,
        )
    }
}

#[derive(Default)]
struct Peers {
    rows: [Row; 2],
    order: Vec<u32>,
    asked: Vec<u32>,
    next: u32,
    history: History,
}

impl Peers {
    fn touch(&mut self, peer: u32) -> &mut Row {
        self.order.retain(|&previous| previous != peer);
        self.order.insert(0, peer);
        &mut self.rows[(peer - A) as usize]
    }

    fn wire(&self) -> String {
        let channels = self
            .order
            .iter()
            .map(|&peer| format!("({}, {})", id(peer), self.rows[(peer - A) as usize].wire()))
            .collect::<Vec<_>>()
            .join(", ");
        let asked = self
            .asked
            .iter()
            .copied()
            .map(id)
            .collect::<Vec<_>>()
            .join(", ");
        format!(
            "{{ policy := {{ limit := {LIMIT}, kind := {CHANNELS}.PolicyKind.mainApp }}, \
             channels := [{channels}], accountAsked := [{asked}], nextToken := {} }}",
            self.next,
        )
    }

    fn record(&mut self, event: impl Into<String>, effects: &[String]) {
        self.history.events.push(event.into());
        self.history.expected.push(format!(
            "{{ state := {}, effects := #[{}] }}",
            self.wire(),
            effects.join(", "),
        ));
    }

    fn start_read(&mut self, peer: u32, reset: bool) -> String {
        let number = self.next;
        self.next += 1;
        self.touch(peer).running("read", number, reset);
        effect("readState", format_args!("{} {}", token(number), id(peer)))
    }

    fn send(&mut self, peer: u32, stored: String, request: &str) -> String {
        let number = self.next;
        self.next += 1;
        let row = self.touch(peer);
        row.running(
            "request",
            number,
            format_args!("({request}) (some {stored}) 0"),
        );
        row.stored = Some(stored);
        effect("send", format_args!("{} ({request})", token(number)))
    }

    fn seeded() -> Self {
        let mut peers = Self::default();
        let a = peers.touch(A);
        a.watchers = 1;
        a.view_timer = Some(0);
        peers.next = 1;
        peers.record("watch:7", &[timer(0, 1000)]);
        let read = peers.start_read(A, false);
        peers.record("open:7", &[read]);
        let send = peers.send(A, position(40, 11), &difference(A, 40));
        peers.record("read:1:40:11", &[send]);
        peers.touch(A).held_push = true;
        peers.record("push:7:48:15:44:1:905:906", &[]);

        let b = peers.touch(B);
        b.watchers = 1;
        b.view_timer = Some(3);
        peers.next = 4;
        peers.record("watch:8", &[timer(3, 1000)]);
        let b = peers.touch(B);
        b.view_timer = None;
        b.view_only = true;
        let read = peers.start_read(B, false);
        peers.record("timer:3", &[read]);
        let send = peers.send(B, position(60, 13), &difference(B, 60));
        peers.record("read:4:60:13", &[send]);

        peers.asked = vec![A, B];
        peers.touch(A).want_reset = true;
        peers.touch(B).want_reset = true;
        peers.record("reset:7,7,8", &[]);
        peers
    }

    fn complete_reset(&mut self, reset_read: u32) {
        let reply = self.next;
        let send = self.send(
            B,
            position(60, 13),
            &format!("{CHANNELS}.Request.dialog {}", id(B)),
        );
        self.record(format!("read:{reset_read}:60:13"), &[send]);

        let commit = self.next;
        self.next += 1;
        let planned = position(84, 84);
        self.touch(B).running(
            "commit",
            commit,
            format_args!("{planned} ({CHANNELS}.After.reset)"),
        );
        let plan = format!(
            "{{ origin := {CHANNELS}.PlanOrigin.reset, channel := {}, guard := some {}, \
             sources := #[908], messages := #[{{ key := {{ peer := SyncCore.PeerId.channel {}, id := 19 }}, \
             date := 210, editDate := some 215, content := 907 }}], updates := #[], \
             hole := some (some 19), state := {planned} }}", id(B), position(60, 13), id(B),
        );
        self.record(
            format!("dialog:{reply}:8:84:19:210:215:907:908"),
            &[effect("commit", format_args!("{} {plan}", token(commit)))],
        );

        let view_timer = self.next;
        self.next += 1;
        let b = self.touch(B);
        b.running = None;
        b.stored = Some(planned);
        b.view_timer = Some(view_timer);
        self.asked.clear();
        self.record(
            format!("applied:{commit}"),
            &[
                format!("{CHANNELS}.Effect.resetsSettled"),
                timer(view_timer, 7000),
            ],
        );
        self.record(format!("applied:{commit}"), &[]);
        self.record(format!("stale:5:8:60:{LIMIT}:1:999"), &[]);
        self.record("timer:0", &[]);
    }
}

#[derive(Clone, Copy)]
enum Move {
    Leave,
    Rewatch,
    Private,
    Sight,
    ViewTimer,
    EqualDifference,
}

#[test]
fn watcher_churn_and_exclusion_interleave_with_two_peer_reset() {
    use Move::*;
    let schedules = interleavings(&[
        &[Leave, Rewatch],
        &[Private, Sight],
        &[ViewTimer],
        &[EqualDifference],
    ]);
    assert_eq!(schedules.len(), 180);
    let histories: Vec<_> = schedules
        .into_iter()
        .map(|schedule| {
            let mut peers = Peers::seeded();
            let mut reset_read = None;
            for event in schedule {
                match event {
                    Leave => {
                        let a = peers.touch(A);
                        a.watchers = 0;
                        a.view_timer = None;
                        a.view_want = false;
                        peers.record("unwatch:7", &[]);
                    }
                    Rewatch => {
                        peers.touch(A).watchers = 1;
                        peers.record("watch:7", &[]);
                    }
                    Private => {
                        let a = peers.touch(A);
                        a.running = None;
                        a.excluded = true;
                        a.view_timer = None;
                        a.held_push = false;
                        a.want_reset = false;
                        peers.asked = vec![B];
                        peers.record(format!("private:2:7:40:{LIMIT}"), &[]);
                    }
                    Sight => {
                        let a = peers.touch(A);
                        a.excluded = false;
                        a.view_want = false;
                        let read = peers.start_read(A, false);
                        peers.record("sight:7", &[read]);
                    }
                    ViewTimer => {
                        if peers.rows[0].view_timer == Some(0) {
                            let a = peers.touch(A);
                            a.view_timer = None;
                            a.view_want = true;
                        }
                        peers.record("timer:0", &[]);
                    }
                    EqualDifference => {
                        reset_read = Some(peers.next);
                        let b = peers.touch(B);
                        b.timeout = Some(7);
                        b.want_reset = false;
                        b.view_only = false;
                        let read = peers.start_read(B, true);
                        peers.record(format!("stale:5:8:60:{LIMIT}:7:909"), &[read]);
                    }
                }
            }
            peers.complete_reset(reset_read.expect("the equal difference starts B's reset"));
            peers.history
        })
        .collect();
    History::check_all(&LIMIT.to_string(), &histories);
}

const ACCOUNT: &str = "SyncCore.Account";
const GAP: u32 = 381;
const BEFORE: &str = "{ pts := 20, qts := 3, date := 25, seq := 9 }";
const AFTER: &str = "{ pts := 20, qts := 3, date := 28, seq := 10 }";

#[derive(Default)]
struct Coordinator<'a> {
    peers: Peers,
    unaffected: (&'a str, &'a str),
    stored: Option<&'static str>,
    queue: String,
    next: u32,
    idle: bool,
    resets: Option<&'static str>,
    history: History,
}

impl<'a> Coordinator<'a> {
    fn record(&mut self, input: &str, effects: &[&str]) {
        let status = if self.idle { "idle" } else { "catchingUp" };
        let stored = some(self.stored.map(str::to_owned));
        let resets = self.resets.unwrap_or("none");
        let account = format!(
            "{{ policy := {{ gapWaitMillis := {GAP}, kind := {ACCOUNT}.PolicyKind.mainApp }}, \
             stored := {stored}, queue := [{}], status := SyncCore.SyncStatus.{status}, nextToken := {}, \
             resets := 0, channelResets := {ACCOUNT}.ChannelResets.{resets} }}",
            self.queue, self.next,
        );
        let state = self.wire(&account, status);
        let frame = std::iter::once(state.as_str())
            .chain(effects.iter().copied())
            .collect::<Vec<_>>()
            .join(" ^ ");
        self.history.events.push(input.into());
        self.history.expected.push(frame);
    }

    fn wire(&self, account: &str, status: &str) -> String {
        let (before_priority, after_priority) = self.unaffected;
        let channels = self.peers.wire();
        let generation = u32::from(self.next > 0);
        let in_chain = (1..=3).contains(&self.next);
        let held = generation == 1 && !self.idle;
        let timer = some(held.then(|| token(0)));
        let idle = self.idle;
        format!(
            "{{ config := {{ kind := {ACCOUNT}.PolicyKind.mainApp, gapWaitMillis := {GAP}, \
             channelLimit := {LIMIT}, capMillis := 10000, refreshScalePerMille := 1000 }}, \
             clock := {{ wall := 0, up := 0, connected := 0 }}, sync := {{ account := {account}, \
             channels := {channels}, {before_priority}, priority := {{ policy := {{ kind := \
             SyncCore.Priority.PolicyKind.mainApp, capMillis := 10000 }}, phase := SyncCore.Priority.Status.{status}, \
             committed := {idle}, known := false, firstPage := [], holeAbove := false, pending := [], \
             held := {held}, timer := {timer}, nextToken := {generation} }}, {after_priority} }}, \
             glue := {{ pending := [], launched := false, launchHold := false, accountCatchingUp := {}, \
             resumeHold := false, refreshEnabled := false, refreshLaunched := false, kept := {{ history := [], \
             readStates := [], refs := [], outbox := [], waitingForIdle := [], channelEffects := [] }}, \
             started := false, beforeStart := [], startReadAsked := false, askedOwed := [], paced := [], \
             page := {{ known := false, store := [], named := [], tops := [], channels := [], lastPending := [], \
             inChain := {in_chain}, generation := {generation}, holeAbove := false }}, timers := [], \
             timerSeq := 0, connectedNow := false, resumeUntil := none, holdStart := 0, delayOf := [], \
             lastWake := (none, none) }} }}", !idle,
        )
    }

    fn running(&mut self, op: &str, phase: impl std::fmt::Display) {
        self.queue =
            format!("{{ op := {ACCOUNT}.Op.{op}, running := some ({ACCOUNT}.Running.{phase}) }}");
        self.next += 1;
    }

    fn ready(unaffected: (&'a str, &'a str)) -> Self {
        let mut race = Self {
            unaffected,
            ..Self::default()
        };
        race.peers.asked = vec![A, B];
        let read_a = race.peers.start_read(A, true);
        let read_b = race.peers.start_read(B, true);
        race.record("reset:7,8,7", &[&read_a, &read_b]);
        let send_a = race.peers.send(
            A,
            position(40, 11),
            &format!("{CHANNELS}.Request.dialog {}", id(A)),
        );
        race.record("read:0:40:11", &[&send_a]);
        let send_b = race.peers.send(
            B,
            position(60, 13),
            &format!("{CHANNELS}.Request.dialog {}", id(B)),
        );
        race.record("read:1:60:13", &[&send_b]);

        race.running("fetchDifference #[]", "readInputs { n := 0 }");
        race.record(
            "launch",
            &[
                "chainStarted",
                "SyncCore.Priority.Effect.hold (SyncCore.Priority.Class.background)",
                "SyncCore.Priority.Effect.startTimer { n := 0 } 10000",
                "readFirstPage none",
                "SyncCore.Account.Effect.readPollInputs { n := 0 }",
            ],
        );
        let request = format!("{ACCOUNT}.Request.getDifference {BEFORE} (some 300)");
        race.stored = Some(BEFORE);
        race.running(
            "fetchDifference #[]",
            format_args!("request {{ n := 1 }} ({request}) 0"),
        );
        race.record(
            "poll:0:20:3:25:9:300",
            &[&format!("{ACCOUNT}.Effect.send {{ n := 1 }} ({request})")],
        );
        race.running(
            "fetchDifference #[]",
            format_args!(
                "commit {{ n := 2 }} ({ACCOUNT}.AfterCommit.difference false #[] {AFTER})",
            ),
        );
        race.record(
            "empty:1:28:10:901",
            &[&format!(
            "{ACCOUNT}.Effect.commit {{ n := 2 }} {{ origin := {ACCOUNT}.PlanOrigin.difference, \
             guard := SyncCore.StateGuard.state {BEFORE}, sources := #[901], merges := #[], \
             messages := #[], updates := #[], updatesDate := none, state := some {AFTER} }}",
        )],
        );
        race
    }

    fn finish_cycle(&mut self, effects: &mut Vec<&'static str>) {
        self.idle = true;
        self.resets = None;
        effects.extend([
            "SyncCore.Priority.Effect.status (SyncCore.Priority.Status.idle)",
            "SyncCore.Priority.Effect.release (SyncCore.Priority.Class.background) false",
            "released false",
            "SyncCore.Account.Effect.status (SyncCore.SyncStatus.idle)",
        ]);
    }
}

#[derive(Clone, Copy)]
enum RaceMove {
    Exclude(u32, &'static str),
    Commit,
    Acknowledge,
}

#[test]
fn account_chain_acknowledgment_can_race_two_peer_reset_completions() {
    use RaceMove::*;
    let prefix = format!("coordinator;{LIMIT};{GAP}");
    let initial = common::run("PeerBounds", &[&prefix]);
    let (_, other_machines) = initial[0]
        .split_once(", chatList := ")
        .expect("initial chat list");
    let (before_priority, rest) = other_machines
        .split_once(", priority := ")
        .expect("initial priority");
    let (_, rest) = rest.split_once(", refs := ").expect("initial refs");
    let (after_priority, _) = rest.split_once(" }, glue := ").expect("initial glue");
    let chat_list_through_outbox = format!("chatList := {before_priority}");
    let refs_through_refresh = format!("refs := {after_priority}");
    let schedules = interleavings(&[
        &[Exclude(A, "dialogPrivate:2:7")],
        &[Exclude(B, "dialogPrivate:3:8")],
        &[Commit, Acknowledge],
    ]);
    assert_eq!(schedules.len(), 12);
    let histories: Vec<_> = schedules
        .into_iter()
        .map(|schedule| {
            let mut race = Coordinator::ready((&chat_list_through_outbox, &refs_through_refresh));
            let mut taken = None;
            let mut acknowledged = false;
            for move_ in schedule {
                match move_ {
                    Exclude(peer, input) => {
                        let row = race.peers.touch(peer);
                        row.running = None;
                        row.excluded = true;
                        race.peers.asked.retain(|&id| id != peer);
                        let all_settled = race.peers.asked.is_empty();
                        race.record(
                            input,
                            if all_settled {
                                &["channelResetsEnded"]
                            } else {
                                &[]
                            },
                        );
                        if all_settled {
                            let mut effects = Vec::new();
                            if acknowledged {
                                race.finish_cycle(&mut effects);
                            } else if taken == Some(true) {
                                race.resets = Some("endedEarly none");
                            }
                            race.record("settled", &effects);
                        }
                    }
                    Commit => {
                        race.stored = Some(AFTER);
                        race.running("fetchDifference #[]", "endChain { n := 3 } #[902]");
                        let pending = !race.peers.asked.is_empty();
                        taken = Some(pending);
                        race.record(
                            "accountCommit:2:902",
                            &[
                                "SyncCore.Account.Effect.endChain { n := 3 } #[902]",
                                &format!("chainEnded {{ n := 3 }} {pending}"),
                                "readFirstPage some 1",
                            ],
                        );
                    }
                    Acknowledge => {
                        acknowledged = true;
                        let taken = taken.expect("the acknowledgment follows the account commit");
                        let mut effects = Vec::new();
                        if race.peers.asked.is_empty() {
                            race.finish_cycle(&mut effects);
                        } else {
                            race.resets = Some("awaiting");
                        }
                        race.running("dispatchEvents #[902]", "dispatch { n := 4 }");
                        effects.push("SyncCore.Account.Effect.dispatch { n := 4 } #[902]");
                        race.record(&format!("ack:3:{taken}"), &effects);
                    }
                }
            }
            race.queue.clear();
            race.record("dispatched:4", &[]);
            race.record("ack:3:true", &[]);
            race.record("settled", &[]);
            race.history
        })
        .collect();
    History::check_all(&prefix, &histories);
}
