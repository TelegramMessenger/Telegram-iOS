use serde_json::{json, Value};

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-netmore_manager", &[json!({"actions": actions})]);
    out[0].as_array().unwrap().clone()
}

fn accepted() -> Value {
    json!(0x997275b5u32.to_le_bytes())
}

fn main_dc(id: u32) -> Value {
    json!(["main", id])
}

fn request(name: &str, target: Value, resource: Option<&str>, number: u64) -> Value {
    json!(["request", name, target, resource, number])
}

fn lifecycle_request(name: &str, target: Value, number: u64) -> Value {
    json!(["requestLifecycle", name, target, null, number])
}

fn fill(range: std::ops::Range<u64>, target: Value) -> Vec<Value> {
    range
        .map(|i| request(&format!("r{i}"), target.clone(), None, i))
        .collect()
}

fn wait(count: usize) -> Value {
    json!(["await", count])
}

fn settle() -> Value {
    json!(["settle"])
}

fn drain() -> Value {
    json!(["drain"])
}

fn sent() -> Value {
    json!(["sent"])
}

fn reply(index: usize) -> Value {
    json!(["reply", index, accepted()])
}

fn numbers(range: std::ops::Range<u64>) -> Vec<u64> {
    range.collect()
}

#[test]
fn a_target_is_named_after_its_datacenter() {
    let trace = run(vec![
        json!(["description", main_dc(2)]),
        json!(["description", ["cdn", 203]]),
    ]);
    assert_eq!(trace, vec![json!("dc2"), json!("cdn203")]);
}

#[test]
fn a_datacenter_takes_twelve_requests_at_once_and_a_cdn_thirty_two() {
    for (target, limit) in [(main_dc(2), 12), (json!(["cdn", 203]), 32)] {
        let mut actions = fill(0..limit + 2, target);
        actions.extend([
            wait(limit as usize),
            settle(),
            sent(),
            reply(5),
            json!(["awaitEvents", 1]),
            wait(limit as usize + 1),
            settle(),
            sent(),
            json!(["events"]),
        ]);
        let trace = run(actions);
        assert_eq!(trace[0], json!(numbers(0..limit)));
        assert_eq!(trace[1], json!(numbers(0..limit + 1)));
        assert_eq!(trace[2], json!([["value", "r5", true]]));
    }
}

#[test]
fn a_full_datacenter_does_not_hold_back_another_one() {
    let mut actions = fill(0..14, main_dc(2));
    actions.extend([
        wait(12),
        request("other", main_dc(4), None, 100),
        wait(13),
        settle(),
        sent(),
    ]);
    let mut expected = numbers(0..12);
    expected.push(100);
    assert_eq!(run(actions), vec![json!(expected)]);
}

#[test]
fn queued_requests_leave_by_resource_priority_and_then_by_age() {
    let mut actions = fill(0..12, main_dc(2));
    actions.extend([
        wait(12),
        request("plain", main_dc(2), None, 20),
        request("low1", main_dc(2), Some("low"), 21),
        request("high1", main_dc(2), Some("high"), 22),
        request("low2", main_dc(2), Some("low"), 23),
        request("high2", main_dc(2), Some("high"), 24),
        json!(["priority", "a", "high", 1]),
        json!(["priority", "b", "high", 5]),
        json!(["priority", "c", "low", 3]),
        reply(0),
        wait(13),
        json!(["dispose", "b"]),
        settle(),
        reply(1),
        wait(14),
        reply(2),
        wait(15),
        reply(3),
        wait(16),
        reply(4),
        wait(17),
        sent(),
    ]);
    let mut expected = numbers(0..12);
    expected.extend([22, 21, 23, 24, 20]);
    assert_eq!(run(actions), vec![json!(expected)]);
}

#[test]
fn a_refused_request_reports_its_error_and_gives_its_slot_to_the_next() {
    let mut actions = fill(0..13, main_dc(2));
    actions.extend([
        wait(12),
        json!(["fail", 3, 400, "FILE_PART_INVALID"]),
        json!(["awaitEvents", 1]),
        wait(13),
        sent(),
        json!(["events"]),
    ]);
    assert_eq!(
        run(actions),
        vec![
            json!(numbers(0..13)),
            json!([["error", "r3", 400, "FILE_PART_INVALID"]])
        ]
    );
}

#[test]
fn a_disposed_request_leaves_the_queue_or_cancels_and_frees_its_slot() {
    let mut actions = fill(0..14, main_dc(2));
    actions.extend([
        wait(12),
        json!(["dispose", "r12"]),
        settle(),
        sent(),
        json!(["dispose", "r7"]),
        json!(["awaitDisposed", 7]),
        wait(13),
        settle(),
        sent(),
        json!(["disposed"]),
    ]);
    let mut expected = numbers(0..12);
    expected.push(13);
    assert_eq!(
        run(actions),
        vec![json!(numbers(0..12)), json!(expected), json!([7])]
    );
}

#[test]
fn releasing_the_manager_cancels_what_is_in_flight() {
    let trace = run(vec![
        json!(["ownManager", true]),
        request("a", main_dc(2), Some("file"), 1),
        request("b", main_dc(2), Some("file"), 2),
        json!(["priority", "p", "file", 1]),
        wait(2),
        json!(["release"]),
        json!(["awaitDisposed", 0]),
        json!(["awaitDisposed", 1]),
        json!(["disposed"]),
        json!(["dispose", "p"]),
        json!(["dispose", "a"]),
        settle(),
        json!(["events"]),
    ]);
    assert_eq!(trace, vec![json!([0, 1]), json!([])]);
}

#[test]
fn nothing_is_sent_while_no_worker_can_be_had() {
    let trace = run(vec![
        json!(["ownManager", false]),
        request("a", main_dc(2), None, 1),
        settle(),
        settle(),
        sent(),
        json!(["events"]),
    ]);
    assert_eq!(trace, vec![json!([]), json!([])]);
}

#[test]
fn idle_timers_arm_on_completion_and_cancellation_and_dispose_on_reuse_and_release() {
    let trace = run(vec![
        json!(["ownManager", true]),
        lifecycle_request("idle", main_dc(2), 1),
        lifecycle_request("cancel", main_dc(3), 2),
        lifecycle_request("busy", main_dc(4), 3),
        drain(),
        json!(["idleTimers"]),
        reply(0),
        json!(["idleTimers"]),
        json!(["dispose", "cancel"]),
        json!(["idleTimers"]),
        lifecycle_request("warm", main_dc(2), 4),
        json!(["idleTimers"]),
        json!(["fail", 3, 400, "FILE_PART_INVALID"]),
        json!(["idleTimers"]),
        json!(["release"]),
        drain(),
        json!(["idleTimers"]),
        reply(1),
        json!(["fail", 2, 400, "LATE_FAILURE"]),
        drain(),
        sent(),
        json!(["acquisitions"]),
        json!(["disposed"]),
        json!(["events"]),
    ]);
    assert_eq!(
        trace,
        vec![
            json!({"active": [], "disposed": []}),
            json!({"active": [0], "disposed": [false]}),
            json!({"active": [0, 1], "disposed": [false, false]}),
            json!({"active": [1], "disposed": [true, false]}),
            json!({"active": [1, 2], "disposed": [true, false, false]}),
            json!({"active": null, "disposed": [true, true, true]}),
            json!([1, 2, 3, 4]),
            json!(["dc2", "dc3", "dc4"]),
            json!([1, 2]),
            json!([
                ["value", "idle", true],
                ["completed", "idle"],
                ["error", "warm", 400, "FILE_PART_INVALID"]
            ]),
        ]
    );
}

#[test]
fn canceled_requests_stay_silent_while_a_false_reply_still_completes() {
    let mut actions = vec![json!(["ownManager", true])];
    actions.extend(fill(0..11, main_dc(2)));
    actions.extend([
        lifecycle_request("canceled", main_dc(2), 11),
        lifecycle_request("neverSent", main_dc(2), 12),
        lifecycle_request("live", main_dc(2), 13),
        drain(),
        sent(),
        json!(["dispose", "neverSent"]),
        drain(),
        sent(),
        json!(["dispose", "canceled"]),
        drain(),
        sent(),
        json!(["disposed"]),
        reply(11),
        json!(["fail", 11, 400, "LATE_FAILURE"]),
        json!(["reply", 12, 0xbc799737u32.to_le_bytes()]),
        drain(),
        sent(),
        json!(["disposed"]),
        json!(["events"]),
    ]);
    let mut expected = numbers(0..12);
    expected.push(13);
    assert_eq!(
        run(actions),
        vec![
            json!(numbers(0..12)),
            json!(numbers(0..12)),
            json!(expected),
            json!([11]),
            json!(expected),
            json!([11]),
            json!([["value", "live", false], ["completed", "live"]]),
        ]
    );
}

#[test]
fn disposing_a_request_with_no_worker_leaves_a_live_target_free_to_complete() {
    let trace = run(vec![
        json!(["ownManager", true, ["dc3"]]),
        lifecycle_request("blocked", main_dc(2), 1),
        drain(),
        json!(["acquisitions"]),
        sent(),
        json!(["events"]),
        json!(["dispose", "blocked"]),
        lifecycle_request("live", main_dc(3), 2),
        drain(),
        reply(0),
        drain(),
        json!(["acquisitions"]),
        sent(),
        json!(["disposed"]),
        json!(["events"]),
    ]);
    assert_eq!(
        trace,
        vec![
            json!(["dc2"]),
            json!([]),
            json!([]),
            json!(["dc3"]),
            json!([2]),
            json!([]),
            json!([["value", "live", true], ["completed", "live"]]),
        ]
    );
}

#[test]
fn idle_worker_expires_while_a_busy_target_retains_its_worker() {
    super::require_linked_backend();
    let actions = vec![
        json!(["ownManager", true]),
        request("idle", main_dc(2), None, 1),
        wait(1),
        request("active", main_dc(3), None, 2),
        wait(2),
        reply(0),
        json!(["awaitEvents", 1]),
        request("warm", main_dc(2), None, 3),
        wait(3),
        json!(["acquisitions"]),
        json!(["fail", 2, 400, "FILE_PART_INVALID"]),
        json!(["awaitEvents", 2]),
        json!(["waitSeconds", 1220.0]),
        request("reuse", main_dc(3), None, 4),
        wait(4),
        request("cold", main_dc(2), None, 5),
        wait(5),
        json!(["acquisitions"]),
        sent(),
        json!(["events"]),
    ];
    let actual = crate::common::invoke("linked-netmore_idle_wait", json!({"actions": actions}));
    assert_eq!(
        actual,
        json!([
            ["dc2", "dc3"],
            ["dc2"],
            [1, 2, 3, 4, 5],
            [
                ["value", "idle", true],
                ["error", "warm", 400, "FILE_PART_INVALID"]
            ]
        ])
    );
}
