mod common;

use serde_json::{json, Value};

const CAP: u64 = 50;
const CAP_TIMER: (&str, u64, &str, u64, Option<u64>, u64) =
    ("priority", 0, "connected", 57, None, 0);
const DRAFT_TIMER: (&str, u64, &str, u64, Option<u64>, u64) = ("outbox", 0, "up", 2100, None, 1);

struct Step {
    input: &'static str,
    up: u64,
    connected: u64,
    expected: Value,
}

struct Scenario {
    steps: Vec<Step>,
    state: Value,
    up: u64,
    connected: u64,
}

impl Scenario {
    fn new() -> Self {
        Self {
            steps: vec![],
            state: json!({
                "head": "-", "inbox": [], "early": [], "paced": [],
                "started": false, "launchHold": false, "held": false, "connected": false,
                "refreshLaunched": false, "page": [], "pagePending": [], "generation": 0,
                "priority": {
                    "phase": "catchingUp", "held": false, "committed": false,
                    "known": false, "hole": false, "page": [], "pending": [],
                    "cap": null, "nextToken": 0
                },
                "channels": [], "channelNextToken": 0, "owed": [],
                "kept": {
                    "reads": [], "history": [], "validations": [], "refs": [],
                    "outbox": [], "waiting": []
                },
                "domainCounts": [[0,0,0,0], [0,0,0,0], [0,0,0,0]],
                "outbox": {"wanted": [], "waiting": [], "running": [], "nextToken": 0},
                "timers": [], "timerSeq": 0, "holdStart": 0, "lastWake": [null, null],
                "delayOf": []
            }),
            up: 100,
            connected: 7,
        }
    }

    fn at(&mut self, up: u64, connected: u64) {
        self.up = up;
        self.connected = connected;
    }

    fn step(&mut self, input: &'static str, effects: &[&str]) {
        let mut expected = self.state.clone();
        expected["effects"] = json!(effects);
        self.steps.push(Step {
            input,
            up: self.up,
            connected: self.connected,
            expected,
        });
    }

    fn inbox(&mut self, head: &str, inputs: &[&str]) {
        self.state["head"] = json!(head);
        self.state["inbox"] = json!(inputs);
    }

    fn verify(self) {
        let orderings = [
            ("fixed", 12000, 12000),
            ("forward then back", 9000000, 2),
            ("back then forward", 2, 9000000),
        ];
        let wall = |index, first, second| match index {
            0..=3 => 12000,
            _ if index % 2 == 0 => first,
            _ => second,
        };
        let arguments = orderings.map(|(_, first, second)| {
            let mut inputs = vec![CAP.to_string()];
            inputs.extend(self.steps.iter().enumerate().map(|(index, step)| {
                format!(
                    "{}:{}:{}:{}",
                    wall(index, first, second),
                    step.up,
                    step.connected,
                    step.input
                )
            }));
            inputs.join(";")
        });
        let inputs = arguments.each_ref().map(String::as_str);
        let lines = common::run("Clockhold", &inputs);
        for ((ordering, first, second), line) in orderings.into_iter().zip(lines) {
            let actual: Vec<Value> = serde_json::from_str(&line).expect("Clockhold frames");
            assert_eq!(actual.len(), self.steps.len(), "{ordering}");
            for (index, (actual, step)) in actual.into_iter().zip(&self.steps).enumerate() {
                let mut expected = step.expected.clone();
                expected["clock"] = json!([wall(index, first, second), step.up, step.connected]);
                let context = format!("{ordering}, step {index}, {}", step.input);
                let actual = actual.as_object().expect("Clockhold frame");
                let expected = expected.as_object().unwrap();
                assert_eq!(actual.len(), expected.len(), "{context}");
                for (key, value) in expected {
                    assert_eq!(actual.get(key), Some(value), "{context}, {key}");
                }
            }
        }
    }
}

fn with_pending_resets() -> Scenario {
    let mut s = Scenario::new();
    s.state["started"] = json!(true);
    s.step("stored", &[]);
    s.step("enable", &[]);
    s.state["held"] = json!(true);
    s.state["launchHold"] = json!(true);
    s.state["refreshLaunched"] = json!(true);
    s.inbox("made/priority", &["begin@-", "launch@-"]);
    s.step("launch", &["more", "more", "refreshLaunched/true"]);
    s.state["priority"]["held"] = json!(true);
    s.state["priority"]["cap"] = json!(0);
    s.state["priority"]["nextToken"] = json!(1);
    s.state["timers"] = json!([CAP_TIMER]);
    s.state["timerSeq"] = json!(1);
    s.state["holdStart"] = json!(7);
    s.state["lastWake"] = json!([null, 57]);
    s.inbox("launch", &["launch@-"]);
    s.step(
        "run",
        &["hold/background", "refreshHeld/true", "more", "wake/-/57"],
    );
    s.state["generation"] = json!(1);
    s.inbox("-", &[]);
    s.step("run", &["chain", "firstPage/-", "poll/0"]);

    s.state["page"] = json!([90]);
    s.inbox("made/priority", &["page/90/true/@-"]);
    s.step("page:90:1", &["more"]);
    s.state["priority"]["known"] = json!(true);
    s.state["priority"]["hole"] = json!(true);
    s.state["priority"]["page"] = json!([90]);
    s.inbox("-", &[]);
    s.step("run", &[]);

    s.state["owed"] = json!([41, 27, 65]);
    s.inbox("made/channels", &["reset/41,27,65/false@-"]);
    s.step("owed:41,27,65", &["more"]);
    s.state["kept"]["reads"] = json!(["read/0/41", "read/1/27", "read/2/65"]);
    s.state["channels"] = json!([
        [65, "read/2/true", null, false, false],
        [27, "read/1/true", null, false, false],
        [41, "read/0/true", null, false, false]
    ]);
    s.state["channelNextToken"] = json!(3);
    s.inbox("-", &[]);
    s.step("run", &[]);
    s
}

fn show_channel_27(s: &mut Scenario) {
    s.state["page"] = json!([27]);
    s.state["pagePending"] = json!([27]);
    s.inbox("made/priority", &["page/27/true/27@-"]);
    s.step("page:27:1", &["more"]);
    s.state["priority"]["page"] = json!([27]);
    s.state["priority"]["pending"] = json!([27]);
    s.state["kept"]["reads"] = json!(["read/0/41", "read/2/65"]);
    s.inbox("-", &[]);
    s.step("run", &["read/1/27"]);
}

#[test]
fn one_page_hands_back_only_newly_visible_reset_reads_during_wall_jumps() {
    let mut s = with_pending_resets();
    s.at(5000, 56);
    show_channel_27(&mut s);

    s.state["page"] = json!([65, 27]);
    s.state["pagePending"] = json!([65, 27]);
    s.inbox("made/priority", &["page/65,27/true/65,27@-"]);
    s.step("page:27,65:1", &["more"]);
    s.state["priority"]["page"] = json!([65, 27]);
    s.state["priority"]["pending"] = json!([65, 27]);
    s.state["kept"]["reads"] = json!(["read/0/41"]);
    s.inbox("-", &[]);
    s.step("run", &["read/2/65"]);

    s.state["page"] = json!([90]);
    s.state["pagePending"] = json!([]);
    s.inbox("made/priority", &["page/90/true/@-"]);
    s.step("page:90:1", &["more"]);
    s.state["priority"]["page"] = json!([90]);
    s.state["priority"]["pending"] = json!([]);
    s.inbox("-", &[]);
    s.step("run", &[]);
    s.step("owed:27,65,41", &[]);
    s.step("wake", &[]);
    s.verify();
}

fn with_held_domains_and_uptime_timer() -> Scenario {
    let mut s = with_pending_resets();
    show_channel_27(&mut s);
    s.inbox("made/priority", &["end@-"]);
    s.step("end:1", &["more"]);
    s.state["priority"]["committed"] = json!(true);
    s.inbox("-", &[]);
    s.step("run", &[]);

    s.state["kept"]["history"] = json!(["preload/71/-/0/19/25/60"]);
    s.step("history:71:71:19:25:60", &[]);
    s.state["kept"]["history"] = json!(["preload/71/-/0/19/25/60", "preload/12/-/0/9/3/40"]);
    s.step("history:72:12:9:3:40", &[]);
    s.state["kept"]["validations"] = json!(["72/6"]);
    s.step("validate:73:72:6:4", &[]);
    s.state["kept"]["validations"] = json!(["72/6", "10/3"]);
    s.step("validate:74:10:3:5", &[]);
    s.state["kept"]["validations"] = json!(["72/6", "10/3", "10/-"]);
    s.step("validate:75:10:-:9", &[]);

    s.state["kept"]["refs"] = json!(["story/12"]);
    s.inbox("post/76", &["ref/story/12/90/false@76"]);
    s.step("ref:76:story:12:90", &["more"]);
    s.state["kept"]["refs"] = json!(["story/12", "reply/72"]);
    s.inbox(
        "post/76",
        &["ref/story/12/90/false@76", "ref/reply/72/80/false@77"],
    );
    s.step("ref:77:reply:72:80", &["more"]);
    s.inbox("post/77", &["ref/reply/72/80/false@77"]);
    s.step("run", &["more"]);
    s.inbox("-", &[]);
    s.step("run", &[]);

    s.state["kept"]["outbox"] = json!(["drafts/70/-/3/4/true"]);
    s.step("draft:78:70:-:3:4:1", &[]);
    s.state["kept"]["outbox"] = json!(["drafts/70/-/3/4/true", "drafts/11/8/1/1/true"]);
    s.step("draft:79:11:8:1:1:1", &[]);
    s.inbox("post/80", &["add/drafts/99/6/7/9/false@80"]);
    s.step("draft:80:99:6:7:9:0", &["more"]);
    s.inbox("-", &[]);
    s.state["outbox"] = json!({
        "wanted": ["drafts/99/6/7/9"], "waiting": [["drafts/99/6", 0, 0]],
        "running": [], "nextToken": 1
    });
    s.state["timers"] = json!([CAP_TIMER, DRAFT_TIMER]);
    s.state["timerSeq"] = json!(2);
    s.state["delayOf"] = json!(["drafts/99/6/0"]);
    s.state["lastWake"] = json!([2100, 57]);
    s.step("run", &["wake/2100/57"]);

    s.state["connected"] = json!(true);
    s.step("connected:1", &[]);
    s.at(2099, 56);
    s.step("wake", &[]);
    s
}

fn run_draft_timer(s: &mut Scenario) {
    s.inbox("-", &[]);
    s.state["outbox"] = json!({
        "wanted": [], "waiting": [["drafts/99/6", null, 0]],
        "running": [["drafts/99/6/7/9", 1, 1, 0, "request"]], "nextToken": 2
    });
    s.step("run", &["send/1/drafts/99/6/7/9"]);
}

fn run_cap(s: &mut Scenario) {
    s.inbox("-", &[]);
    s.state["held"] = json!(false);
    s.state["launchHold"] = json!(false);
    s.state["priority"]["held"] = json!(false);
    s.state["priority"]["cap"] = Value::Null;
    s.state["kept"] = json!({
        "reads": [], "history": [], "validations": [], "refs": [], "outbox": [], "waiting": []
    });
    s.step(
        "run",
        &[
            "release/background/true",
            "read/0/41",
            "read/2/65",
            "offer/history/preload/71/-/0/19/25/60",
            "offer/history/preload/12/-/0/9/3/40",
            "offer/validate/10/-",
            "offer/validate/10/3",
            "offer/validate/72/6",
            "offer/ref/reply/72",
            "offer/ref/story/12",
            "offer/outbox/drafts/70/-/3/4/true",
            "offer/outbox/drafts/11/8/1/1/true",
            "refreshHeld/false",
            "released/true",
        ],
    );
}

#[test]
fn one_uptime_timer_fires_offline_while_the_connected_cap_keeps_all_domains_held() {
    let mut s = with_held_domains_and_uptime_timer();
    s.state["connected"] = json!(false);
    s.step("connected:0", &[]);
    s.at(2100, 56);
    s.inbox("post/81", &["timer/priority/9@81", "timer/outbox/0@-"]);
    s.state["timers"] = json!([CAP_TIMER]);
    s.state["delayOf"] = json!([]);
    s.state["lastWake"] = json!([null, 57]);
    s.step("cap:81:9", &["more", "more", "wake/-/57"]);
    s.inbox("fired/outbox/0", &["timer/outbox/0@-"]);
    s.step("run", &["more"]);
    run_draft_timer(&mut s);
    s.at(10000, 56);
    s.step("wake", &[]);

    s.at(10000, 57);
    s.state["connected"] = json!(true);
    s.inbox("fired/priority/0", &["timer/priority/0@-"]);
    s.state["timers"] = json!([]);
    s.state["lastWake"] = json!([null, null]);
    s.step("connected:1", &["more", "wake/-/-"]);
    run_cap(&mut s);
    s.step("wake", &[]);
    s.verify();
}

#[test]
fn one_connected_cap_releases_all_domains_before_uptime_and_ignores_a_duplicate() {
    let mut s = with_held_domains_and_uptime_timer();
    s.at(2099, 57);
    s.inbox("post/81", &["timer/priority/9@81", "timer/priority/0@-"]);
    s.state["timers"] = json!([DRAFT_TIMER]);
    s.state["lastWake"] = json!([2100, null]);
    s.step("cap:81:9", &["more", "more", "wake/2100/-"]);
    s.inbox("fired/priority/0", &["timer/priority/0@-"]);
    s.step("run", &["more"]);
    run_cap(&mut s);
    s.inbox("post/82", &["timer/priority/0@82"]);
    s.step("cap:82:0", &["more"]);
    s.inbox("-", &[]);
    s.step("run", &[]);

    s.at(2100, 57);
    s.inbox("fired/outbox/0", &["timer/outbox/0@-"]);
    s.state["timers"] = json!([]);
    s.state["delayOf"] = json!([]);
    s.state["lastWake"] = json!([null, null]);
    s.step("wake", &["more", "wake/-/-"]);
    run_draft_timer(&mut s);
    s.step("wake", &[]);
    s.verify();
}
