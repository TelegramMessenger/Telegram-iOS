use super::fault;
use serde_json::json;

#[test]
fn ctime_wait_duration_and_callback_order_are_bounded() {
    for (injection, events) in [
        (
            "clock-ctime-unchanged",
            json!([["wait", 1_000], ["afterWait"]]),
        ),
        (
            "clock-ctime-wait-capped",
            json!([["wait", 1_100_000], ["afterWait"]]),
        ),
        ("clock-ctime-no-wait", json!([["afterWait"]])),
    ] {
        assert_eq!(
            fault(json!(["clockTimingFault"]), injection),
            json!([false, events, []]),
            "{injection}"
        );
    }
}

#[test]
fn dirstat_falls_back_to_the_real_slow_query_after_enotsup() {
    let reads = fault(
        json!(["clockFault", "dirstat", "x".repeat(12_345)]),
        "clock-dirstat-fast-error",
    );
    let blocks = reads[2].as_i64().expect("allocated 512-byte blocks");
    assert!(blocks > 0);
    assert_eq!(reads, json!([blocks * 512, [1, 0], blocks]));
}

#[test]
fn unknown_entry_classification_matches_native_types_at_threshold_boundaries() {
    let threshold = 1_700_000_000;
    let fixtures = [
        ("current", "keep", threshold),
        ("fresh", "new", threshold + 1),
        ("expired", "old", threshold - 1),
    ];
    for (symbolic_link, expected) in [
        (true, json!([0, 0, [], ["keep", "new", "old"]])),
        (
            false,
            json!([7, 1, ["candidate/expired"], ["keep", "new", null]]),
        ),
    ] {
        let operation = json!(["clockFault", "scan", symbolic_link, threshold, fixtures]);
        assert_eq!(fault(operation.clone(), ""), expected);
        assert_eq!(fault(operation, "clock-dirent-unknown"), expected);
    }
}

#[test]
fn pread_interrupt_before_eof_preserves_the_short_read_and_zero_tail() {
    let operation = json!(["positionalFault", "pread", [7, 23, 41], 1, 4, 1]);
    assert_eq!(
        fault(operation.clone(), ""),
        json!([2, [23, 41, 0, 0], [[1, 4, 1], [2, 3, 1], [3, 2, 0]]])
    );
    assert_eq!(
        fault(operation, "positional-pread-eintr"),
        json!([
            2,
            [23, 41, 0, 0],
            [[1, 4, 1], [2, 3, -1], [2, 3, 1], [3, 2, 0]]
        ])
    );
}

#[test]
fn pwrite_interrupt_at_eof_preserves_the_prefix_and_extends_the_file_once() {
    let operation = json!([
        "positionalFault",
        "pwrite",
        [9, 51, 212],
        2,
        [14, 30, 239],
        1
    ]);
    assert_eq!(
        fault(operation.clone(), ""),
        json!([true, [9, 51, 14, 30, 239], [[2, 3, 1], [3, 2, 2]]])
    );
    assert_eq!(
        fault(operation, "positional-pwrite-eintr"),
        json!([
            true,
            [9, 51, 14, 30, 239],
            [[2, 3, 1], [3, 2, -1], [3, 2, 2]]
        ])
    );
}

#[test]
fn failed_export_close_discards_a_file_spanning_two_copy_chunks() {
    let input: Vec<_> = (0..1_048_579).map(|offset| (offset % 251) as u8).collect();
    let previous = [141, 0, 76];
    let operation = json!(["ioFault", "export", input, previous]);
    assert_eq!(
        fault(operation.clone(), ""),
        json!([true, input, input, ["source", "target"]])
    );
    assert_eq!(
        fault(operation, "export-close"),
        json!([false, input, previous, ["source", "target"]])
    );
}
