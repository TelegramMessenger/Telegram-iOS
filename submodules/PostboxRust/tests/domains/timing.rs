use super::*;

fn timing_case(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = Vec::new();
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn timestamp_attribute_heads_follow_sorted_deadlines_and_message_changes() {
    let a = json!(["42", 0, 1]);
    let b = json!(["43", 0, 2]);
    let c = json!(["42", 0, 3]);
    timing_case(
        "TM01",
        vec![
            (
                json!(["timing", "watch", "first", "attribute", 1]),
                json!([null]),
            ),
            (
                json!(["timing", "watch", "second", "attribute", 2]),
                json!([null]),
            ),
            (
                json!([
                    "timing",
                    "tx",
                    ["add", b, 20, "b", "sent", [[1, 400], [2, 100]], null],
                    ["add", a, 10, "a", "sent", [[1, 400]], null]
                ]),
                json!([]),
            ),
            (
                json!(["timing", "drain", "first", "second"]),
                json!([[["42", 0, 1, 400]], [["43", 0, 2, 100]]]),
            ),
            (
                json!([
                    "timing",
                    "tx",
                    [
                        "edit",
                        b,
                        20,
                        "b edited",
                        "sent",
                        [[1, 400], [2, 100]],
                        null
                    ]
                ]),
                json!([]),
            ),
            (
                json!(["timing", "drain", "first", "second"]),
                json!([[], []]),
            ),
            (
                json!([
                    "timing",
                    "tx",
                    ["add", c, 30, "c", "sent", [[1, 300]], null]
                ]),
                json!([]),
            ),
            (
                json!(["timing", "drain", "first", "second"]),
                json!([[["42", 0, 3, 300]], []]),
            ),
            (
                json!([
                    "timing",
                    "tx",
                    ["edit", c, 30, "c", "sent", [[1, 700]], null]
                ]),
                json!([]),
            ),
            (
                json!(["timing", "drain", "first", "second"]),
                json!([[["42", 0, 1, 400]], []]),
            ),
            (
                json!(["timing", "tx", ["clear-attribute", a, 1], ["message", a]]),
                json!([[10, "a", false, false, false]]),
            ),
            (
                json!(["timing", "drain", "first", "second"]),
                json!([[["43", 0, 2, 400]], []]),
            ),
            (
                json!([
                    "timing",
                    "tx",
                    ["clear-attribute", a, 1],
                    ["clear-attribute", b, 3]
                ]),
                json!([]),
            ),
            (
                json!(["timing", "drain", "first", "second"]),
                json!([[], []]),
            ),
            (json!(["timing", "tx", ["delete", b]]), json!([])),
            (
                json!(["timing", "drain", "first", "second"]),
                json!([[["42", 0, 3, 700]], [null]]),
            ),
            (
                json!([
                    "timing",
                    "tx",
                    ["edit", c, 30, "c", "sent", [[2, 222]], null]
                ]),
                json!([]),
            ),
            (
                json!(["timing", "drain", "first", "second"]),
                json!([[null], [["42", 0, 3, 222]]]),
            ),
            (json!(["timing", "unwatch", "first", "second"]), json!([])),
            (json!(["restart"]), json!([])),
            (json!(["timing", "snapshot", "attribute", 1]), json!([null])),
            (
                json!(["timing", "snapshot", "attribute", 2]),
                json!([["42", 0, 3, 222]]),
            ),
            (
                json!(["timing", "tx", ["clear-attribute", c, 2]]),
                json!([]),
            ),
            (json!(["timing", "snapshot", "attribute", 2]), json!([null])),
        ],
    );
}

#[test]
fn peer_timeout_head_is_persisted_and_consumption_is_per_entry() {
    timing_case(
        "TM02",
        vec![
            (json!(["timing", "snapshot", "peer"]), json!([null])),
            (
                json!([
                    "timing",
                    "tx",
                    ["set-peer", "43", 300],
                    ["set-peer", "42", 300],
                    ["set-peer", "44", 4294967295_u64],
                    ["set-peer", "45", null],
                    ["get-peer", "45"],
                    ["get-peer", "44"]
                ]),
                json!([null, 4294967295_u64]),
            ),
            (json!(["timing", "snapshot", "peer"]), json!([["42", 300]])),
            (
                json!([
                    "timing",
                    "tx",
                    ["clear-peer", "42", 299],
                    ["clear-peer", "99", 300]
                ]),
                json!([]),
            ),
            (json!(["timing", "snapshot", "peer"]), json!([["42", 300]])),
            (json!(["timing", "tx", ["set-peer", "42", 400]]), json!([])),
            (json!(["timing", "snapshot", "peer"]), json!([["43", 300]])),
            (
                json!([
                    "timing",
                    "tx",
                    ["clear-peer", "43", 300],
                    ["clear-peer", "43", 300],
                    ["get-peer", "43"]
                ]),
                json!([300]),
            ),
            (json!(["timing", "snapshot", "peer"]), json!([["42", 400]])),
            (
                json!([
                    "timing",
                    "tx",
                    ["set-peer", "43", 300],
                    ["set-peer", "42", null]
                ]),
                json!([]),
            ),
            (
                json!(["timing", "snapshot", "peer"]),
                json!([["44", 4294967295_u64]]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "timing",
                    "tx",
                    ["get-peer", "42"],
                    ["get-peer", "43"],
                    ["get-peer", "44"]
                ]),
                json!([null, 300, 4294967295_u64]),
            ),
            (
                json!(["timing", "snapshot", "peer"]),
                json!([["44", 4294967295_u64]]),
            ),
            (
                json!([
                    "timing",
                    "tx",
                    ["set-peer", "43", 200],
                    ["clear-peer", "44", 4294967295_u64]
                ]),
                json!([]),
            ),
            (json!(["timing", "snapshot", "peer"]), json!([["43", 200]])),
            (
                json!(["timing", "tx", ["clear-peer", "43", 200]]),
                json!([]),
            ),
            (json!(["timing", "snapshot", "peer"]), json!([null])),
        ],
    );
}

#[test]
fn pending_offsets_filter_by_scope_and_reopen_uses_ten_minute_cutoff() {
    let a = json!(["42", 0, 1]);
    let b = json!(["42", 0, 2]);
    let c = json!(["42", 0, 3]);
    let d = json!(["42", 0, 4]);
    let e = json!(["42", 1, 3]);
    let f = json!(["43", 0, 3]);
    let g = json!(["42", 0, 5]);
    let h = json!(["42", 0, 6]);
    timing_case(
        "TM03",
        vec![
            (
                json!([
                    "timing",
                    "tx",
                    ["add", a, 10, "lower", "pending", [], null],
                    ["add", b, 20, "excluded", "pending", [], null],
                    ["add", c, 30, "move", "pending", [], null],
                    ["add", d, 40, "failed", "failed", [], null],
                    ["add", e, 30, "other namespace", "pending", [], null],
                    ["add", f, 30, "other peer", "pending", [], null],
                    ["add", g, -600, "stale", "pending", [], null],
                    ["add", h, -599, "fresh", "pending", [], null],
                    ["offset-pending", a, [b, g, h], 50],
                    ["message", a],
                    ["message", b],
                    ["message", c],
                    ["message", d],
                    ["message", e],
                    ["message", f],
                    ["deleted", c],
                    ["message", g],
                    ["message", h]
                ]),
                json!([
                    [10, "lower", true, true, false],
                    [20, "excluded", true, true, false],
                    [50, "move", true, true, false],
                    [40, "failed", false, false, true],
                    [30, "other namespace", true, true, false],
                    [30, "other peer", true, true, false],
                    false,
                    [-600, "stale", true, true, false],
                    [-599, "fresh", true, true, false]
                ]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "timing",
                    "tx",
                    ["message", c],
                    ["message", g],
                    ["message", h],
                    ["outbox"],
                    ["deleted", g]
                ]),
                json!([
                    [50, "move", true, true, false],
                    [-600, "stale", false, false, true],
                    [-599, "fresh", true, true, false],
                    [a, b, c, f, d, g, h, e],
                    false
                ]),
            ),
        ],
    );
}

#[test]
fn failed_groups_follow_contiguous_messages_of_the_same_author() {
    let a = json!(["42", 0, 1]);
    let b = json!(["42", 0, 2]);
    let c = json!(["42", 0, 3]);
    let d = json!(["42", 0, 4]);
    let e = json!(["42", 0, 5]);
    timing_case(
        "TM04",
        vec![
            (
                json!([
                    "timing",
                    "tx",
                    ["add", a, 10, "a", "failed", [], "80"],
                    ["add", b, 20, "b", "failed", [], "80"],
                    ["add", c, 30, "c", "failed", [], "81"],
                    ["add", d, 40, "d", "sent", [], "81"],
                    ["add", e, 50, "e", "failed", [], "81"],
                    ["failed-group", a],
                    ["failed-group", b],
                    ["failed-group", c],
                    ["failed-group", d],
                    ["failed-group", e],
                    ["failed-group", ["42", 0, 6]],
                    ["outbox"]
                ]),
                json!([[a, b], [a, b], [c], null, [e], null, [a, b, c, e]]),
            ),
            (
                json!([
                    "timing",
                    "tx",
                    ["edit", d, 40, "d", "failed", [], "81"],
                    ["failed-group", d]
                ]),
                json!([[c, d, e]]),
            ),
            (
                json!([
                    "timing",
                    "tx",
                    ["delete", b],
                    ["failed-group", a],
                    ["failed-group", c],
                    ["outbox"]
                ]),
                json!([[a], [c, d, e], [a, c, d, e]]),
            ),
        ],
    );
}

#[test]
fn edit_and_delete_records_preserve_store_state_and_end_at_restart() {
    let a = json!(["42", 0, 1]);
    let b = json!(["42", 0, 2]);
    let c = json!(["42", 0, 3]);
    let other = json!(["42", 1, 2]);
    timing_case(
        "TM05",
        vec![
            (
                json!([
                    "timing",
                    "tx",
                    ["add", a, 10, "stored", "sent", [], null],
                    ["record-part", a, 1, "before"],
                    ["record-part", b, 1, "independent"],
                    ["record-edit", a, 10, "edit", "sent", [], null],
                    ["recent-part", a, 1, 0],
                    ["recent-part", b, 1, 0],
                    ["record-part", a, 1, "after"],
                    ["recent-part", a, 1, 0],
                    ["recent-part", a, 1, 1e30],
                    ["recent-edit", a, 0],
                    ["recent-edit", a, 1e30],
                    ["message", a],
                    ["message", b]
                ]),
                json!([
                    null,
                    "independent",
                    "after",
                    null,
                    "edit",
                    null,
                    [10, "stored", false, false, false],
                    null
                ]),
            ),
            (
                json!([
                    "timing",
                    "tx",
                    ["add", b, 20, "b", "sent", [], null],
                    ["add", c, 30, "c", "sent", [], null],
                    ["add", other, 20, "other", "sent", [], null],
                    ["clear-history", "42", 0, 20, 20],
                    ["deleted", a],
                    ["deleted", b],
                    ["deleted", c],
                    ["deleted", other],
                    ["message", b],
                    ["message", other]
                ]),
                json!([
                    false,
                    true,
                    false,
                    false,
                    null,
                    [20, "other", false, false, false]
                ]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "timing",
                    "tx",
                    ["recent-edit", a, 0],
                    ["recent-part", a, 1, 0],
                    ["deleted", b],
                    ["message", b],
                    ["message", a]
                ]),
                json!([null, null, false, null, [10, "stored", false, false, false]]),
            ),
        ],
    );
}

#[test]
fn injected_clock_checks_recent_record_cutoffs_eviction_and_isolation() {
    let a = json!(["42", 0, 1]);
    let b = json!(["42", 0, 2]);
    let c = json!(["43", 0, 3]);
    timing_case(
        "TM06",
        vec![
            (
                json!([
                    "timing",
                    "retention",
                    10,
                    2,
                    2,
                    ["time", 100],
                    ["record-edit", a, 1, "first", "sent", [], null],
                    ["record-part", a, 0, "part"],
                    ["recent-edit", a, 100],
                    ["recent-edit", a, 100.5],
                    ["recent-part", a, 0, 100],
                    ["recent-part", a, 0, 101],
                    ["time", 101],
                    ["record-edit", b, 2, "b", "sent", [], null],
                    ["time", 102],
                    ["record-edit", a, 1, "second", "sent", [], null],
                    ["recent-part", a, 0, 0],
                    ["time", 103],
                    ["record-edit", c, 3, "c", "sent", [], null],
                    ["record-part", a, 0, "new part"],
                    ["recent-edit", b, 0],
                    ["recent-edit", a, 102],
                    ["recent-edit", c, 103],
                    ["time", 111.5],
                    ["recent-edit", a, 0],
                    ["recent-part", a, 0, 0],
                    ["time", 112],
                    ["recent-edit", a, 0],
                    ["recent-part", a, 0, 0],
                    ["time", 113],
                    ["recent-part", a, 0, 0],
                    ["record-edit", c, 3, "new c", "sent", [], null],
                    ["recent-edit", c, 113]
                ]),
                json!([
                    "first", null, "part", null, null, null, "second", "c", "second", "new part",
                    null, "new part", null, "new c"
                ]),
            ),
            (
                json!([
                    "timing",
                    "retention",
                    10,
                    2,
                    2,
                    ["time", 100],
                    ["delete", a],
                    ["delete-global", 9],
                    ["deleted", a, false],
                    ["deleted", ["88", 0, 9], false],
                    ["deleted", ["88", 0, 9], true],
                    ["time", 101],
                    ["delete", a],
                    ["time", 102],
                    ["delete", b],
                    ["deleted", a, false],
                    ["deleted", ["88", 0, 9], true],
                    ["delete-range", "42", 0, 10, 12],
                    ["deleted", ["42", 0, 10], false],
                    ["deleted", ["42", 0, 12], false],
                    ["deleted", ["42", 0, 13], false],
                    ["deleted", ["42", 1, 11], false],
                    ["time", 103],
                    ["delete-range", "43", 0, 20, 21],
                    ["time", 104],
                    ["delete-range", "42", 0, 30, 31],
                    ["deleted", ["42", 0, 10], false],
                    ["deleted", ["43", 0, 21], false],
                    ["delete-global", 30],
                    ["forget", "42"],
                    ["deleted", b, false],
                    ["deleted", ["42", 0, 30], false],
                    ["deleted", ["42", 0, 30], true],
                    ["time", 112.5],
                    ["deleted", ["43", 0, 21], false],
                    ["time", 113],
                    ["deleted", ["43", 0, 21], false],
                    ["time", 114],
                    ["deleted", ["42", 0, 30], true]
                ]),
                json!([
                    true, false, true, true, false, true, true, false, false, false, true, false,
                    false, true, true, false, false
                ]),
            ),
        ],
    );
}
