use serde_json::{json, Value};

const REQUIRED: &str = "SIM_BIND_REQUIRED";
const LIMITED: &str = "SIM_BIND_LIMITED";
const PLAIN: [u8; 4] = [1, 2, 3, 4];
const CONFIG: [u8; 4] = [0x6b, 0x18, 0xf9, 0xc4];
const SEND_MESSAGE: [u8; 4] = [0x62, 0x8f, 0xf4, 0xfe];
const SAVE_PART: [u8; 4] = [0x21, 0xa6, 0x04, 0xb3];

fn run(steps: Vec<(Vec<Value>, Value)>) {
    super::require_linked_backend();
    let mut actions = Vec::new();
    let mut expected = Vec::new();
    for (step, row) in steps {
        actions.extend(step);
        actions.push(json!(["take"]));
        expected.push(row);
    }
    let out = crate::common::batch("linked-net_gate", &[json!({"actions": actions})]);
    let trace = out[0].as_array().unwrap();
    assert_eq!(trace.len(), expected.len());
    for (index, (row, expected)) in trace.iter().zip(&expected).enumerate() {
        assert_eq!(row, expected, "step {index}");
    }
}

fn request(name: &str, payload: [u8; 4]) -> Value {
    json!(["request", name, payload])
}

fn add(name: &str) -> Value {
    json!(["add", name, "main"])
}

fn answer(name: &str, send: i64, code: i64, text: &str) -> Value {
    json!(["answer", name, send, code, text])
}

fn sent(name: &str, send: i64) -> Value {
    json!(["sent", "main", name, send])
}

fn log(text: &str) -> Value {
    json!(["log", text])
}

fn closed_failure(name: &str) -> Value {
    json!(["failed", name, 400, "ACCOUNT_REMOVED"])
}

#[test]
fn a_frozen_answer_holds_every_call_but_the_allowed_ones_until_the_release_resends_them_in_order() {
    run(vec![
        (
            vec![
                json!(["listeners"]),
                json!(["allowed", [1, 2, 3]]),
                json!(["allowed", CONFIG]),
                json!(["allowed", PLAIN]),
                request("a", PLAIN),
                add("a"),
                request("b", PLAIN),
                json!(["add", "b", "worker"]),
                json!(["state"]),
                json!(["continue", "a", 1, 7]),
            ],
            json!([
                ["allowed", false],
                ["allowed", true],
                ["allowed", false],
                sent("a", 1),
                ["sent", "worker", "b", 1],
                ["state", false, false, false],
                ["policy", "a", 7, "FLOOD_WAIT_7"],
                ["continue", "a", true]
            ]),
        ),
        (
            vec![answer("b", 1, 401, REQUIRED), json!(["state"])],
            json!([
                log("hold started"),
                ["holdStarted", true],
                ["state", false, true, false]
            ]),
        ),
        (
            vec![
                request("c", PLAIN),
                add("c"),
                request("config", CONFIG),
                add("config"),
                json!(["request", "tiny", [9]]),
                add("tiny"),
                answer("config", 1, 401, REQUIRED),
                answer("a", 1, 401, REQUIRED),
            ],
            json!([sent("config", 1), ["failed", "config", 401, REQUIRED]]),
        ),
        (
            vec![json!(["releaseHold"]), json!(["state"])],
            json!([
                log("released, resending 4"),
                sent("a", 2),
                ["sent", "worker", "b", 2],
                sent("c", 1),
                sent("tiny", 1),
                ["state", false, false, false]
            ]),
        ),
        (
            vec![
                answer("a", 2, 0, "1234567"),
                answer("b", 2, 401, "AUTH_KEY_UNREGISTERED"),
                answer("c", 1, 403, "CHAT_WRITE_FORBIDDEN"),
                answer("tiny", 1, 420, REQUIRED),
                answer("a", 2, 0, "again"),
                json!(["dispose", "a"]),
                json!(["releaseHold"]),
            ],
            json!([
                ["done", "a", 7],
                ["failed", "b", 401, "AUTH_KEY_UNREGISTERED"],
                ["failed", "c", 403, "CHAT_WRITE_FORBIDDEN"],
                ["failed", "tiny", 420, REQUIRED]
            ]),
        ),
    ]);
}

#[test]
fn a_refusal_of_a_send_older_than_the_latest_release_goes_again_at_once() {
    run(vec![
        (
            vec![
                json!(["listeners"]),
                request("a", PLAIN),
                add("a"),
                json!(["releaseHold"]),
                answer("a", 1, 401, REQUIRED),
                json!(["state"]),
            ],
            json!([
                sent("a", 1),
                log("a late SIM_BIND_REQUIRED: sent again"),
                sent("a", 2),
                ["state", false, false, false]
            ]),
        ),
        (
            vec![answer("a", 2, 401, REQUIRED), json!(["state"])],
            json!([
                log("hold started"),
                ["holdStarted", true],
                ["state", false, true, false]
            ]),
        ),
        (
            vec![
                json!(["releaseHold"]),
                request("b", PLAIN),
                add("b"),
                json!(["releaseLimited"]),
                answer("b", 1, 403, LIMITED),
                json!(["state"]),
                answer("b", 2, 0, "ok"),
                answer("a", 3, 0, "a"),
            ],
            json!([
                log("released, resending 1"),
                sent("a", 3),
                sent("b", 1),
                log("a late SIM_BIND_LIMITED: sent again"),
                sent("b", 2),
                ["state", false, false, false],
                ["done", "b", 2],
                ["done", "a", 1]
            ]),
        ),
        (
            vec![
                request("c", PLAIN),
                add("c"),
                json!(["releaseHold"]),
                json!(["dispose", "c"]),
                answer("c", 1, 401, REQUIRED),
                json!(["state"]),
            ],
            json!([
                sent("c", 1),
                ["cancelled", "c", 1],
                ["state", false, false, false]
            ]),
        ),
    ]);
}

#[test]
fn a_cancelled_request_is_never_parked_and_a_released_one_cancelled_meanwhile_is_not_sent() {
    run(vec![
        (
            vec![
                request("a", PLAIN),
                add("a"),
                json!(["dispose", "a"]),
                json!(["dispose", "a"]),
                answer("a", 1, 401, REQUIRED),
                answer("a", 1, 403, LIMITED),
                json!(["state"]),
            ],
            json!([
                sent("a", 1),
                ["cancelled", "a", 1],
                ["state", false, false, false]
            ]),
        ),
        (
            vec![
                request("b", PLAIN),
                add("b"),
                request("c", PLAIN),
                add("c"),
                request("d", PLAIN),
                add("d"),
                answer("b", 1, 401, REQUIRED),
                answer("c", 1, 401, REQUIRED),
                answer("d", 1, 401, REQUIRED),
                json!(["hook", "b", [["dispose", "c"]]]),
                json!(["releaseHold"]),
            ],
            json!([
                sent("b", 1),
                sent("c", 1),
                sent("d", 1),
                log("hold started"),
                log("released, resending 3"),
                sent("b", 2),
                sent("d", 2)
            ]),
        ),
    ]);
}

#[test]
fn an_answer_or_a_cancellation_while_the_service_takes_the_request_settles_its_handle() {
    run(vec![
        (
            vec![
                request("a", PLAIN),
                json!(["hook", "a", [["answer", "a", 1, 0, "four"]]]),
                add("a"),
            ],
            json!([sent("a", 1), ["done", "a", 4], ["cancelled", "a", 1]]),
        ),
        (
            vec![
                request("b", PLAIN),
                json!(["hook", "b", [["answer", "b", 1, 401, REQUIRED]]]),
                add("b"),
                json!(["state"]),
                json!(["releaseHold"]),
                json!(["dispose", "b"]),
            ],
            json!([
                sent("b", 1),
                log("hold started"),
                ["state", false, true, false],
                log("released, resending 1"),
                sent("b", 2),
                ["cancelled", "b", 2]
            ]),
        ),
        (
            vec![
                request("c", PLAIN),
                json!(["releaseHold"]),
                json!([
                    "hook",
                    "c",
                    [["releaseHold"], ["answer", "c", 1, 401, REQUIRED]]
                ]),
                add("c"),
                json!(["dispose", "c"]),
            ],
            json!([
                sent("c", 1),
                log("a late SIM_BIND_REQUIRED: sent again"),
                sent("c", 2),
                ["cancelled", "c", 2]
            ]),
        ),
    ]);
}

#[test]
fn limited_calls_wait_without_holding_the_gate_and_move_to_the_hold_when_released_while_held() {
    run(vec![
        (
            vec![
                json!(["listeners"]),
                request("a", PLAIN),
                add("a"),
                request("config", CONFIG),
                add("config"),
                answer("a", 1, 403, LIMITED),
                answer("config", 1, 403, LIMITED),
                json!(["state"]),
                json!(["releaseHold"]),
                json!(["state"]),
            ],
            json!([
                sent("a", 1),
                sent("config", 1),
                ["limitedParked", true],
                ["failed", "config", 403, LIMITED],
                ["state", false, false, true],
                ["state", false, false, true]
            ]),
        ),
        (
            vec![json!(["releaseLimited"]), json!(["state"])],
            json!([
                log("limited released, resending 1"),
                sent("a", 2),
                ["state", false, false, false]
            ]),
        ),
        (
            vec![
                request("b", PLAIN),
                add("b"),
                answer("a", 2, 403, LIMITED),
                answer("b", 1, 401, REQUIRED),
                json!(["releaseLimited"]),
                json!(["state"]),
            ],
            json!([
                sent("b", 1),
                ["limitedParked", true],
                log("hold started"),
                ["holdStarted", true],
                log("limited released while held: 1 wait for the hold"),
                ["state", false, true, false]
            ]),
        ),
        (
            vec![json!(["releaseHold"]), json!(["releaseLimited"])],
            json!([log("released, resending 2"), sent("a", 3), sent("b", 2)]),
        ),
    ]);
}

#[test]
fn past_five_hundred_limited_calls_the_oldest_fails_with_its_refusal() {
    run(vec![
        (
            vec![
                json!(["listeners"]),
                json!(["quiet", true]),
                json!(["limitMany", 500]),
                json!(["silent"]),
                json!(["state"]),
            ],
            json!([["silent", 500, "b0", "b499"], ["state", false, false, true]]),
        ),
        (
            vec![
                request("extra", PLAIN),
                add("extra"),
                answer("extra", 1, 403, LIMITED),
                json!(["silent"]),
            ],
            json!([
                log("limited: over 500 waiting, the oldest fails"),
                ["failed", "b0", 403, LIMITED],
                ["silent", 1, "extra", "extra"]
            ]),
        ),
        (
            vec![
                json!(["releaseLimited"]),
                json!(["silent"]),
                json!(["state"]),
            ],
            json!([
                log("limited released, resending 500"),
                ["silent", 500, "b1", "extra"],
                ["state", false, false, false]
            ]),
        ),
    ]);
}

#[test]
fn closing_fails_every_waiting_and_pending_call_once_and_refuses_later_ones() {
    run(vec![
        (
            vec![
                request("pending", PLAIN),
                add("pending"),
                request("limited", PLAIN),
                add("limited"),
                answer("limited", 1, 403, LIMITED),
                request("held", PLAIN),
                add("held"),
                answer("held", 1, 401, REQUIRED),
            ],
            json!([
                sent("pending", 1),
                sent("limited", 1),
                sent("held", 1),
                log("hold started")
            ]),
        ),
        (
            vec![json!(["close"]), json!(["close"]), json!(["state"])],
            json!([
                closed_failure("held"),
                closed_failure("limited"),
                ["cancelled", "pending", 1],
                closed_failure("pending"),
                ["state", true, true, false]
            ]),
        ),
        (
            vec![
                answer("pending", 1, 401, REQUIRED),
                answer("pending", 1, 403, LIMITED),
                answer("pending", 1, 0, "late"),
                json!(["releaseHold"]),
                json!(["releaseLimited"]),
                json!(["dispose", "pending"]),
                request("after", CONFIG),
                add("after"),
                json!(["refused", "after"]),
                json!(["refused", "pending"]),
            ],
            json!([["refused", "after", true], ["refused", "pending", false]]),
        ),
    ]);
}

#[test]
fn the_debug_switches_refuse_calls_at_the_gate_without_sending_them() {
    run(vec![
        (
            vec![
                json!(["listeners"]),
                json!(["limitedDebug", true]),
                request("message", SEND_MESSAGE),
                add("message"),
                request("other", PLAIN),
                add("other"),
                json!(["state"]),
                json!(["limitedDebug", false]),
                json!(["releaseLimited"]),
            ],
            json!([
                ["limitedParked", true],
                sent("other", 1),
                ["state", false, false, true],
                log("limited released, resending 1"),
                sent("message", 1)
            ]),
        ),
        (
            vec![
                json!(["freeze", true]),
                request("config", CONFIG),
                add("config"),
                request("frozen", PLAIN),
                add("frozen"),
                json!(["state"]),
                json!(["freeze", false]),
                json!(["releaseHold"]),
            ],
            json!([
                sent("config", 1),
                log("hold started"),
                ["holdStarted", true],
                ["state", false, true, false],
                log("released, resending 1"),
                sent("frozen", 1)
            ]),
        ),
        (
            vec![
                json!(["premium", true]),
                request("part", SAVE_PART),
                add("part"),
                request("plain", PLAIN),
                add("plain"),
                json!(["premium", false]),
            ],
            json!([
                ["policy", "part", 0, "FLOOD_PREMIUM_WAIT_0"],
                sent("part", 1),
                sent("plain", 1)
            ]),
        ),
    ]);
}
