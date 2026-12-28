mod common;

use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};
use std::io::{BufRead, BufReader, Write};
use std::path::Path;
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};

fn arr(v: &Value) -> &[Value] {
    v.as_array()
        .unwrap_or_else(|| panic!("expected array: {v}"))
}
fn n(v: &Value) -> u64 {
    v.as_u64()
        .unwrap_or_else(|| panic!("expected natural: {v}"))
}
fn obj(kind: &str, fields: Value) -> Value {
    json!({(kind):fields})
}
fn next(c: Value) -> Value {
    obj("next", json!({"choice":c}))
}
fn atom(name: &str) -> Value {
    next(json!(name))
}
fn case(name: &str, fields: Value) -> Value {
    next(obj(name, fields))
}
fn at(name: &str, i: u64) -> Value {
    case(name, json!({"i":i}))
}
fn zero(name: &str) -> Value {
    at(name, 0)
}
fn peer(kind: &str, id: u64) -> Value {
    obj(kind, json!({"id":id}))
}
fn receive(kind: &str, id: u64) -> Value {
    case(
        "mutate",
        json!({"m":{"receive":{"chat":peer(kind,id),"fromUser":null}}}),
    )
}
fn delete(ids: &[u64]) -> Value {
    case(
        "mutate",
        json!({"m":{"delete":{"chat":peer("user",201),"ids":ids}}}),
    )
}
fn probe(inputs: &[Value]) -> Vec<Value> {
    inputs
        .chunks(16)
        .flat_map(|chunk| {
            let serialized: Vec<_> = chunk.iter().map(Value::to_string).collect();
            let args: Vec<_> = serialized.iter().map(String::as_str).collect();
            common::run("Guardworld", &args)
                .into_iter()
                .map(|v| serde_json::from_str(&v).unwrap())
                .collect::<Vec<_>>()
        })
        .collect()
}
fn cfg(shape: &str, small: bool, limit: Option<u64>) -> Value {
    json!({"shape":shape,"date":1000,"slice":null,"small":small,"fresh":false,"resetPage":50,"limit":limit})
}
fn phase(events: Vec<Value>, drain: Vec<Value>, fuel: usize, stop: Option<&str>) -> Value {
    json!({"events":events,"drain":drain,"fuel":fuel,"stop":stop})
}
fn play(events: Vec<Value>) -> Value {
    phase(events, vec![], 0, None)
}
fn candidates() -> Vec<Value> {
    let mut moves: Vec<_> = [
        "unwatch",
        "perform",
        "deliver",
        "answer",
        "fire",
        "answerAccountReset",
        "commitAccountReset",
        "answerFirstPages",
        "commitFirstLaunch",
        "extPerform",
        "extDeliver",
        "extAnswer",
        "extFire",
        "chPerform",
        "chDeliver",
        "chAnswer",
        "chFire",
        "deliverPush",
        "chDeliverPush",
    ]
    .map(zero)
    .into();
    moves.extend([
        atom("deliverReset"),
        atom("deliverCoveredReset"),
        atom("launch"),
        case("openChannel", json!({"channel":301})),
        case("openChannel", json!({"channel":302})),
    ]);
    moves
}
fn quiesce(events: Vec<Value>) -> Value {
    phase(events, candidates(), 256, None)
}
fn extension(events: Vec<Value>) -> Value {
    phase(
        events,
        ["extPerform", "extDeliver", "extAnswer", "extFire"]
            .map(zero)
            .into(),
        256,
        None,
    )
}
fn app_until(events: Vec<Value>, stop: &str) -> Value {
    phase(
        events,
        ["perform", "deliver", "fire", "answer"].map(zero).into(),
        256,
        Some(stop),
    )
}
fn account(input: Value, phases: Vec<Value>) -> Value {
    obj("account", json!({"input":input,"phases":phases}))
}
fn ph(result: &Value, i: usize) -> &Value {
    &result["phases"][i]
}
fn end(result: &Value, i: usize) -> &Value {
    &ph(result, i)["end"]
}
fn before_drain(result: &Value, i: usize) -> &Value {
    &ph(result, i)["start"]
}
fn fields(actual: &Value, expected: Value) {
    for (k, v) in expected.as_object().unwrap() {
        assert_eq!(&actual[k], v, "field {k}");
    }
}
fn seq_json(result: &Value, i: usize) -> Vec<Value> {
    arr(&ph(result, i)["events"])
        .iter()
        .map(|row| row[0].clone())
        .collect()
}
fn by_id(rows: &[Value]) -> BTreeMap<u64, &Value> {
    rows.iter().map(|r| (n(&r[0]), r)).collect()
}
fn under(v: &Value, key: &Value, id: u64) -> bool {
    arr(v)
        .iter()
        .any(|r| &r[0] == key && (r[1].is_null() || id < n(&r[1])))
}
fn agree(
    local: &[Value],
    server: &[Value],
    log: &Value,
    pts: u64,
    excused: impl Fn(&Value, u64) -> bool,
) {
    let local = by_id(local);
    let server = by_id(server);
    let ids: BTreeSet<_> = local
        .keys()
        .chain(server.keys())
        .copied()
        .chain(arr(log).iter().flat_map(|l| arr(&l[2]).iter().map(n)))
        .collect();
    for id in ids {
        let a = local.get(&id);
        let b = server.get(&id);
        let key = json!(id);
        let hole = a.iter().chain(b.iter()).any(|m| excused(&m[1], id));
        let latest_after = arr(log)
            .iter()
            .any(|l| n(&l[0]) > pts && arr(&l[2]).contains(&key));
        let created = arr(log)
            .iter()
            .any(|l| n(&l[0]) <= pts && l[1] == 0 && l[2][0] == id);
        assert!(
            a == b || hole || latest_after,
            "record {id} differs at pts {pts}: {a:?} {b:?}"
        );
        assert!(
            a.is_some() || b.is_none() || hole || !created,
            "known server record {id} is missing"
        );
    }
}
fn account_agrees(w: &Value) {
    agree(
        arr(&w["messages"]),
        arr(&w["server"]),
        &w["log"],
        w["state"]["pts"].as_u64().unwrap_or(0),
        |peer, id| under(&w["holes"], peer, id),
    );
}
fn channel_state(w: &Value, id: u64) -> &Value {
    arr(&w["channelStates"])
        .iter()
        .find(|row| row[0] == id)
        .map_or(&Value::Null, |r| &r[1])
}
fn channel_agrees(w: &Value, synced: bool) {
    for c in arr(&w["channelServer"]) {
        if arr(&w["left"]).contains(&c[0]) {
            continue;
        }
        let pts = channel_state(w, n(&c[0]))["pts"].as_u64();
        let local: Vec<_> = arr(&w["channelMessages"])
            .iter()
            .filter(|r| r[0] == c[0])
            .map(|r| r[1].clone())
            .collect();
        if synced {
            assert_eq!(pts, c[1].as_u64());
        }
        if let Some(pts) = pts {
            agree(&local, arr(&c[2]), &c[3], pts, |_, id| {
                under(&w["channelHoles"], &c[0], id)
            });
        } else {
            assert!(local.is_empty());
        }
    }
}
fn synced(w: &Value) {
    assert_eq!(w["state"]["pts"], w["serverPts"]);
    account_agrees(w);
}
fn terminal(w: &Value) {
    synced(w);
    channel_agrees(w, true);
    for f in [
        "effects",
        "requests",
        "inbox",
        "timers",
        "resetRequests",
        "resetAnswers",
        "launches",
        "extEffects",
        "extInbox",
        "extRequests",
        "channelEffects",
        "watches",
    ] {
        assert!(arr(&w[f]).is_empty(), "{f}");
    }
    for f in [
        "pushes",
        "owedResets",
        "batchPages",
        "firstLaunchAnswers",
        "channelPushes",
        "channelRequests",
        "channelInbox",
        "channelTimers",
        "extTimers",
    ] {
        assert_eq!(w[f], 0, "{f}");
    }
    assert!(!w["core"].is_null());
}
fn bounded(report: &Value, i: usize) {
    let p = ph(report, i);
    assert!((arr(&p["drained"]).len() as u64) <= n(&p["start"]["bound"]));
    assert!(arr(&p["drained"]).len() < 256, "drain exhausted");
}
fn observed_requests(report: &Value, i: usize, action: &str, source: &str) -> Vec<Value> {
    let p = ph(report, i);
    let choices = candidates();
    let choice = choices.iter().position(|c| c == &zero(action)).unwrap() as u64;
    let mut before = &p["start"];
    let mut output = Vec::new();
    for item in arr(&p["drained"]) {
        if item[0] == choice {
            let row = &before[source][0];
            if source == "effects" && row[0] == "send" {
                output.push(row[2].clone());
            }
            if source == "requests" && row[1][0] == "difference" {
                output.push(row[1].clone());
            }
        }
        before = &item[1];
    }
    output
}

fn receives(k: usize) -> Vec<Value> {
    vec![receive("user", 201); k]
}
fn drops(k: usize) -> Vec<Value> {
    vec![zero("dropPush"); k]
}
fn join(parts: &[&[Value]]) -> Vec<Value> {
    parts.iter().flat_map(|p| p.iter().cloned()).collect()
}

#[test]
fn world_account_recovers_dropped_slices_and_relaunches_from_commits() {
    let standard = cfg("one", false, None);
    let lost = join(&[&receives(3), &drops(3)]);
    let mut sliced = standard.clone();
    sliced["slice"] = json!(1);
    let sliced_events = join(&[&receives(2), &[delete(&[1])], &drops(3)]);
    let gone = join(&[
        &[atom("kill")],
        &receives(3),
        &[delete(&[3, 4, 5, 6])],
        &drops(4),
    ]);
    let down = join(&[&[atom("kill")], &lost]);
    let rows = probe(&[
        obj(
            "peers",
            json!({"peers":[peer("user",201),peer("chat",801),peer("channel",301),"selfUser"]}),
        ),
        obj(
            "translated",
            json!({"input":standard,"chat":peer("user",201),"id":1}),
        ),
        account(standard.clone(), vec![quiesce(lost)]),
        account(
            standard.clone(),
            vec![
                quiesce(vec![]),
                play(vec![
                    receive("user", 201),
                    zero("deliverPush"),
                    zero("perform"),
                    zero("fire"),
                    zero("deliver"),
                    zero("perform"),
                    atom("kill"),
                ]),
                play(vec![atom("launch"), zero("perform"), zero("deliver")]),
                quiesce(vec![]),
            ],
        ),
        account(sliced, vec![quiesce(sliced_events)]),
        account(
            cfg("one", false, Some(2)),
            vec![quiesce(vec![]), quiesce(down.clone())],
        ),
        account(standard.clone(), vec![quiesce(vec![]), quiesce(down)]),
        account(
            cfg("one", false, Some(2)),
            vec![quiesce(vec![]), quiesce(receives(3)), quiesce(gone)],
        ),
        account(
            standard,
            vec![
                quiesce(vec![]),
                quiesce(["addCustom", "addBarrier", "addPrebuilt"].map(atom).into()),
            ],
        ),
    ]);
    assert_eq!(rows[0], json!([[0, 201], [1, 801], [2, 301], [0, 1000]]));
    assert_eq!(
        rows[1],
        json!([[1, [0, 201], 1001, null], [1, [0, 201], 1001, null]])
    );
    fields(
        before_drain(&rows[2], 0),
        json!({"serverPts":4,"pushes":0,"owedResets":3}),
    );
    terminal(end(&rows[2], 0));
    bounded(&rows[2], 0);
    fields(end(&rows[3], 1), json!({"core":null,"inbox":[]}));
    assert_eq!(end(&rows[3], 1)["state"]["pts"], 2);
    let relaunched = end(&rows[3], 2);
    assert_eq!(arr(&relaunched["effects"]).len(), 1);
    assert_eq!(relaunched["effects"][0][2][0], "difference");
    assert_eq!(relaunched["effects"][0][2][1]["pts"], 2);
    assert!(relaunched["effects"][0][2][2].is_null());
    synced(end(&rows[3], 3));
    let sent = observed_requests(&rows[4], 0, "perform", "effects");
    assert_eq!(
        sent.iter()
            .take(3)
            .map(|r| n(&r[1]["pts"]))
            .collect::<Vec<_>>(),
        [1, 2, 3]
    );
    for frame in arr(&ph(&rows[4], 0)["drained"]) {
        assert!(!by_id(arr(&frame[1]["messages"])).contains_key(&1));
    }
    terminal(end(&rows[4], 0));
    let reset = end(&rows[5], 1);
    terminal(reset);
    assert_eq!(reset["state"]["pts"], 4);
    assert_eq!(reset["holes"], json!([[[0, 201], 3]]));
    assert_eq!(
        by_id(arr(&reset["messages"]))
            .keys()
            .copied()
            .collect::<Vec<_>>(),
        [3]
    );
    let no_limit = end(&rows[6], 1);
    synced(no_limit);
    assert_eq!(no_limit["holes"], json!([]));
    assert_eq!(arr(&no_limit["messages"]).len(), 3);
    assert_eq!(arr(&end(&rows[7], 1)["messages"]).len(), 3);
    let ghosted = end(&rows[7], 2);
    terminal(ghosted);
    let messages = by_id(arr(&ghosted["messages"]));
    assert!(!messages.contains_key(&3) && messages.contains_key(&2));
    assert_eq!(ghosted["holes"], json!([[[0, 201], 2]]));
    terminal(end(&rows[8], 1));
    assert_eq!(end(&rows[8], 1)["core"]["queue"], 0);
}

#[test]
fn world_fresh_batches_use_the_answer_snapshot_and_start_channels_at_install() {
    let mut cfg = cfg("small", false, None);
    cfg["fresh"] = json!(true);
    cfg["resetPage"] = json!(1);
    let arrived = vec![
        receive("user", 201),
        receive("user", 202),
        receive("channel", 301),
    ];
    let start = vec![
        atom("launch"),
        zero("perform"),
        zero("deliver"),
        zero("perform"),
    ];
    let answered = vec![
        receive("user", 202),
        zero("answerFirstPages"),
        zero("deliver"),
    ];
    let install = vec![zero("perform"), zero("commitFirstLaunch")];
    let competing = vec![
        zero("perform"),
        obj(
            "storedState",
            json!({"state":{"pts":1,"qts":0,"date":1000,"seq":0}}),
        ),
        zero("commitFirstLaunch"),
    ];
    let rows = probe(&[
        obj("launchRequest", json!({})),
        account(
            cfg.clone(),
            vec![
                play(arrived.clone()),
                play(start.clone()),
                play(vec![zero("answer")]),
                play(answered.clone()),
                play(install),
                quiesce(vec![]),
            ],
        ),
        account(
            cfg.clone(),
            vec![play(join(&[
                &arrived,
                &start,
                &[zero("answer")],
                &answered,
                &competing,
            ]))],
        ),
        account(
            cfg,
            vec![play(join(&[
                &arrived,
                &start,
                &[zero("fail"), zero("deliver")],
            ]))],
        ),
    ]);
    assert_eq!(rows[0], json!(["firstPage", 50, 32]));
    let before = end(&rows[1], 0);
    fields(
        before,
        json!({"state":null,"messages":[],"holes":[],"channelStates":[],"channelMessages":[],
        "channelHoles":[],"channelOwed":[]}),
    );
    account_agrees(before);
    let sent = end(&rows[1], 1);
    assert!(sent["channelCore"].is_null());
    assert_eq!(sent["requests"], json!([[1, ["firstPage", 50, 32]]]));
    let stated = end(&rows[1], 2);
    fields(stated, json!({"requests":[],"inbox":[]}));
    assert_eq!(arr(&stated["launches"]).len(), 1);
    let answered = end(&rows[1], 3);
    assert_eq!(answered["batchPages"], 1);
    assert_eq!(arr(&answered["effects"]).len(), 1);
    assert_eq!(answered["effects"][0][0], "install");
    assert_eq!(answered["effects"][0][2], 1);
    let batch_pts = &answered["effects"][0][3]["pts"];
    assert_eq!(batch_pts, &stated["serverPts"]);
    assert!(n(batch_pts) < n(&answered["serverPts"]));
    let installed = end(&rows[1], 4);
    assert_eq!(installed["batchPages"], 0);
    assert_eq!(installed["state"]["pts"], stated["serverPts"]);
    assert!(!installed["channelCore"].is_null());
    account_agrees(installed);
    channel_agrees(installed, false);
    synced(end(&rows[1], 5));
    let other = end(&rows[2], 0);
    fields(other, json!({"messages":[],"holes":[],"channelCore":null}));
    assert_eq!(
        arr(&other["inbox"]).last().unwrap(),
        &json!(["resetDone",2,{"pts":1,"qts":0,"date":1000,"seq":0}])
    );
    assert_eq!(end(&rows[3], 0)["effects"], json!([["timer", 2, 200]]));
}

#[test]
fn world_covered_reset_depends_on_send_and_answer_order() {
    let cfg = cfg("one", false, None);
    let initial = || quiesce(vec![]);
    let dropped = vec![
        atom("kill"),
        receive("user", 201),
        zero("dropPush"),
        atom("launch"),
    ];
    let started = vec![atom("kill"), atom("launch")];
    let loss = vec![receive("user", 201), zero("dropPush")];
    let scripts = [
        account(
            cfg.clone(),
            vec![
                initial(),
                app_until(dropped.clone(), "request"),
                quiesce(vec![atom("deliverCoveredReset")]),
            ],
        ),
        account(
            cfg.clone(),
            vec![
                initial(),
                app_until(dropped.clone(), "request"),
                play(vec![zero("answer")]),
                quiesce(vec![atom("deliverCoveredReset")]),
            ],
        ),
        account(
            cfg.clone(),
            vec![
                initial(),
                app_until(dropped, "request"),
                quiesce(vec![atom("deliverReset")]),
            ],
        ),
        account(
            cfg.clone(),
            vec![
                initial(),
                app_until(started.clone(), "request"),
                play(loss.clone()),
                quiesce(vec![atom("deliverCoveredReset")]),
            ],
        ),
        account(
            cfg.clone(),
            vec![
                initial(),
                app_until(started, "request"),
                play(join(&[&[zero("answer")], &loss])),
                play(vec![atom("deliverCoveredReset"), atom("deliverReset")]),
                quiesce(vec![]),
            ],
        ),
    ];
    let rows = probe(&scripts);
    let token = |w: &Value| n(&w["core"]["running"][1]);
    let sent = end(&rows[0], 1);
    assert_eq!(sent["owedResets"], 1);
    assert!(token(sent) >= n(&sent["dropToken"]));
    let reqs = arr(&sent["requests"]);
    assert_eq!(reqs.len(), 1);
    assert_eq!(reqs[0][1][0], "difference");
    assert_eq!(n(&reqs[0][1][1]["pts"]) + 1, n(&sent["serverPts"]));
    assert_eq!(seq_json(&rows[0], 2), [json!(true)]);
    assert_eq!(before_drain(&rows[0], 2)["owedResets"], 0);
    assert_eq!(arr(&before_drain(&rows[0], 2)["requests"]).len(), 1);
    assert_eq!(
        observed_requests(&rows[0], 2, "answer", "requests").len(),
        1
    );
    terminal(end(&rows[0], 2));
    let answered = end(&rows[1], 2);
    assert!(arr(&answered["requests"]).is_empty());
    assert_eq!(arr(&answered["inbox"]).len(), 1);
    assert!(token(answered) >= n(&answered["dropToken"]));
    assert_eq!(seq_json(&rows[1], 3), [json!(true)]);
    assert_eq!(before_drain(&rows[1], 3)["owedResets"], 0);
    assert_eq!(
        observed_requests(&rows[1], 3, "answer", "requests").len(),
        0
    );
    terminal(end(&rows[1], 3));
    assert_eq!(
        observed_requests(&rows[2], 2, "answer", "requests").len(),
        2
    );
    let after_send = end(&rows[3], 2);
    assert_eq!(after_send["owedResets"], 1);
    assert_eq!(arr(&after_send["requests"]).len(), 1);
    assert!(token(after_send) < n(&after_send["dropToken"]));
    assert_eq!(seq_json(&rows[3], 3), [json!(true)]);
    assert_eq!(before_drain(&rows[3], 3)["owedResets"], 0);
    assert_eq!(
        observed_requests(&rows[3], 3, "answer", "requests").len(),
        1
    );
    terminal(end(&rows[3], 3));
    let after_answer = end(&rows[4], 2);
    assert_eq!(after_answer["owedResets"], 1);
    assert!(arr(&after_answer["requests"]).is_empty());
    assert_eq!(arr(&after_answer["inbox"]).len(), 1);
    assert_eq!(seq_json(&rows[4], 3), [json!(false), json!(true)]);
    synced(end(&rows[4], 4));
}

#[test]
fn world_extensions_and_channels_have_independent_store_progress() {
    let down = join(&[
        &[atom("kill")],
        &receives(3),
        &drops(3),
        &[atom("extLaunch")],
    ]);
    let small = cfg("small", true, None);
    let channel = |id| receive("channel", id);
    let lost = vec![
        channel(302),
        channel(302),
        receive("user", 201),
        zero("chDropPush"),
        zero("chDropPush"),
        zero("dropPush"),
    ];
    let mut fresh = cfg("small", false, None);
    fresh["fresh"] = json!(true);
    fresh["resetPage"] = json!(1);
    let prep = vec![
        receive("user", 201),
        receive("user", 202),
        channel(301),
        atom("launch"),
        zero("perform"),
        zero("deliver"),
        zero("perform"),
        zero("answer"),
        receive("user", 202),
        zero("answerFirstPages"),
        zero("deliver"),
        zero("perform"),
        zero("commitFirstLaunch"),
    ];
    let record = case("recordPage", json!({"channel":301}));
    let rows = probe(&[
        account(
            cfg("one", false, None),
            vec![quiesce(vec![]), quiesce(down.clone())],
        ),
        account(
            cfg("one", false, None),
            vec![
                quiesce(vec![]),
                extension(vec![receive("user", 201), atom("extLaunch")]),
                quiesce(vec![zero("deliverPush")]),
            ],
        ),
        account(
            cfg("one", false, Some(2)),
            vec![quiesce(vec![]), extension(down), quiesce(vec![])],
        ),
        account(
            small.clone(),
            vec![
                quiesce(vec![]),
                play(vec![receive("user", 201), channel(302), zero("chDropPush")]),
                play(vec![atom("kill")]),
            ],
        ),
        account(
            small.clone(),
            vec![
                quiesce(vec![]),
                quiesce(vec![channel(301), zero("chDeliverPush")]),
            ],
        ),
        account(small.clone(), vec![quiesce(vec![]), quiesce(lost)]),
        account(
            small.clone(),
            vec![
                quiesce(vec![]),
                quiesce(vec![case("leave", json!({"channel":301})), channel(301)]),
                quiesce(vec![case("rejoin", json!({"channel":301}))]),
            ],
        ),
        account(
            small,
            vec![
                quiesce(vec![]),
                quiesce(vec![channel(302), zero("chDeliverPush"), atom("kill")]),
            ],
        ),
        account(
            fresh.clone(),
            vec![
                play(prep.clone()),
                play(vec![record.clone()]),
                play(vec![zero("observe")]),
            ],
        ),
        account(
            fresh,
            vec![
                play(prep),
                play(vec![record, obj("feedPosition", json!({"index":0}))]),
            ],
        ),
        obj(
            "classification",
            json!({"choices":[{"recordPage":{"channel":0}},{"observe":{"i":0}}]}),
        ),
    ]);
    terminal(end(&rows[0], 1));
    assert_eq!(end(&rows[0], 1)["ext"]["status"], 1);
    let ext_wrote = end(&rows[1], 1);
    assert_eq!(ext_wrote["state"]["pts"], ext_wrote["serverPts"]);
    assert_ne!(ext_wrote["core"]["stored"], ext_wrote["state"]);
    terminal(end(&rows[1], 2));
    assert_eq!(
        observed_requests(&rows[1], 2, "perform", "effects")
            .iter()
            .map(|r| n(&r[1]["pts"]))
            .collect::<Vec<_>>(),
        [2]
    );
    let ext_alone = end(&rows[2], 1);
    fields(
        ext_alone,
        json!({"resetRequests":[],"resetAnswers":[],"holes":[]}),
    );
    assert_eq!(
        n(&ext_alone["state"]["pts"]) + 3,
        n(&ext_alone["serverPts"])
    );
    assert_eq!(ext_alone["ext"]["status"], 1);
    synced(end(&rows[2], 2));
    assert!(!arr(&end(&rows[2], 2)["holes"]).is_empty());
    let drop = end(&rows[3], 1);
    assert_eq!(drop["owedResets"], 1);
    assert_eq!(drop["dropMark"], drop["serverPts"]);
    assert_eq!(drop["dropToken"], drop["core"]["nextToken"]);
    assert!(n(&drop["dropToken"]) > 0);
    fields(end(&rows[3], 2), json!({"dropToken":0,"dropMark":0}));
    terminal(end(&rows[4], 0));
    let posted = before_drain(&rows[4], 1);
    assert_eq!(arr(&posted["channelEffects"]).len(), 1);
    assert_eq!(posted["channelEffects"][0][0], "commit");
    assert_eq!(posted["channelEffects"][0][2], 0);
    assert_eq!(
        posted["channelEffects"][0][3],
        json!({"pts":1,"invalidated":null})
    );
    terminal(end(&rows[4], 1));
    assert!(arr(&end(&rows[4], 1)["channelMessages"])
        .iter()
        .any(|r| r[0] == 301 && r[1][0] == 1));
    assert_eq!(before_drain(&rows[5], 1)["owedResets"], 3);
    let recovered = end(&rows[5], 1);
    terminal(recovered);
    assert_eq!(channel_state(recovered, 302)["pts"], 3);
    fields(
        recovered,
        json!({"channelHoles":[[302,2]],"channelOwed":[]}),
    );
    let messages: Vec<_> = arr(&recovered["channelMessages"])
        .iter()
        .map(|r| json!([r[0], r[1][0]]))
        .collect();
    assert_eq!(messages, [json!([302, 2])]);
    assert_eq!(before_drain(&rows[6], 1)["channelPushes"], 0);
    terminal(end(&rows[6], 1));
    terminal(end(&rows[6], 2));
    assert_eq!(channel_state(end(&rows[6], 2), 301)["pts"], 2);
    let killed = before_drain(&rows[7], 1);
    assert_eq!(
        arr(&killed["channelServer"])
            .iter()
            .find(|r| r[0] == 302)
            .unwrap()[1],
        2
    );
    assert_eq!(channel_state(killed, 302)["pts"], 1);
    terminal(end(&rows[7], 1));
    assert_eq!(channel_state(end(&rows[7], 1), 302)["pts"], 2);
    assert_eq!(seq_json(&rows[8], 1), [json!(true)]);
    let old = end(&rows[8], 0);
    let mut positions = arr(&old["pages"]).to_vec();
    let remote = arr(&old["channelServer"])
        .iter()
        .find(|r| r[0] == 301)
        .unwrap();
    positions.push(json!([301, channel_state(old, 301), true, remote[1]]));
    assert_eq!(end(&rows[8], 1)["pages"], json!(positions));
    assert_eq!(seq_json(&rows[8], 2), [json!(true)]);
    for f in ["pages", "channelCore"] {
        assert_eq!(end(&rows[8], 2)[f], end(&rows[9], 1)[f]);
    }
    assert_eq!(end(&rows[8], 2)["pages"], json!([]));
    assert_eq!(rows[10], json!([false, false]));
}

#[test]
fn world_past_reset_preserves_the_extension_write_and_uses_the_reply_floor() {
    let grow = |num| {
        join(&[
            &receives(num),
            &drops(num),
            &vec![atom("deliverReset"); num],
        ])
    };
    let report = probe(&[account(
        cfg("one", true, Some(60)),
        vec![
            quiesce(vec![]),
            app_until(vec![atom("kill"), atom("launch")], "request"),
            extension(join(&[&grow(40), &[atom("extKill"), atom("extLaunch")]])),
            app_until(join(&[&grow(25), &[zero("answer")]]), "reset"),
            extension(vec![atom("extKill"), atom("extLaunch")]),
            extension(join(&[&grow(58), &[atom("extKill"), atom("extLaunch")]])),
            play(vec![zero("answerAccountReset")]),
            quiesce(vec![]),
        ],
    )])
    .pop()
    .unwrap();
    let out = end(&report, 3);
    let replies: Vec<_> = arr(&out["resetRequests"])
        .iter()
        .map(|r| r[1].clone())
        .collect();
    assert_eq!(replies, [out["serverPts"].clone()]);
    assert_eq!(n(&out["state"]["pts"]) + 25, n(&out["serverPts"]));
    let below = end(&report, 6);
    assert_eq!(below["state"]["pts"], below["serverPts"]);
    assert_eq!(n(&below["floor"]) + 58, n(&below["serverPts"]));
    let written = arr(&ph(&report, 7)["drained"])
        .iter()
        .find(|row| {
            row[0]
                == candidates()
                    .iter()
                    .position(|c| c == &zero("commitAccountReset"))
                    .unwrap()
        })
        .unwrap();
    assert_eq!(written[1]["state"]["pts"], below["state"]["pts"]);
    terminal(end(&report, 7));
    bounded(&report, 7);
}

fn key(peer: u64) -> Value {
    json!({"peer":peer,"thread":if peer == 3 { json!(7) } else { Value::Null },
        "kind":if peer == 2 {"reaction"} else {"mention"}})
}
fn counter_index(
    members: &[u64],
    holes: &[(u64, u64)],
    count: u64,
    confirmed: bool,
    version: u64,
) -> Value {
    json!({"members":members,"nonMembers":[],"holes":holes,"count":count,"confirmed":confirmed,"version":version})
}
fn knowing(ids: &[u64]) -> Value {
    counter_index(ids, &[], ids.len() as u64, true, 0)
}
fn counter_config(running: bool, index: Value) -> Value {
    let chat = |peer, server, top, index, name| {
        json!({"key":key(peer),"server":server,"top":top,"index":index,
        "pendingReads":[],"readAll":null,"excused":[],"lastEvent":[],"chat":name,"cleared":false})
    };
    json!({"running":running,"chats":[
        chat(1,json!([10,20]),30,index,json!({"user":{"id":{"id":1}}})),
        chat(2,json!([5]),9,Value::Null,Value::Null),
        chat(3,json!([]),4,Value::Null,json!({"channel":{"id":{"id":3}}})),
    ]})
}
fn ck(name: &str, peer: u64) -> Value {
    case(name, json!({"k":key(peer)}))
}
fn keyed(name: &str, peer: u64, id: u64) -> Value {
    case(name, json!({"k":key(peer),"id":id}))
}
fn member(name: &str, peer: u64, id: u64, delivered: bool) -> Value {
    case(name, json!({"k":key(peer),"id":id,"delivered":delivered}))
}
fn show(peers: &[u64]) -> Value {
    case(
        "show",
        json!({"keys":peers.iter().map(|p|key(*p)).collect::<Vec<_>>()}),
    )
}
fn counter(input: Value, phases: Vec<Value>) -> Value {
    obj("counter", json!({"input":input,"phases":phases}))
}
fn first_request(peer: u64) -> Vec<Value> {
    join(&[
        &[show(&[peer])],
        &["perform", "perform", "fire", "deliver", "perform"].map(zero),
    ])
}
fn counter_drain(events: Vec<Value>, stop: bool, push: bool) -> Value {
    let mut moves = Vec::new();
    if push {
        moves.push(zero("push"));
    }
    moves.extend([1, 2, 3].map(|p| obj("ackHead", json!({"key":key(p)}))));
    moves.extend([1, 2, 3].map(|p| ck("wantReadAll", p)));
    moves.extend([1, 2, 3].map(|p| ck("stats", p)));
    moves.extend(["deliver", "perform"].map(zero));
    if stop {
        return phase(
            events,
            join(&[&moves, &[zero("fire")]]),
            128,
            Some("request"),
        );
    }
    moves.extend([zero("answer"), zero("fire")]);
    phase(events, moves, 128, None)
}
fn cd(events: Vec<Value>) -> Value {
    counter_drain(events, false, true)
}
fn ask(events: Vec<Value>) -> Value {
    counter_drain(events, true, true)
}
fn cchat(w: &Value, peer: u64) -> &Value {
    arr(&w["chats"])
        .iter()
        .find(|r| r["key"]["peer"] == peer)
        .unwrap()
}
fn idx(w: &Value, peer: u64) -> &Value {
    &cchat(w, peer)["index"]
}
fn log_has(w: &Value, name: &str) -> usize {
    arr(&w["log"])
        .iter()
        .filter(|r| r.get(name).is_some())
        .count()
}
fn cquiet(w: &Value) {
    for f in ["effects", "inbox", "timers"] {
        assert_eq!(w[f], 0, "{f}");
    }
    for f in ["requests", "pushes"] {
        assert!(arr(&w[f]).is_empty(), "{f}");
    }
    for c in arr(&w["chats"]) {
        assert!(arr(&c["pendingReads"]).is_empty());
        assert!(c["readAll"].is_null());
    }
}
fn index_shape(w: &Value) {
    for chat in arr(&w["chats"]) {
        let remote = arr(&chat["server"]);
        assert_eq!(
            remote.len(),
            remote.iter().map(n).collect::<BTreeSet<_>>().len()
        );
        assert!(remote
            .iter()
            .map(n)
            .all(|id| id > 0 && id <= n(&chat["top"])));
        let i = &chat["index"];
        if i.is_null() {
            continue;
        }
        let members = arr(&i["members"]);
        let non = arr(&i["nonMembers"]);
        let holes = arr(&i["holes"]);
        let count = n(&i["count"]) as usize;
        assert!(members.len() <= count);
        assert!(!holes.is_empty() || count == members.len());
        assert!(members.windows(2).all(|p| n(&p[0]) < n(&p[1])));
        assert!(non.windows(2).all(|p| n(&p[0]) < n(&p[1])));
        assert!(holes.iter().all(|h| n(&h[0]) <= n(&h[1])));
        assert!(holes.windows(2).all(|p| n(&p[0][1]) < n(&p[1][0])));
        assert!(non.iter().all(|id| !members.contains(id)
            && holes.iter().any(|h| n(&h[0]) <= n(id) && n(id) <= n(&h[1]))));
    }
}

fn known(i: &Value, id: &Value) -> bool {
    arr(&i["members"]).contains(id)
        || arr(&i["nonMembers"]).contains(id)
        || !arr(&i["holes"])
            .iter()
            .any(|r| n(&r[0]) <= n(id) && n(id) <= n(&r[1]))
}
fn flight(w: &Value, c: &Value, id: &Value) -> bool {
    arr(&w["pushes"])
        .iter()
        .any(|p| p[0] == c["key"] && &p[1] == id)
}
fn exempt(w: &Value, c: &Value, id: &Value) -> bool {
    flight(w, c, id) || arr(&c["pendingReads"]).contains(id) || arr(&c["excused"]).contains(id)
}
fn exact(w: &Value, c: &Value) -> bool {
    arr(&c["excused"]).is_empty()
        && arr(&c["pendingReads"]).is_empty()
        && c["readAll"].is_null()
        && arr(&w["pushes"]).iter().all(|p| p[0] != c["key"])
}
fn count_ok(w: &Value, c: &Value) -> bool {
    let i = &c["index"];
    if i.is_null() || i["confirmed"] != true || !c["readAll"].is_null() {
        return true;
    }
    let members = arr(&i["members"]);
    let excused = arr(&c["excused"]);
    let server = arr(&c["server"]);
    let candidates: Vec<_> = (0..=n(&c["top"]) + 1)
        .map(|id| json!(id))
        .filter(|id| (!known(i, id) || excused.contains(id)) && !members.contains(id))
        .collect();
    let surplus = (n(&i["count"]) as usize).saturating_sub(members.len());
    let must = candidates
        .iter()
        .filter(|id| server.contains(id) && !exempt(w, c, id))
        .count();
    let free = candidates.iter().filter(|id| exempt(w, c, id)).count();
    candidates.len() >= surplus
        && must.saturating_sub(surplus) + surplus.saturating_sub(must + free) <= excused.len()
}
fn counter_chat<'a>(w: &'a Value, key: &Value) -> Option<&'a Value> {
    arr(&w["chats"]).iter().find(|c| &c["key"] == key)
}
fn unique(ids: &[Value]) -> bool {
    ids.iter().enumerate().all(|(i, v)| !ids[..i].contains(v))
}
fn latest(c: &Value, id: &Value) -> Option<u64> {
    arr(&c["lastEvent"])
        .iter()
        .find(|e| &e[0] == id)
        .map(|e| n(&e[1]))
}
fn assert_snapshot(w: &Value, row: &Value) {
    assert!(n(&row["answeredAt"]) <= n(&w["seq"]));
    let Some(c) = counter_chat(w, &row["key"]) else {
        return;
    };
    let i = &c["index"];
    let seen = arr(&row["seen"]);
    let server = arr(&c["server"]);
    assert_eq!(n(&row["count"]) as usize, seen.len());
    if let Some(top) = row["top"].as_u64() {
        assert_eq!(row["topCounted"], seen.contains(&json!(top)));
        assert!(seen.iter().map(n).all(|id| id <= top));
        assert!(top <= n(&c["top"]));
    } else {
        let page: Vec<_> = seen
            .iter()
            .filter(|id| n(id) >= n(&row["lo"]) && n(id) <= n(&row["hi"]))
            .cloned()
            .collect();
        assert_eq!(row["page"], json!(page));
    }
    if i["version"] != row["version"] || !c["readAll"].is_null() {
        return;
    }
    assert!(unique(seen) && seen.iter().map(n).all(|id| id > 0 && id <= n(&c["top"])));
    for id in (0..=n(&c["top"]) + 1).map(|id| json!(id)) {
        let agrees = seen.contains(&id) == server.contains(&id);
        assert!(agrees || exempt(w, c, &id));
        let at = n(&row["answeredAt"]);
        if latest(c, &id).is_none_or(|seq| seq < at) {
            assert!(agrees);
        }
        if !i.is_null() && known(i, &id) && arr(&i["members"]).contains(&id) != seen.contains(&id) {
            assert!(
                arr(&c["excused"]).contains(&id)
                    || arr(&c["pendingReads"]).contains(&id)
                    || arr(&w["pushes"])
                        .iter()
                        .any(|p| p[0] == c["key"] && p[1] == id && n(&p[3]) < at)
            );
        }
    }
}
fn read_all_supported(w: &Value, ra: &Value, request: bool) {
    let c = counter_chat(w, &ra["key"]).unwrap();
    let version = n(&ra["version"]);
    if request || !c["readAll"].is_null() {
        assert!(version <= n(&c["readAll"]));
    }
    assert!(version <= n(&c["index"]["version"]));
}
fn counter_holds(w: &Value) {
    index_shape(w);
    for c in arr(&w["chats"]) {
        let i = &c["index"];
        let last = arr(&c["lastEvent"]);
        let ids: Vec<_> = last.iter().map(|e| e[0].clone()).collect();
        assert!(unique(&ids) && last.iter().all(|e| n(&e[1]) < n(&w["seq"])));
        let pending = arr(&c["pendingReads"]);
        assert!(unique(pending));
        if i.is_null() {
            assert!(c["readAll"].is_null());
            continue;
        }
        assert!(arr(&i["holes"])
            .iter()
            .all(|h| n(&h[0]) >= 1 && n(&h[1]) <= n(&c["top"])));
        assert!(pending
            .iter()
            .all(|id| !arr(&i["members"]).contains(id) || arr(&c["excused"]).contains(id)));
        if let Some(v) = c["readAll"].as_u64() {
            assert!(v <= n(&i["version"]));
        } else {
            for id in (0..=n(&c["top"]) + 1).map(|i| json!(i)) {
                if known(i, &id) && !exempt(w, c, &id) {
                    assert_eq!(
                        arr(&i["members"]).contains(&id),
                        arr(&c["server"]).contains(&id)
                    );
                }
            }
        }
        if i["confirmed"] == true && exact(w, c) {
            assert_eq!(n(&i["count"]) as usize, arr(&c["server"]).len());
        }
        assert!(count_ok(w, c), "unfunded count: {c}");
    }
    for push in arr(&w["pushes"]) {
        let c = counter_chat(w, &push[0]).unwrap();
        let seq = n(&push[3]);
        let last = latest(c, &push[1]).unwrap();
        assert!(seq <= last && seq < n(&w["seq"]));
        if last == seq {
            assert_eq!(arr(&c["server"]).contains(&push[1]), push[2] == 0);
        }
    }
    for record in arr(&w["answered"]) {
        if let Some(confirm) = record[1].get("confirm") {
            for row in arr(&confirm["rows"]) {
                assert_snapshot(w, row);
            }
        } else if let Some(fill) = record[1].get("fill") {
            assert_snapshot(w, fill);
        }
    }
    for r in arr(&w["requests"]) {
        if let Some(ra) = r[1].get("readAll") {
            read_all_supported(w, ra, true);
        }
    }
    let effects = arr(&w["effectItems"]);
    for e in effects {
        if let Some(ra) = e["send"]["request"].get("readAll") {
            read_all_supported(w, ra, true);
        }
    }
    let s = &w["core"];
    if s.is_null() {
        return;
    }
    let running = arr(&s["running"]);
    let wanted = arr(&s["wanted"]);
    let tokens: Vec<_> = running.iter().map(|o| o["token"].clone()).collect();
    assert!(unique(&tokens) && tokens.iter().all(|t| n(&t["n"]) < n(&s["nextToken"])));
    assert!(running.len() >= 3 || w["readyRequest"].is_null());
    let inbox = arr(&w["inboxItems"]);
    let wire_at =
        |items: &[Value], kind: &str, t: &Value| items.iter().any(|e| &e[kind]["token"] == t);
    for o in running {
        let t = &o["token"];
        if o["stage"] == "request" {
            assert!(
                wire_at(effects, "send", t)
                    || arr(&w["requests"]).iter().any(|r| r[0] == t["n"])
                    || wire_at(inbox, "answered", t)
            );
        } else {
            assert!(wire_at(effects, "commit", t) || wire_at(inbox, "committed", t));
        }
        if let Some(ra) = o["request"].get("readAll") {
            read_all_supported(w, ra, o["stage"] == "request");
        }
    }
    let requested_reads: Vec<_> = wanted.iter().filter_map(|r| r.get("readAll")).collect();
    let running_reads: Vec<_> = running
        .iter()
        .filter_map(|o| o["request"].get("readAll"))
        .collect();
    for reads in [&requested_reads, &running_reads] {
        assert!(unique(
            &reads.iter().map(|r| r["key"].clone()).collect::<Vec<_>>()
        ));
    }
    for ra in requested_reads {
        read_all_supported(w, ra, true);
        assert!(running_reads
            .iter()
            .all(|r| r["key"] != ra["key"] || n(&r["version"]) < n(&ra["version"])));
    }
    let timers = arr(&w["timerItems"]);
    let on_way = |t: &Value| {
        t.is_null()
            || timers.contains(t)
            || wire_at(effects, "startTimer", t)
            || wire_at(inbox, "timerFired", t)
    };
    for t in [&s["quietTimer"], &s["capTimer"]] {
        assert!(on_way(t));
    }
    assert!(arr(&s["waiting"]).iter().all(|e| on_way(&e["timer"])));
    for name in ["reAskTimers", "settleTimers"] {
        assert!(arr(&s[name]).iter().all(|r| on_way(&r[1])));
    }
    assert!(arr(&s["ended"]).is_empty() && effects.iter().all(|e| e.get("cancel").is_none()));
    assert!(arr(&s["arriving"]).is_empty() || !s["quietTimer"].is_null());
    assert_eq!(s["visible"], w["visible"]);
    let confirmed = |k: &Value| counter_chat(w, k).is_some_and(|c| c["index"]["confirmed"] == true);
    let will_feed = |k: &Value| {
        counter_chat(w, k).is_some_and(|c| {
            !c["index"].is_null()
                && arr(&w["visible"]).contains(k)
                && !arr(&w["told"]).contains(&json!([k, c["index"]["confirmed"]]))
        })
    };
    let covered = |k: &Value| {
        arr(&s["arriving"]).contains(k)
            || arr(&s["unsettled"]).contains(k)
            || wanted.iter().any(|q| &q["confirm"]["key"] == k)
            || arr(&s["reAskTimers"]).iter().any(|e| &e[0] == k)
    };
    let confirms = |o: &Value, k: &Value| {
        o["request"]["confirm"]["keys"]
            .as_array()
            .is_some_and(|keys| keys.contains(k))
    };
    for k in arr(&w["visible"]) {
        assert!(
            confirmed(k) || will_feed(k) || covered(k) || running.iter().any(|o| confirms(o, k))
        );
    }
    for o in running.iter().filter(|o| o["stage"] == "committing") {
        if let Some(keys) = o["request"]["confirm"]["keys"].as_array() {
            for x in inbox {
                let c = &x["committed"];
                if c["token"] != o["token"] || c["result"]["done"].is_null() {
                    continue;
                }
                let again = arr(&c["result"]["done"]["again"]);
                for k in keys {
                    assert!(
                        !arr(&w["visible"]).contains(k)
                            || again.contains(k)
                            || confirmed(k)
                            || will_feed(k)
                            || covered(k)
                    );
                }
            }
        }
    }
}

fn check_all_counter_frames(row: &Value) {
    counter_holds(&row["initial"]);
    for phase in arr(&row["phases"]) {
        for name in ["events", "drained"] {
            for row in arr(&phase[name]) {
                counter_holds(&row[1]);
            }
        }
    }
}

#[test]
fn counter_world_confirms_pages_reads_and_retries_from_raw_indexes() {
    let start = counter_config(true, Value::Null);
    let knows = counter_config(true, knowing(&[10, 20]));
    let m = |id| member("member", 1, id, true);
    let lost_seen = || member("seen", 1, 10, false);
    let read = || keyed("readLocal", 1, 10);
    let ack = || keyed("ack", 1, 10);
    let all = || ck("readAllLocal", 1);
    let want = || ck("wantReadAll", 1);
    let answer = || ["answer", "deliver", "perform"].map(zero);
    let launch = || json!("launch");
    let kill = || json!("kill");
    let seed_holes = obj(
        "seedIndex",
        json!({"key":key(1),"version":0,"top":30,"count":2,"confirmed":true,"seen":[]}),
    );
    let read_all_answered = vec![all(), want(), zero("perform"), zero("answer")];
    let start_zero = vec![all()];
    let guard_moves = join(&[&[read(), show(&[])], &first_request(1), &answer()]);
    let ack_race = join(&[
        &[read()],
        &first_request(1),
        &[zero("answer"), ack(), zero("deliver"), zero("perform")],
    ]);
    let rows = probe(&[
        counter(
            start.clone(),
            vec![
                cd(vec![show(&[1])]),
                play(vec![lost_seen()]),
                cd(vec![show(&[]), show(&[1])]),
            ],
        ),
        counter(
            start.clone(),
            vec![
                play(first_request(1)),
                play(join(&[&[m(31)], &answer(), &[zero("push")]])),
            ],
        ),
        counter(knows.clone(), vec![play(vec![read()]), play(vec![ack()])]),
        counter(knows.clone(), vec![cd(start_zero.clone())]),
        counter(knows.clone(), vec![cd(vec![all(), ck("page", 1)])]),
        counter(
            knows.clone(),
            vec![
                play(vec![
                    all(),
                    m(31),
                    want(),
                    zero("deliver"),
                    zero("perform"),
                    zero("answer"),
                    zero("deliver"),
                    zero("perform"),
                    zero("push"),
                ]),
                play(vec![ck("page", 1)]),
            ],
        ),
        counter(
            knows.clone(),
            vec![cd(vec![
                all(),
                want(),
                zero("perform"),
                m(31),
                zero("push"),
                all(),
                zero("answer"),
                zero("deliver"),
                zero("perform"),
            ])],
        ),
        counter(
            knows.clone(),
            vec![
                play(read_all_answered.clone()),
                play(vec![m(31), zero("push"), all()]),
            ],
        ),
        counter(
            knows.clone(),
            vec![play(join(&[&read_all_answered, &[all()]]))],
        ),
        counter(
            knows.clone(),
            vec![cd(vec![show(&[1])]), play(guard_moves), cd(vec![ack()])],
        ),
        counter(
            knows.clone(),
            vec![
                play(first_request(1)),
                cd(join(&[&[m(25), zero("push")], &answer()])),
            ],
        ),
        counter(
            start.clone(),
            vec![
                play(first_request(1)),
                cd(vec![kill(), launch(), show(&[1])]),
            ],
        ),
        counter(
            start.clone(),
            vec![cd(vec![seed_holes.clone(), ck("jump", 1)])],
        ),
        counter(knows.clone(), vec![cd(ack_race)]),
        counter(
            start,
            vec![play(vec![
                seed_holes,
                ck("jump", 1),
                all(),
                zero("perform"),
                zero("answer"),
                zero("deliver"),
                zero("perform"),
            ])],
        ),
        counter(
            knows,
            vec![play(vec![
                member("seen", 1, 10, true),
                member("member", 1, 25, false),
                ck("page", 1),
                zero("push"),
            ])],
        ),
    ]);
    for row in &rows {
        for p in arr(&row["phases"]) {
            index_shape(&p["end"]);
        }
    }
    let confirm = json!({"confirm":{"keys":[key(1)]}});
    let shown = end(&rows[0], 0);
    fields(
        idx(shown, 1),
        json!({"confirmed":true,"count":2,"holes":[[1,30]]}),
    );
    assert_eq!(shown["log"], json!([confirm]));
    assert_eq!(cchat(end(&rows[0], 1), 1)["excused"], json!([10]));
    assert_eq!(idx(end(&rows[0], 1), 1)["count"], 2);
    fields(
        idx(end(&rows[0], 2), 1),
        json!({"count":1,"confirmed":true}),
    );
    assert_eq!(cchat(end(&rows[0], 2), 1)["excused"], json!([]));
    assert_eq!(arr(&end(&rows[1], 0)["requests"]).len(), 1);
    fields(
        idx(end(&rows[1], 1), 1),
        json!({"confirmed":true,"count":3,"members":[31]}),
    );
    assert_eq!(arr(&cchat(end(&rows[1], 1), 1)["server"]).len(), 3);
    fields(
        idx(end(&rows[2], 0), 1),
        json!({"confirmed":true,"count":1}),
    );
    assert_eq!(cchat(end(&rows[2], 0), 1)["pendingReads"], json!([10]));
    fields(
        cchat(end(&rows[2], 1), 1),
        json!({"server":[20],"pendingReads":[]}),
    );
    assert_eq!(idx(end(&rows[2], 1), 1)["count"], 1);
    let all_done = end(&rows[3], 0);
    fields(idx(all_done, 1), json!({"confirmed":true,"count":0}));
    fields(cchat(all_done, 1), json!({"server":[],"readAll":null}));
    assert_eq!(
        all_done["log"],
        json!([{"readAll":{"key":key(1),"version":idx(before_drain(&rows[3],0),1)["version"]}}])
    );
    assert_eq!(cchat(before_drain(&rows[3], 0), 1)["cleared"], false);
    fields(
        idx(before_drain(&rows[4], 0), 1),
        json!({"confirmed":false,"count":0}),
    );
    fields(
        idx(end(&rows[4], 0), 1),
        json!({"confirmed":true,"count":0}),
    );
    fields(
        cchat(end(&rows[5], 0), 1),
        json!({"server":[],"excused":[31]}),
    );
    assert_eq!(idx(end(&rows[5], 0), 1)["count"], 1);
    assert_eq!(idx(end(&rows[5], 1), 1)["count"], 0);
    assert_eq!(cchat(end(&rows[5], 1), 1)["excused"], json!([]));
    let twice = before_drain(&rows[6], 0);
    assert!(!cchat(twice, 1)["readAll"].is_null());
    assert_eq!(idx(twice, 1)["confirmed"], false);
    assert_eq!(arr(&twice["log"]).len(), 1);
    fields(
        idx(end(&rows[6], 0), 1),
        json!({"confirmed":true,"count":0}),
    );
    assert!(cchat(end(&rows[6], 0), 1)["readAll"].is_null());
    assert_eq!(arr(&end(&rows[6], 0)["log"]).len(), 2);
    assert_eq!(cchat(end(&rows[7], 0), 1)["cleared"], true);
    assert_eq!(cchat(end(&rows[7], 1), 1)["cleared"], false);
    assert_eq!(cchat(end(&rows[8], 0), 1)["cleared"], true);
    for (stage, confirmed, count) in [(0, true, 2), (1, false, 1), (2, true, 1)] {
        fields(
            idx(end(&rows[9], stage), 1),
            json!({"confirmed":confirmed,"count":count}),
        );
    }
    assert_eq!(idx(before_drain(&rows[10], 1), 1)["count"], 3);
    assert_eq!(arr(&before_drain(&rows[10], 1)["log"]).len(), 1);
    fields(
        idx(end(&rows[10], 1), 1),
        json!({"confirmed":true,"count":3}),
    );
    assert_eq!(arr(&end(&rows[10], 1)["log"]).len(), 2);
    fields(
        idx(end(&rows[11], 1), 1),
        json!({"confirmed":true,"count":2}),
    );
    assert_eq!(arr(&end(&rows[11], 1)["log"]).len(), 2);
    fields(
        idx(end(&rows[12], 0), 1),
        json!({"members":[10,20],"holes":[]}),
    );
    assert_eq!(
        end(&rows[12], 0)["log"],
        json!([{"fill":{"key":key(1),"lo":1,"hi":30}}])
    );
    assert_eq!(idx(before_drain(&rows[13], 0), 1)["count"], 1);
    assert_eq!(cchat(before_drain(&rows[13], 0), 1)["server"], json!([20]));
    fields(
        idx(end(&rows[13], 0), 1),
        json!({"confirmed":true,"count":1}),
    );
    fields(idx(end(&rows[14], 0), 1), json!({"members":[],"count":0}));
    assert!(arr(&cchat(end(&rows[15], 0), 1)["excused"]).contains(&json!(10)));
    assert_eq!(idx(end(&rows[15], 0), 1)["count"], 1);
    assert_eq!(arr(&cchat(end(&rows[15], 0), 1)["server"]).len(), 2);
}

#[test]
fn counter_world_raced_snapshots_and_kept_events_are_accounted_for() {
    let start = counter_config(true, Value::Null);
    let m = |id, delivered| member("member", 1, id, delivered);
    let s = |id, delivered| member("seen", 1, id, delivered);
    let d = |id, delivered| member("delete", 1, id, delivered);
    let push = |i| at("push", i);
    let answer = || ["answer", "deliver", "perform"].map(zero);
    let shown = || cd(vec![show(&[1])]);
    let holed3 = obj(
        "seedIndex",
        json!({"key":key(1),"version":0,"top":30,"count":3,"confirmed":false,"seen":[]}),
    );
    let listed = || {
        obj(
            "resetListed",
            json!({"peers":[{"user":{"id":{"id":1}}},{"channel":{"id":{"id":3}}}]}),
        )
    };
    let mut stale = counter_config(true, knowing(&[10]));
    stale["chats"][1]["index"] = knowing(&[]);
    stale["chats"][1]["excused"] = json!([3]);
    let mut different = counter_config(true, counter_index(&[5], &[(6, 10)], 2, false, 0));
    different["chats"][0]["server"] = json!([7, 8]);
    let mut excused = different.clone();
    excused["chats"][0]["excused"] = json!([5]);
    let mut surplus = counter_config(true, counter_index(&[1, 7, 10], &[(10, 10)], 4, false, 0));
    surplus["chats"][0]["server"] = json!([1, 10, 7, 11]);
    surplus["chats"][0]["excused"] = json!([11]);
    let mut kept_out = counter_config(true, counter_index(&[12], &[(1, 10)], 1, true, 3));
    kept_out["chats"][0]["server"] = json!([]);
    kept_out["chats"][0]["top"] = json!(10);
    kept_out["chats"][0]["pendingReads"] = json!([12]);
    let wrong = vec![
        m(12, true),
        s(12, true),
        push(1),
        ck("page", 1),
        m(5, true),
        push(1),
        push(0),
        ck("page", 1),
        m(12, false),
        keyed("readLocal", 1, 12),
        keyed("ack", 1, 12),
        m(12, false),
    ];
    let rows = probe(&[
        counter(
            start.clone(),
            vec![
                shown(),
                cd(vec![
                    m(5, true),
                    push(0),
                    ck("stats", 1),
                    zero("perform"),
                    zero("fire"),
                    zero("deliver"),
                    zero("perform"),
                    zero("answer"),
                    zero("deliver"),
                    zero("perform"),
                    zero("deliver"),
                    m(6, true),
                    push(0),
                ]),
            ],
        ),
        counter(
            start.clone(),
            vec![
                play(vec![holed3]),
                cd(join(&[
                    &[show(&[1]), ck("jump", 1)],
                    &[
                        "perform", "perform", "perform", "fire", "deliver", "perform", "answer",
                        "answer",
                    ]
                    .map(zero),
                    &[at("deliver", 1), zero("perform")],
                ])),
            ],
        ),
        counter(
            start.clone(),
            vec![cd(join(&[
                &[
                    ck("page", 1),
                    m(25, true),
                    push(0),
                    m(26, true),
                    push(0),
                    m(30, false),
                ],
                &first_request(1),
                &[
                    zero("answer"),
                    d(30, true),
                    push(0),
                    zero("deliver"),
                    zero("perform"),
                ],
            ]))],
        ),
        counter(
            start.clone(),
            vec![
                shown(),
                ask(vec![m(25, true), push(0), m(26, true), push(0)]),
                cd(vec![zero("answer"), d(10, true), push(0)]),
            ],
        ),
        counter(
            start.clone(),
            vec![
                shown(),
                ask(vec![m(25, true), push(0)]),
                play(vec![s(25, true), zero("answer")]),
            ],
        ),
        counter(
            start.clone(),
            vec![
                shown(),
                ask(vec![m(25, true), push(0), s(25, false)]),
                play(vec![zero("answer"), m(25, true), push(0)]),
            ],
        ),
        counter(
            start.clone(),
            vec![
                ask(vec![
                    ck("reset", 2),
                    member("member", 2, 1, false),
                    member("member", 2, 6, true),
                    push(0),
                    show(&[2]),
                ]),
                cd(vec![
                    zero("answer"),
                    member("delete", 2, 5, true),
                    member("delete", 2, 1, false),
                    ck("page", 2),
                    push(0),
                ]),
            ],
        ),
        counter(
            start.clone(),
            vec![
                ask(vec![
                    ck("reset", 1),
                    ck("jump", 1),
                    m(31, true),
                    push(0),
                    m(32, false),
                    ck("reset", 1),
                ]),
                play(join(&[&[m(33, true)], &answer()])),
                play(vec![push(0)]),
            ],
        ),
        counter(excused, vec![play(vec![ck("page", 1)])]),
        counter(different, vec![play(vec![ck("page", 1)])]),
        counter(surplus, vec![play(vec![ck("page", 1)])]),
        counter(stale.clone(), vec![play(vec![listed()])]),
        counter(
            counter_config(false, Value::Null),
            vec![play(vec![listed(), json!("launch")])],
        ),
        counter(
            counter_config(true, knowing(&[10, 20])),
            vec![play(vec![keyed("readLocal", 1, 10), ck("reset", 1)])],
        ),
        counter(stale, vec![play(vec![ck("reset", 1)])]),
        counter(
            start.clone(),
            vec![
                shown(),
                play(vec![m(31, true), json!("kill"), zero("lose")]),
            ],
        ),
        counter(
            counter_config(false, Value::Null),
            vec![cd(vec![show(&[1]), json!("launch")])],
        ),
        counter(
            start.clone(),
            vec![
                shown(),
                counter_drain(vec![m(25, true), push(0)], true, false),
                play(vec![zero("answer")]),
                cd(vec![s(10, true), push(0)]),
            ],
        ),
        counter(
            kept_out,
            vec![play(vec![obj(
                "applyPush",
                json!({"key":key(1),"push":{"key":key(1),"id":12,"kind":"member","seq":0}}),
            )])],
        ),
        counter(
            start.clone(),
            vec![
                shown(),
                counter_drain(
                    vec![m(25, true), s(10, false), d(15, true), push(1)],
                    true,
                    false,
                ),
                play(answer().into()),
                cd(vec![push(0)]),
            ],
        ),
        counter(
            start.clone(),
            vec![
                shown(),
                cd(vec![s(10, false), m(25, false), d(15, true), push(0)]),
            ],
        ),
        counter(
            start,
            vec![
                play(vec![listed()]),
                play(wrong[..8].to_vec()),
                play(wrong[8..].to_vec()),
            ],
        ),
    ]);
    for i in [1, 2, 3, 4, 5, 6, 7, 8, 10, 15, 17, 19, 20, 21] {
        check_all_counter_frames(&rows[i]);
    }
    let e = |r, p| end(&rows[r], p);
    let b = |r, p| before_drain(&rows[r], p);
    assert_eq!(idx(b(0, 1), 1)["confirmed"], false);
    assert_eq!(idx(e(0, 1), 1)["confirmed"], true);
    cquiet(e(0, 1));
    assert_eq!(log_has(b(1, 1), "fill"), 1);
    assert!(arr(&b(1, 1)["requests"]).is_empty());
    assert_eq!(idx(b(1, 1), 1)["count"], 2);
    assert_eq!(idx(e(1, 1), 1)["confirmed"], true);
    assert_eq!(log_has(e(1, 1), "fill"), 2);
    cquiet(e(1, 1));
    counter_holds(e(1, 1));
    fields(
        idx(b(2, 0), 1),
        json!({"members":[25,26],"confirmed":false}),
    );
    assert!(arr(&cchat(b(2, 0), 1)["excused"]).contains(&json!(30)));
    assert_eq!(arr(&b(2, 0)["log"]).len(), 1);
    fields(idx(e(2, 0), 1), json!({"confirmed":true,"count":4}));
    assert_eq!(cchat(e(2, 0), 1)["excused"], json!([]));
    assert_eq!(arr(&e(2, 0)["log"]).len(), 2);
    fields(idx(b(3, 2), 1), json!({"confirmed":false,"count":2}));
    fields(idx(e(3, 2), 1), json!({"confirmed":true,"count":3}));
    assert_eq!(cchat(e(3, 2), 1)["server"], json!([20, 25, 26]));
    assert_eq!(arr(&e(3, 2)["log"]).len(), 3);
    cquiet(e(3, 2));
    for i in [4, 5] {
        let frame = e(i, 2);
        let answer = arr(&frame["answered"])
            .iter()
            .find_map(|r| r[1]["confirm"]["rows"].as_array())
            .unwrap();
        let row = answer.iter().find(|r| r["key"] == key(1)).unwrap();
        let c = cchat(frame, 1);
        assert_eq!(c["index"]["version"], row["version"]);
        assert!(!arr(&row["seen"]).contains(&json!(25)));
        if i == 4 {
            assert!(
                arr(&c["index"]["members"]).contains(&json!(25))
                    && !arr(&c["excused"]).contains(&json!(25))
            );
            assert!(arr(&frame["pushes"])
                .iter()
                .any(|p| p[1] == 25 && n(&p[3]) < n(&row["answeredAt"])));
        } else {
            assert!(arr(&c["server"]).contains(&json!(25)));
            assert!(latest(c, &json!(25)).is_some_and(|last| last >= n(&row["answeredAt"])));
        }
    }
    fields(
        idx(b(6, 1), 2),
        json!({"holes":[[1,9]],"confirmed":true,"count":1}),
    );
    fields(idx(e(6, 1), 2), json!({"confirmed":true,"count":1}));
    assert_eq!(cchat(e(6, 1), 2)["server"], json!([6]));
    assert_eq!(arr(&e(6, 1)["log"]).len(), 2);
    cquiet(e(6, 1));
    fields(
        idx(e(7, 1), 1),
        json!({"holes":[],"count":4,"confirmed":false}),
    );
    assert_eq!(idx(e(7, 2), 1)["count"], 5);
    assert_eq!(arr(&cchat(e(7, 2), 1)["server"]).len(), 5);
    fields(idx(e(8, 0), 1), json!({"confirmed":true,"holes":[[6,10]]}));
    assert!(count_ok(e(8, 0), cchat(e(8, 0), 1)));
    assert!(!exact(e(8, 0), cchat(e(8, 0), 1)));
    assert!(!count_ok(e(9, 0), cchat(e(9, 0), 1)));
    assert_eq!(idx(e(10, 0), 1)["confirmed"], true);
    assert!(count_ok(e(10, 0), cchat(e(10, 0), 1)));
    fields(idx(e(11, 0), 1), json!({"count":2,"confirmed":true}));
    assert_eq!(idx(&rows[11]["initial"], 2)["confirmed"], true);
    assert_eq!(idx(e(11, 0), 2)["confirmed"], false);
    for field in ["members", "holes", "count"] {
        assert_eq!(idx(&rows[11]["initial"], 2)[field], idx(e(11, 0), 2)[field]);
    }
    assert_eq!(cchat(e(11, 0), 2)["excused"], json!([3]));
    assert!(
        !idx(e(12, 0), 1).is_null()
            && idx(e(12, 0), 2).is_null()
            && idx(e(12, 0), 3).is_null()
            && !e(12, 0)["core"].is_null()
    );
    fields(idx(e(13, 0), 1), json!({"confirmed":false,"count":1}));
    fields(
        idx(e(14, 0), 1),
        json!({"confirmed":true,"count":2,"holes":[[1,30]]}),
    );
    assert_eq!(e(15, 1)["pushes"], json!([]));
    assert_eq!(cchat(e(15, 1), 1)["excused"], json!([31]));
    assert_eq!(idx(e(16, 0), 1)["confirmed"], true);
    assert_eq!(e(16, 0)["log"], json!([{"confirm":{"keys":[key(1)]}}]));
    assert_eq!(arr(&e(17, 1)["requests"]).len(), 1);
    fields(idx(b(17, 3), 1), json!({"nonMembers":[10],"count":2}));
    assert!(n(&idx(e(17, 2), 1)["version"]) < n(&idx(b(17, 3), 1)["version"]));
    assert_eq!(cchat(e(17, 3), 1)["server"], json!([20, 25]));
    fields(idx(e(17, 3), 1), json!({"count":2,"confirmed":true}));
    fields(
        idx(e(18, 0), 1),
        json!({"count":0,"confirmed":false,"holes":[[1,10]],"version":5}),
    );
    assert_eq!(arr(&e(19, 1)["requests"]).len(), 1);
    assert_eq!(
        arr(&e(19, 1)["pushes"])
            .iter()
            .map(|r| n(&r[1]))
            .collect::<Vec<_>>(),
        [25]
    );
    fields(
        idx(e(19, 2), 1),
        json!({"count":2,"confirmed":true,"version":idx(e(19,1),1)["version"]}),
    );
    fields(idx(b(19, 3), 1), json!({"count":2,"members":[25]}));
    fields(idx(e(19, 3), 1), json!({"count":2,"confirmed":true}));
    assert_eq!(cchat(e(19, 3), 1)["server"], json!([20, 25]));
    assert_eq!(cchat(b(20, 1), 1)["excused"], json!([10, 25]));
    assert_eq!(idx(b(20, 1), 1)["confirmed"], false);
    fields(
        idx(e(20, 1), 1),
        json!({"count":2,"confirmed":true,"version":idx(b(20,1),1)["version"]}),
    );
    assert_eq!(cchat(e(20, 1), 1)["excused"], json!([10, 25]));
    fields(
        idx(e(21, 1), 1),
        json!({"confirmed":true,"count":3,"members":[5,12]}),
    );
    fields(
        cchat(e(21, 1), 1),
        json!({"server":[10,20,5],"excused":[12]}),
    );
    fields(idx(e(21, 2), 1), json!({"confirmed":true,"count":2}));
    fields(
        cchat(e(21, 2), 1),
        json!({"readAll":null,"pendingReads":[],"excused":[12]}),
    );
    assert!(arr(&e(21, 2)["pushes"]).iter().all(|p| p[0] != key(1)));
    assert_eq!(arr(&cchat(e(21, 2), 1)["server"]).len(), 4);
}

#[test]
fn integrated_world_launch_clock_and_history_ownership() {
    let mut config = cfg("small", true, None);
    config["date"] = json!(1700000000);
    let integrated = |i, fine, events| {
        obj(
            "integrated",
            json!({"input":i,"fine":fine,"phases":[play(events)]}),
        )
    };
    let top = |peer, new_state| obj("top", json!({"peer":peer,"newState":new_state}));
    let received = receive("user", 201);
    let all_history_keys = [603, 606, 609, 2404, 905, 908];
    let mut page_moves = vec![received.clone()];
    page_moves.extend(all_history_keys.map(|k| top(k, true)));
    page_moves.push(top(603, false));
    let mut fresh = config.clone();
    fresh["fresh"] = json!(true);
    let rows = probe(&[
        integrated(
            config.clone(),
            false,
            vec![
                atom("launch"),
                obj("tick", json!({"wall":10000,"up":10000,"connected":10000})),
                json!("run"),
                atom("kill"),
            ],
        ),
        integrated(fresh, false, vec![atom("launch")]),
        integrated(config, true, page_moves),
        obj("refusal", json!({"page":17,"named":999,"left":[5]})),
        obj("refusal", json!({"page":17,"named":999,"left":[]})),
        obj("refusal", json!({"page":17,"named":17,"left":[6]})),
    ]);
    let f = arr(&ph(&rows[0], 0)["events"]);
    assert!(f.iter().all(|e| e[0] == true));
    fields(
        &f[0][1],
        json!({"launched":true,"launchHold":true,"held":true,"started":true,"timer":0,"timers":[[0,10000]]}),
    );
    assert_eq!(arr(&f[1][1]["pending"]).len(), 1);
    fields(
        &f[2][1],
        json!({"held":false,"launchHold":false,"timer":null}),
    );
    fields(&f[3][1], json!({"launched":false,"held":false,"timers":[]}));
    let fresh = end(&rows[1], 0);
    assert_eq!(fresh["started"], false);
    assert!(fresh["main"]["channelCore"].is_null());
    let page = arr(&ph(&rows[2], 0)["events"]);
    let actual: BTreeSet<_> = arr(&page[0][1]["historyPeers"]).iter().map(n).collect();
    assert_eq!(actual, BTreeSet::from(all_history_keys));
    assert!(page[1..7].iter().all(|e| e[0] == false));
    assert_eq!(page[7][0], true);
    assert_ne!(page[0][1]["fineAccount"], page[7][1]["fineAccount"]);
    assert!(arr(&page[7][1]["fineAccount"]).contains(&json!([[0, 201], [1]])));
    assert!(!rows[3].is_null() && rows[4].is_null() && rows[5].is_null());
}

#[test]
fn integrated_world_domains_project_main_and_local_steps() {
    let mut world = cfg("small", true, None);
    world["date"] = json!(1700000000);
    let input = json!({"world":world,"dialogs":[{"peer":1,"key":{"timestamp":10,"messageId":10,"peer":1}},
        {"peer":2,"key":{"timestamp":30,"messageId":30,"peer":2}}],"nextDialogDate":100,
        "topics":[{"peer":1,"thread":1,"key":{"timestamp":10,"messageId":10,"thread":1},"readId":0},
                   {"peer":1,"thread":2,"key":{"timestamp":30,"messageId":30,"thread":2},"readId":0}],
        "nextTopicDate":100,"reads":[{"key":{"peer":1,"thread":null},"server":5,"top":20,"localMark":5}],
        "refs":[[{"peer":1,"kind":"reply"},[0,0]]],"counters":[counter_config(false,Value::Null)["chats"][0]]});
    let main = |c| obj("main", json!({"choice":c}));
    let main_from = |c: Value| main(c["next"]["choice"].clone());
    let launch = main(json!("launch"));
    let project = |moves| obj("project", json!({"input":input,"moves":moves}));
    let domain = |kind, c| obj(kind, json!({"choice":c}));
    let refresh = |signalled| {
        domain(
            "rx",
            json!({"serverChange":{"e":"attachMenuBots","signalled":signalled}}),
        )
    };
    let mut cases = vec![
        project(vec![launch.clone(), main(json!("kill"))]),
        project(vec![
            launch.clone(),
            main_from(receive("user", 201)),
            main_from(zero("dropPush")),
            refresh(false),
            main(json!("deliverReset")),
        ]),
        project(vec![
            launch.clone(),
            obj("answer", json!({"id":301})),
            obj("observe", json!({"index":0})),
        ]),
    ];
    for m in [
        domain("cl", json!("viewOn")),
        domain("tl", json!({"viewOn":{"peer":1}})),
        domain(
            "rs",
            json!({"readLocal":{"k":{"peer":1,"thread":null},"mark":12}}),
        ),
        domain(
            "ob",
            json!({"change":{"k":{"tag":"consumeContents","key":{"peer":{"peer":1}}},"pull":false}}),
        ),
        domain(
            "rf",
            json!({"register":{"k":{"peer":1,"kind":"reply"},"id":5,"present":true,"visible":false}}),
        ),
        refresh(true),
        domain(
            "ct",
            json!({"member":{"k":key(1),"id":25,"delivered":true}}),
        ),
    ] {
        cases.push(project(vec![launch.clone(), m]));
    }
    let rows = probe(&cases);
    for report in &rows {
        for row in arr(&report["rows"])
            .iter()
            .filter(|row| arr(&row[1]).len() == 7)
        {
            assert_eq!(row[0], true);
            assert_eq!(row[1], row[2]["projects"]);
        }
    }
    assert_eq!(
        rows[0]["rows"][0][2]["cores"],
        json!([true, true, true, true, true, true, true])
    );
    assert_eq!(
        rows[0]["rows"][1][2]["cores"],
        json!([false, false, false, false, false, false, false])
    );
    assert_ne!(
        rows[1]["rows"][3][2]["domains"][5],
        rows[1]["rows"][4][2]["domains"][5]
    );
    for (i, report) in rows[3..].iter().enumerate() {
        let old = &report["rows"][0][2];
        let row = &report["rows"][1];
        let after = &row[2];
        assert_eq!(row[0], true, "domain {i}");
        assert_eq!(row[1][0], after["projects"][i], "domain {i}");
        assert_eq!(
            old["outside"], after["outside"],
            "domain move escaped domain {i}"
        );
        for j in 0..7 {
            assert_eq!(
                old["domains"][j] != after["domains"][j],
                i == j,
                "domain {i}, observed domain {j}"
            );
        }
    }
}

struct Draw(u64);
impl Draw {
    fn below(&mut self, bound: u64) -> u64 {
        self.0 = self.0.wrapping_add(0x9e3779b97f4a7c15);
        let mut x = self.0;
        x = (x ^ (x >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        x = (x ^ (x >> 27)).wrapping_mul(0x94d049bb133111eb);
        (x ^ (x >> 31)) % bound
    }
}

struct WorldStream {
    process: Child,
    input: Option<ChildStdin>,
    output: BufReader<ChildStdout>,
    line: String,
}

impl WorldStream {
    fn start() -> Self {
        let root = Path::new(env!("CARGO_MANIFEST_DIR"));
        let mut command = if let Some(executable) = std::env::var_os("SYNC_CORE_CANDIDATE") {
            let mut cmd = Command::new(executable);
            cmd.arg("Guardworld");
            cmd
        } else if let Some(directory) = std::env::var_os("SYNC_CORE_PROBE_BIN") {
            Command::new(Path::new(&directory).join("Guardworld"))
        } else {
            let mut cmd = Command::new("lean");
            cmd.current_dir(root.join("../TelegramCore/SyncCore"));
            if std::env::var_os("LEAN_PATH").is_none() {
                cmd.env(
                    "LEAN_PATH",
                    root.join(".build/reference/.lake/build/lib/lean"),
                );
            }
            cmd.arg("--run").arg(root.join("Probes/Guardworld.lean"));
            cmd
        };
        let mut process = command
            .arg("stream")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let input = process.stdin.take();
        let output = BufReader::new(process.stdout.take().unwrap());
        Self {
            process,
            input,
            output,
            line: String::new(),
        }
    }

    fn send(&mut self, value: Value) -> Value {
        let input = self.input.as_mut().unwrap();
        serde_json::to_writer(&mut *input, &value).unwrap();
        input.write_all(b"\n").unwrap();
        input.flush().unwrap();
        self.line.clear();
        assert_ne!(
            self.output.read_line(&mut self.line).unwrap(),
            0,
            "Guardworld stream closed after {value}"
        );
        serde_json::from_str(&self.line).unwrap_or_else(|e| panic!("{e}: {}", self.line))
    }

    fn finish(mut self) {
        drop(self.input.take());
        assert!(self.process.wait().unwrap().success());
    }
}

impl Drop for WorldStream {
    fn drop(&mut self) {
        if self.input.take().is_some() {
            let _ = self.process.kill();
            let _ = self.process.wait();
        }
    }
}

const WEIGHTS: [u64; 43] = [
    25, 3, 4, 15, 5, 20, 10, 3, 20, 10, 1, 30, 10, 10, 3, 2, 15, 8, 2, 15, 8, 3, 2, 2, 1, 2, 2, 3,
    15, 20, 10, 3, 20, 10, 3, 3, 1, 1, 2, 20, 10, 10, 2,
];

fn mutating(kind: &str, fields: Value) -> Value {
    case("mutate", json!({"m":obj(kind,fields)}))
}

fn mutations(w: &Value, shape: &str) -> Vec<Value> {
    let mut groups = vec![("user", 201, 0)];
    if shape != "one" {
        groups.extend([("user", 202, 0), ("chat", 801, 1)]);
    }
    if shape == "small" {
        groups.insert(2, ("user", 203, 0));
        groups.extend([("channel", 301, 2), ("channel", 302, 2)]);
    }
    let mut result = Vec::new();
    for (kind, id, namespace) in groups {
        let chat = peer(kind, id);
        result.extend([
            mutating("receive", json!({"chat":chat,"fromUser":null})),
            mutating("sendFromOtherDevice", json!({"chat":chat})),
            mutating("clearHistory", json!({"chat":chat})),
        ]);
        let ids: Vec<_> = if kind == "channel" {
            let ch = arr(&w["channelServer"])
                .iter()
                .find(|r| r[0] == id)
                .unwrap();
            arr(&ch[2]).iter().map(|r| n(&r[0])).collect()
        } else {
            arr(&w["server"])
                .iter()
                .filter(|r| r[1] == json!([namespace, id]))
                .map(|r| n(&r[0]))
                .collect()
        };
        for message in ids {
            result.extend([
                mutating("edit", json!({"chat":chat,"id":message})),
                mutating("delete", json!({"chat":chat,"ids":[message]})),
            ]);
        }
    }
    for holds in [true, false] {
        result.push(mutating("holdClock", json!({"holds":holds})));
    }
    result
}

fn random_world_move(w: &Value, shape: &str, rng: &mut Draw) -> (usize, Value) {
    let changes = mutations(w, shape);
    let live = !w["core"].is_null();
    let ext = !w["ext"].is_null();
    let channel_live = !w["channelWork"].is_null();
    let channels: Vec<_> = arr(&w["channelServer"]).iter().map(|c| n(&c[0])).collect();
    let left: Vec<_> = arr(&w["left"]).iter().map(n).collect();
    let joined: Vec<_> = channels
        .iter()
        .copied()
        .filter(|id| !left.contains(id))
        .collect();
    let behind: Vec<_> = w["channelWork"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|c| {
            let id = n(&c[0]);
            let server = arr(&w["channelServer"])
                .iter()
                .find(|s| s[0] == id)
                .unwrap();
            let pts = channel_state(w, id)["pts"].as_u64().unwrap_or(0);
            (!left.contains(&id)
                && c[1].is_null()
                && c[2] == false
                && c[3] == false
                && c[4] == 0
                && pts < n(&server[1]))
            .then_some(id)
        })
        .collect();
    let token = w["core"]["running"][1].as_u64().filter(|_| {
        w["core"]["running"][0] == "request" && w["core"]["running"][2][0] == "difference"
    });
    let reset_covered = n(&w["owedResets"]) > 0
        && token.is_some_and(|t| {
            t >= n(&w["dropToken"]) || arr(&w["requests"]).iter().any(|r| r[0] == t)
        });
    let len = |k: &str| arr(&w[k]).len() as u64;
    let size = |k: &str| n(&w[k]);
    let yes = u64::from;
    let counts = [
        changes.len() as u64,
        size("pushes"),
        size("pushes"),
        yes(live) * size("pushes"),
        yes(live && size("owedResets") > 0),
        len("effects"),
        len("requests"),
        len("requests"),
        yes(live) * len("inbox"),
        len("timers"),
        yes(live),
        yes(!live),
        len("resetRequests"),
        len("resetAnswers"),
        yes(!ext),
        yes(ext),
        len("extEffects"),
        len("extRequests"),
        len("extRequests"),
        yes(ext) * len("extInbox"),
        size("extTimers"),
        yes(live),
        yes(live),
        yes(live),
        yes(live) * size("nextLegacyId"),
        yes(live),
        size("channelPushes"),
        size("channelPushes"),
        yes(channel_live) * size("channelPushes"),
        len("channelEffects"),
        size("channelRequests"),
        size("channelRequests"),
        yes(channel_live) * size("channelInbox"),
        size("channelTimers"),
        yes(channel_live) * channels.len() as u64,
        len("watches"),
        joined.len() as u64,
        left.len() as u64,
        behind.len() as u64,
        len("launches"),
        size("firstLaunchAnswers"),
        yes(reset_covered),
        1,
    ];
    let mut pick = rng.below(
        counts
            .iter()
            .zip(WEIGHTS)
            .filter(|(n, _)| **n != 0)
            .map(|(_, w)| w)
            .sum(),
    );
    let kind = counts
        .iter()
        .zip(WEIGHTS)
        .position(|(n, w)| {
            if *n == 0 {
                false
            } else if pick < w {
                true
            } else {
                pick -= w;
                false
            }
        })
        .unwrap();
    let i = rng.below(counts[kind]);
    let indexed = [
        "",
        "duplicatePush",
        "dropPush",
        "deliverPush",
        "",
        "perform",
        "answer",
        "fail",
        "deliver",
        "fire",
        "",
        "",
        "answerAccountReset",
        "commitAccountReset",
        "",
        "",
        "extPerform",
        "extAnswer",
        "extFail",
        "extDeliver",
        "extFire",
        "",
        "",
        "",
        "",
        "",
        "chDuplicatePush",
        "chDropPush",
        "chDeliverPush",
        "chPerform",
        "chAnswer",
        "chFail",
        "chDeliver",
        "chFire",
        "",
        "unwatch",
        "",
        "",
        "",
        "answerFirstPages",
        "commitFirstLaunch",
        "",
        "dropOther",
    ];
    let action = match kind {
        0 => changes[i as usize].clone(),
        4 => atom("deliverReset"),
        10 => atom("kill"),
        11 => atom("launch"),
        14 => atom("extLaunch"),
        15 => atom("extKill"),
        21 => atom("foreground"),
        22 => atom("addCustom"),
        23 => atom("addBarrier"),
        24 => case("removeBarrier", json!({"subscriber":i})),
        25 => atom("addPrebuilt"),
        34 => case("watch", json!({"channel":channels[i as usize]})),
        36 => case("leave", json!({"channel":joined[i as usize]})),
        37 => case("rejoin", json!({"channel":left[i as usize]})),
        38 => case("openChannel", json!({"channel":behind[i as usize]})),
        41 => atom("deliverCoveredReset"),
        _ => at(indexed[kind], i),
    };
    (kind, action)
}

fn check_world_safety(w: &Value) {
    account_agrees(w);
    channel_agrees(w, false);
    if w["state"].is_null() {
        for f in [
            "messages",
            "holes",
            "channelStates",
            "channelMessages",
            "channelHoles",
            "channelOwed",
        ] {
            assert!(arr(&w[f]).is_empty(), "{f}");
        }
    }
}

#[test]
fn source_world_seeds_cover_every_move_and_converge_within_the_bound() {
    let mut stream = WorldStream::start();
    let mut counts = [0_u64; 43];
    let quiescent = candidates();
    for shape in ["one", "account", "small"] {
        for small in [false, true] {
            for seed in 1..=20 {
                let config = cfg(shape, small, (seed % 3 == 1).then_some(2 + seed / 3 % 5));
                let mut config = config;
                config["date"] = json!(1700000000);
                config["fresh"] = json!(seed % 2 == 0);
                if seed % 2 == 0 {
                    config["resetPage"] = json!(1 + seed / 2 % 3);
                }
                let mut w = stream.send(obj("world", json!({"input":config})));
                let mut rng = Draw(seed);
                for _ in 0..150 {
                    let (kind, action) = random_world_move(&w, shape, &mut rng);
                    let mut row = stream.send(obj("worldMoves", json!({"moves":[action]})));
                    let next = row[1].take();
                    check_world_safety(&next);
                    assert!(
                        kind == 13
                            || w["state"]["pts"].as_u64().unwrap_or(0)
                                <= next["state"]["pts"].as_u64().unwrap_or(0)
                    );
                    w = next;
                    counts[kind] += 1;
                }
                let bound = n(&w["bound"]);
                let before = w["state"]["pts"].as_u64().unwrap_or(0);
                let mut steps = 0;
                loop {
                    let mut row = stream.send(obj("worldMoves", json!({"moves":quiescent})));
                    w = row[1].take();
                    if row[0] == false {
                        break;
                    }
                    steps += 1;
                    assert!(steps <= bound, "{shape} seed {seed}, bound {bound}");
                }
                terminal(&w);
                assert!(n(&w["state"]["pts"]) >= before);
            }
        }
    }
    assert_eq!(counts.iter().sum::<u64>(), 18000);
    assert!(counts.iter().all(|n| *n > 0), "{counts:?}");
    stream.finish();
}

fn random_counter_move(w: &Value, rng: &mut Draw) -> Vec<Value> {
    let kind = rng.below(30);
    let peer = rng.below(3) + 1;
    let draw = rng.below(40);
    let delivered = rng.below(2) == 0;
    let c = cchat(w, peer);
    let modular = |size: u64| draw % size.max(1);
    let len = |f: &str| arr(&w[f]).len() as u64;
    let head = |ids: &Value| ids.as_array().and_then(|ids| ids.first()).map(n);
    let action = match kind {
        0 => json!("noteKill"),
        1 => json!("noteLaunch"),
        2 => obj(
            "noteReset",
            json!({"peers":[{"user":{"id":{"id":1}}},{"channel":{"id":{"id":3}}}]}),
        ),
        3 | 4 => member("member", peer, 1 + modular(n(&c["top"]) + 1), delivered),
        5 => member(
            "seen",
            peer,
            arr(&c["server"])
                .get(modular(arr(&c["server"]).len() as u64) as usize)
                .map_or(0, n),
            delivered,
        ),
        6 => member("delete", peer, 1 + modular(n(&c["top"])), delivered),
        7 => {
            return head(&c["index"]["members"])
                .map(|id| keyed("readLocal", peer, id))
                .into_iter()
                .collect()
        }
        8 => ck("readAllLocal", peer),
        9 => show(
            &(1..=3)
                .filter(|p| draw & (1 << (p - 1)) != 0)
                .collect::<Vec<_>>(),
        ),
        10 => ck("jump", peer),
        11 => ck("page", peer),
        12 => at("fail", modular(len("requests"))),
        13 | 14 => at("push", modular(len("pushes"))),
        15 => {
            return head(&c["pendingReads"])
                .map(|id| keyed("ack", peer, id))
                .into_iter()
                .collect()
        }
        16..=18 => at("deliver", modular(n(&w["inbox"]))),
        19..=21 => at("perform", modular(n(&w["effects"]))),
        22 | 23 => at("answer", modular(len("requests"))),
        24 | 25 => at("fire", modular(n(&w["timers"]))),
        26 => ck("wantReadAll", peer),
        28 => ck("reset", peer),
        29 => at("lose", modular(len("pushes"))),
        _ => ck("stats", peer),
    };
    vec![action]
}

#[test]
fn source_counter_seeds_preserve_invariants_and_report_exact_keys() {
    let mut stream = WorldStream::start();
    let mut exact_count = 0;
    let mut uncovered = 0;
    let initial = counter_config(true, Value::Null);
    let drain = counter_drain(vec![], false, true)["drain"].clone();
    for seed in 1..=300 {
        let mut w = stream.send(obj("counters", json!({"input":initial})));
        let mut rng = Draw(seed);
        counter_holds(&w);
        for _ in 0..60 {
            let moves = random_counter_move(&w, &mut rng);
            let mut row = stream.send(obj("counterMoves", json!({"moves":moves})));
            w = row[1].take();
            counter_holds(&w);
        }
        if w["core"].is_null() {
            let mut row = stream.send(obj("counterMoves", json!({"moves":["launch"]})));
            w = row[1].take();
            assert!(row[0] == true && !w["core"].is_null());
        }
        let mut row = stream.send(obj("counterMoves", json!({"moves":[show(&[1,2,3])]})));
        w = row[1].take();
        counter_holds(&w);
        let mut quiet = false;
        for _ in 0..3000 {
            let mut row = stream.send(obj("counterMoves", json!({"moves":drain})));
            w = row[1].take();
            counter_holds(&w);
            if row[0] == false {
                quiet = true;
                break;
            }
        }
        assert!(quiet, "counter seed {seed} exhausted its fuel");
        cquiet(&w);
        for c in arr(&w["chats"]) {
            assert_eq!(c["index"]["confirmed"], true, "seed {seed}, {}", c["key"]);
            exact_count += usize::from(exact(&w, c));
        }
        uncovered += usize::from(n(&w["uncoveredHits"]) > 0);
    }
    assert!(exact_count * 10 >= 6 * 3 * 300, "{exact_count}");
    assert!(uncovered <= 15, "{uncovered}");
    stream.finish();
}
