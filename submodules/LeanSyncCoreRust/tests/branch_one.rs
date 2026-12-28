mod common;

use serde_json::{json, Value};
use std::collections::BTreeSet;

type Trace = Vec<Value>;

fn replay(schedules: &[String]) -> Vec<Trace> {
    let arguments: Vec<_> = schedules.iter().map(String::as_str).collect();
    common::run("Branchone", &arguments)
        .into_iter()
        .map(|line| serde_json::from_str(&line).expect("a JSON array of step observations"))
        .collect()
}

fn trace(schedule: &str) -> Trace {
    replay(&[schedule.to_owned()]).pop().unwrap()
}

#[track_caller]
fn attributes(frame: &Value, expected: Value) {
    for (key, value) in expected.as_object().unwrap() {
        assert_eq!(&frame[key], value, "field {key} in {frame}");
    }
}

#[track_caller]
fn effects(frame: &Value, expected: &[&str]) {
    assert_eq!(frame["effects"], json!(expected), "{frame}");
}

#[track_caller]
fn unchanged_state(before: &Value, after: &Value) {
    for (key, value) in before.as_object().unwrap() {
        if key != "effects" {
            assert_eq!(&after[key], value, "field {key} in {after}");
        }
    }
}

fn reset_read(token: u64, peer: u64) -> String {
    format!("Channels.Effect.readState {{ n := {token} }} {{ id := {peer} }}")
}

const HOLD: &str = "Priority.Effect.hold (Priority.Class.background)";
const CAP: &str = "Priority.Effect.release (Priority.Class.background) true";

#[test]
fn prestart_gate_orders_paced_commits_and_filters_only_obsolete_holes() {
    let retained = "chatWant/0/2000/0/1@17";
    let early_commit = "chatCommit/41@71";
    let fired = "timer/history/9@-";
    let late_commit = "accountCommit/39@72";
    let send = "ChatList.Effect.send { n := 0 } { folder := 0, index := { timestamp := 2000, messageId := 0, peer := 1 } }";
    let holes = ["-", "0.2000.0.1", "empty", "0.2000.0.2"];
    let cases = holes.map(|holes| {
        format!(
            concat!(
                "main;50;seedTimer:history:9:up:7:-;",
                "host:pageCommit:71:7.5.19.101,8.6.20.102:chatCommit:41;",
                "at:7:7:0:host:pageCommit:72:7.5.19.101,8.6.20.102:accountCommit:39;",
                "post:17:chatWant:0.2000.0.1;post:18:rawPage:7,8:1:7;run;",
                "host:stored:0:empty;host:stored:1:{};host:stored:1:empty;",
                "run;run;run;run;run"
            ),
            holes
        )
    });
    for (case, frames) in replay(&cases).iter().enumerate() {
        attributes(
            &frames[1],
            json!({
                "effects": ["readStored", "wake/7/-"], "asked": true, "started": false,
                "queue": [], "early": [early_commit], "paced": [], "head": "-"
            }),
        );
        attributes(
            &frames[2],
            json!({
                "effects": ["wake/-/-"], "queue": [], "early": [early_commit, fired],
                "paced": [late_commit], "head": "-", "timers": []
            }),
        );
        attributes(
            &frames[3],
            json!({
                "effects": [], "early": [early_commit, fired, retained], "head": "-"
            }),
        );
        attributes(
            &frames[4],
            json!({
                "effects": ["more"], "head": "post/18", "queue": ["page/[7, 8]/true/[7]@18"]
            }),
        );
        attributes(
            &frames[5],
            json!({
                "effects": [], "head": "-", "queue": [], "page": [],
                "priKnown": false, "priPage": [], "priHole": false, "priPending": [],
                "channelReads": [], "context": []
            }),
        );
        unchanged_state(&frames[5], &frames[6]);
        effects(&frames[6], &[]);
        let keeps_want = case < 2;
        let early = if keeps_want {
            vec![early_commit, fired, retained]
        } else {
            vec![early_commit, fired]
        };
        attributes(
            &frames[7],
            json!({
                "effects": ["more"], "started": true, "head": "post/71",
                "early": early, "paced": [late_commit]
            }),
        );
        unchanged_state(&frames[7], &frames[8]);
        effects(&frames[8], &[]);
        attributes(
            &frames[9],
            json!({"effects": ["more"], "head": "fired/history/9"}),
        );
        attributes(
            &frames[10],
            json!({
                "effects": ["more"], "head": if keeps_want { "post/17" } else { "post/72" }
            }),
        );
        if keeps_want {
            attributes(
                &frames[11],
                json!({
                    "effects": [send, "more"], "head": "post/72", "early": [], "paced": [late_commit]
                }),
            );
        }
        let drained = if keeps_want { 12 } else { 11 };
        attributes(
            &frames[drained],
            json!({
                "effects": [], "head": "-", "queue": [], "early": [], "paced": [],
                "context": [], "channelReads": []
            }),
        );
        for frame in &frames[drained + 1..] {
            unchanged_state(&frames[drained], frame);
            effects(frame, &[]);
        }
    }
}

#[test]
fn extension_ignores_page_and_refresh_signals_while_it_drains_resets_and_timer() {
    let frames = trace(concat!(
        "ext;20;host:enable;host:launch;host:enable;host:stored:1:-;",
        "host:named:9,8,9:1;host:named:8,10,8:0;host:owed:8,11,8;host:owed:11,8,12;",
        "host:owed:11,12;host:firstPage:12,9:1;host:pageEnd:0;",
        "seedTimer:history:6:up:3:-;at:4:3:0:host:pageEnd:0;run;run;run;run;run;run"
    ));
    effects(&frames[0], &[]);
    attributes(
        &frames[1],
        json!({"effects": ["more"], "queue": ["launch@-"], "head": "launch"}),
    );
    unchanged_state(&frames[1], &frames[2]);
    effects(&frames[2], &[]);
    let expected_queue = [
        "launch@-",
        "reset/[9, 8]/true@-",
        "reset/[8, 10, 8]/false@-",
        "reset/[8, 11]/false@-",
        "reset/[12]/false@-",
        "timer/history/6@-",
    ];
    for (i, frame) in frames[4..8].iter().enumerate() {
        attributes(
            frame,
            json!({"effects": ["more"], "queue": expected_queue[..i+2]}),
        );
    }
    attributes(
        &frames[7],
        json!({"owed": [8, 11, 12], "named": [], "context": []}),
    );
    for frame in &frames[8..11] {
        unchanged_state(&frames[7], frame);
        effects(frame, &[]);
    }
    attributes(
        &frames[12],
        json!({
            "effects": ["more"], "queue": expected_queue, "timers": [], "clock": [4, 3, 0],
            "refresh": false, "held": false, "priKnown": false, "page": [], "named": []
        }),
    );
    effects(
        &frames[13],
        &["Account.Effect.readPollInputs { n := 0 }", "more"],
    );
    effects(&frames[14], &[&reset_read(0, 9), &reset_read(1, 8), "more"]);
    effects(&frames[15], &[&reset_read(2, 10), "more"]);
    effects(&frames[16], &[&reset_read(3, 11), "more"]);
    effects(&frames[17], &[&reset_read(4, 12), "more"]);
    for (i, frame) in frames[13..19].iter().enumerate() {
        attributes(frame, json!({"queue": expected_queue[i+1..]}));
    }
    attributes(
        &frames[17],
        json!({"head": "fired/history/6", "context": [9, 8]}),
    );
    attributes(
        &frames[18],
        json!({
            "effects": [], "head": "-", "context": [9, 8], "outbox": [], "refresh": false, "held": false
        }),
    );
}

#[test]
fn resume_expiry_obeys_the_new_priority_hold_and_connected_clock() {
    let frames = trace(concat!(
        "main;20;host:stored:1:-;host:launch;host:enable;run;run;at:0:0:20:host:wake;run;",
        "at:7:0:25:host:foreground;at:8:0:30:post:31:begin;run;run;",
        "at:9:0:44:host:wake;at:8:0:45:host:connected:0;at:8:0:43:host:wake;run;",
        "at:8:0:50:host:wake;run"
    ));
    attributes(
        &frames[1],
        json!({
            "effects": ["more", "more"], "held": true, "queue": ["begin@-", "launch@-"]
        }),
    );
    attributes(
        &frames[2],
        json!({"effects": ["refreshLaunched/true"], "refresh": true}),
    );
    attributes(
        &frames[3],
        json!({
            "effects": [HOLD, "refreshHeld/true", "more", "wake/-/20"],
            "timers": [["priority", 0, 1, 20, null, 0]], "cap": 0, "head": "launch"
        }),
    );
    effects(
        &frames[4],
        &[
            "chainStarted",
            "readFirstPage/-",
            "Account.Effect.readPollInputs { n := 0 }",
        ],
    );
    attributes(
        &frames[5],
        json!({
            "effects": ["more", "wake/-/-"], "held": true, "head": "fired/priority/0", "timers": []
        }),
    );
    attributes(
        &frames[6],
        json!({
            "effects": [CAP, "refreshHeld/false", "released/true"], "held": false, "cap": null
        }),
    );
    attributes(
        &frames[7],
        json!({
            "effects": ["more", "wake/-/45"], "resume": 45, "resuming": true,
            "held": false, "queue": ["refreshHeld/true@-"]
        }),
    );
    attributes(
        &frames[8],
        json!({
            "effects": ["more"], "head": "made/refresh", "queue": ["refreshHeld/true@-", "begin@31"]
        }),
    );
    attributes(
        &frames[9],
        json!({"effects": ["more"], "head": "post/31", "resume": 45}),
    );
    attributes(
        &frames[10],
        json!({
            "effects": [HOLD, "refreshHeld/true"], "held": true, "resume": 45,
            "timers": [["priority", 1, 1, 50, null, 1]], "cap": 1
        }),
    );
    attributes(
        &frames[11],
        json!({
            "effects": [], "clock": [9, 0, 44], "resume": 45, "resuming": true, "queue": []
        }),
    );
    attributes(
        &frames[12],
        json!({
            "effects": ["more", "wake/-/50"], "clock": [8, 0, 45], "resume": null,
            "resuming": false, "connected": false, "held": true, "cap": 1,
            "queue": ["refreshHeld/true@-"], "timers": [["priority", 1, 1, 50, null, 1]]
        }),
    );
    unchanged_state(&frames[12], &frames[13]);
    effects(&frames[13], &[]);
    attributes(
        &frames[14],
        json!({"effects": [], "held": true, "queue": [], "head": "-"}),
    );
    attributes(
        &frames[15],
        json!({
            "effects": ["more", "wake/-/-"], "held": true, "head": "fired/priority/1", "timers": []
        }),
    );
    attributes(
        &frames[16],
        json!({
            "effects": [CAP, "refreshHeld/false", "released/true"], "held": false,
            "cap": null, "resume": null, "queue": [], "head": "-"
        }),
    );
}

#[test]
fn expiry_of_seeded_resume_before_refresh_launch_only_clears_deadline() {
    let frames = trace(concat!(
        "main;20;host:stored:1:-;seedResume:6;seedTimer:history:8:up:5:-;",
        "at:3:5:5:host:wake;at:1:4:6:run;run"
    ));
    attributes(
        &frames[3],
        json!({
            "effects": ["more", "wake/-/6"], "queue": ["timer/history/8@-"],
            "resume": 6, "resuming": true, "refresh": false, "timers": []
        }),
    );
    attributes(
        &frames[4],
        json!({
            "effects": ["wake/-/-"], "clock": [1, 5, 6], "queue": [],
            "resume": null, "resuming": false, "refresh": false, "head": "-"
        }),
    );
    unchanged_state(&frames[4], &frames[5]);
    effects(&frames[5], &[]);
}

#[test]
fn release_orders_history_then_validations_then_all_reference_kinds() {
    const KIND: [&str; 5] = ["reply", "message", "story", "topic", "emoji"];
    let reads = [
        (9, None),
        (3, Some(11)),
        (3, None),
        (3, Some(0)),
        (3, Some(4)),
        (1, Some(7)),
    ];
    let refs = [(4, 9), (2, 6), (1, 7), (0, 9), (3, 0), (1, 3), (2, 3)];
    let mut stimuli = Vec::new();
    for (peer, thread) in reads {
        let thread = thread.map_or("-".to_owned(), |number| number.to_string());
        stimuli.push(format!("read:validate:{peer}:{thread}:50"));
    }
    for (kind, peer) in refs {
        stimuli.push(format!("ref:{}:{peer}:61:0", KIND[kind]));
    }
    let mut cases = Vec::new();
    for reversed in [false, true] {
        for offset in 0..stimuli.len() {
            let mut events = stimuli.clone();
            events.rotate_left(offset);
            if reversed {
                events.reverse();
            }
            let mut script = vec!["main;20;host:stored:1:-;post:1:begin;run".to_owned()];
            script.extend(
                events
                    .iter()
                    .enumerate()
                    .map(|(i, e)| format!("post:{}:{e}", i + 50)),
            );
            script.extend([
                "post:70:read:validate:3:0:99".to_owned(),
                "post:71:ref:story:6:82:0".to_owned(),
                "post:72:refDrop:story:6".to_owned(),
                "post:73:history:want:preload:41:50:56:3".to_owned(),
                "post:74:history:want:preload:41:50:56:4".to_owned(),
                "post:75:history:drop:preload:41:50:56:4".to_owned(),
            ]);
            script.extend((0..refs.len() + 2).map(|_| "run".to_owned()));
            script.push("at:0:0:19:host:wake;at:0:0:20:host:wake;run;host:wake;run".to_owned());
            cases.push(script.join(";"));
        }
    }

    let mut expected = vec![
        CAP.to_owned(),
        "history/History.Source.preload/41/50/56/3".to_owned(),
    ];
    expected.extend(BTreeSet::from(reads).into_iter().map(|(peer, thread)| {
        let thread = thread.map_or("-".to_owned(), |n| n.to_string());
        format!("read/{peer}/{thread}")
    }));
    expected.extend(
        BTreeSet::from(refs)
            .into_iter()
            .filter(|entry| *entry != (2, 6))
            .map(|(kind, peer)| format!("ref/{kind}/{peer}")),
    );
    expected.push("released/true".to_owned());
    for frames in replay(&cases) {
        attributes(
            &frames[2],
            json!({
                "effects": [HOLD, "wake/-/20"], "held": true, "cap": 0,
                "timers": [["priority", 0, 1, 20, null, 0]]
            }),
        );
        let last_post = 2 + stimuli.len() + 6;
        let duplicate_read = last_post - 5;
        unchanged_state(&frames[duplicate_read - 1], &frames[duplicate_read]);
        effects(&frames[duplicate_read], &[]);
        let duplicate_ref = last_post - 4;
        assert_eq!(
            frames[duplicate_ref - 1]["refs"],
            frames[duplicate_ref]["refs"]
        );
        effects(&frames[duplicate_ref], &["more"]);
        assert_eq!(
            frames[duplicate_ref + 1]["refs"].as_array().unwrap().len(),
            refs.len() - 1
        );
        assert_eq!(
            frames[duplicate_ref + 1]["queue"].as_array().unwrap().len(),
            refs.len() + 2
        );
        attributes(
            &frames[last_post],
            json!({"history": ["History.Source.preload/41/50/56/3"]}),
        );
        for (i, frame) in frames[last_post + 1..last_post + 1 + refs.len() + 2]
            .iter()
            .enumerate()
        {
            let remaining = refs.len() + 1 - i;
            effects(frame, if remaining == 0 { &[] } else { &["more"] });
            assert_eq!(frame["queue"].as_array().unwrap().len(), remaining);
        }
        let early = frames.len() - 5;
        attributes(
            &frames[early],
            json!({
                "effects": [], "head": "-", "clock": [0, 0, 19], "held": true,
                "validations": frames[last_post]["validations"], "refs": frames[last_post]["refs"]
            }),
        );
        assert_eq!(
            BTreeSet::from_iter(
                frames[early]["validations"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .map(|x| x.as_str().unwrap())
            ),
            BTreeSet::from(["9/-", "3/11", "3/-", "3/0", "3/4", "1/7"])
        );
        attributes(
            &frames[early + 1],
            json!({
                "effects": ["more", "wake/-/-"], "head": "fired/priority/0", "held": true
            }),
        );
        attributes(
            &frames[early + 2],
            json!({
                "effects": expected, "head": "-", "held": false, "cap": null,
                "queue": [], "refs": [], "history": [], "validations": [], "timers": []
            }),
        );
        for frame in &frames[early + 3..] {
            unchanged_state(&frames[early + 2], frame);
            effects(frame, &[]);
        }
    }
}

#[track_caller]
fn state_contains(frame: &Value, fragments: &[&str]) {
    let state = frame["state"].as_str().expect("domain state");
    for fragment in fragments {
        assert!(state.contains(fragment), "missing {fragment} in {state}");
    }
}

#[test]
fn held_domain_inputs_block_new_background_work_but_let_inflight_work_settle() {
    let initial = "{ wanted := [], running := [], waiting := [], nextToken := 0 }";
    let [history, reads, outbox]: [Trace; 3] = replay(&[
        concat!(
            "held;history;1:want:preload:9:100:110:5;1:want:view:7:10:30:12;",
            "1:want:preload:9:100:110:5;1:drop:view:7:10:30:12;1:timer:0;",
            "0:want:preload:9:100:110:5;1:historyFail:1;1:timer:2;1:timer:2"
        )
        .to_owned(),
        concat!(
            "held;readState;1:validate:7:-:30;1:changed:7:-:35;1:validate:8:4:77;",
            "1:timer:0;1:readFail:0;1:readFail:0;1:timer:1;1:timer:1;",
            "1:readOk:2:66;1:readCommit:3;0:validate:8:4:77"
        )
        .to_owned(),
        concat!(
            "held;outbox;1:out:drafts:7:-:5:9:1;1:out:stickers:0:-:2:3:0;",
            "1:out:drafts:8:0:1:7:0;1:out:drafts:7:-:5:9:1;1:timer:0;",
            "1:outOk:1:43;1:outCommit:1;1:outCommit:2;1:outCommit:2;0:out:drafts:7:-:5:9:1"
        )
        .to_owned(),
    ])
    .try_into()
    .unwrap();

    attributes(
        &history[0],
        json!({
            "effects": [], "state": "{ wanted := [], running := [], waiting := [], paused := [], nextToken := 0 }"
        }),
    );
    effects(
        &history[1],
        &["historySend/0/7/10/30/12/9/-12/12/31/9/10/30"],
    );
    state_contains(
        &history[1],
        &[
            "peer := 7",
            "History.Source.view",
            "History.Stage.request 0",
            "nextToken := 1",
        ],
    );
    unchanged_state(&history[1], &history[2]);
    effects(&history[2], &[]);
    attributes(
        &history[3],
        json!({
            "effects": ["historyCancel/0"], "state": "{ wanted := [], running := [], waiting := [], paused := [], nextToken := 1 }"
        }),
    );
    unchanged_state(&history[3], &history[4]);
    effects(&history[4], &[]);
    effects(
        &history[5],
        &["historySend/1/9/100/110/5/99/-5/5/111/99/100/110"],
    );
    state_contains(
        &history[5],
        &[
            "peer := 9",
            "History.Source.preload",
            "History.Stage.request 0",
            "nextToken := 2",
        ],
    );
    effects(&history[6], &["historyTimer/2/200"]);
    state_contains(
        &history[6],
        &[
            "running := [], waiting :=",
            "timer := some { n := 2 }, failures := 1",
            "nextToken := 3",
        ],
    );
    effects(
        &history[7],
        &["historySend/3/9/100/110/5/99/-5/5/111/99/100/110"],
    );
    state_contains(
        &history[7],
        &[
            "History.Stage.request 1",
            "timer := none, failures := 1",
            "nextToken := 4",
        ],
    );
    unchanged_state(&history[7], &history[8]);
    effects(&history[8], &[]);

    attributes(&reads[0], json!({"effects": [], "state": initial}));
    let push = |token| {
        format!("ReadState.Effect.send {{ n := {token} }} {{ peer := 7, thread := none }} (ReadState.Request.push 35)")
    };
    effects(&reads[1], &[&push(0)]);
    state_contains(
        &reads[1],
        &[
            "mark := 35, push := true",
            "failures := 0, stage := ReadState.Stage.request",
            "nextToken := 1",
        ],
    );
    for frame in &reads[2..4] {
        unchanged_state(&reads[1], frame);
        effects(frame, &[]);
    }
    effects(&reads[4], &["ReadState.Effect.startTimer { n := 1 } 200"]);
    state_contains(
        &reads[4],
        &[
            "running := [], waiting :=",
            "timer := some { n := 1 }, failures := 1",
            "nextToken := 2",
        ],
    );
    unchanged_state(&reads[4], &reads[5]);
    effects(&reads[5], &[]);
    effects(&reads[6], &[&push(2)]);
    state_contains(
        &reads[6],
        &[
            "mark := 35, push := true",
            "failures := 1, stage := ReadState.Stage.request",
            "nextToken := 3",
        ],
    );
    unchanged_state(&reads[6], &reads[7]);
    effects(&reads[7], &[]);
    effects(&reads[8], &["ReadState.Effect.commit { n := 3 } (ReadState.Plan.pushed { peer := 7, thread := none } 35 66)"]);
    state_contains(
        &reads[8],
        &["token := { n := 3 }", "ReadState.Stage.committing"],
    );
    attributes(
        &reads[9],
        json!({
            "effects": [], "state": "{ wanted := [], running := [], waiting := [], nextToken := 4 }"
        }),
    );
    effects(&reads[10], &["ReadState.Effect.send { n := 4 } { peer := 8, thread := some 4 } (ReadState.Request.validate)"]);
    state_contains(
        &reads[10],
        &[
            "mark := 77, push := false",
            "ReadState.Stage.request",
            "nextToken := 5",
        ],
    );

    for frame in &outbox[..2] {
        attributes(frame, json!({"effects": [], "state": initial}));
    }
    let edit = "{ slot := { tag := Outbox.Tag.drafts, key := Outbox.EntryKey.thread 8 (some 0) }, first := 1, last := 7 }";
    effects(&outbox[2], &["Outbox.Effect.startTimer { n := 0 } 2000"]);
    state_contains(
        &outbox[2],
        &[edit, "timer := some { n := 0 }", "nextToken := 1"],
    );
    unchanged_state(&outbox[2], &outbox[3]);
    effects(&outbox[3], &[]);
    effects(
        &outbox[4],
        &[&format!("Outbox.Effect.send {{ n := 1 }} {edit}")],
    );
    state_contains(
        &outbox[4],
        &[
            edit,
            "stage := Outbox.Stage.request, request := { n := 1 }",
            "nextToken := 2",
        ],
    );
    effects(
        &outbox[5],
        &[&format!(
            "Outbox.Effect.commit {{ n := 2 }} {{ n := 1 }} (Outbox.Plan.applied {edit} 43)"
        )],
    );
    state_contains(
        &outbox[5],
        &[
            edit,
            "token := { n := 2 }",
            "stage := Outbox.Stage.committing",
            "nextToken := 3",
        ],
    );
    unchanged_state(&outbox[5], &outbox[6]);
    effects(&outbox[6], &[]);
    attributes(
        &outbox[7],
        json!({
            "effects": [], "state": "{ wanted := [], running := [], waiting := [], nextToken := 3 }"
        }),
    );
    unchanged_state(&outbox[7], &outbox[8]);
    effects(&outbox[8], &[]);
    effects(&outbox[9], &["Outbox.Effect.startTimer { n := 3 } 2000"]);
    state_contains(
        &outbox[9],
        &[
            "Outbox.EntryKey.thread 7 none",
            "first := 5, last := 9",
            "timer := some { n := 3 }",
            "nextToken := 4",
        ],
    );
}

#[test]
fn foreground_rearms_real_refresh_periods_around_queued_holds_and_leases() {
    let frames = trace(concat!(
        "main;20;host:stored:1:-;host:launch;run;run;at:100:100:20:host:wake;run;",
        "host:enable;post:90:launchRefresh:0;run;",
        "post:91:refreshAnswer:1:70;run;post:92:refreshAnswer:0:55;run;",
        "post:93:refreshAnswer:2:100;run;post:94:refreshAnswer:3:23;run;",
        "at:95:110:20:host:foreground;run;",
        "at:170:110:20:host:foreground;run;run;run;run;",
        "at:80:111:20:host:foreground;run;at:81:140:20:host:wake;run;",
        "at:82:140:39:host:wake;at:82:140:40:host:wake;run"
    ));
    let lease = |token, seq| json!(["refresh", token, 1, 30020, null, seq]);
    let period = |token, due, wall, seq| json!(["refresh", token, 0, due, wall, seq]);
    let leases = [
        lease(0, 1),
        lease(1, 2),
        lease(2, 3),
        lease(3, 4),
        lease(5, 6),
        lease(7, 8),
        lease(9, 10),
        lease(11, 12),
    ];
    let mut initial = leases[..4].to_vec();
    attributes(
        &frames[6],
        json!({"effects": ["refreshLaunched/false"], "held": false}),
    );
    attributes(
        &frames[8],
        json!({
            "effects": [
                "refreshSend/0/appConfiguration/true", "refreshSend/1/termsOfService/false",
                "refreshSend/2/appUpdate/false", "refreshSend/3/promoData/false", "wake/-/30020"
            ],
            "timers": initial, "machineRefreshHeld": false, "queue": []
        }),
    );
    for (i, (token, wait, send, new_wake)) in [
        (
            4,
            70,
            "refreshSend/5/contactBirthdays/false",
            Some("wake/170/30020"),
        ),
        (
            6,
            55,
            "refreshSend/7/globalNotificationSettings/false",
            Some("wake/155/30020"),
        ),
        (8, 100, "refreshSend/9/archiveStats/false", None),
        (
            10,
            23,
            "refreshSend/11/suggestedChatListFilters/false",
            Some("wake/123/30020"),
        ),
    ]
    .into_iter()
    .enumerate()
    {
        initial.push(period(token, 100 + wait, 100 + wait, 5 + i * 2));
        initial.push(leases[4 + i].clone());
        let expected_effects = [Some(send), new_wake]
            .into_iter()
            .flatten()
            .collect::<Vec<_>>();
        let frame = &frames[10 + 2 * i];
        effects(frame, &expected_effects);
        assert_eq!(frame["timers"], json!(initial));
    }
    attributes(
        &frames[17],
        json!({
            "effects": ["more", "wake/123/40"], "clock": [95, 110, 20],
            "resume": 40, "resuming": true, "timers": initial, "machineRefreshHeld": false,
            "queue": ["refreshHeld/true@-"]
        }),
    );
    attributes(
        &frames[18],
        json!({"effects": [], "machineRefreshHeld": true, "queue": []}),
    );

    let mut shortened = leases.to_vec();
    shortened.insert(6, period(8, 140, 200, 9));
    let ordered = [
        "refreshHeld/true@-",
        "timer/refresh/4@-",
        "timer/refresh/6@-",
        "timer/refresh/10@-",
    ];
    attributes(
        &frames[19],
        json!({
            "effects": ["more", "more", "more", "more", "wake/140/40"], "clock": [170, 110, 20],
            "queue": ordered, "timers": shortened, "machineRefreshHeld": true
        }),
    );
    for (i, frame) in frames[20..24].iter().enumerate() {
        attributes(
            frame,
            json!({"queue": ordered[i+1..], "timers": shortened, "machineRefreshHeld": true}),
        );
        effects(frame, if i == 3 { &[] } else { &["more"] });
    }
    attributes(
        &frames[24],
        json!({
            "effects": ["more"], "clock": [80, 111, 20], "timers": shortened,
            "queue": ["refreshHeld/true@-"], "resume": 40
        }),
    );
    attributes(
        &frames[26],
        json!({
            "effects": ["more", "wake/-/40"], "clock": [81, 140, 20], "head": "fired/refresh/8",
            "timers": leases, "queue": ["timer/refresh/8@-"], "machineRefreshHeld": true
        }),
    );
    attributes(
        &frames[27],
        json!({"effects": [], "queue": [], "machineRefreshHeld": true}),
    );
    assert_eq!(
        &frames[27]["refreshEntries"].as_array().unwrap()[..8],
        &[
            json!(["appConfiguration", true, null, null, 0, false]),
            json!(["termsOfService", true, null, null, 0, false]),
            json!(["appUpdate", true, null, null, 0, false]),
            json!(["promoData", true, null, null, 0, false]),
            json!(["contactBirthdays", false, 5, null, 0, false]),
            json!(["globalNotificationSettings", false, 7, null, 0, false]),
            json!(["archiveStats", false, 9, null, 0, false]),
            json!(["suggestedChatListFilters", false, 11, null, 0, false]),
        ]
    );
    attributes(
        &frames[28],
        json!({
            "effects": [], "resume": 40, "clock": [82, 140, 39], "queue": [], "timers": leases
        }),
    );
    attributes(
        &frames[29],
        json!({
            "effects": ["more", "wake/-/30020"], "resume": null, "resuming": false,
            "queue": ["refreshHeld/false@-"], "timers": leases, "machineRefreshHeld": true
        }),
    );
    attributes(
        &frames[30],
        json!({
            "effects": [], "queue": [], "timers": leases, "machineRefreshHeld": false,
            "refreshEntries": frames[27]["refreshEntries"]
        }),
    );
}

#[test]
fn queued_page_report_hands_back_current_page_while_off_page_poll_runs() {
    let frames = trace(concat!(
        "main;25;host:stored:1:-;post:1:begin;run;",
        "host:named:17,21,34:0;post:2:opened:55;run;run;",
        "host:firstPage:17:0;host:firstPage:34:1;post:3:channelRead:3:83;",
        "run;run;run;at:0:0:25:host:wake;run;host:wake"
    ));
    let reset17 = reset_read(0, 17);
    let reset21 = reset_read(1, 21);
    let reset34 = reset_read(2, 34);
    let poll55 = reset_read(3, 55);
    let first = "page/[17]/false/[17]@-";
    let replacement = "page/[34]/true/[34]@-";
    let poll_read = "channelRead/3/83@3";
    attributes(
        &frames[5],
        json!({
            "effects": ["more"], "page": [], "channelReads": [reset17, reset21, reset34],
            "queue": ["opened/55@2"], "context": [], "held": true
        }),
    );
    attributes(
        &frames[6],
        json!({
            "effects": [poll55], "page": [], "channelReads": [reset17, reset21, reset34],
            "queue": [], "held": true,
            "channels": [
                [55, "Channels.Running.read { n := 3 } false", null],
                [34, "Channels.Running.read { n := 2 } true", null],
                [21, "Channels.Running.read { n := 1 } true", null],
                [17, "Channels.Running.read { n := 0 } true", null]
            ]
        }),
    );
    attributes(
        &frames[7],
        json!({"effects": ["more"], "queue": [first], "page": [17], "priKnown": false}),
    );
    attributes(
        &frames[8],
        json!({
            "effects": ["more"], "queue": [first, replacement], "page": [34], "priKnown": false
        }),
    );
    attributes(
        &frames[9],
        json!({
            "effects": ["more"], "queue": [first, replacement, poll_read],
            "channelReads": [reset17, reset21, reset34]
        }),
    );
    attributes(
        &frames[10],
        json!({
            "effects": [reset34, "more"], "queue": [replacement, poll_read], "held": true,
            "channelReads": [reset17, reset21], "priPage": [34], "priPending": [34],
            "priHole": true, "priKnown": true
        }),
    );
    attributes(
        &frames[11],
        json!({
            "effects": ["more"], "queue": [poll_read], "channelReads": [reset17, reset21],
            "priPage": [34], "priPending": [34], "priHole": true, "head": "post/3"
        }),
    );
    attributes(
        &frames[12],
        json!({
            "effects": ["Channels.Effect.send { n := 4 } (Channels.Request.difference { id := 55 } 83 100)"],
            "queue": [], "channelReads": [reset17, reset21], "held": true
        }),
    );
    assert_eq!(frames[12]["channels"][0], json!([
        55,
        "Channels.Running.request { n := 4 } (Channels.Request.difference { id := 55 } 83 100) (some { pts := 83, invalidated := none }) 0",
        83
    ]));
    attributes(
        &frames[13],
        json!({
            "effects": ["more", "wake/-/-"], "head": "fired/priority/0",
            "channelReads": [reset17, reset21], "held": true
        }),
    );
    attributes(
        &frames[14],
        json!({
            "effects": [CAP, reset17, reset21, "released/true"], "queue": [], "held": false,
            "cap": null, "channelReads": [], "priPage": [34], "priPending": [34],
            "channels": frames[12]["channels"]
        }),
    );
    unchanged_state(&frames[14], &frames[15]);
    effects(&frames[15], &[]);
}

#[test]
fn chain_generation_gates_page_release_and_leaves_the_old_cap_inert() {
    let frames = trace(concat!(
        "main;25;host:stored:1:-;host:launch;run;run;host:firstPage:41:0;run;",
        "host:named:41:0;run;host:pageEnd:0;host:pageEnd:2;host:pageEnd:1;run;",
        "at:10:10:10:host:firstPage:77:0;run;at:25:25:25:host:wake;run;host:wake"
    ));
    attributes(
        &frames[3],
        json!({
            "effects": ["chainStarted", "readFirstPage/-", "Account.Effect.readPollInputs { n := 0 }"],
            "generation": 1, "committed": false, "cap": 0, "held": true
        }),
    );
    attributes(
        &frames[5],
        json!({
            "effects": [], "page": [41], "priPage": [41], "priPending": [], "priKnown": true
        }),
    );
    attributes(
        &frames[7],
        json!({
            "effects": [reset_read(0, 41)], "priPage": [41], "priPending": [41],
            "held": true, "cap": 0, "committed": false
        }),
    );
    for frame in &frames[8..10] {
        unchanged_state(&frames[7], frame);
        effects(frame, &[]);
    }
    attributes(
        &frames[10],
        json!({
            "effects": ["more"], "head": "made/priority", "queue": ["end@-"], "committed": false
        }),
    );
    attributes(
        &frames[11],
        json!({
            "effects": [], "committed": true, "priPending": [41], "cap": 0, "held": true, "queue": []
        }),
    );
    attributes(
        &frames[12],
        json!({
            "effects": ["more"], "page": [77], "priPage": [41], "priPending": [41],
            "held": true, "queue": ["page/[77]/false/[]@-"]
        }),
    );
    attributes(
        &frames[13],
        json!({
            "effects": [
                "Priority.Effect.status (Priority.Status.chatListCurrent)",
                "Priority.Effect.release (Priority.Class.background) false",
                "released/false"
            ],
            "committed": true, "page": [77], "priPage": [77], "priPending": [],
            "held": false, "cap": null, "queue": [], "timers": [["priority", 0, 1, 25, null, 0]]
        }),
    );
    attributes(
        &frames[14],
        json!({
            "effects": ["more", "wake/-/-"], "head": "fired/priority/0",
            "held": false, "cap": null, "timers": []
        }),
    );
    attributes(
        &frames[15],
        json!({
            "effects": [], "head": "-", "queue": [], "held": false, "cap": null,
            "committed": true, "priPage": [77], "priPending": [], "timers": []
        }),
    );
    unchanged_state(&frames[15], &frames[16]);
    effects(&frames[16], &[]);
}
