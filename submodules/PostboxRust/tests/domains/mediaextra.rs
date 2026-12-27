use super::*;

fn mediaextra_check(name: &str, op: Value, reads: Value) {
    let mut rows = vec![];
    push(&mut rows, name, op, reads, json!([]));
    check(rows);
}

#[test]
fn mediaextra_shared_status_subscriptions_progress_purge_and_local_hit() {
    mediaextra_check(
        "mediaextra-status",
        json!(["mediaextra", "status", false, "01020304"]),
        json!([
            ["remote", 0],
            ["fixture"],
            ["remote", 0.5],
            [["remote", 0], ["remote", 0.5], ["remote", 0]],
            ["local"],
            ["local"]
        ]),
    );
}

#[test]
fn mediaextra_complete_range_reads_clip_and_do_not_expose_protected_handles() {
    for protected in [false, true] {
        let raw = |s: &str| if protected { Value::Null } else { json!(s) };
        mediaextra_check(
            &format!("mediaextra-complete-{protected}"),
            json!([
                "mediaextra",
                "window",
                protected,
                "0001020304050607",
                false,
                [
                    [1, 6, 3],
                    [-2, 2, 4],
                    [6, 15, 8],
                    [8, 9, 1],
                    [2, 2, 4],
                    [0, 4, 0]
                ]
            ]),
            json!([
                ["010203", raw("0102030405")],
                ["0001", raw("0001")],
                ["0607", raw("0607")],
                [null, null],
                [null, null],
                ["", raw("00010203")],
                ["010203", "0001020304050607", protected]
            ]),
        );
    }
}

#[test]
fn mediaextra_sparse_range_requires_all_requested_bytes() {
    for protected in [false, true] {
        let raw = if protected {
            Value::Null
        } else {
            json!("102030")
        };
        mediaextra_check(
            &format!("mediaextra-sparse-{protected}"),
            json!([
                "mediaextra",
                "window",
                protected,
                "00102030",
                true,
                [[1, 4, 2], [2, 6, 1], [5, 8, 3]]
            ]),
            json!([["1020", raw], [null, null], [null, null]]),
        );
    }
}

#[test]
fn mediaextra_protected_preview_appends_and_reads_through_link() {
    mediaextra_check(
        "mediaextra-preview",
        json!(["mediaextra", "preview", true, "00ff112233"]),
        json!([
            [false, 0, false, null],
            [false, 2, true, "00ff"],
            [false, 5, true, "00ff112233"],
            [true, 5, true, "00ff112233"],
            [true, 5, true, "00ff112233"]
        ]),
    );
}

#[test]
fn mediaextra_other_cache_removal_honors_live_hold_then_releases() {
    mediaextra_check(
        "mediaextra-other",
        json!(["mediaextra", "other", false, "00ff"]),
        json!([1, ["fixture", "fixture_partial"], []]),
    );
}
