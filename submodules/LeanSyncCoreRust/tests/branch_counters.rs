mod common;

use serde_json::{json, Value};

macro_rules! op {
    ($name:ident, $($field:ident: $value:expr),+ $(,)?) => {
        json!({(stringify!($name)): {$((stringify!($field)): $value),+}})
    };
}

fn key(peer: u64, thread: Option<u64>, kind: &str) -> Value {
    json!({"peer":peer,"thread":thread,"kind":kind})
}

fn t(n: u64) -> Value {
    json!({"n":n})
}

fn visible(keys: &[&Value]) -> Value {
    op!(visible, keys:keys)
}

fn stats(key: &Value, confirmed: bool) -> Value {
    op!(stats, key:key, confirmed:confirmed)
}

fn confirm(keys: &[&Value]) -> Value {
    op!(confirm, keys:keys)
}

fn want_confirm(key: &Value) -> Value {
    op!(confirm, key:key)
}

fn fill(key: &Value, lo: u64, hi: u64) -> Value {
    op!(fill, key:key, lo:lo, hi:hi)
}

fn jump(key: &Value, lo: u64, hi: u64) -> Value {
    op!(jump, key:key, lo:lo, hi:hi)
}

fn read(key: &Value, version: u64) -> Value {
    op!(readAll, key:key, version:version)
}

fn fire(token: u64) -> Value {
    op!(timerFired, token:t(token))
}

fn wait(token: u64, millis: u64) -> Value {
    op!(startTimer, token:t(token), millis:millis)
}

fn send(token: u64, request: &Value) -> Value {
    op!(send, token:t(token), request:request)
}

fn on_answer(token: u64, answer: Value) -> Value {
    op!(answered, token:t(token), answer:answer)
}

fn answer(token: u64, content: u64) -> Value {
    on_answer(token, op!(answered, content:content))
}

fn fail(token: u64) -> Value {
    on_answer(token, op!(failed, error:"transient"))
}

fn on_commit(token: u64, plan: Value) -> Value {
    op!(commit, token:t(token), plan:plan)
}

fn read_commit(token: u64, key: &Value, version: u64, content: u64) -> Value {
    on_commit(token, op!(read, key:key, version:version, content:content))
}

fn confirm_commit(token: u64, keys: &[&Value], content: u64) -> Value {
    on_commit(token, op!(confirmed, keys:keys, content:content))
}

fn fill_commit(token: u64, key: &Value, lo: u64, hi: u64, content: u64) -> Value {
    on_commit(token, op!(filled, key:key, lo:lo, hi:hi, content:content))
}

fn done(token: u64, again: &[&Value], ended: &[&Value]) -> Value {
    op!(committed, token:t(token), result:op!(done,again:again,ended:ended))
}

fn more(token: u64) -> Value {
    op!(committed, token:t(token), result:"more")
}

fn running(token: u64, request: &Value, failures: u64, stage: &str) -> Value {
    json!({"token":t(token),"request":request,"failures":failures,"stage":stage})
}

fn pending(token: u64, request: &Value) -> Value {
    running(token, request, 0, "request")
}

fn committing(token: u64, request: &Value) -> Value {
    running(token, request, 0, "committing")
}

fn waiting(slot: Value, timer: Option<u64>, failures: u64) -> Value {
    json!({"slot":slot,"timer":timer.map(t),"failures":failures})
}

fn new_state() -> Value {
    json!({"visible":[],"arriving":[],"asked":[],"ended":[],"unsettled":[],"wanted":[],
        "running":[],"waiting":[],"reAsk":[],"reAskTimers":[],"settleTimers":[],
        "quietTimer":null,"capTimer":null,"nextToken":0})
}

struct Trace {
    name: String,
    state: Value,
    inputs: Vec<Value>,
    frames: Vec<Value>,
    retained: Vec<Value>,
}

impl Trace {
    fn new(name: impl Into<String>) -> Self {
        Self {
            name: name.into(),
            state: new_state(),
            inputs: Vec::new(),
            frames: Vec::new(),
            retained: Vec::new(),
        }
    }

    fn step(&mut self, input: Value, effects: &[Value], changes: Value) {
        self.retained.push(self.state.clone());
        let state = self.state.as_object_mut().unwrap();
        for (key, value) in changes.as_object().unwrap() {
            assert!(
                state.insert(key.clone(), value.clone()).is_some(),
                "unknown state field {key}"
            );
        }
        self.inputs.push(input);
        self.frames
            .push(json!({"state":self.state,"effects":effects}));
    }

    fn same(&mut self, input: Value) {
        self.step(input, &[], json!({}));
    }
}

fn check(traces: &[Trace]) {
    let scenarios: Vec<_> = traces
        .iter()
        .flat_map(|trace| [false, true].map(|retain| (trace, retain)))
        .collect();
    let input: Vec<_> = scenarios
        .iter()
        .map(|(trace, retain)| json!({"retain":retain,"inputs":trace.inputs}).to_string())
        .collect();
    let input: Vec<_> = input.iter().map(String::as_str).collect();
    for ((trace, retain), observed) in scenarios
        .into_iter()
        .zip(common::run("Branchcounters", &input))
    {
        let observed: Value = serde_json::from_str(&observed).expect("JSON counters trace");
        let frames = observed["frames"].as_array().unwrap();
        assert_eq!(frames.len(), trace.inputs.len(), "{}", trace.name);
        for (index, frame) in frames.iter().enumerate() {
            assert_eq!(
                frame,
                &trace.frames[index],
                "{} step {} ({}) retaining {retain}",
                trace.name,
                index + 1,
                trace.inputs[index]
            );
        }
        let retained: &[Value] = if retain { &trace.retained } else { &[] };
        let retained_inputs: &[Value] = if retain { &trace.inputs } else { &[] };
        assert_eq!(
            observed["retained"],
            json!(retained),
            "{} retained pre-step states",
            trace.name
        );
        assert_eq!(
            observed["retainedInputs"],
            json!(retained_inputs),
            "{} retained inputs",
            trace.name
        );
    }
}

#[test]
fn mixed_commits_preserve_newer_reads_and_prioritize_real_fill_races() {
    let a = key(11, Some(9), "reaction");
    let b = key(11, Some(9), "mention");
    let c = key(12, None, "pollVote");
    let ab = confirm(&[&a, &b]);
    let ca = confirm(&[&a]);
    let cc = confirm(&[&c]);
    let r10 = read(&a, 10);
    let r11 = read(&a, 11);
    let r12 = read(&a, 12);
    let fa = fill(&a, 7, 12);
    let fc = fill(&c, 1, 9);
    let mut trace = Trace::new("three committing slots with a read replacement");
    trace.step(
        visible(&[&a, &b]),
        &[wait(0, 300), wait(1, 1000)],
        json!({"visible":[a,b],"arriving":[a,b],"quietTimer":t(0),"capTimer":t(1),"nextToken":2}),
    );
    trace.step(fire(0), &[send(2,&ab)],
        json!({"arriving":[],"asked":[a,b],"quietTimer":null,"capTimer":null,"running":[pending(2,&ab)],"nextToken":3}));
    trace.step(
        r10.clone(),
        &[send(3, &r10)],
        json!({"running":[pending(2,&ab),pending(3,&r10)],"nextToken":4}),
    );
    trace.step(
        jump(&a, 7, 12),
        &[send(4, &fa)],
        json!({"running":[pending(2,&ab),pending(3,&r10),pending(4,&fa)],"nextToken":5}),
    );
    trace.step(r11.clone(), &[], json!({"wanted":[r11]}));
    trace.step(jump(&c, 1, 9), &[], json!({"wanted":[r11,fc]}));
    trace.step(r12.clone(), &[], json!({"wanted":[fc,r12]}));
    trace.step(stats(&a, false), &[], json!({"unsettled":[a]}));
    trace.step(stats(&b, false), &[], json!({"unsettled":[a,b]}));
    trace.step(visible(&[&a,&c]), &[wait(5,300),wait(6,1000)],
        json!({"visible":[a,c],"unsettled":[a],"asked":[a],"arriving":[c],"quietTimer":t(5),"capTimer":t(6),"nextToken":7}));
    trace.step(fire(6), &[], json!({"asked":[a,c],"arriving":[],"quietTimer":null,"capTimer":null,"wanted":[fc,r12,want_confirm(&c)]}));
    trace.same(fire(5));
    trace.step(
        answer(3, 71),
        &[read_commit(7, &a, 10, 71)],
        json!({"running":[pending(2,&ab),committing(7,&r10),pending(4,&fa)],"nextToken":8}),
    );
    trace.step(
        answer(2, 72),
        &[confirm_commit(8, &[&a, &b], 72)],
        json!({"running":[committing(8,&ab),committing(7,&r10),pending(4,&fa)],"nextToken":9}),
    );
    trace.same(done(4, &[&a], &[]));
    trace.step(
        answer(4, 73),
        &[fill_commit(9, &a, 7, 12, 73)],
        json!({"running":[committing(8,&ab),committing(7,&r10),committing(9,&fa)],"nextToken":10}),
    );
    for stale in [
        answer(2, 1),
        answer(8, 2),
        more(3),
        done(4, &[&a], &[]),
        r10.clone(),
        r12.clone(),
    ] {
        trace.same(stale);
    }
    trace.step(more(7), &[send(10,&fc)],
        json!({"running":[committing(8,&ab),committing(9,&fa),pending(10,&fc)],"wanted":[r12,want_confirm(&c)],"nextToken":11}));
    trace.step(done(8,&[&b,&a,&a],&[&b]), &[wait(11,1000),send(12,&r12)],
        json!({"unsettled":[],"reAsk":[[a,1]],"reAskTimers":[[a,t(11)]],"running":[committing(9,&fa),pending(10,&fc),pending(12,&r12)],
            "wanted":[want_confirm(&c)],"nextToken":13}));
    trace.step(
        done(9, &[&a], &[]),
        &[send(13, &fa)],
        json!({"running":[pending(10,&fc),pending(12,&r12),pending(13,&fa)],"nextToken":14}),
    );
    trace.step(
        fire(11),
        &[],
        json!({"reAskTimers":[],"wanted":[want_confirm(&c),want_confirm(&a)]}),
    );
    for stale in [
        fire(1),
        fire(11),
        done(8, &[], &[&a]),
        more(7),
        answer(13 + 100, 76),
    ] {
        trace.same(stale);
    }
    trace.step(
        answer(12, 77),
        &[read_commit(14, &a, 12, 77)],
        json!({"running":[pending(10,&fc),committing(14,&r12),pending(13,&fa)],"nextToken":15}),
    );
    trace.step(
        more(14),
        &[send(15, &r12)],
        json!({"running":[pending(10,&fc),pending(13,&fa),pending(15,&r12)],"nextToken":16}),
    );
    trace.step(
        answer(10, 78),
        &[fill_commit(16, &c, 1, 9, 78)],
        json!({"running":[committing(16,&fc),pending(13,&fa),pending(15,&r12)],"nextToken":17}),
    );
    trace.step(done(16,&[],&[]), &[send(17,&ca)],
        json!({"running":[pending(13,&fa),pending(15,&r12),pending(17,&ca)],"wanted":[want_confirm(&c)],"nextToken":18}));
    trace.step(
        answer(13, 79),
        &[fill_commit(18, &a, 7, 12, 79)],
        json!({"running":[committing(18,&fa),pending(15,&r12),pending(17,&ca)],"nextToken":19}),
    );
    trace.step(done(18,&[],&[]), &[send(19,&cc)],
        json!({"running":[pending(15,&r12),pending(17,&ca),pending(19,&cc)],"wanted":[],"nextToken":20}));
    check(&[trace]);
}

#[test]
fn settlement_and_departure_leave_only_the_live_keys_pending_repair() {
    let a = key(31, Some(6), "mention");
    let b = key(31, Some(7), "reaction");
    let ab = confirm(&[&a, &b]);
    let ca = confirm(&[&a]);
    let cb = confirm(&[&b]);
    let mut trace = Trace::new("departure, settlement before re-ask, and definite rejection");
    trace.step(
        visible(&[&a, &b]),
        &[wait(0, 300), wait(1, 1000)],
        json!({"visible":[a,b],"arriving":[a,b],"quietTimer":t(0),"capTimer":t(1),"nextToken":2}),
    );
    trace.step(
        fire(0),
        &[send(2, &ab)],
        json!({"arriving":[],"asked":[a,b],"quietTimer":null,"capTimer":null,
        "running":[pending(2,&ab)],"nextToken":3}),
    );
    trace.step(
        answer(2, 51),
        &[confirm_commit(3, &[&a, &b], 51)],
        json!({"running":[committing(3,&ab)],"nextToken":4}),
    );
    trace.step(
        done(3, &[&a, &b], &[]),
        &[wait(4, 1000), wait(5, 1000)],
        json!({"running":[],"reAsk":[[b,1],[a,1]],"reAskTimers":[[a,t(4)],[b,t(5)]],"nextToken":6}),
    );
    trace.step(
        stats(&a, true),
        &[wait(6, 30000)],
        json!({"settleTimers":[[a,t(6)]],"nextToken":7}),
    );
    trace.step(
        stats(&b, true),
        &[wait(7, 30000)],
        json!({"settleTimers":[[a,t(6)],[b,t(7)]],"nextToken":8}),
    );
    trace.step(
        visible(&[&b]),
        &[],
        json!({"visible":[b],"asked":[b],
        "reAsk":[[b,1]],"reAskTimers":[[b,t(5)]],"settleTimers":[[b,t(7)]]}),
    );
    for stale in [
        fire(4),
        fire(6),
        stats(&a, true),
        stats(&a, false),
        stats(&b, true),
    ] {
        trace.same(stale);
    }
    trace.step(fire(7), &[], json!({"reAsk":[],"settleTimers":[]}));
    trace.same(stats(&b, false));
    trace.same(fire(7));
    trace.step(
        visible(&[&b, &a]),
        &[wait(8, 300), wait(9, 1000)],
        json!({"visible":[b,a],"arriving":[a],"quietTimer":t(8),"capTimer":t(9),"nextToken":10}),
    );
    trace.step(fire(9), &[send(10,&ca)],
        json!({"arriving":[],"asked":[b,a],"quietTimer":null,"capTimer":null,"running":[pending(10,&ca)],"nextToken":11}));
    trace.same(fire(8));
    trace.step(
        fire(5),
        &[send(11, &cb)],
        json!({"reAskTimers":[],"running":[pending(10,&ca),pending(11,&cb)],"nextToken":12}),
    );
    trace.step(stats(&b, false), &[], json!({"unsettled":[b]}));
    let error = op!(definite,code:403,description:"TOPIC_CLOSED");
    trace.step(
        on_answer(10, op!(failed,error:error)),
        &[on_commit(12, op!(rejected,request:ca,error:error))],
        json!({"ended":[a],"running":[committing(12,&ca),pending(11,&cb)],"nextToken":13}),
    );
    for stale in [
        stats(&a, false),
        fail(12),
        answer(10, 90),
        done(11, &[], &[&b]),
    ] {
        trace.same(stale);
    }
    trace.step(
        done(12, &[&a], &[&a]),
        &[],
        json!({"running":[pending(11,&cb)]}),
    );
    trace.step(
        answer(11, 52),
        &[confirm_commit(13, &[&b], 52)],
        json!({"running":[committing(13,&cb)],"nextToken":14}),
    );
    trace.step(done(13,&[],&[]), &[wait(14,1000)],
        json!({"running":[],"unsettled":[],"reAsk":[[b,1]],"reAskTimers":[[b,t(14)]],"nextToken":15}));
    trace.same(fire(7));
    trace.same(done(12, &[], &[&b]));
    check(&[trace]);
}

fn backoff_history(base: u64, leaves_before_failure: bool, read_timer_first: bool) -> Trace {
    let a = key(base, Some(11), "mention");
    let b = key(base, Some(11), "reaction");
    let r = key(base + 1, None, "pollVote");
    let x = key(base + 2, None, "reaction");
    let y = key(base + 3, Some(17), "mention");
    let r20 = read(&r, 20);
    let r21 = read(&r, 21);
    let fx = fill(&x, 4, 8);
    let fy = fill(&y, 10, 15);
    let ab = confirm(&[&a, &b]);
    let ca = confirm(&[&a]);
    let cb = confirm(&[&b]);
    let a_wait = |timer| waiting(want_confirm(&a), timer, 1);
    let b_wait = |timer| waiting(want_confirm(&b), timer, 1);
    let r_wait = |timer| waiting(op!(readAll,key:r), timer, 1);
    let mut trace = Trace::new(format!(
        "peer {base}, departure first {leaves_before_failure}, read timer first {read_timer_first}"
    ));
    trace.step(
        r20.clone(),
        &[send(0, &r20)],
        json!({"running":[pending(0,&r20)],"nextToken":1}),
    );
    trace.step(
        fail(0),
        &[wait(1, 200)],
        json!({"running":[],"wanted":[r20],"waiting":[r_wait(Some(1))],"nextToken":2}),
    );
    trace.step(
        visible(&[&a, &b]),
        &[wait(2, 300), wait(3, 1000)],
        json!({"visible":[a,b],"arriving":[a,b],"quietTimer":t(2),"capTimer":t(3),"nextToken":4}),
    );
    trace.step(
        fire(2),
        &[send(4, &ab)],
        json!({"asked":[a,b],"arriving":[],"quietTimer":null,"capTimer":null,
        "running":[pending(4,&ab)],"nextToken":5}),
    );
    trace.step(
        jump(&x, 4, 8),
        &[send(5, &fx)],
        json!({"running":[pending(4,&ab),pending(5,&fx)],"nextToken":6}),
    );
    trace.step(
        jump(&y, 10, 15),
        &[send(6, &fy)],
        json!({"running":[pending(4,&ab),pending(5,&fx),pending(6,&fy)],"nextToken":7}),
    );
    if leaves_before_failure {
        trace.step(visible(&[&b]), &[], json!({"visible":[b],"asked":[b]}));
    }
    let failed_wants = if leaves_before_failure {
        vec![r20.clone(), want_confirm(&b)]
    } else {
        vec![r20.clone(), want_confirm(&a), want_confirm(&b)]
    };
    trace.step(
        fail(4),
        &[wait(7, 200)],
        json!({"running":[pending(5,&fx),pending(6,&fy)],"wanted":failed_wants,
        "waiting":[a_wait(Some(7)),b_wait(Some(7)),r_wait(Some(1))],"nextToken":8}),
    );
    if !leaves_before_failure {
        trace.step(
            visible(&[&b]),
            &[],
            json!({"visible":[b],"asked":[b],"wanted":[r20,want_confirm(&b)],
            "waiting":[b_wait(Some(7)),r_wait(Some(1))]}),
        );
    }
    trace.step(r21.clone(), &[], json!({"wanted":[want_confirm(&b),r21]}));
    for stale in [fail(4), done(4, &[&a], &[&b]), fire(3), r21.clone()] {
        trace.same(stale);
    }

    let waits = |read_timer, batch_timer| {
        let mut rows = vec![b_wait(batch_timer), r_wait(read_timer)];
        if leaves_before_failure {
            rows.insert(0, a_wait(batch_timer));
        }
        rows
    };
    let retry = |token, request| running(token, request, 1, "request");
    let (first_timer, second_timer, first_req, second_req, pending_want, first_waits) =
        if read_timer_first {
            (1, 7, &r21, &cb, want_confirm(&b), waits(None, Some(7)))
        } else {
            (7, 1, &cb, &r21, r21.clone(), waits(Some(1), None))
        };
    trace.step(
        fire(first_timer),
        &[send(8, first_req)],
        json!({"running":[pending(5,&fx),pending(6,&fy),retry(8,first_req)],
        "wanted":[pending_want],"waiting":first_waits,"nextToken":9}),
    );
    trace.step(fire(second_timer), &[], json!({"waiting":waits(None,None)}));
    trace.same(fire(first_timer));
    trace.same(fire(second_timer));
    trace.step(
        answer(5, 81),
        &[fill_commit(9, &x, 4, 8, 81)],
        json!({"running":[committing(9,&fx),pending(6,&fy),retry(8,first_req)],"nextToken":10}),
    );
    trace.step(done(9,&[],&[]), &[send(10,second_req)],
        json!({"running":[pending(6,&fy),retry(8,first_req),retry(10,second_req)],"wanted":[],"nextToken":11}));
    trace.step(
        visible(&[&b, &a]),
        &[wait(11, 300), wait(12, 1000)],
        json!({"visible":[b,a],"arriving":[a],"quietTimer":t(11),"capTimer":t(12),"nextToken":13}),
    );
    trace.step(fire(11), &[], json!({"asked":[b,a],"arriving":[],"quietTimer":null,"capTimer":null,"wanted":[want_confirm(&a)]}));
    let (b_token, r_token, stage_order) = if read_timer_first {
        (
            10,
            8,
            vec![
                pending(6, &fy),
                retry(8, &r21),
                running(13, &cb, 1, "committing"),
            ],
        )
    } else {
        (
            8,
            10,
            vec![
                pending(6, &fy),
                running(13, &cb, 1, "committing"),
                retry(10, &r21),
            ],
        )
    };
    trace.step(
        answer(b_token, 82),
        &[confirm_commit(13, &[&b], 82)],
        json!({"running":stage_order,"nextToken":14}),
    );
    trace.same(fail(b_token));
    trace.same(done(r_token, &[&a], &[]));
    let mut after_b = vec![r_wait(None)];
    if leaves_before_failure {
        after_b.insert(0, a_wait(None));
    }
    let inherited = u64::from(leaves_before_failure);
    trace.step(done(13,&[&b],&[]), &[wait(14,1000),send(15,&ca)],
        json!({"running":[pending(6,&fy),retry(r_token,&r21),running(15,&ca,inherited,"request")],
            "wanted":[],"waiting":after_b,"reAsk":[[b,1]],"reAskTimers":[[b,t(14)]],"nextToken":16}));
    trace.step(fail(15), &[wait(16,(inherited+1)*200)], json!({"running":[pending(6,&fy),retry(r_token,&r21)],
        "wanted":[want_confirm(&a)],"waiting":[waiting(want_confirm(&a),Some(16),inherited+1),r_wait(None)],"nextToken":17}));
    trace.step(
        fire(14),
        &[send(17, &cb)],
        json!({"running":[pending(6,&fy),retry(r_token,&r21),pending(17,&cb)],
        "reAskTimers":[],"nextToken":18}),
    );
    trace.same(fire(7));
    trace
}

#[test]
fn competing_batch_and_read_backoffs_preserve_only_live_waiters_and_versions() {
    let mut cases = Vec::new();
    for base in [41, u64::MAX - 3] {
        for leaves_before_failure in [false, true] {
            for read_timer_first in [false, true] {
                cases.push(backoff_history(
                    base,
                    leaves_before_failure,
                    read_timer_first,
                ));
            }
        }
    }
    assert_eq!(cases.len(), 8);
    check(&cases);
}
