mod common;

use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet, VecDeque};

const CATCHING_UP: u64 = 0;
const CURRENT: u64 = 1;
const IDLE: u64 = 2;
const CHANNELS: [u64; 2] = [301, 302];

include!("common/sync_checks.rs");

fn movement(name: &str) -> Value {
    json!({"move":{"choice":{(name):{"i":0}}}})
}

fn page(channels: &[u64], hole: bool) -> Value {
    json!({"page":{"channels":channels,"hole":hole}})
}

fn tick(wall: u64, up: u64, connected: u64) -> Value {
    json!({"tick":{"wall":wall,"up":up,"connected":connected}})
}

fn existing(events: Vec<Value>) -> Value {
    json!({"fresh":false,"limit":null,"resetPage":1,"events":events})
}

fn chain_ready() -> Vec<Value> {
    let mut events = vec![json!({"move":{"choice":"launch"}})];
    events.extend(
        [
            "perform", "deliver", "perform", "answer", "deliver", "perform", "deliver",
        ]
        .map(movement),
    );
    events
}

fn traces(scripts: &[Value]) -> impl Iterator<Item = Value> + '_ {
    scripts.chunks(96).flat_map(|chunk| {
        let args: Vec<_> = chunk.iter().map(Value::to_string).collect();
        let args: Vec<_> = args.iter().map(String::as_str).collect();
        common::run("WorldBounds", &args)
            .into_iter()
            .map(|line| serde_json::from_str(&line).unwrap())
    })
}

fn check_fields(actual: &Value, expected: &Value) -> Result<(), String> {
    for (field, value) in expected.as_object().unwrap() {
        if actual.get(field) != Some(value) {
            return Err(format!("{field}: expected {value}, got {}", actual[field]));
        }
    }
    Ok(())
}

#[derive(Clone, Copy, Debug)]
enum Action {
    Page,
    Chain,
    Cap,
    Run,
}

fn schedules() -> Vec<Vec<Action>> {
    use Action::*;
    let mut result = Vec::new();
    for posts in [
        [Page, Chain, Cap],
        [Page, Cap, Chain],
        [Chain, Page, Cap],
        [Chain, Cap, Page],
        [Cap, Page, Chain],
        [Cap, Chain, Page],
    ] {
        for mask in 0_u32..64 {
            if mask.count_ones() == 3 {
                let mut posts = posts.into_iter();
                result.push(
                    (0..6)
                        .map(|i| {
                            if mask & (1 << i) == 0 {
                                Run
                            } else {
                                posts.next().unwrap()
                            }
                        })
                        .collect(),
                );
            }
        }
    }
    assert_eq!(result.len(), 120);
    result
}

#[test]
fn integrated_current_page_exhausts_page_chain_cap_and_run_interleavings() {
    let schedules = schedules();
    let mut cases = Vec::new();
    for ids in [&[][..], &[301][..], &[302, 301][..]] {
        for hole in [false, true] {
            for schedule in &schedules {
                let mut events = chain_ready();
                events.push(tick(30_000, 30_000, 9_999));
                events.extend(schedule.iter().map(|action| match action {
                    Action::Page => page(ids, hole),
                    Action::Chain => json!({"chain":{"index":0}}),
                    Action::Cap => tick(30_001, 30_001, 10_000),
                    Action::Run => json!("run"),
                }));
                events.extend([json!("run"), json!("run"), json!("run")]);
                events.push(page(ids, false));
                events.push(json!("run"));
                events.push(tick(30_002, 30_002, 10_000));
                events.push(json!("run"));
                events.push(json!({"chain":{"index":0}}));
                events.extend(["perform", "deliver", "perform"].map(movement));
                cases.push((ids, hole, schedule, existing(events)));
            }
        }
    }
    let scripts: Vec<_> = cases
        .iter()
        .map(|(_, _, _, script)| script.clone())
        .collect();
    for ((ids, hole, schedule, script), trace) in cases.iter().zip(traces(&scripts)) {
        let context = format!("page {ids:?}, hole {hole}, schedule {schedule:?}");
        let frames = array(&trace["frames"]);
        let events = array(&script["events"]);
        assert_eq!(frames.len(), events.len(), "{context}");
        let base = &frames[7][1];
        check_fields(
            base,
            &json!({"phase":CATCHING_UP,"held":true,"launchHold":true,"started":true,
            "ends":[1],"pending":[],"cap":0,"nextToken":1,"timers":[[7,0,1,10000,null,0]],
            "known":false,"committed":false,"channelEffects":[],"kept":[]}),
        )
        .unwrap();
        let mut queue = VecDeque::new();
        let mut known = false;
        let mut reported = false;
        let mut committed = false;
        let mut cap_due = false;
        let mut held = true;
        let mut current = false;
        let mut chain_pending = true;
        let mut hole = *hole;
        let mut clock = json!([0, 0, 0]);
        let mut before = &trace["initial"];
        for (i, (frame, event)) in frames.iter().zip(events).enumerate() {
            let after = &frame[1];
            let accepted = flag(&frame[0]);
            check_world_transition(before, accepted, after, event);
            before = after;
            if i < 8 {
                assert!(accepted, "{context}, prefix {i}: {event}");
                continue;
            }
            let expected_accepted = if let Some(t) = event.get("tick") {
                clock = json!([t["wall"], t["up"], t["connected"]]);
                if !cap_due && t["connected"] == 10_000 {
                    cap_due = true;
                    queue.push_back(json!(["cap", 0]));
                }
                true
            } else if let Some(p) = event.get("page") {
                known = true;
                hole = flag(&p["hole"]);
                queue.push_back(json!(["page", ids, hole, []]));
                true
            } else if event.get("chain").is_some() {
                if chain_pending {
                    chain_pending = false;
                    queue.push_back(json!(["chain", 0]));
                    true
                } else {
                    false
                }
            } else if event == "run" {
                if let Some(input) = queue.pop_front() {
                    if input[0] == "cap" {
                        held = false;
                    } else {
                        committed |= input[0] == "chain";
                        reported |= known;
                        current |= committed && known && !hole;
                        held &= !current;
                    }
                    true
                } else {
                    false
                }
            } else {
                true
            };
            assert_eq!(accepted, expected_accepted, "{context}, step {i}: {event}");
            let phase = if i >= frames.len() - 2 {
                IDLE
            } else if current {
                CURRENT
            } else {
                CATCHING_UP
            };
            check_fields(after, &json!({"phase":phase,"held":held,"launchHold":held,"started":true,
                "committed":committed,"known":known,"hole":known && hole,
                "page":if known { *ids } else { &[] },"priorityKnown":reported,
                "priorityPage":if reported { *ids } else { &[] },
                "ends":if chain_pending { &[1][..] } else { &[] },"pending":queue,"clock":clock,
                "cap":held.then_some(0),"nextToken":1,"timers":if cap_due { json!([]) } else { json!([[7,0,1,10000,null,0]]) },
                "channelEffects":[],"channelRequests":[],"channelInbox":[],"channelTimers":[],"kept":[]}))
                .unwrap_or_else(|why| panic!("{context}, step {i}: {event}: {why}"));
            if i < frames.len() - 3 {
                for name in [
                    "accountEffects",
                    "accountRequests",
                    "accountInbox",
                    "stores",
                ] {
                    assert_eq!(after[name], base[name], "{context}, step {i}, {name}");
                }
            }
        }
        let terminal = &frames.last().unwrap()[1];
        for name in [
            "pending",
            "ends",
            "positions",
            "timers",
            "accountEffects",
            "accountRequests",
            "accountInbox",
            "accountTimers",
        ] {
            assert!(array(&terminal[name]).is_empty(), "{context}, {name}");
        }
    }
    assert_eq!(cases.len(), 720);
}

fn reject_changed_field(actual: &Value, expected: &Value, field: &str, wrong: Value) {
    check_fields(actual, expected).unwrap();
    let mut changed = actual.clone();
    changed[field] = wrong;
    let difference = check_fields(&changed, expected).expect_err("negative control must fail");
    assert!(difference.starts_with(&format!("{field}:")), "{difference}");
}

#[test]
fn integrated_current_page_uses_latest_page_when_queued_reports_run() {
    let mut cases = Vec::new();
    for chain_first in [false, true] {
        for (ids, hole) in [
            (vec![302], false),
            (vec![302], true),
            (vec![302, 301], false),
        ] {
            let mut events = chain_ready();
            events.extend([
                json!({"move":{"choice":{"mutate":{"m":{"receive":{"chat":{"channel":{"id":301}},"fromUser":null}}}}}}),
                json!({"answer":{"channel":301}}),
                json!({"observe":{"index":0}}),
            ]);
            let ready = !hole && !ids.contains(&301);
            let (earlier, earlier_hole) = if ready {
                (&[301][..], true)
            } else {
                (&[302][..], false)
            };
            let earlier_pending = if ready { json!([301]) } else { json!([]) };
            let chain = json!({"chain":{"index":0}});
            let pages = [page(earlier, earlier_hole), page(&ids, hole)];
            if chain_first {
                events.push(chain);
                events.extend(pages);
            } else {
                events.extend(pages);
                events.push(chain);
            }
            events.extend([json!("run"), json!("run"), json!("run")]);
            let pending = if ids.contains(&301) {
                json!([301])
            } else {
                json!([])
            };
            let mut queue = vec![
                json!(["page", earlier, earlier_hole, earlier_pending]),
                json!(["page", ids, hole, pending]),
            ];
            queue.insert(if chain_first { 0 } else { 2 }, json!(["chain", 0]));
            cases.push((
                chain_first,
                ids,
                hole,
                ready,
                pending,
                queue,
                existing(events),
            ));
        }
    }
    let scripts: Vec<_> = cases.iter().map(|case| case.6.clone()).collect();
    for ((chain_first, ids, hole, ready, pending, queue, script), trace) in
        cases.iter().zip(traces(&scripts))
    {
        let events = array(&script["events"]);
        let frames = array(&trace["frames"]);
        assert_eq!(events.len(), frames.len());
        let context = format!("chain first {chain_first}, latest page {ids:?}, hole {hole}");
        let mut before = &trace["initial"];
        for (event, frame) in events.iter().zip(frames) {
            assert!(flag(&frame[0]), "{context}: {event}");
            check_world_transition(before, true, &frame[1], event);
            before = &frame[1];
        }
        check_fields(
            &frames[13][1],
            &json!({"page":ids,"hole":hole,"priorityKnown":false,
            "pending":queue,"ends":[],"phase":CATCHING_UP,"held":true,"cap":0}),
        )
        .unwrap();
        for run in 0..3 {
            let committed = *chain_first || run == 2;
            let current = committed && *ready;
            let frame = &frames[14 + run][1];
            let expected = json!({"priorityKnown":true,"priorityPage":ids,"priorityHole":hole,
                "priorityPending":pending,"committed":committed,"held":!current,"launchHold":!current,
                "phase":if current { CURRENT } else { CATCHING_UP },"cap":(!current).then_some(0),
                "pending":&queue[run + 1..],"channelEffects":[["read",0,301]],"kept":[]});
            check_fields(frame, &expected)
                .unwrap_or_else(|why| panic!("{context}, run {run}: {why}"));
            if run == 0 {
                let stale = &queue[usize::from(*chain_first)];
                if stale[1] != expected["priorityPage"] {
                    reject_changed_field(frame, &expected, "priorityPage", stale[1].clone());
                } else {
                    reject_changed_field(frame, &expected, "priorityHole", stale[2].clone());
                }
            }
        }
    }
    assert_eq!(cases.len(), 6);
}

#[test]
fn integrated_current_page_waits_for_listed_channel_settlement_and_hole_closure() {
    let mut cases = Vec::new();
    for (busy, other) in [(CHANNELS[0], CHANNELS[1]), (CHANNELS[1], CHANNELS[0])] {
        for listed in [true, false] {
            for hole in [false, true] {
                let ids = if listed {
                    vec![other, busy]
                } else {
                    vec![other]
                };
                let mut events = chain_ready();
                events.extend([
                    tick(30_000, 30_000, 9_999),
                    json!({"move":{"choice":{"mutate":{"m":{"receive":{"chat":{"channel":{"id":busy}},"fromUser":null}}}}}}),
                    json!({"answer":{"channel":other}}),
                    json!({"answer":{"channel":busy}}),
                    json!({"observe":{"index":1}}),
                    movement("chDeliverPush"),
                    page(&ids, hole),
                    json!("run"),
                    json!({"chain":{"index":0}}),
                    json!("run"),
                ]);
                events.extend(
                    [
                        "chPerform",
                        "chDeliver",
                        "chPerform",
                        "chAnswer",
                        "chDeliver",
                        "chPerform",
                        "chDeliver",
                    ]
                    .map(movement),
                );
                events.extend([
                    json!({"observe":{"index":0}}),
                    tick(30_001, 30_001, 10_000),
                    json!("run"),
                    page(&ids, false),
                    json!("run"),
                    movement("perform"),
                    movement("deliver"),
                    movement("perform"),
                ]);
                cases.push((busy, other, ids, listed, hole, existing(events)));
            }
        }
    }
    let scripts: Vec<_> = cases
        .iter()
        .map(|(_, _, _, _, _, script)| script.clone())
        .collect();
    for ((busy, other, ids, listed, hole, script), trace) in cases.iter().zip(traces(&scripts)) {
        let context = format!("busy {busy}, listed {listed}, hole {hole}");
        let events = array(&script["events"]);
        let frames = array(&trace["frames"]);
        assert_eq!(frames.len(), events.len(), "{context}");
        let mut before = &trace["initial"];
        for (event, frame) in events.iter().zip(frames) {
            assert!(flag(&frame[0]), "{context}: {event}");
            check_world_transition(before, true, &frame[1], event);
            check_stores(&frame[1]["stores"]);
            before = &frame[1];
        }

        let frame = |i: usize| &frames[i][1];
        let stopped_clock = json!({"clock":[30000,30000,9999],"phase":CATCHING_UP,
            "held":true,"launchHold":true,"cap":0,"nextToken":1,"timers":[[7,0,1,10000,null,0]],
            "pending":[],"channelEffects":[]});
        reject_changed_field(frame(8), &stopped_clock, "held", json!(false));
        let started_poll = json!({"positions":[[other,[1,null],true,1]],"kept":[],"channelEffects":[["read",0,busy]]});
        reject_changed_field(frame(12), &started_poll, "channelEffects", json!([]));
        assert_eq!(
            channel(frame(12), *busy).unwrap()["running"],
            json!([0, 0, false]),
            "{context}"
        );
        let pending = if *listed { json!([busy]) } else { json!([]) };
        let waiting = *listed || *hole;
        let committed = json!({"phase":if waiting { CATCHING_UP } else { CURRENT },"held":waiting,
            "launchHold":waiting,"cap":waiting.then_some(0),"committed":true,"priorityKnown":true,
            "priorityPage":ids,"priorityHole":hole,"priorityPending":pending,"lastPending":pending,
            "ends":[],"pending":[],"channelEffects":[["read",0,busy]],"kept":[]});
        check_fields(frame(17), &committed).unwrap_or_else(|why| panic!("{context}: {why}"));
        if waiting {
            reject_changed_field(frame(17), &committed, "phase", json!(CURRENT));
            reject_changed_field(frame(17), &committed, "cap", json!(1));
        }

        let transfers = [
            (json!([]), json!([]), json!([7])),
            (json!([["send", 1, busy]]), json!([]), json!([])),
            (json!([]), json!([[1, busy]]), json!([])),
            (json!([]), json!([]), json!([8])),
            (json!([["commit", 2, busy]]), json!([]), json!([])),
            (json!([]), json!([]), json!([9])),
            (json!([]), json!([]), json!([])),
        ];
        for (step, (effects, requests, inbox)) in transfers.into_iter().enumerate() {
            let settled = step == 6;
            let held = *hole || (*listed && !settled);
            let expected = json!({"phase":if held { CATCHING_UP } else { CURRENT },"held":held,"launchHold":held,
                "cap":held.then_some(0),"priorityPending":if settled { json!([]) } else { pending.clone() },
                "channelEffects":effects,"channelRequests":requests,"channelInbox":inbox});
            let state = frame(18 + step);
            check_fields(state, &expected)
                .unwrap_or_else(|why| panic!("{context}, channel step {step}: {why}"));
            assert_eq!(
                channel_state(&state["stores"]["channels"], *busy)[0],
                if step < 5 { 1 } else { 2 },
                "{context}"
            );
            assert_eq!(
                has_work(channel(state, *busy).unwrap()),
                !settled,
                "{context}"
            );
            if step == 5 && *listed && !*hole {
                reject_changed_field(state, &expected, "phase", json!(CURRENT));
            }
        }

        let cap_fired = json!({"clock":[30001,30001,10000],"pending":[["cap",0]],"timers":[],
            "held":hole,"cap":hole.then_some(0),"nextToken":1,"channelEffects":[]});
        reject_changed_field(frame(26), &cap_fired, "pending", json!([]));
        check_fields(
            frame(27),
            &json!({"held":false,"launchHold":false,"cap":null,"pending":[],
            "phase":if *hole { CATCHING_UP } else { CURRENT }}),
        )
        .unwrap();
        check_fields(
            frame(29),
            &json!({"phase":CURRENT,"priorityHole":false,"priorityPending":[],"pending":[]}),
        )
        .unwrap();
        check_fields(frame(32), &json!({"phase":IDLE,"held":false,"positions":[],"ends":[],"timers":[],"channelPushes":[],
            "pending":[],"accountEffects":[],"accountRequests":[],"accountInbox":[],"accountTimers":[],
            "channelEffects":[],"channelRequests":[],"channelInbox":[],"channelTimers":[],"accountPushes":0,"owedResets":0}))
            .unwrap();
        for c in array(&frame(32)["stores"]["channels"]["server"]) {
            let stores = &frame(32)["stores"]["channels"];
            let id = number(&c[0]);
            assert_eq!(
                channel_state(stores, id)[0],
                c[1],
                "{context}, channel {id} did not catch up"
            );
            let stored = records(
                array(&stores["messages"])
                    .iter()
                    .filter(|r| r[0] == id)
                    .map(|r| &r[1]),
            );
            assert_eq!(stored, records(array(&c[3])), "{context}");
        }
    }
    assert_eq!(cases.len(), 8);
}

#[test]
fn integrated_page_reports_and_cap_during_fresh_login_keep_channels_silent() {
    let ids = &[302, 301];
    let mut events = vec![
        page(ids, true),
        json!({"move":{"choice":"launch"}}),
        page(ids, true),
        json!("run"),
        json!({"answer":{"channel":301}}),
        json!({"observe":{"index":0}}),
        tick(30_000, 30_000, 9_999),
    ];
    events.extend(
        [
            "perform",
            "deliver",
            "perform",
            "answer",
            "answerFirstPages",
            "deliver",
            "perform",
            "commitFirstLaunch",
            "deliver",
        ]
        .map(movement),
    );
    events.extend([tick(30_001, 30_001, 10_000), json!("run")]);
    let scripts = [json!({"fresh":true,"limit":null,"resetPage":1,"events":events})];
    let trace = traces(&scripts).next().unwrap();
    let frames = array(&trace["frames"]);
    assert_eq!(frames.len(), events.len());
    let mut before = &trace["initial"];
    for (i, (frame, event)) in frames.iter().zip(&events).enumerate() {
        let accepted = ![0, 4, 5].contains(&i);
        assert_eq!(flag(&frame[0]), accepted, "step {i}: {event}");
        let after = &frame[1];
        check_world_transition(before, accepted, after, event);
        check_stores(&after["stores"]);
        let held = (1..17).contains(&i);
        let started = i >= 14;
        let account_effects = match i {
            1..=6 => json!([[0, 0]]),
            8 => json!([[1, 1]]),
            12 => json!([[7, 2]]),
            15..=17 => json!([[0, 3]]),
            _ => json!([]),
        };
        let account_inbox = match i {
            7 => json!([3]),
            11 => json!([4]),
            14 => json!([7]),
            _ => json!([]),
        };
        let clock = match i {
            0..=5 => json!([0, 0, 0]),
            6..=15 => json!([30000, 30000, 9999]),
            _ => json!([30001, 30001, 10000]),
        };
        let expected = json!({"phase":CATCHING_UP,"held":held,"launchHold":held,"committed":false,
            "known":i >= 2,"priorityKnown":i >= 3,"priorityHole":i >= 3,"cap":held.then_some(0),
            "nextToken":u64::from(i > 0),"clock":clock,"ends":[],"positions":[],
            "pending":match i { 2 => json!([["page",ids,true,[]]]), 16 => json!([["cap",0]]), _ => json!([]) },
            "timers":if (1..16).contains(&i) { json!([[7,0,1,10000,null,0]]) } else { json!([]) },
            "started":started,"channelEffects":[],"channelRequests":[],"channelInbox":[],"channelTimers":[],"kept":[],
            "accountEffects":account_effects,"accountInbox":account_inbox,
            "accountRequests":if i == 9 { json!([[1,0]]) } else { json!([]) }});
        check_fields(after, &expected).unwrap_or_else(|why| panic!("step {i}: {event}: {why}"));
        assert_eq!(
            after["stores"]["account"]["state"],
            if started {
                json!([1, 0, 1700000000, 1])
            } else {
                Value::Null
            }
        );
        if i == 13 {
            reject_changed_field(after, &expected, "started", json!(true));
            reject_changed_field(
                after,
                &expected,
                "channelEffects",
                json!([["read", 0, 301]]),
            );
        }
        before = after;
    }
}

#[test]
fn integrated_replay_checks_raw_store_and_world_invariants() {
    let mut scripts = Vec::new();
    for line in include_str!("world_inputs.jsonl").lines() {
        let mut script: Value = serde_json::from_str(line).unwrap();
        if !script["mode"].as_str().unwrap().starts_with("one") {
            continue;
        }
        let fields = script.as_object_mut().unwrap();
        fields.remove("seed");
        fields.remove("mode");
        for event in fields.get_mut("events").unwrap().as_array_mut().unwrap() {
            match event.as_str() {
                Some("chain") => *event = json!({"chain":{"index":0}}),
                Some("observe") => *event = json!({"observe":{"index":0}}),
                _ => {
                    if let Some(page) = event.get_mut("page") {
                        page["hole"] = json!(false);
                    }
                }
            }
        }
        scripts.push(script);
    }
    let mut steps = 0;
    for (script, trace) in scripts.iter().zip(traces(&scripts)) {
        let mut before = &trace["initial"];
        check_stores(&before["stores"]);
        let events = array(&script["events"]);
        let frames = array(&trace["frames"]);
        assert_eq!(events.len(), frames.len());
        for (event, frame) in events.iter().zip(frames) {
            check_world_transition(before, flag(&frame[0]), &frame[1], event);
            check_stores(&frame[1]["stores"]);
            before = &frame[1];
            steps += 1;
        }
    }
    assert_eq!(scripts.len(), 7);
    assert_eq!(steps, 2400);
}
