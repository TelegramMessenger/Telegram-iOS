mod common;
#[path = "common/guard_rng.rs"]
mod guard_rng;

use guard_rng::draw;
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};

const PROBE_BATCH: usize = 16;

fn obj(name: &str, body: Value) -> Value {
    json!({(name): body})
}
fn next(choice: Value) -> Value {
    obj("next", json!({"choice":choice}))
}
fn indexed(name: &str, i: usize) -> Value {
    obj(name, json!({"i":i}))
}
fn main(choice: Value) -> Value {
    next(obj("main", json!({"c":choice})))
}
fn rx(choice: Value) -> Value {
    next(obj("rx", json!({"c":choice})))
}
fn app(name: &str) -> Value {
    main(json!(name))
}
fn app_at(name: &str, i: usize) -> Value {
    main(indexed(name, i))
}
fn refresh(name: &str) -> Value {
    rx(json!(name))
}
fn refresh_at(name: &str, i: usize) -> Value {
    rx(indexed(name, i))
}
fn quiet() -> Value {
    obj("quiet", json!({"fuel":2000}))
}
fn page(channels: &[usize], hole: bool) -> Value {
    next(obj(
        "firstPage",
        json!({"channels":channels,"holeAbove":hole}),
    ))
}
fn receive(kind: &str, id: usize) -> Value {
    main(obj(
        "mutate",
        json!({"m":{"receive":{"chat":{(kind):{"id":id}},"fromUser":null}}}),
    ))
}
fn change(e: &str, signalled: bool) -> Value {
    rx(obj("serverChange", json!({"e":e,"signalled":signalled})))
}
fn trigger(e: &str) -> Value {
    rx(obj("refreshRequested", json!({"e":e})))
}
fn setup(shape: &str, seed: Option<u64>, alternate_fresh: bool) -> Value {
    let seed = seed.unwrap_or(0);
    let limit = (seed % 3 == 1).then_some(2 + seed / 3 % 5);
    json!({"shape":shape,"date":1700000000,"fresh":alternate_fresh && seed % 2 == 0,
        "page":1+seed/2%3,"limit":limit})
}
fn probe(inputs: &[Value]) -> Vec<Value> {
    inputs
        .chunks(PROBE_BATCH)
        .flat_map(|batch| {
            let serialized: Vec<_> = batch.iter().map(Value::to_string).collect();
            let args: Vec<_> = serialized.iter().map(String::as_str).collect();
            common::run("Guardrank", &args)
                .into_iter()
                .map(|line| serde_json::from_str(&line).unwrap())
                .collect::<Vec<_>>()
        })
        .collect()
}
fn array(v: &Value) -> &[Value] {
    v.as_array()
        .unwrap_or_else(|| panic!("expected array, got {v}"))
}
fn number(v: &Value) -> u64 {
    v.as_u64()
        .unwrap_or_else(|| panic!("expected number, got {v}"))
}
fn flag(v: &Value) -> bool {
    v.as_bool()
        .unwrap_or_else(|| panic!("expected flag, got {v}"))
}
fn frame(v: &Value) -> &Value {
    &array(&v["frames"]).last().expect("test has a move")[1]
}
fn sequence(parts: &[&[Value]]) -> Vec<Value> {
    parts.iter().flat_map(|v| v.iter().cloned()).collect()
}
fn asserted_steps(v: &Value, accepted: &[bool]) {
    let actual: Vec<_> = array(&v["frames"]).iter().map(|f| flag(&f[0])).collect();
    assert_eq!(actual, accepted);
}
fn assert_accepted(v: &Value) {
    for (i, f) in array(&v["frames"]).iter().enumerate() {
        assert!(flag(&f[0]), "rejected step {i}");
    }
}

fn record_agrees(w: &Value, channel: bool, exact: bool) -> bool {
    let by_id = |f: &str| -> BTreeMap<u64, Value> {
        array(&w[f])
            .iter()
            .map(|r| (number(&r[0]), r.clone()))
            .collect()
    };
    let local = by_id("local");
    let server = by_id("server");
    let log = array(&w["log"]);
    let ids: BTreeSet<_> = local
        .keys()
        .copied()
        .chain(log.iter().flat_map(|e| array(&e[2]).iter().map(number)))
        .collect();
    let pts = w["pts"].as_u64().unwrap_or(0);
    ids.into_iter().all(|id| {
        let a = local.get(&id);
        let b = server.get(&id);
        let below = |bound: &Value| bound.as_u64().is_none_or(|bound| id < bound);
        let hole = array(&w["holes"]).iter().any(|h| {
            if channel {
                below(h)
            } else {
                below(&h[1]) && a.into_iter().chain(b).any(|m| m[1] == h[0])
            }
        });
        if exact {
            return a == b || hole;
        }
        let newer = log
            .iter()
            .any(|l| number(&l[0]) > pts && array(&l[2]).contains(&json!(id)));
        let known = log
            .iter()
            .any(|l| number(&l[0]) <= pts && l[1] == 0 && l[2][0] == id);
        (newer || a == b || hole) && (!known || b.is_none() || a.is_some() || hole)
    })
}

fn agreement(w: &Value, exact: bool) -> bool {
    if exact && w["pts"] != w["serverPts"] {
        return false;
    }
    record_agrees(w, false, exact)
        && array(&w["channels"]).iter().all(|c| {
            if array(&w["left"]).contains(&c["id"]) {
                return true;
            }
            if exact && c["pts"] != c["serverPts"] {
                return false;
            }
            if c["pts"].is_null() {
                return array(&c["local"]).is_empty();
            }
            record_agrees(c, true, exact)
        })
}
fn terminal(w: &Value) {
    assert!(w["next"].is_null(), "enabled terminal move {}", w["next"]);
}
fn current(w: &Value) -> bool {
    flag(&w["committed"])
        && flag(&w["known"])
        && !flag(&w["hole"])
        && !array(&w["rows"]).iter().any(|r| {
            array(&w["page"]).contains(&r[0])
                && !flag(&r[1])
                && (!r[2].is_null() || flag(&r[3]) || flag(&r[4]) || number(&r[5]) > 0)
        })
}
fn armed(w: &Value) -> bool {
    !flag(&w["held"]) || (!w["timer"].is_null() && array(&w["timers"]).contains(&w["timer"]))
}

fn until_phase_changes() -> Value {
    let candidates: Vec<_> = [
        "perform",
        "deliver",
        "answer",
        "fire",
        "chDeliver",
        "chAnswer",
        "chFire",
    ]
    .map(|name| indexed(name, 0))
    .into();
    obj(
        "untilPhaseChanges",
        json!({"fuel":200,"candidates":candidates}),
    )
}
fn priority_case(moves: Vec<Value>) -> Value {
    obj(
        "priority",
        json!({"setup":setup("small",None,false),"moves":moves,"size":3}),
    )
}
fn rx_case(moves: Vec<Value>) -> Value {
    obj(
        "refresh",
        json!({"setup":setup("one",None,false),"moves":moves}),
    )
}

#[test]
fn priority_world_transitions() {
    let launched = [app("launch"), app_at("perform", 0)];
    let offline = [
        receive("channel", 302),
        receive("channel", 302),
        receive("user", 201),
        receive("user", 202),
        receive("user", 203),
    ];
    let holed = sequence(&[
        &offline,
        &[app("launch"), page(&[], true), until_phase_changes()],
    ]);
    let cap = next(indexed("fireCap", 0));
    let results = probe(&[
        priority_case(launched.to_vec()),
        priority_case(offline.to_vec()),
        priority_case(sequence(&[
            &offline,
            &[app("launch"), page(&[], false), until_phase_changes()],
        ])),
        priority_case(sequence(&[
            &offline,
            &[
                app("launch"),
                receive("channel", 301),
                page(&[302], false),
                until_phase_changes(),
            ],
        ])),
        priority_case(holed.clone()),
        priority_case(sequence(&[&holed, &[cap.clone()]])),
        priority_case(sequence(&[&holed, &[cap, quiet()]])),
        priority_case(sequence(&[&holed, &[quiet()]])),
        priority_case(vec![app("launch"), quiet(), app("foreground")]),
        priority_case(sequence(&[
            &launched,
            &[app("extLaunch"), app_at("extPerform", 0)],
        ])),
        priority_case(sequence(&[&launched, &[app("kill")]])),
    ]);
    for report in &results {
        assert_accepted(report);
    }

    let launch = frame(&results[0]);
    assert!(flag(&launch["held"]) && armed(launch));
    assert_eq!(launch["phase"], 0);
    assert_eq!(launch["timers"], json!([0]));
    assert_eq!(array(&results[1]["frames"]).last().unwrap()[2], json!([]));
    for report in &results[2..4] {
        let state = frame(report);
        assert_eq!(state["phase"], 1);
        assert!(!flag(&state["held"]) && current(state));
    }
    assert_eq!(frame(&results[2])["heldReads"], json!([]));
    let on_page = frame(&results[3]);
    assert_eq!(on_page["page"], json!([302]));
    assert!(array(&on_page["chRequests"])
        .iter()
        .all(|r| r[1] != 1 || r[2] != 301));

    let held = frame(&results[4]);
    assert_eq!(held["phase"], 0);
    assert!(flag(&held["held"]) && !current(held));
    assert!(!array(&held["heldReads"]).is_empty());
    let cooled = frame(&results[5]);
    assert!(!flag(&cooled["held"]));
    assert_eq!(cooled["heldReads"], json!([]));
    assert_eq!(cooled["phase"], 0);
    for report in &results[6..8] {
        let state = frame(report);
        assert!(agreement(&state["main"], true));
        assert!(!flag(&state["held"]));
        terminal(&report["end"]);
    }
    let foreground = array(&results[8]["frames"]);
    for f in ["requests", "effects", "prio"] {
        assert_eq!(foreground[1][1][f], foreground[2][1][f], "{f}");
    }
    for f in ["prio", "timers"] {
        assert_eq!(frame(&results[9])[f], launch[f], "{f}");
    }
    let killed = frame(&results[10]);
    assert_eq!(killed["prio"], results[10]["initial"]["prio"]);
    assert_eq!(killed["timers"], json!([]));
    let mut missing_cap = launch.clone();
    missing_cap["timers"] = json!([]);
    assert!(!armed(&missing_cap));
    let mut holed_current = on_page.clone();
    holed_current["hole"] = json!(true);
    assert!(!current(&holed_current));
}

#[test]
fn priority_world_domain_holds() {
    let history_setup = json!({"peer":1,"ids":[1,2,3],"nextId":4,"reconciles":false});
    let history_move = |name| obj(name, json!({"peer":1,"space":[null,0]}));
    let hbase = [json!("hold"), history_move("viewOn")];
    let h = |last: Value| {
        obj(
            "history",
            json!({"setup":history_setup,"moves":sequence(&[&hbase,&[last]])}),
        )
    };
    let chat = |peer, mark, pending| json!({"key":{"peer":peer,"thread":null},"server":0,"localMark":mark,"top":5,"pending":pending});
    let inner = |c| json!({"inner":{"c":c}});
    let launch = inner(json!({"main":{"c":"launch"}}));
    let rbase = [launch.clone(), json!("hold")];
    let want = |peer| inner(json!({"rs":{"c":{"want":{"k":{"peer":peer,"thread":null}}}}}));
    let r = |moves: &[Value]| {
        obj(
            "readHeld",
            json!({"setup":setup("small",None,false),
        "chats":[chat(1,0,"validate"),chat(2,3,"push")],"moves":sequence(&[&rbase,moves])}),
        )
    };
    let out = |c| inner(json!({"ob":{"c":c}}));
    let change = |tag, key, pull| out(json!({"change":{"k":{"tag":tag,"key":key},"pull":pull}}));
    let want_out = |i| out(indexed("want", i));
    let privates = [
        launch.clone(),
        change("peerStories", json!({"peer":{"peer":1}}), false),
        change("consumeContents", json!({"peer":{"peer":1}}), false),
        json!("hold"),
    ];
    let kinds = [
        launch,
        change("savedGifs", json!("global"), true),
        change("savedGifs", json!("global"), false),
        change("installedStickers", json!("global"), false),
        json!("hold"),
    ];
    let o = |base: &[Value], moves: &[Value]| {
        obj(
            "outHeld",
            json!({"setup":setup("small",None,false),
        "moves":sequence(&[base,moves])}),
        )
    };
    let values = probe(&[
        h(history_move("validate")),
        h(history_move("rawValidate")),
        h(json!("release")),
        r(&[want(1), want(2), json!("release"), want(1)]),
        o(
            &privates,
            &[want_out(0), want_out(1), json!("release"), want_out(0)],
        ),
        o(
            &kinds,
            &[
                want_out(0),
                want_out(1),
                want_out(2),
                json!("release"),
                want_out(0),
            ],
        ),
    ]);
    assert_eq!(values[0][1], json!([true, true]));
    assert_eq!(values[0][2][0], values[1][2][0]);
    assert_eq!(values[2][2], json!([true, false]));
    assert_eq!(values[3][1], json!([true, true, true]));
    assert_eq!(values[3][2][0], false);
    assert_eq!(values[3][3][0], true);
    assert_eq!(values[3][4][0], true);
    assert_eq!(values[3][5][0], true);
    assert_eq!(
        &array(&values[4][3])[..3],
        &[json!(true), json!(true), json!(2)]
    );
    for (at, accepted) in [(4, false), (5, true), (6, true), (7, true)] {
        assert_eq!(values[4][at][0], accepted);
    }
    assert_eq!(values[5][4], json!([true, true, 3, 2]));
    for (at, accepted) in [(5, false), (6, true), (7, false), (8, true), (9, true)] {
        assert_eq!(values[5][at][0], accepted);
    }
}

const SIGNALED: [u64; 8] = [10, 12, 15, 36, 41, 42, 45, 47];
const ENTRIES: u64 = 50;
const ATTACH: usize = 10;
const REACTIONS: usize = 9;

fn sends(w: &Value) -> Vec<u64> {
    array(&w["effects"])
        .iter()
        .filter(|e| e[0] == "send")
        .map(|e| number(&e[2]))
        .collect()
}

fn rx_valid(w: &Value) -> bool {
    let items = array(&w["entries"]);
    let effects = array(&w["effects"]);
    let requests = array(&w["requests"]);
    let inbox = array(&w["inbox"]);
    let pushes = array(&w["pushes"]);
    let timers = array(&w["timers"]);
    let expected_core = flag(&w["mainCore"]) && !w["mainPts"].is_null();
    let core = &w["core"];
    if expected_core == core.is_null()
        || !items.iter().map(|e| number(&e[0])).eq(0..ENTRIES)
        || !pushes.iter().all(|e| SIGNALED.contains(&number(e)))
        || !items.iter().all(|e| {
            number(&e[2]) <= number(&e[1]) && e[3].as_u64().is_none_or(|v| v <= number(&e[1]))
        })
        || (flag(&w["held"]) && !sends(w).is_empty())
    {
        return false;
    }
    if core.is_null() {
        return effects.is_empty() && requests.is_empty() && inbox.is_empty() && timers.is_empty();
    }
    let entries = array(&core["entries"]);
    if !entries.iter().map(|e| number(&e[0])).eq(0..ENTRIES) {
        return false;
    }
    let n_flight = entries.iter().filter(|e| !e[2].is_null()).count() as u64;
    let active = entries
        .iter()
        .filter(|e| !e[2].is_null() && !flag(&e[5]))
        .count() as u64;
    if core["held"] != w["held"]
        || !flag(&core["launched"])
        || active > 4
        || core["active"] != active
        || core["inFlight"] != n_flight
    {
        return false;
    }

    let flight_ok = |entry: &Value, token: &Value| entries[number(entry) as usize][2] == *token;
    let mut tokens = BTreeSet::new();
    for e in effects.iter().filter(|e| e[0] == "send") {
        if !tokens.insert(number(&e[1])) || !flight_ok(&e[2], &e[1]) {
            return false;
        }
    }
    for r in requests {
        if !tokens.insert(number(&r[0])) || !flight_ok(&r[1], &r[0]) {
            return false;
        }
    }
    for m in inbox {
        if m[0] == "fire" {
            continue;
        }
        if !tokens.insert(number(&m[1])) {
            return false;
        }
        if m[0] == "fail" {
            if !entries.iter().any(|e| e[2] == m[1]) {
                return false;
            }
        } else {
            let item = &items[number(&m[2]) as usize];
            let version = number(&m[3]);
            if !flight_ok(&m[2], &m[1]) || version < number(&item[2]) || version > number(&item[1])
            {
                return false;
            }
        }
    }
    let timer_on_way = |t: &Value| {
        timers.contains(t)
            || inbox.iter().any(|m| m[0] == "fire" && m[1] == *t)
            || effects.iter().any(|e| e[0] == "timer" && e[1] == *t)
    };
    for (item, e) in items.iter().zip(entries) {
        if !e[4].is_null() && !timer_on_way(&e[4]) {
            return false;
        }
        if let Some(t) = e[2].as_u64() {
            if !tokens.contains(&t) || (!flag(&e[5]) && !timer_on_way(&e[2])) {
                return false;
            }
        }
        if let Some(owed) = item[3].as_u64() {
            let answer_covers = !e[2].is_null()
                && inbox
                    .iter()
                    .filter(|m| m[0] == "answer" && m[1] == e[2] && m[2] == item[0])
                    .all(|m| number(&m[3]) >= owed);
            let reset_alternative =
                SIGNALED.contains(&number(&item[0])) && number(&w["resets"]) > 0;
            if !(flag(&e[1])
                || !e[4].is_null()
                || answer_covers
                || pushes.contains(&item[0])
                || reset_alternative)
            {
                return false;
            }
        }
    }
    true
}

fn valid(w: &Value) {
    assert!(rx_valid(w), "refresh invariant failed: {w}");
}
fn rx_synced(w: &Value) -> bool {
    array(&w["entries"]).iter().all(|e| e[3].is_null())
}
fn refreshed(end: &Value) {
    assert!(agreement(&end["main"], true));
    terminal(&end["terminal"]);
    assert!(rx_synced(&end["rx"]));
    assert_eq!(end["rx"]["pushes"], json!([]));
    valid(&end["rx"]);
}
fn versions(r: &Value, entry: usize, stored: u64, owed: Option<u64>) {
    assert_eq!(r["entries"][entry][2], stored);
    assert_eq!(r["entries"][entry][3], json!(owed));
}
fn accepted_stall(before: &Value, item: &Value) {
    match number(&item[0]) {
        0 => assert!(number(&item[1]) < array(&before["effects"]).len() as u64),
        3 => assert_eq!(before["inbox"][number(&item[1]) as usize][0], "fire"),
        4 => assert!(number(&item[1]) < array(&before["timers"]).len() as u64),
        8 => assert!(!flag(&item[2]["held"])),
        other => panic!("non-stall move {other}"),
    }
    valid(&item[2]);
}
fn stall_sequence<'a>(mut before: &'a Value, trace: &'a Value) -> &'a Value {
    for item in array(trace) {
        accepted_stall(before, item);
        before = &item[2];
    }
    before
}

#[test]
fn refresh_world_triggers_failures_and_races() {
    let launched = [app("launch"), quiet()];
    let lost = sequence(&[
        &launched,
        &[change("attachMenuBots", true), app_at("dropOther", 0)],
    ]);
    let reset = sequence(&[&lost, &[app("deliverReset")]]);
    let held = [refresh("hold"), app("launch")];
    let released = sequence(&[&held, &[refresh("release")]]);
    let held_mid = sequence(&[&launched, &[refresh("hold"), trigger("appConfiguration")]]);
    let asked = sequence(&[
        &launched,
        &[
            change("appConfiguration", false),
            trigger("appConfiguration"),
        ],
    ]);
    let failed = sequence(&[
        &asked,
        &[
            refresh_at("perform", 0),
            refresh_at("fail", 0),
            refresh_at("deliver", 0),
        ],
    ]);
    let retried = sequence(&[&failed, &[refresh_at("perform", 1), json!("fireOwed")]]);
    let failed_twice = sequence(&[
        &retried,
        &[
            refresh_at("perform", 1),
            refresh_at("fail", 0),
            refresh_at("deliver", 0),
        ],
    ]);
    let killed = [
        change("availableReactions", false),
        app("launch"),
        refresh_at("perform", 0),
        refresh_at("answer", 0),
        app("kill"),
    ];
    let racing = sequence(&[
        &launched,
        &[
            change("attachMenuBots", true),
            refresh_at("deliverPush", 0),
            refresh_at("perform", 0),
            refresh_at("answer", 0),
            change("attachMenuBots", true),
            refresh_at("deliverPush", 0),
        ],
    ]);
    let raced = sequence(&[&racing, &[refresh_at("deliver", 0)]]);
    let hold_refused = sequence(&[&released, &[refresh("hold")]]);
    let inputs = [
        rx_case(launched.to_vec()),
        rx_case(lost),
        rx_case(reset.clone()),
        rx_case(sequence(&[&reset, &[quiet()]])),
        rx_case(sequence(&[
            &launched,
            &[change("availableReactions", false)],
        ])),
        rx_case(held.to_vec()),
        rx_case(released.clone()),
        rx_case(sequence(&[&released, &[quiet()]])),
        rx_case(hold_refused),
        rx_case(held_mid.clone()),
        rx_case(sequence(&[&held_mid, &[refresh("release")]])),
        rx_case(asked),
        rx_case(failed),
        rx_case(retried),
        rx_case(failed_twice.clone()),
        rx_case(sequence(&[&failed_twice, &[quiet()]])),
        rx_case(killed.to_vec()),
        rx_case(sequence(&[&killed, &[quiet()]])),
        rx_case(racing),
        rx_case(raced.clone()),
        rx_case(sequence(&[&raced, &[quiet()]])),
    ];
    let observed = probe(&inputs);
    for (i, report) in observed.iter().enumerate() {
        if i == 8 {
            asserted_steps(report, &[true, true, true, false]);
        } else {
            assert_accepted(report);
        }
    }
    let f = |i: usize| frame(&observed[i]);

    refreshed(&observed[0]["end"]);
    assert!(array(&f(0)["entries"])
        .iter()
        .all(|entry| entry[3].is_null()));
    versions(f(1), ATTACH, 0, Some(1));
    assert_eq!(f(1)["pushes"], json!([]));
    assert_eq!(f(1)["resets"], 1);
    assert!(!rx_synced(f(1)));
    valid(f(1));
    assert_eq!(sends(f(2)), [10, 12, 15, 36]);
    valid(f(2));
    assert_eq!(f(3)["entries"][ATTACH][2], 1);
    refreshed(&observed[3]["end"]);
    assert!(f(4)["entries"][REACTIONS][3].is_null() && rx_synced(f(4)));
    assert_eq!(f(4)["entries"][REACTIONS][1], 1);
    assert_eq!(f(4)["entries"][REACTIONS][2], 0);

    assert_eq!(f(5)["effects"], json!([]));
    assert_eq!(f(5)["core"]["inFlight"], 0);
    valid(f(5));
    assert_eq!(sends(f(6)), [0, 1, 2, 3]);
    refreshed(&observed[7]["end"]);
    assert_eq!(f(8), f(6), "blocked hold cannot mutate anything");
    assert!(sends(f(9)).is_empty());
    versions(f(9), 0, 0, Some(0));
    assert_eq!(sends(f(10)), [0]);

    assert_eq!(sends(f(11)), [0]);
    versions(f(11), 0, 0, Some(1));
    let last = |i| array(&f(i)["effects"]).last().unwrap();
    assert_eq!(
        last(12),
        &json!(["timer", number(&f(12)["core"]["next"]) - 1, 200])
    );
    assert_eq!(f(12)["core"]["entries"][0][3], 1);
    assert_eq!(sends(f(13)), [0]);
    assert_eq!(last(14)[0], "timer");
    assert_eq!(last(14)[2], 400);
    assert_eq!(f(15)["entries"][0][2], 1);
    refreshed(&observed[15]["end"]);
    assert_eq!(f(15)["core"]["entries"][0][3], 0);

    assert!(f(16)["core"].is_null());
    assert_eq!(f(16)["requests"], json!([]));
    assert_eq!(f(16)["inbox"], json!([]));
    valid(f(16));
    versions(f(16), REACTIONS, 0, Some(1));
    assert_eq!(f(17)["entries"][REACTIONS][2], 1);
    refreshed(&observed[17]["end"]);

    assert_eq!(array(&f(18)["inbox"]).len(), 1);
    versions(f(18), ATTACH, 0, Some(2));
    valid(f(18));
    versions(f(19), ATTACH, 1, Some(2));
    assert_eq!(sends(f(19)), [10]);
    assert_eq!(f(20)["entries"][ATTACH][2], 2);
    refreshed(&observed[20]["end"]);
    assert_eq!(
        last(11),
        &json!(["timer", number(&f(11)["core"]["next"]) - 1, 30000])
    );

    let mut missing_reset = f(1).clone();
    missing_reset["resets"] = json!(0);
    missing_reset["core"]["entries"][ATTACH][4] = Value::Null;
    assert!(!rx_valid(&missing_reset), "owed lost trigger needs a reset");
    let mut overwritten = f(18).clone();
    overwritten["core"]["entries"][ATTACH][1] = json!(false);
    overwritten["core"]["entries"][ATTACH][4] = Value::Null;
    assert!(
        !rx_valid(&overwritten),
        "older answer cannot substitute for newer pending trigger"
    );
}

#[test]
fn refresh_world_stalled_leases() {
    let four_out = sequence(&[
        &[refresh("hold"), app("launch"), refresh("release")],
        &vec![refresh_at("perform", 0); 8],
    ]);
    let expiry = [
        refresh("hold"),
        refresh_at("fire", 0),
        refresh_at("deliver", 0),
    ];
    let observed = probe(&[
        rx_case(vec![app("launch"), obj("stall", json!({"fuel":1000}))]),
        rx_case(four_out.clone()),
        rx_case(sequence(&[&four_out, &expiry])),
        rx_case(sequence(&[&four_out, &expiry, &[refresh("release")]])),
    ]);
    for report in &observed {
        assert_accepted(report);
    }
    let report = &observed[0];
    let phases = array(&report["frames"]);
    let trace = &phases[1][2];
    assert!(array(trace).len() < 1000 && !array(trace).is_empty());
    assert_eq!(stall_sequence(&phases[0][1], trace), frame(report));
    let never = frame(report);
    assert!(array(&never["requests"])
        .iter()
        .map(|r| number(&r[1]))
        .eq(0..ENTRIES));
    assert_eq!(never["core"]["inFlight"], 50);
    assert_eq!(never["core"]["active"], 0);
    assert_eq!(never["inbox"], json!([]));
    assert_eq!(never["timers"], json!([]));
    valid(never);
    let four = frame(&observed[1]);
    assert_eq!(array(&four["requests"]).len(), 4);
    assert_eq!(array(&four["timers"]).len(), 4);
    assert_eq!(four["effects"], json!([]));
    let expired = frame(&observed[2]);
    assert!(sends(expired).is_empty());
    assert_eq!(expired["core"]["active"], 3);
    valid(expired);
    assert_eq!(sends(frame(&observed[3])), [4]);
}

const MAIN_WEIGHTS: [u64; 43] = [
    25, 3, 4, 15, 5, 20, 10, 3, 20, 10, 1, 30, 10, 10, 3, 2, 15, 8, 2, 15, 8, 3, 2, 2, 1, 2, 2, 3,
    15, 20, 10, 3, 20, 10, 3, 3, 1, 1, 2, 20, 10, 10, 2,
];
const REFRESH_WEIGHTS: [u64; 11] = [20, 10, 3, 20, 5, 6, 10, 2, 4, 2, 3];

fn tape(seed: u64, steps: usize, stalls: usize) -> Value {
    let mut state = seed;
    let draws: Vec<_> = (0..3 * steps + stalls).map(|_| draw(&mut state)).collect();
    json!({"draws":draws,"mainWeights":MAIN_WEIGHTS.as_slice(),"refreshWeights":REFRESH_WEIGHTS,
        "steps":steps,"stallSteps":stalls,"size":3})
}

#[test]
fn priority_world_seeded_routing() {
    for batch in (1..=40).collect::<Vec<u64>>().chunks(PROBE_BATCH) {
        let sessions: Vec<_> = batch
            .iter()
            .map(|&seed| {
                obj(
                    "priorityTape",
                    json!({
                        "setup":setup("small",Some(seed),false),"tape":tape(seed,200,0)
                    }),
                )
            })
            .collect();
        for (seed, observed) in batch.iter().zip(probe(&sessions)) {
            assert_eq!(array(&observed["frames"]).len(), 200);
            let mut previous_phase = 0;
            for (i, frame) in array(&observed["frames"]).iter().enumerate() {
                assert!(
                    agreement(&frame["main"], false),
                    "seed {seed}, step {i} lost store agreement"
                );
                let phase = number(&frame["phase"]);
                if phase == 1 && previous_phase != 1 {
                    assert!(
                        current(frame),
                        "seed {seed}, step {i} reported current early"
                    );
                }
                assert!(
                    armed(frame),
                    "seed {seed}, step {i} has a hold without its cap"
                );
                previous_phase = phase;
            }
            assert!(
                agreement(&observed["end"]["main"], true),
                "seed {seed} did not catch up"
            );
            assert!(!flag(&observed["end"]["held"]));
            terminal(&observed["terminal"]);
        }
    }
}

fn refresh_tape(shape: &str, seed: u64, steps: usize, stall_steps: usize) -> Value {
    obj(
        "refreshTape",
        json!({"setup":setup(shape,Some(seed),true),
        "tape":tape(seed,steps,stall_steps),"stall":stall_steps > 0}),
    )
}

#[test]
fn refresh_world_seeded_sessions() {
    for (shape, count, steps) in [("one", 300, 60), ("account", 100, 120)] {
        let mut totals = [0; 3];
        for batch in (1..=count).collect::<Vec<_>>().chunks(PROBE_BATCH) {
            let inputs: Vec<_> = batch
                .iter()
                .map(|&seed| refresh_tape(shape, seed, steps, 0))
                .collect();
            for (seed, session) in batch.iter().zip(probe(&inputs)) {
                let frames = array(&session["frames"]);
                assert_eq!(frames.len(), steps);
                let mut prev = [0; 3];
                for (i, state) in frames.iter().enumerate() {
                    assert!(rx_valid(state), "{shape} seed {seed}, step {i}: {state}");
                    let next = [
                        array(&state["requests"]).len() as u64,
                        array(&state["pushes"]).len() as u64,
                        number(&state["resets"]),
                    ];
                    totals[0] += u64::from(next[0] > prev[0]);
                    totals[1] += u64::from(next[1] < prev[1] && next[2] > prev[2]);
                    totals[2] += u64::from(next[2] < prev[2] && flag(&state["mainCore"]));
                    prev = next;
                }
                refreshed(&session["end"]);
            }
        }
        if shape == "account" {
            assert!(totals.into_iter().all(|n| n > 0), "{totals:?}");
        }
    }
}

#[test]
fn refresh_world_seeded_stall_sessions() {
    for (shape, count, steps, stalls) in [("one", 100, 60, 30), ("account", 30, 120, 40)] {
        for batch in (1..=count).collect::<Vec<_>>().chunks(PROBE_BATCH) {
            let inputs: Vec<_> = batch
                .iter()
                .map(|&seed| refresh_tape(shape, seed, steps, stalls))
                .collect();
            for (seed, session) in batch.iter().zip(probe(&inputs)) {
                let frames = array(&session["frames"]);
                assert_eq!(frames.len(), steps);
                for (i, state) in frames.iter().enumerate() {
                    assert!(rx_valid(state), "{shape} seed {seed}, step {i}: {state}");
                }
                let before = frames.last().unwrap();
                let waiting: Vec<_> = before["core"]["entries"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter(|e| flag(&e[1]) && e[2].is_null())
                    .map(|e| number(&e[0]))
                    .collect();
                assert_eq!(array(&session["random"]).len(), stalls);
                let random = stall_sequence(before, &session["random"]);
                assert!(array(&session["drained"]).len() < 2000);
                let drained = stall_sequence(random, &session["drained"]);
                let end = &session["end"]["rx"];
                assert_eq!(drained, end);
                if end["core"].is_null() {
                    assert!(waiting.is_empty());
                } else {
                    let rows = array(&end["core"]["entries"]);
                    assert!(
                        rows.iter().all(|e| !flag(&e[1]) || !e[2].is_null()),
                        "seed {seed}: due entry was never sent"
                    );
                    for entry in waiting {
                        let token = &rows[entry as usize][2];
                        assert!(
                            !token.is_null()
                                && array(&end["requests"]).contains(&json!([token, entry])),
                            "seed {seed}: request for entry {entry} not observed"
                        );
                    }
                }
            }
        }
    }
}
