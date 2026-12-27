use super::*;

fn fetch_case(name: &str, op: Value, reads: Value) {
    let mut rows = vec![];
    push(&mut rows, name, op, reads, json!([]));
    check(rows);
}

#[test]
fn fetch_failure_returns_remote_and_retry_requests_only_the_gap() {
    let end = i64::MAX;
    fetch_case(
        "fetch-retry",
        json!([
            "fetch",
            ["ranges"],
            ["status", 8],
            ["full", "first"],
            ["part", 0, "00010203", false],
            ["fail"],
            ["events", "first"],
            ["events", "status"],
            ["events", "disposed"],
            ["full", "retry"],
            ["part", 4, "04050607", true],
            ["events", "retry"],
            ["events", "status"],
            ["events", "ranges"],
            ["events", "requests"],
            ["events", "disposed"],
            ["read"],
            ["full", "hit"],
            ["events", "hit"],
            ["counts"]
        ]),
        json!([
            ["error"],
            [
                ["remote", 0],
                ["fetching", true, 0],
                ["fetching", true, 0.5],
                ["remote", 0.5]
            ],
            [0],
            ["remote", "done"],
            [["fetching", true, 0.5], "local"],
            [[], [[0, 4]], [[0, 8]], "done"],
            [[[0, end, 0]], [[4, end, 0]]],
            [1],
            "0001020304050607",
            ["local", "done"],
            [2, 0]
        ]),
    );
}

#[test]
fn fetch_cancel_drops_old_results_and_retry_reports_progress_without_size() {
    fetch_case(
        "fetch-cancel",
        json!([
            "fetch",
            ["ranges"],
            ["status", null],
            ["full", "old"],
            ["progress", 0.25],
            ["cancel"],
            ["events", "status"],
            ["events", "disposed"],
            ["full", "new"],
            ["part", 0, "dead", true, 0],
            ["read"],
            ["part", 0, "1234", true],
            ["read"],
            ["events", "old"],
            ["events", "new"],
            ["events", "disposed"],
            ["counts"]
        ]),
        json!([
            [
                ["remote", 0],
                ["fetching", true, 0],
                ["fetching", true, 0.25],
                ["remote", 0]
            ],
            [0],
            null,
            "1234",
            [],
            ["remote", "done"],
            [1],
            [2, 0]
        ]),
    );
}

#[test]
fn fetch_cancel_interactive_preserves_range_request_and_priority() {
    let end = i64::MAX;
    fetch_case(
        "fetch-range",
        json!([
            "fetch",
            ["ranges"],
            ["full", "whole"],
            ["range", "seek", 4, 8, 2, true],
            ["cancel"],
            ["events", "requests"],
            ["events", "disposed"],
            ["part", 4, "04050607", false],
            ["events", "seek"],
            ["events", "whole"],
            ["events", "disposed"],
            ["range", "prefix", 6, 10, 1, false],
            ["events", "requests"],
            ["part", 8, "0809", false],
            ["part", 0, "00010203", false],
            ["events", "prefix"],
            ["events", "ranges"],
            ["counts"]
        ]),
        json!([
            [[[0, end, 0]], [[0, end, 0], [4, 8, 2]], [[4, 8, 2]]],
            [],
            ["done"],
            [],
            [0],
            [[[0, 4, 1], [8, 10, 1]]],
            ["done"],
            [[], [[4, 8]], [[4, 10]], [[0, 10]]],
            [2, 0]
        ]),
    );
}

#[test]
fn fetch_stream_prefix_waits_for_holes_and_publishes_replaced_header_at_eof() {
    fetch_case(
        "fetch-stream",
        json!([
            "fetch",
            ["observe", "prefix", true, false],
            ["observe", "whole", false, true],
            ["observe", "cancelled", true, false],
            ["events", "whole"],
            ["full", "download"],
            ["part", 4, "04050607", false],
            ["part", 0, "0001", false],
            ["stop", "cancelled"],
            ["part", 2, "0203", false],
            ["header", "aabb"],
            ["size", 8],
            ["events", "prefix"],
            ["events", "whole"],
            ["events", "cancelled"],
            ["events", "download"],
            ["read"]
        ]),
        json!([
            [],
            [
                [false, 0, null],
                [false, 2, "0001"],
                [false, 8, "0001020304050607"],
                [true, 8, "aabb020304050607"],
                "done"
            ],
            [[false, 0, null], [true, 8, "aabb020304050607"], "done"],
            [[false, 0, null], [false, 2, "0001"]],
            ["remote", "done"],
            "aabb020304050607"
        ]),
    );
}

#[test]
fn fetch_reset_discards_partial_ranges_and_restarts_prefix_delivery() {
    fetch_case(
        "fetch-reset",
        json!([
            "fetch",
            ["ranges"],
            ["observe", "prefix", true, false],
            ["full", "whole"],
            ["part", 0, "aa00", false],
            ["reset"],
            ["part", 2, "ccddee", false],
            ["part", 0, "1122", true],
            ["events", "prefix"],
            ["events", "ranges"],
            ["events", "whole"],
            ["read"]
        ]),
        json!([
            [
                [false, 0, null],
                [false, 2, "aa00"],
                [false, 0, null],
                [true, 5, "1122ccddee"],
                "done"
            ],
            [[], [[0, 2]], [], [[2, 5]], [[0, 5]], "done"],
            ["remote", "done"],
            "1122ccddee"
        ]),
    );
}

#[test]
fn fetch_whole_file_delivery_completes_pending_ranges_and_observers() {
    for operation in ["copy", "move"] {
        let mut expected = vec![];
        if operation == "move" {
            expected.push(json!(false));
        }
        expected.extend([
            json!(["done"]),
            json!(["remote", "done"]),
            json!([[], [[2, 4]], [[0, 5]], "done"]),
            json!([[false, 0, null], [true, 5, "ffeeddccbb"], "done"]),
            json!("ffeeddccbb"),
            json!([1, 0]),
        ]);
        fetch_case(
            &format!("fetch-{operation}"),
            json!([
                "fetch",
                ["ranges"],
                ["observe", "prefix", true, false],
                ["range", "fragment", 0, 3, 1, true],
                ["full", "whole"],
                ["part", 2, "aabb", false],
                [operation, "ffeeddccbb"],
                ["events", "fragment"],
                ["events", "whole"],
                ["events", "ranges"],
                ["events", "prefix"],
                ["read"],
                ["counts"]
            ]),
            Value::Array(expected),
        );
    }
}

#[test]
fn fetch_failed_copy_finishes_with_error_then_retries() {
    fetch_case(
        "fetch-copy-error",
        json!([
            "fetch",
            ["ranges"],
            ["full", "first"],
            ["copy", null],
            ["events", "first"],
            ["read"],
            ["full", "second"],
            ["copy", "abcdef"],
            ["events", "second"],
            ["read"],
            ["counts"]
        ]),
        json!([["error"], null, ["remote", "done"], "abcdef", [2, 0]]),
    );
}

#[test]
fn fetch_cached_representation_is_shared_resets_and_replays_final_bytes() {
    fetch_case(
        "fetch-preview",
        json!([
            "fetch",
            ["preview", "stream", false, null],
            ["append", "dead"],
            ["preview", "final", true, "jpg"],
            ["clear"],
            ["append", "01"],
            ["append", "0203"],
            ["finish"],
            ["events", "stream"],
            ["events", "final"],
            ["preview", "hit", true, null],
            ["events", "hit"],
            ["counts"],
            ["events", "previewDisposed"]
        ]),
        json!([
            [
                [false, 0, null],
                [false, 2, "dead"],
                [false, 0, null],
                [false, 1, "01"],
                [false, 3, "010203"],
                [true, 3, "010203"],
                "done"
            ],
            [[false, 0, null], [true, 3, "010203"], "done"],
            [[true, 3, "010203"], "done"],
            [0, 1],
            [0]
        ]),
    );
}

#[test]
fn fetch_preview_dispose_last_listener_then_retry_from_temporary_file() {
    fetch_case(
        "fetch-preview-cancel",
        json!([
            "fetch",
            ["preview", "one", false, null],
            ["preview", "two", false, null],
            ["stop", "one"],
            ["events", "previewDisposed"],
            ["stop", "two"],
            ["events", "previewDisposed"],
            ["preview", "new", false, null],
            ["previewFile", "c0ffee"],
            ["events", "new"],
            ["counts"]
        ]),
        json!([
            [],
            [0],
            false,
            [[false, 0, null], [true, 3, "c0ffee"], "done"],
            [0, 2]
        ]),
    );
}

#[test]
fn fetch_reentrant_disposal_completes_every_range_once() {
    let count = 384;
    fetch_case(
        "fetch-reentry",
        json!(["fetch", "reentry", "47".repeat(count)]),
        json!([(0..count).collect::<Vec<_>>(), [], 0]),
    );
}
