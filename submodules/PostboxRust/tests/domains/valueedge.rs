use super::*;

#[test]
fn full_and_partial_store_indices_and_global_predecessor() {
    let mut rows = vec![];
    for (peer, ns, id, time, predecessor) in [
        (0, 9, 1, 0, [0, 9, 0, 0]),
        (0, 7, i32::MAX, 82, [0, 7, i32::MAX - 1, 82]),
        (10, 3, 19, i32::MAX, [9, 3, 19, i32::MAX]),
    ] {
        let index = [peer, ns, id, time];
        push(
            &mut rows,
            "VE01",
            json!(["valueedge", "index", index]),
            json!([ns, ns, true, index, predecessor, [peer, ns, i32::MAX, time]]),
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn tag_hashes_match_underlying_unsigned_value_in_process() {
    let mut rows = vec![];
    let masks = [0, 1, 3, 0x8000_0000, u32::MAX];
    push(
        &mut rows,
        "VE02",
        json!(["valueedge", "tags", masks]),
        json!(vec![[true, true]; masks.len()]),
        json!([]),
    );
    check(rows);
}

#[test]
fn message_thread_equality_distinguishes_peer_namespace_message_and_absent_thread() {
    let mut rows = vec![];
    let input = json!([
        [9, 3, 1, 0],
        [9, 3, 1, 0],
        [8, 3, 1, 0],
        [9, 4, 1, 0],
        [9, 3, 2, 0],
        [9, 3, 1, 4294967296_i64],
        [9, 3, 1],
        [9, 3, 1]
    ]);
    let thread = json!([
        [0, 0, 2, 0, 0, 5, 0, 0],
        3,
        [true, true, false, true, true, false, true, true],
        true
    ]);
    let message = json!([
        [0, 0, 2, 3, 4, 5, 6, 6],
        6,
        [true, true, false, false, false, false, false, false],
        true
    ]);
    push(
        &mut rows,
        "VE03",
        json!(["valueedge", "keys", input]),
        json!([thread, thread, message]),
        json!([]),
    );
    check(rows);
}
