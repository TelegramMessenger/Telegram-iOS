mod common;

const CONCURRENT_RETRIES: &str =
    "read:7:10,check:7/0:12,read:8:20,read:9:30,check:10:40,fail:0,flood:1:999";

fn assert_trace(scenario: &str, expected: &[&str]) {
    let input = format!("trace|{scenario}");
    let actual = common::run("ReadDispatch", &[&input]);
    let steps: Vec<_> = actual[0].split(" | ").collect();
    assert_eq!(steps.len(), expected.len(), "{scenario}");
    for (index, (step, expected)) in steps.iter().zip(expected).enumerate() {
        assert_eq!(step, expected, "{scenario} at step {}", index + 1);
    }
}

#[test]
fn dispatch_preserves_each_read_request_commit_and_retry_payload() {
    let actual = common::run(
        "ReadDispatch",
        &[concat!(
            "dispatch|read:7:4,check:7/0:5,state:1:6:unread-00,ack:0:004,stale:2,done:3,",
            "check:9:2,deny:4:403:PRIVATE,drop:9,read:8:9,flood:6:900,timer:7,drop:8",
        )],
    );
    let events: Vec<_> = actual[0].split(';').collect();
    assert_eq!(
        events,
        [
            "read/7/-/4>send/0/7/-/push/4",
            "check/7/0/5>send/1/7/0/validate",
            "answer/1/state/6/unread-00>commit/2/validated/7/0/6/unread-00",
            "answer/0/ack/004>commit/3/pushed/7/-/4/004",
            "commit/2/superseded>-",
            "commit/3/applied>-",
            "check/9/-/2>send/4/9/-/validate",
            "answer/4/definite/403/PRIVATE>commit/5/rejected/9/-/2/definite/403/PRIVATE",
            "drop/9/->-",
            "read/8/-/9>send/6/8/-/push/9",
            "answer/6/flood/900>delay/7/200",
            "timer/7>send/8/8/-/push/9",
            "drop/8/->cancel/8",
        ]
    );
}

#[test]
fn retry_timers_ready_sibling_slots_independently_and_leave_capacity_to_the_commit() {
    let script = format!(
        "{CONCURRENT_RETRIES},read:7:15,timer:5,timer:3,ack:2:20,stale:7,drop:10,\
         state:9:12:server,done:10,ack:8:15,done:11"
    );
    assert_trace(
        &script,
        &[
            "send/0/7/-/push/10 W[] R[0/7/-/10/p/r/0] T[] N1",
            "send/1/7/0/validate W[] R[0/7/-/10/p/r/0,1/7/0/12/v/r/0] T[] N2",
            "send/2/8/-/push/20 W[] R[0/7/-/10/p/r/0,1/7/0/12/v/r/0,2/8/-/20/p/r/0] T[] N3",
            "- W[9/-/30/p] R[0/7/-/10/p/r/0,1/7/0/12/v/r/0,2/8/-/20/p/r/0] T[] N3",
            "- W[10/-/40/v,9/-/30/p] R[0/7/-/10/p/r/0,1/7/0/12/v/r/0,2/8/-/20/p/r/0] T[] N3",
            "delay/3/200+send/4/10/-/validate W[9/-/30/p,7/-/10/p] R[1/7/0/12/v/r/0,2/8/-/20/p/r/0,4/10/-/40/v/r/0] T[7/-/3/1] N5",
            "delay/5/200+send/6/9/-/push/30 W[7/-/10/p,7/0/12/v] R[2/8/-/20/p/r/0,4/10/-/40/v/r/0,6/9/-/30/p/r/0] T[7/0/5/1,7/-/3/1] N7",
            "- W[7/-/15/p,7/0/12/v] R[2/8/-/20/p/r/0,4/10/-/40/v/r/0,6/9/-/30/p/r/0] T[7/0/5/1,7/-/3/1] N7",
            "- W[7/-/15/p,7/0/12/v] R[2/8/-/20/p/r/0,4/10/-/40/v/r/0,6/9/-/30/p/r/0] T[7/0/-/1,7/-/3/1] N7",
            "- W[7/-/15/p,7/0/12/v] R[2/8/-/20/p/r/0,4/10/-/40/v/r/0,6/9/-/30/p/r/0] T[7/0/-/1,7/-/-/1] N7",
            "commit/7/pushed/8/-/20/20 W[7/-/15/p,7/0/12/v] R[7/8/-/20/p/c/0,4/10/-/40/v/r/0,6/9/-/30/p/r/0] T[7/0/-/1,7/-/-/1] N8",
            "send/8/7/-/push/15 W[7/0/12/v] R[4/10/-/40/v/r/0,6/9/-/30/p/r/0,8/7/-/15/p/r/1] T[7/0/-/1,7/-/-/1] N9",
            "cancel/4+send/9/7/0/validate W[] R[6/9/-/30/p/r/0,8/7/-/15/p/r/1,9/7/0/12/v/r/1] T[7/0/-/1,7/-/-/1] N10",
            "commit/10/validated/7/0/12/server W[] R[6/9/-/30/p/r/0,8/7/-/15/p/r/1,10/7/0/12/v/c/1] T[7/0/-/1,7/-/-/1] N11",
            "- W[] R[6/9/-/30/p/r/0,8/7/-/15/p/r/1] T[7/-/-/1] N11",
            "commit/11/pushed/7/-/15/15 W[] R[6/9/-/30/p/r/0,11/7/-/15/p/c/1] T[7/-/-/1] N12",
            "- W[] R[6/9/-/30/p/r/0] T[] N12",
        ],
    );
}

#[test]
fn a_behind_validation_promotes_its_queued_mark_without_overtaking_a_newer_slot() {
    assert_trace(
        "check:17/0:40,read:17:9,read:18:11,check:17/0:45,read:19:13,state:0:39:below,done:3,drop:17,ack:4:0045,done:5",
        &[
            "send/0/17/0/validate W[] R[0/17/0/40/v/r/0] T[] N1",
            "send/1/17/-/push/9 W[] R[0/17/0/40/v/r/0,1/17/-/9/p/r/0] T[] N2",
            "send/2/18/-/push/11 W[] R[0/17/0/40/v/r/0,1/17/-/9/p/r/0,2/18/-/11/p/r/0] T[] N3",
            "- W[17/0/45/v] R[0/17/0/40/v/r/0,1/17/-/9/p/r/0,2/18/-/11/p/r/0] T[] N3",
            "- W[19/-/13/p,17/0/45/v] R[0/17/0/40/v/r/0,1/17/-/9/p/r/0,2/18/-/11/p/r/0] T[] N3",
            "send/3/19/-/push/13 W[17/0/45/p] R[1/17/-/9/p/r/0,2/18/-/11/p/r/0,3/19/-/13/p/r/0] T[] N4",
            "- W[17/0/45/p] R[1/17/-/9/p/r/0,2/18/-/11/p/r/0,3/19/-/13/p/r/0] T[] N4",
            "cancel/1+send/4/17/0/push/45 W[] R[2/18/-/11/p/r/0,3/19/-/13/p/r/0,4/17/0/45/p/r/0] T[] N5",
            "commit/5/pushed/17/0/45/0045 W[] R[2/18/-/11/p/r/0,3/19/-/13/p/r/0,5/17/0/45/p/c/0] T[] N6",
            "- W[] R[2/18/-/11/p/r/0,3/19/-/13/p/r/0] T[] N6",
        ],
    );
}

#[test]
fn dropping_during_commit_forgets_the_old_want_and_backoff_but_keeps_the_commit_active() {
    assert_trace(
        "read:4/0:50,fail:0,timer:1,ack:2:0050,read:4/0:99,drop:4/0,read:4/0:51,ack:2:old,stale:3,fail:4",
        &[
            "send/0/4/0/push/50 W[] R[0/4/0/50/p/r/0] T[] N1",
            "delay/1/200 W[4/0/50/p] R[] T[4/0/1/1] N2",
            "send/2/4/0/push/50 W[] R[2/4/0/50/p/r/1] T[4/0/-/1] N3",
            "commit/3/pushed/4/0/50/0050 W[] R[3/4/0/50/p/c/1] T[4/0/-/1] N4",
            "- W[4/0/99/p] R[3/4/0/50/p/c/1] T[4/0/-/1] N4",
            "- W[] R[3/4/0/50/p/c/1] T[] N4",
            "- W[4/0/51/p] R[3/4/0/50/p/c/1] T[] N4",
            "- W[4/0/51/p] R[3/4/0/50/p/c/1] T[] N4",
            "send/4/4/0/push/51 W[] R[4/4/0/51/p/r/0] T[] N5",
            "delay/5/200 W[4/0/51/p] R[] T[4/0/5/1] N6",
        ],
    );
}

#[test]
fn repeated_read_failures_keep_their_count_when_the_backoff_hits_its_cap() {
    let scripts = [24, 25, 26].map(|count| {
        let mut script = String::from("tail|check:12/0:31");
        for attempt in 0..count {
            let request = attempt * 2;
            script.push_str(&format!(",flood:{request}:999"));
            if attempt + 1 < count {
                script.push_str(&format!(",timer:{}", request + 1));
            }
        }
        script
    });
    let actual = common::run("ReadDispatch", &scripts.each_ref().map(String::as_str));
    assert_eq!(
        actual,
        [
            "delay/47/4800 W[12/0/31/v] R[] T[12/0/47/24] N48",
            "delay/49/5000 W[12/0/31/v] R[] T[12/0/49/25] N50",
            "delay/51/5000 W[12/0/31/v] R[] T[12/0/51/26] N52",
        ]
    );
}

#[test]
fn state_diagnostics_keep_the_order_and_fields_of_all_three_slot_lists() {
    let input = format!("repr|{CONCURRENT_RETRIES}");
    let actual = common::run("ReadDispatch", &[&input]);
    let chat = "{ peer := 7, thread := none }";
    let thread = "{ peer := 7, thread := some 0 }";
    let key = |peer| format!("{{ peer := {peer}, thread := none }}");
    let want =
        |key: &str, mark, push| format!("{{ key := {key}, mark := {mark}, push := {push} }}");
    let running = |t, peer, mark, push| {
        format!(
            "{{ token := {{ n := {t} }}, want := {}, failures := 0, stage := SyncCore.ReadState.Stage.request }}",
            want(&key(peer), mark, push),
        )
    };
    let expected = format!(
        "{{ state := {{ wanted := [{}, {}], running := [{}, {}, {}], \
         waiting := [{{ key := {thread}, timer := some {{ n := 5 }}, failures := 1 }}, \
         {{ key := {chat}, timer := some {{ n := 3 }}, failures := 1 }}], nextToken := 7 }}, \
         effects := #[SyncCore.ReadState.Effect.startTimer {{ n := 5 }} 200, \
         SyncCore.ReadState.Effect.send {{ n := 6 }} {} (SyncCore.ReadState.Request.push 30)] }}",
        want(chat, 10, true),
        want(thread, 12, false),
        running(2, 8, 20, true),
        running(4, 10, 40, false),
        running(6, 9, 30, true),
        key(9),
    );
    assert_eq!(actual, [expected]);
}

#[test]
fn state_and_effect_equivalence_distinguish_order_and_opaque_payloads() {
    let actual = common::run(
        "ReadDispatch",
        &[
            "eq|read:4/0:50,fail:0,timer:1,ack:2:0050|read:4/0:50,flood:0:999,timer:1,ack:2:0050",
            "eq|read:4/0:50,fail:0,timer:1,ack:2:0050|read:4/0:50,fail:0,timer:1,ack:2:50",
            "eq|read:4/0:50,ack:0:0050,done:1|read:4/0:50,ack:0:0050,stale:1",
            "eq|read:7:1,check:7/0:1|check:7/0:1,read:7:1",
            "eq|read:4/0:50,ack:0:0050|read:4/0:50,ack:0:0050,ack:0:old,ack:1:wrong-stage",
            "variants",
        ],
    );
    assert_eq!(
        actual,
        [
            "true/true",
            "true/false",
            "true/true",
            "false/false",
            "true/true",
            "[true, false, false, true, true, false, false, true]",
        ],
    );
}
