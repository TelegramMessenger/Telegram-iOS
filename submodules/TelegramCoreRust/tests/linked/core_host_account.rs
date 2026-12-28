use serde_json::{json, Value};

fn run(extension: bool, extra: Value, separate: Vec<Value>, one: Vec<Value>) -> (Value, Value) {
    super::require_linked_backend();
    let inputs: Vec<Value> = [(false, separate), (true, one)]
        .into_iter()
        .map(|(single, actions)| {
            let mut input =
                json!({"single": single, "extension": extension, "gap": 0.05, "actions": actions});
            for (key, value) in extra.as_object().unwrap() {
                input[key] = value.clone();
            }
            input
        })
        .collect();
    let mut outputs = crate::common::batch("linked-core_host_account", &inputs).into_iter();
    (outputs.next().unwrap(), outputs.next().unwrap())
}

fn feed(input: Value) -> Value {
    json!({"op": "feed", "input": input})
}

fn polled(token: u64, state: Value) -> Value {
    feed(json!({"kind": "pollInputs", "token": token, "state": state}))
}

fn answered(token: u64, answer: Value) -> Value {
    feed(json!({"kind": "answered", "token": token, "answer": answer}))
}

fn applied(token: u64) -> Value {
    feed(json!({"kind": "applied", "token": token}))
}

fn chain_ended(token: u64, taken: bool) -> Value {
    feed(json!({"kind": "chainEnded", "token": token, "taken": taken}))
}

fn launch() -> Value {
    json!({"op": "launch"})
}

fn snapshot() -> Value {
    json!({"op": "snapshot"})
}

fn wait(recorded: u64) -> Value {
    json!({"op": "wait", "recorded": recorded})
}

fn state(pts: u64, date: u64) -> Value {
    json!({"pts": pts, "qts": 1, "date": date, "seq": 1})
}

fn token(n: u64) -> Value {
    json!({"n": n})
}

fn entry(input: Value, effects: Value) -> Value {
    json!({"input": input, "effects": effects})
}

fn read_poll(n: u64) -> Value {
    json!({"readPollInputs": {"token": token(n)}})
}

fn status(value: &str) -> Value {
    json!({"status": {"status": value}})
}

fn start_timer(n: u64, millis: u64) -> Value {
    json!({"startTimer": {"token": token(n), "millis": millis}})
}

fn get_difference(n: u64, stored: Value, limit: Value) -> Value {
    json!({"send": {"token": token(n), "request": {"getDifference": {"state": stored, "ptsTotalLimit": limit}}}})
}

fn launched(n: u64) -> Value {
    entry(json!("launched"), json!([read_poll(n)]))
}

fn poll_inputs(n: u64, stored: Value, limit: Value, effects: Value) -> Value {
    entry(
        json!({"pollInputs": {"token": token(n), "inputs": {"stored": stored, "ptsTotalLimit": limit}}}),
        effects,
    )
}

fn polled_difference(n: u64, stored: Value) -> Value {
    poll_inputs(
        n,
        stored.clone(),
        Value::Null,
        json!([get_difference(n + 1, stored, Value::Null)]),
    )
}

fn answer_entry(n: u64, answer: Value, effects: Value) -> Value {
    entry(
        json!({"answered": {"token": token(n), "answer": answer}}),
        effects,
    )
}

fn empty_answer(n: u64, handle: u64, date: u64, effects: Value) -> Value {
    answer_entry(
        n,
        json!({"differenceEmpty": {"date": date, "seq": 1, "content": {"handle": handle}}}),
        effects,
    )
}

fn difference_answer(kind: &str, n: u64, handle: u64, next: Value, effects: Value) -> Value {
    let mut answer = serde_json::Map::new();
    answer.insert(
        kind.into(),
        json!({"messages": [], "updates": [], "state": next, "content": {"handle": handle}}),
    );
    answer_entry(n, Value::Object(answer), effects)
}

fn difference_commit(n: u64, guard: Value, next: Value, handle: u64) -> Value {
    json!({"commit": {"token": token(n), "plan": {
        "guard": {"state": {"s": guard}},
        "merges": [],
        "messages": [],
        "origin": "difference",
        "sources": [{"handle": handle}],
        "state": next,
        "updates": [],
        "updatesDate": null
    }}})
}

fn committed(n: u64, result: Value, effects: Value) -> Value {
    entry(
        json!({"committed": {"token": token(n), "result": result}}),
        effects,
    )
}

fn applied_entry(n: u64, events: Value, effects: Value) -> Value {
    committed(
        n,
        json!({"applied": {"events": events, "forcesPoll": false}}),
        effects,
    )
}

fn chain_ended_entry(n: u64, taken: bool, effects: Value) -> Value {
    entry(
        json!({"chainEnded": {"token": token(n), "taken": taken}}),
        effects,
    )
}

fn timer_fired(n: u64, effects: Value) -> Value {
    entry(json!({"timerFired": {"token": token(n)}}), effects)
}

fn seen(held: bool, phase: &str, recorded: u64, references: &str, observes: bool) -> Value {
    json!({
        "held": held,
        "phase": phase,
        "recorded": recorded,
        "references": references,
        "observes": observes,
        "capReleases": 0,
        "chainEndTaken": false,
        "runningPoll": "",
        "chainEndPts": -1,
        "resetCount": 0
    })
}

#[test]
fn a_sliced_catch_up_dispatches_then_runs_the_kept_custom_prebuilt_and_barrier() {
    let actions = vec![
        launch(),
        polled(0, json!([10, 1, 100, 1])),
        json!({"op": "barrier", "id": 3}),
        json!({"op": "barrier", "id": 4}),
        json!({"op": "removeBarrier", "id": 4}),
        json!({"op": "custom", "id": 7}),
        json!({"op": "prebuilt"}),
        answered(1, json!({"kind": "slice", "state": [12, 1, 101, 1]})),
        feed(json!({"kind": "applied", "token": 2, "events": [5]})),
        polled(3, json!([12, 1, 101, 1])),
        answered(4, json!({"kind": "empty", "date": 102, "seq": 1})),
        feed(json!({"kind": "applied", "token": 5, "events": [6]})),
        chain_ended(6, false),
        feed(json!({"kind": "dispatched", "token": 7, "incoming": [5, 6]})),
        snapshot(),
        json!({"op": "complete", "id": 7}),
        applied(9),
        feed(json!({"kind": "probed", "token": 10})),
        snapshot(),
    ];
    let one: Vec<Value> = actions
        .iter()
        .filter(|action| action["input"]["kind"] != "chainEnded")
        .cloned()
        .collect();
    let (separate, single) = run(false, json!({}), actions, one);
    let trace = json!([
        launched(0),
        polled_difference(0, state(10, 100)),
        entry(json!({"barrierAdded": {"subscriber": 3}}), json!([])),
        entry(json!({"barrierAdded": {"subscriber": 4}}), json!([])),
        entry(json!({"barrierRemoved": {"subscriber": 4}}), json!([])),
        entry(json!({"customAdded": {"id": 7}}), json!([])),
        entry(
            json!({"prebuiltAdded": {"finalState": {"handle": 0}}}),
            json!([])
        ),
        difference_answer(
            "differenceSlice",
            1,
            1,
            state(12, 101),
            json!([difference_commit(2, state(10, 100), state(12, 101), 1)])
        ),
        applied_entry(2, json!({"handle": 2}), json!([read_poll(3)])),
        polled_difference(3, state(12, 101)),
        empty_answer(
            4,
            3,
            102,
            json!([difference_commit(5, state(12, 101), state(12, 102), 3)])
        ),
        applied_entry(
            5,
            json!({"handle": 4}),
            json!([{"endChain": {"token": token(6), "events": [{"handle": 2}, {"handle": 4}]}}])
        ),
        chain_ended_entry(
            6,
            false,
            json!([status("idle"), {"dispatch": {"token": token(7), "events": [{"handle": 2}, {"handle": 4}]}}])
        ),
        entry(
            json!({"dispatched": {"token": token(7), "incoming": {"handle": 5}}}),
            json!([{"runCustom": {"token": token(8), "id": 7}}])
        ),
        entry(
            json!({"customDone": {"token": token(8)}}),
            json!([{"replayPrebuilt": {"token": token(9), "finalState": {"handle": 0}}}])
        ),
        applied_entry(9, Value::Null, json!([{"probe": {"token": token(10)}}])),
        entry(
            json!({"probed": {"token": token(10)}}),
            json!([{"barrierPassed": {"subscribers": [3], "incoming": [{"handle": 5}]}}])
        )
    ]);
    for (output, observes) in [(&separate, false), (&single, true)] {
        assert_eq!(output["trace"], trace);
        assert_eq!(output["events"], json!(["custom:7", "barrier:3:[5, 6]"]));
        assert_eq!(
            output["snapshots"],
            json!([
                seen(false, "idle", 14, "storeFirst", observes),
                seen(false, "idle", 17, "storeFirst", observes)
            ])
        );
    }
}

#[test]
fn a_too_long_answer_resets_and_failures_back_off_on_real_timers() {
    let actions = vec![
        launch(),
        polled(0, json!([10, 1, 100, 1])),
        answered(1, json!({"kind": "tooLong", "pts": 500})),
        feed(json!({"kind": "timerFired", "token": 2})),
        feed(json!({"kind": "resetDone", "token": 3, "state": [500, 1, 100, 1]})),
        polled(4, json!([500, 1, 100, 1])),
        answered(
            5,
            json!({"kind": "failed", "error": {"kind": "flood", "seconds": 1}}),
        ),
        wait(8),
        answered(
            7,
            json!({"kind": "failed", "error": {"kind": "definite", "code": 400, "description": "PERSISTENT_TIMESTAMP_INVALID"}}),
        ),
        wait(10),
        answered(9, json!({"kind": "difference", "state": [501, 1, 103, 1]})),
        feed(json!({"kind": "rejected", "token": 10, "found": [600, 1, 104, 1]})),
        feed(json!({"kind": "pollInputs", "token": 11, "state": [600, 1, 104, 1], "limit": 100})),
        answered(12, json!({"kind": "empty", "date": 105, "seq": 1})),
        feed(json!({"kind": "discarded", "token": 13})),
        snapshot(),
    ];
    let (separate, single) = run(false, json!({}), actions.clone(), actions);
    let failed = |n: u64, error: Value, effects: Value| {
        answer_entry(n, json!({"failed": {"error": error}}), effects)
    };
    let trace = json!([
        launched(0),
        polled_difference(0, state(10, 100)),
        answer_entry(
            1,
            json!({"differenceTooLong": {"pts": 500}}),
            json!([{"waitBeforeReset": {"token": token(2), "n": 1}}])
        ),
        timer_fired(
            2,
            json!([{"resetAccount": {"token": token(3), "pts": 500}}])
        ),
        entry(
            json!({"resetDone": {"token": token(3), "stored": state(500, 100)}}),
            json!([read_poll(4)])
        ),
        polled_difference(4, state(500, 100)),
        failed(
            5,
            json!({"floodWait": {"seconds": 1}}),
            json!([start_timer(6, 200)])
        ),
        timer_fired(6, json!([get_difference(7, state(500, 100), Value::Null)])),
        failed(
            7,
            json!({"definite": {"code": 400, "description": "PERSISTENT_TIMESTAMP_INVALID"}}),
            json!([start_timer(8, 400)])
        ),
        timer_fired(8, json!([get_difference(9, state(500, 100), Value::Null)])),
        difference_answer(
            "difference",
            9,
            0,
            state(501, 103),
            json!([difference_commit(10, state(500, 100), state(501, 103), 0)])
        ),
        committed(
            10,
            json!({"rejected": {"found": state(600, 104)}}),
            json!([read_poll(11)])
        ),
        poll_inputs(
            11,
            state(600, 104),
            json!(100),
            json!([get_difference(12, state(600, 104), json!(100))])
        ),
        empty_answer(
            12,
            1,
            105,
            json!([difference_commit(13, state(600, 104), state(600, 105), 1)])
        ),
        committed(13, json!("discarded"), json!([read_poll(14)]))
    ]);
    for (output, observes) in [(&separate, false), (&single, true)] {
        assert_eq!(output["trace"], trace);
        assert_eq!(output["events"], json!([]));
        assert_eq!(
            output["snapshots"],
            json!([seen(true, "catchingUp", 15, "storeFirst", observes)])
        );
    }
}

#[test]
fn a_pushed_gap_commits_unguarded_waits_the_gap_then_polls_and_retries() {
    let actions = vec![
        launch(),
        polled(0, json!([10, 1, 100, 1])),
        answered(1, json!({"kind": "empty", "date": 100, "seq": 1})),
        applied(2),
        chain_ended(3, false),
        json!({"op": "pushed", "groups": [{"kind": "pts", "pts": 15, "count": 1}]}),
        wait(7),
        applied(5),
        wait(9),
        polled(7, json!([10, 1, 100, 1])),
        answered(8, json!({"kind": "failed", "error": {"kind": "transient"}})),
        wait(12),
        snapshot(),
    ];
    let one: Vec<Value> = actions
        .iter()
        .filter(|action| action["input"]["kind"] != "chainEnded")
        .cloned()
        .collect();
    let (separate, single) = run(false, json!({}), actions, one);
    let trace = json!([
        launched(0),
        polled_difference(0, state(10, 100)),
        empty_answer(
            1,
            0,
            100,
            json!([difference_commit(2, state(10, 100), state(10, 100), 0)])
        ),
        applied_entry(
            2,
            Value::Null,
            json!([{"endChain": {"token": token(3), "events": []}}])
        ),
        chain_ended_entry(3, false, json!([status("idle")])),
        entry(
            json!({"pushed": {
                "groups": [{"updatePts": {"span": {"last": 15, "count": 1}, "peers": {"handle": 1}}}],
                "source": {"handle": 2}
            }}),
            json!([start_timer(4, 0)])
        ),
        timer_fired(
            4,
            json!([{"commit": {"token": token(5), "plan": {
                "guard": "unguarded",
                "merges": [],
                "messages": [],
                "origin": "batch",
                "sources": [{"handle": 2}],
                "state": null,
                "updates": [],
                "updatesDate": null
            }}}])
        ),
        applied_entry(5, Value::Null, json!([start_timer(6, 50)])),
        timer_fired(6, json!([status("catchingUp"), read_poll(7)])),
        polled_difference(7, state(10, 100)),
        answer_entry(
            8,
            json!({"failed": {"error": "transient"}}),
            json!([start_timer(9, 200)])
        ),
        timer_fired(9, json!([get_difference(10, state(10, 100), Value::Null)]))
    ]);
    for (output, observes) in [(&separate, false), (&single, true)] {
        assert_eq!(output["trace"], trace);
        assert_eq!(output["events"], json!([]));
        assert_eq!(
            output["snapshots"],
            json!([seen(true, "catchingUp", 12, "storeFirst", observes)])
        );
    }
}

#[test]
fn a_first_launch_commits_the_first_page_and_only_the_separate_host_waits_to_be_told_the_chain_ended(
) {
    let actions = vec![
        launch(),
        polled(0, Value::Null),
        answered(1, json!({"kind": "firstPage", "state": [500, 1, 100, 1]})),
        feed(json!({"kind": "resetDone", "token": 2, "state": [500, 1, 100, 1]})),
        polled(3, json!([500, 1, 100, 1])),
        answered(4, json!({"kind": "empty", "date": 101, "seq": 1})),
        applied(5),
        chain_ended(6, true),
        json!({"op": "resetsEnded", "events": [9]}),
        snapshot(),
    ];
    let mut one = actions.clone();
    one.remove(7);
    let (separate, single) = run(false, json!({}), actions, one);
    let common = vec![
        launched(0),
        poll_inputs(
            0,
            Value::Null,
            Value::Null,
            json!([{"send": {"token": token(1), "request": {"firstPage": {"rootLimit": 50, "archiveLimit": 32}}}}]),
        ),
        answer_entry(
            1,
            json!({"firstPage": {"state": state(500, 100)}}),
            json!([{"firstLaunchCommit": {"token": token(2), "batch": {"n": 1}, "state": state(500, 100)}}]),
        ),
        entry(
            json!({"resetDone": {"token": token(2), "stored": state(500, 100)}}),
            json!([read_poll(3)]),
        ),
        polled_difference(3, state(500, 100)),
        empty_answer(
            4,
            0,
            101,
            json!([difference_commit(5, state(500, 100), state(500, 101), 0)]),
        ),
        applied_entry(
            5,
            Value::Null,
            json!([{"endChain": {"token": token(6), "events": []}}]),
        ),
    ];
    let ended = json!({"channelResetsEnded": {"events": {"handle": 1}}});
    let mut waits = common.clone();
    waits.push(chain_ended_entry(6, true, json!([])));
    waits.push(entry(
        ended.clone(),
        json!([status("idle"), {"dispatch": {"token": token(7), "events": [{"handle": 1}]}}]),
    ));
    let mut told = common;
    told.push(chain_ended_entry(6, false, json!([status("idle")])));
    told.push(entry(ended, json!([])));
    assert_eq!(separate["trace"], Value::Array(waits));
    assert_eq!(single["trace"], Value::Array(told));
    assert_eq!(
        separate["snapshots"],
        json!([seen(false, "idle", 9, "storeFirst", false)])
    );
    assert_eq!(
        single["snapshots"],
        json!([seen(false, "idle", 9, "storeFirst", true)])
    );
}

#[test]
fn an_extension_poll_answers_every_waiter_at_idle_and_never_resets() {
    let actions = vec![
        launch(),
        json!({"op": "poll", "id": 42}),
        polled(0, json!([10, 1, 100, 1])),
        json!({"op": "poll", "id": 43}),
        answered(1, json!({"kind": "empty", "date": 100, "seq": 1})),
        applied(2),
        json!({"op": "mark", "name": "first"}),
        polled(3, json!([10, 1, 100, 1])),
        answered(4, json!({"kind": "tooLong", "pts": 500})),
        json!({"op": "mark", "name": "second"}),
        json!({"op": "poll", "id": 44}),
        polled(5, Value::Null),
        snapshot(),
    ];
    let (separate, single) = run(true, json!({}), actions.clone(), actions);
    let trace = json!([
        launched(0),
        entry(json!("launched"), json!([])),
        polled_difference(0, state(10, 100)),
        entry(json!("launched"), json!([])),
        empty_answer(
            1,
            0,
            100,
            json!([difference_commit(2, state(10, 100), state(10, 100), 0)])
        ),
        applied_entry(
            2,
            Value::Null,
            json!([status("idle"), status("catchingUp"), read_poll(3)])
        ),
        polled_difference(3, state(10, 100)),
        answer_entry(
            4,
            json!({"differenceTooLong": {"pts": 500}}),
            json!([status("idle")])
        ),
        entry(
            json!("launched"),
            json!([status("catchingUp"), read_poll(5)])
        ),
        poll_inputs(5, Value::Null, Value::Null, json!([status("idle")]))
    ]);
    for (output, observes) in [(&separate, false), (&single, true)] {
        assert_eq!(output["trace"], trace);
        assert_eq!(
            output["events"],
            json!([
                "polled:42",
                "polled:43",
                "mark:first",
                "mark:second",
                "polled:44"
            ])
        );
        assert_eq!(
            output["snapshots"],
            json!([seen(false, "catchingUp", 10, "inlineOnce", observes)])
        );
    }
}

#[test]
fn pushes_are_dropped_before_launch_and_a_reset_the_running_poll_covers_is_marked_covered() {
    let covered = |valid: u64| json!({"op": "pushed", "groups": [{"kind": "coveredReset", "valid": [valid]}]});
    let actions = vec![
        json!({"op": "pushed", "groups": [{"kind": "reset"}]}),
        json!({"op": "startOthers"}),
        json!({"op": "startOthers"}),
        json!({"op": "enableRefresh"}),
        json!({"op": "launchDefault"}),
        json!({"op": "runningPoll", "token": 1, "request": 1}),
        covered(1),
        covered(2),
        json!({"op": "pollFinished", "token": 2}),
        snapshot(),
        json!({"op": "pollFinished", "token": 1}),
        covered(1),
        json!({"op": "pushed", "groups": [{"kind": "reset"}, {"kind": "channelPts"}, {"kind": "ensure"}]}),
        json!({"op": "resetsEnded"}),
        json!({"op": "resetsEnded", "events": []}),
        json!({"op": "resetsEnded", "events": [9]}),
        json!({"op": "chainEndPts", "id": 4}),
        feed(json!({"kind": "storeChanged", "state": [1, 2, 3, 4]})),
        feed(json!({"kind": "storeChanged"})),
        snapshot(),
    ];
    let (separate, single) = run(false, json!({}), actions.clone(), actions);
    let pushed = |kind: &str, handle: u64| {
        entry(
            json!({"pushed": {"groups": [kind], "source": {"handle": handle}}}),
            json!([]),
        )
    };
    let ended = |events: Value| entry(json!({"channelResetsEnded": {"events": events}}), json!([]));
    let stored = |value: Value| entry(json!({"storeChanged": {"stored": value}}), json!([]));
    let trace = json!([
        launched(0),
        pushed("coveredReset", 0),
        pushed("reset", 1),
        pushed("reset", 2),
        pushed("reset", 3),
        ended(Value::Null),
        ended(Value::Null),
        ended(json!({"handle": 4})),
        stored(json!({"pts": 1, "qts": 2, "date": 3, "seq": 4})),
        stored(Value::Null)
    ]);
    for (output, observes) in [(&separate, false), (&single, true)] {
        assert_eq!(output["trace"], trace);
        assert_eq!(output["events"], json!([]));
        let mut running = seen(true, "catchingUp", 3, "storeFirst", observes);
        running["runningPoll"] = json!("1:1");
        let mut after = seen(true, "catchingUp", 10, "storeFirst", observes);
        after["chainEndPts"] = json!(4);
        after["resetCount"] = json!(5);
        assert_eq!(output["snapshots"], json!([running, after]));
    }
}

#[test]
fn only_launch_session_reset_and_gap_pushes_name_a_chain_cause_and_a_shown_outbox_entry_matches_its_first_id(
) {
    let cause = |input: &str| json!({"op": "chainCause", "input": {"kind": input}});
    let groups = |running: Value, groups: Value| json!({"op": "chainCause", "runningPoll": running, "groups": groups});
    let shown = |ids: Value, first: u64| json!({"op": "stillShown", "shown": ids, "first": first});
    let covered = json!({"kind": "coveredReset", "valid": [1]});
    let pts = json!({"kind": "pts", "pts": 5, "count": 1});
    let actions = vec![
        cause("launched"),
        cause("storeChanged"),
        groups(Value::Null, json!([{"kind": "reset"}, pts])),
        groups(Value::Null, json!([covered])),
        groups(json!(1), json!([covered])),
        groups(json!(1), json!([covered, pts])),
        groups(Value::Null, json!([])),
        shown(Value::Null, 1),
        shown(json!([1, 2]), 2),
        shown(json!([1, 2]), 3),
        shown(json!([-5]), 0),
        shown(json!([5]), 0),
        shown(json!([2147483647]), 4294967296),
    ];
    let (separate, single) = run(false, json!({}), actions.clone(), actions);
    for output in [&separate, &single] {
        assert_eq!(output["trace"], json!([]));
        assert_eq!(
            output["events"],
            json!([
                "cause:launch",
                "cause:none",
                "cause:sessionReset",
                "cause:sessionReset",
                "cause:none",
                "cause:pushGap",
                "cause:pushGap",
                "shown:false",
                "shown:true",
                "shown:false",
                "shown:true",
                "shown:false",
                "shown:true"
            ])
        );
    }
}

#[test]
fn settled_waiters_run_after_reads_end_and_teardown_cancels_every_domain_then_ignores_input() {
    let flight = |domain: &str, n: u64| json!({"op": "inFlight", "domain": domain, "token": n});
    let end = |kind: &str, n: u64| json!({"op": "refreshEnd", "kind": kind, "token": n});
    let settle = |id: u64| json!({"op": "settle", "id": id});
    let actions = vec![
        json!({"op": "beginRead"}),
        settle(1),
        json!({"op": "settle", "id": 2, "timers": true}),
        json!({"op": "mark", "name": "reading"}),
        json!({"op": "endRead"}),
        settle(3),
        json!({"op": "counterWaiter", "id": 6}),
        flight("account", 100),
        flight("channel", 101),
        flight("chatList", 102),
        flight("topicList", 103),
        flight("readState", 104),
        flight("outbox", 105),
        flight("history", 106),
        flight("refs", 107),
        flight("refresh", 108),
        flight("refresh", 109),
        flight("refresh", 111),
        flight("counters", 110),
        end("answered", 108),
        end("tail", 108),
        end("failed", 109),
        json!({"op": "mark", "name": "stopping"}),
        json!({"op": "stop"}),
        launch(),
        feed(json!({"kind": "launched"})),
        end("answered", 111),
        json!({"op": "startOthers"}),
        json!({"op": "counterWaiter", "id": 7}),
        json!({"op": "mark", "name": "end"}),
    ];
    let (separate, single) = run(false, json!({}), actions.clone(), actions);
    for output in [&separate, &single] {
        assert_eq!(output["trace"], json!([]));
        assert_eq!(
            output["events"],
            json!([
                "mark:reading",
                "settled:1",
                "settled:2",
                "settled:3",
                "mark:stopping",
                "disposed:refresh:111",
                "disposed:refresh:109",
                "disposed:account:100",
                "disposed:channel:101",
                "disposed:chatList:102",
                "disposed:topicList:103",
                "disposed:readState:104",
                "disposed:outbox:105",
                "disposed:history:106",
                "disposed:refs:107",
                "disposed:counters:110",
                "filled:6",
                "filled:7",
                "mark:end"
            ])
        );
    }
}

#[test]
fn the_hold_cap_counts_only_from_the_first_connection() {
    let actions = vec![
        launch(),
        wait(1),
        json!({"op": "sleep", "ms": 200}),
        snapshot(),
        json!({"op": "connected", "value": true}),
        json!({"op": "sleep", "ms": 400}),
        snapshot(),
    ];
    let (separate, single) = run(
        false,
        json!({"cap": 50, "connected": false}),
        actions.clone(),
        actions,
    );
    for (output, observes) in [(&separate, false), (&single, true)] {
        assert_eq!(output["trace"], json!([launched(0)]));
        let mut released = seen(false, "catchingUp", 1, "storeFirst", observes);
        released["capReleases"] = json!(1);
        assert_eq!(
            output["snapshots"],
            json!([
                seen(true, "catchingUp", 1, "storeFirst", observes),
                released
            ])
        );
    }
}

#[test]
fn a_relaunch_only_polls_again_and_an_extension_neither_holds_nor_fills_counters() {
    let actions = vec![
        launch(),
        json!({"op": "foreground", "value": false}),
        json!({"op": "foreground", "value": true}),
        launch(),
        snapshot(),
    ];
    let (separate, single) = run(false, json!({"foreground": true}), actions.clone(), actions);
    for (output, observes) in [(&separate, false), (&single, true)] {
        assert_eq!(
            output["trace"],
            json!([launched(0), entry(json!("launched"), json!([]))])
        );
        assert_eq!(
            output["snapshots"],
            json!([seen(true, "catchingUp", 2, "storeFirst", observes)])
        );
    }
    let actions = vec![
        launch(),
        json!({"op": "enableRefresh"}),
        json!({"op": "startOthers"}),
        json!({"op": "counterWaiter", "id": 2}),
        json!({"op": "mark", "name": "asked"}),
        json!({"op": "pushed", "groups": [{"kind": "reset"}]}),
        json!({"op": "connected", "value": false}),
        snapshot(),
    ];
    let (separate, single) = run(true, json!({}), actions.clone(), actions);
    for (output, observes) in [(&separate, false), (&single, true)] {
        assert_eq!(
            output["trace"],
            json!([
                launched(0),
                entry(
                    json!({"pushed": {"groups": ["reset"], "source": {"handle": 0}}}),
                    json!([])
                )
            ])
        );
        assert_eq!(output["events"], json!(["filled:2", "mark:asked"]));
        assert_eq!(
            output["snapshots"],
            json!([seen(false, "catchingUp", 2, "inlineOnce", observes)])
        );
    }
}
