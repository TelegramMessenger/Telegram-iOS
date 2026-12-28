mod common;
use serde_json::{json, Value};

struct Script {
    input: String,
    rows: Vec<Value>,
    host: bool,
    wall: u64,
    up: u64,
    connected: u64,
    started: bool,
    launch_hold: bool,
    before: Vec<&'static str>,
    kept: u32,
    generation: u32,
    in_chain: bool,
    page: Vec<u32>,
    hole: bool,
    phase: &'static str,
    committed: bool,
    active: Option<u32>,
    next: u32,
    visible: Vec<u32>,
    visible_hole: bool,
    timers: Vec<(u32, u64)>,
    hold_start: u64,
    account: u32,
}

impl Script {
    fn new(host: bool) -> Self {
        Self {
            input: if host { "host" } else { "core" }.to_string(),
            rows: vec![],
            host,
            wall: 1000,
            up: 100,
            connected: 20,
            started: false,
            launch_hold: false,
            before: vec![],
            kept: 0,
            generation: 0,
            in_chain: false,
            page: vec![],
            hole: false,
            phase: "catching",
            committed: false,
            active: None,
            next: 0,
            visible: vec![],
            visible_hole: false,
            timers: vec![],
            hold_start: 0,
            account: 0,
        }
    }

    fn row(&mut self, op: &str, fx: &[&str], queue: &[&str], head: &str) {
        self.at(op, [self.wall, self.up, self.connected], fx, queue, head);
    }

    fn at(
        &mut self,
        op: &str,
        [wall, up, connected]: [u64; 3],
        fx: &[&str],
        queue: &[&str],
        head: &str,
    ) {
        self.input
            .push_str(&format!(",{wall}:{up}:{connected}:{op}"));
        self.wall = wall;
        self.up = self.up.max(up);
        self.connected = self.connected.max(connected);
        let probe = if self.host {
            json!([
                self.active.is_some() || self.launch_hold,
                self.phase,
                head == "-",
                self.kept,
                0,
                self.started,
                self.page
            ])
        } else {
            Value::Null
        };
        let timers: Vec<_> = self
            .timers
            .iter()
            .map(|(token, due)| {
                json!([
                    "SyncCore.One.Domain.priority",
                    token,
                    "SyncCore.One.ClockKind.connected",
                    due,
                    null,
                    token
                ])
            })
            .collect();
        let wake = self.timers.first().map(|x| x.1);
        self.rows.push(json!([
            [self.wall, self.up, self.connected],
            fx,
            queue,
            head,
            self.before,
            self.started,
            self.launch_hold,
            [self.generation, self.in_chain, self.page, self.hole],
            [
                self.phase,
                self.committed,
                self.active.is_some(),
                self.active,
                self.next,
                self.visible,
                self.visible_hole,
                []
            ],
            timers,
            self.next,
            self.hold_start,
            [null, wake],
            self.account,
            probe
        ]));
    }

    fn launch(&mut self) {
        self.launch_hold = true;
        self.row(
            "launch",
            &["more", "more"],
            &["start", "launch"],
            "priority",
        );
        self.hold_start = 20;
        self.timers.push((0, 120));
        self.active = Some(0);
        self.next = 1;
        self.row(
            "run",
            &["hold", "more", "wake/-/120"],
            &["launch"],
            "launch",
        );
        self.generation = 1;
        self.in_chain = true;
        self.account = 1;
        if self.page.is_empty() {
            self.row("run", &["chain", "read/-", "poll/0"], &[], "-");
        } else {
            self.row("run", &["chain", "poll/0"], &[], "-");
        }
    }

    fn pending_restart(wall: u64) -> Self {
        let mut s = Self::new(false);
        s.started = true;
        s.row("start:1", &[], &[], "-");
        s.page = vec![41];
        s.row("page:41:0", &["more"], &["page/41/false"], "priority");
        s.visible = vec![41];
        s.row("run", &[], &[], "-");
        s.launch();
        s.row("poll:0", &["more"], &["poll/0"], "posted");
        s.account = 2;
        s.row("run", &["send/1/40"], &[], "-");
        s.row("answer:1", &["more"], &["answer/1"], "posted");
        s.account = 3;
        s.row("run", &["commit/2"], &[], "-");
        s.row("commit:2", &["more"], &["commit/2"], "posted");
        s.account = 4;
        s.in_chain = false;
        s.row("run", &["end/3/0", "ended/3/false", "read/1"], &[], "-");
        s.at("wake", [wall, 100, 20], &[], &[], "-");
        s.row("ack:3", &["more"], &["ack/3"], "posted");
        s.phase = "idle";
        s.active = None;
        s.committed = true;
        s.launch_hold = false;
        s.row(
            "run",
            &["idle", "release/false", "released/false", "accountIdle"],
            &[],
            "-",
        );
        s.at("restart", [1000, 100, 40], &["more"], &["launch"], "posted");
        s
    }

    fn new_chain(&mut self) {
        let s = self;
        s.phase = "catching";
        s.committed = false;
        s.in_chain = true;
        s.generation = 2;
        s.account = 5;
        s.hold_start = 40;
        s.next = 2;
        s.active = Some(1);
        s.timers.push((1, 140));
    }

    fn restart(wall: u64) -> Self {
        let mut s = Self::pending_restart(wall);
        s.new_chain();
        s.row(
            "run",
            &["chain", "catching", "hold", "accountCatching", "poll/4"],
            &[],
            "-",
        );
        s.at("end:1", [wall, 100, 40], &[], &[], "-");
        s.at("end:3", [wall, 999999, 40], &[], &[], "-");
        s.at("wake", [wall, 99, 39], &[], &[], "-");
        s.at("wake", [wall, 999999, 119], &[], &[], "-");
        s
    }
}

fn check(scripts: Vec<Script>) {
    let commands: Vec<_> = scripts.iter().map(|s| s.input.as_str()).collect();
    let actual = common::run("Clockpage", &commands);
    for (s, raw) in scripts.iter().zip(actual) {
        let rows: Vec<Value> = serde_json::from_str(&raw).unwrap();
        assert_eq!(rows.len(), s.rows.len());
        for (i, (row, expected)) in rows.iter().zip(&s.rows).enumerate() {
            assert_eq!(row, expected, "step {i} of {}", s.input);
        }
    }
}

const WALL: [u64; 5] = [1000, 0, 999, 1001, 4_294_967_297];

#[test]
fn restarted_chain_ignores_old_page_and_cap_then_orders_live_completion_at_deadline() {
    let mut cases = vec![];
    for wall in WALL {
        for cap_first in [false, true] {
            let mut s = Script::restart(wall);
            s.timers.remove(0);
            s.at(
                "end:1",
                [wall, 999999, 120],
                &["more", "wake/-/140"],
                &["cap/0"],
                "cap/0",
            );
            s.row("run", &[], &[], "-");
            s.at("end:1", [wall, 999999, 139], &[], &[], "-");
            s.timers.clear();
            if cap_first {
                s.at(
                    "wake",
                    [wall, 999999, 140],
                    &["more", "wake/-/-"],
                    &["cap/1"],
                    "cap/1",
                );
                s.row("end:2", &["more"], &["cap/1", "end"], "cap/1");
                s.active = None;
                s.row(
                    "run",
                    &["release/true", "released/true", "more"],
                    &["end"],
                    "priority",
                );
                s.phase = "current";
                s.committed = true;
                s.row("run", &["current"], &[], "-");
            } else {
                s.at(
                    "end:2",
                    [wall, 999999, 140],
                    &["more", "more", "wake/-/-"],
                    &["end", "cap/1"],
                    "priority",
                );
                s.phase = "current";
                s.committed = true;
                s.active = None;
                s.row(
                    "run",
                    &["current", "release/false", "released/false", "more"],
                    &["cap/1"],
                    "cap/1",
                );
                s.row("run", &[], &[], "-");
            }
            s.at("end:1", [1000, 100, 20], &[], &[], "-");
            cases.push(s);
        }
    }
    check(cases)
}

#[test]
fn live_page_precedes_both_overdue_caps_on_one_connected_jump() {
    let mut cases = vec![];
    for wall in WALL {
        for connected in [140, 141, 4_294_967_298] {
            let mut s = Script::restart(wall);
            s.timers.clear();
            s.at(
                "end:2",
                [wall, 999999, connected],
                &["more", "more", "more", "wake/-/-"],
                &["end", "cap/0", "cap/1"],
                "priority",
            );
            s.committed = true;
            s.phase = "current";
            s.active = None;
            s.row(
                "run",
                &["current", "release/false", "released/false", "more"],
                &["cap/0", "cap/1"],
                "cap/0",
            );
            s.row("run", &["more"], &["cap/1"], "cap/1");
            s.row("run", &[], &[], "-");
            cases.push(s);
        }
    }
    check(cases)
}

#[test]
fn host_page_replacement_and_prestart_reset_survive_wall_jumps() {
    let mut cases = vec![];
    for wall in WALL {
        for hole in [false, true] {
            let mut s = Script::new(true);
            s.launch();
            s.before.push("owed/43");
            s.row("owed:43", &["stored"], &[], "-");
            s.at("start:0", [wall, 100, 20], &[], &[], "-");
            s.page = vec![41];
            s.hole = !hole;
            let first = if hole {
                "page/41/false"
            } else {
                "page/41/true"
            };
            let latest = if hole {
                "page/42/true"
            } else {
                "page/42/false"
            };
            s.row(
                if hole { "page:41:0" } else { "page:41:1" },
                &["more"],
                &[first],
                "priority",
            );
            s.at("wake", [1000, 100, 20], &[], &[first], "priority");
            s.page = vec![42];
            s.hole = hole;
            s.at(
                if hole { "page:42:1" } else { "page:42:0" },
                [wall, 100, 20],
                &["more"],
                &[first, latest],
                "priority",
            );
            s.started = true;
            s.row("start:1", &["more"], &[first, latest], "priority");
            s.visible = vec![42];
            s.visible_hole = hole;
            s.at("run", [wall, 200000, 20], &["more"], &[latest], "priority");
            s.row("run", &["more"], &[], "channels");
            s.kept = 1;
            s.before.clear();
            s.row("run", &[], &[], "-");
            s.at("end:0", [wall, 200000, 119], &[], &[], "-");
            s.row("end:1", &["more"], &["end"], "priority");
            s.committed = true;
            if hole {
                s.row("run", &[], &[], "-");
            } else {
                s.active = None;
                s.kept = 0;
                s.launch_hold = false;
                s.phase = "current";
                s.row(
                    "run",
                    &["current", "release/false", "channel/0/43", "released/false"],
                    &[],
                    "-",
                );
            }
            s.timers.clear();
            s.at(
                "wake",
                [wall, 200000, 120],
                &["more", "wake/-/-"],
                &["cap/0"],
                "cap/0",
            );
            if hole {
                s.active = None;
                s.launch_hold = false;
                s.kept = 0;
                s.row(
                    "run",
                    &["release/true", "channel/0/43", "released/true"],
                    &[],
                    "-",
                );
                s.hole = false;
                s.row("page:42:0", &["more"], &["page/42/false"], "priority");
                s.visible_hole = false;
                s.phase = "current";
                s.row("run", &["current"], &[], "-");
            } else {
                s.row("run", &[], &[], "-");
            }
            cases.push(s);
        }
    }
    check(cases)
}

#[test]
fn stale_delivery_updates_the_untagged_page_but_only_the_live_marker_commits() {
    let mut cases = vec![];
    for wall in WALL {
        for early in [true, false] {
            let mut s = Script::restart(wall);
            s.page = vec![42];
            s.hole = true;
            s.row("page:42:1", &["more"], &["page/42/true"], "priority");
            s.visible = vec![42];
            s.visible_hole = true;
            s.row("run", &[], &[], "-");
            if !early {
                s.row("end:2", &["more"], &["end"], "priority");
                s.committed = true;
                s.row("run", &[], &[], "-");
            }
            s.page = vec![41];
            s.hole = false;
            s.at(
                "page:41:0",
                [1000, 999999, 119],
                &["more"],
                &["page/41/false"],
                "priority",
            );
            s.visible = vec![41];
            s.visible_hole = false;
            if early {
                s.row("run", &[], &[], "-");
                s.at("end:1", [wall, 999999, 119], &[], &[], "-");
                s.row("end:2", &["more"], &["end"], "priority");
                s.committed = true;
            }
            s.phase = "current";
            s.active = None;
            s.row(
                "run",
                &["current", "release/false", "released/false"],
                &[],
                "-",
            );
            s.at("end:1", [wall, 999999, 119], &[], &[], "-");
            cases.push(s);
        }
    }
    check(cases)
}

#[test]
fn a_marker_accepted_before_the_restart_runs_is_already_untagged_in_the_queue() {
    let mut cases = vec![];
    for wall in WALL {
        let mut s = Script::pending_restart(wall);
        s.at(
            "end:1",
            [wall, 100, 40],
            &["more"],
            &["launch", "end"],
            "posted",
        );
        s.new_chain();
        s.row(
            "run",
            &[
                "chain",
                "catching",
                "hold",
                "accountCatching",
                "poll/4",
                "more",
            ],
            &["end"],
            "priority",
        );
        s.phase = "current";
        s.active = None;
        s.committed = true;
        s.row(
            "run",
            &["current", "release/false", "released/false"],
            &[],
            "-",
        );
        s.row("end:1", &[], &[], "-");
        cases.push(s);
    }
    check(cases)
}
