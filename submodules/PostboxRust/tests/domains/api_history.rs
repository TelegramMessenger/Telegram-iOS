use super::*;

#[test]
fn story_id_preserves_packed_peer_and_signed_id() {
    let mut rows = vec![];
    for (peer, id, packed) in [
        ([0_i64, 42], -7, 42_i64),
        ([2, 4_294_967_297], i32::MAX, 42_949_672_961),
        ([3, -2], i32::MIN, 17_179_869_182),
    ] {
        push(
            &mut rows,
            "REV-history-story-id",
            json!(["values", "story", peer, id]),
            json!([{"p": packed, "i": id}, peer, id]),
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn copy_clears_populated_forward_info() {
    let mut rows = vec![];
    let forward = json!([81, 82, [82, 1, 9], 70, "signature", "notice", 1]);
    let original = json!([[80, 0, 1], 100, "original", 83, null, null, 2, forward]);
    push(
        &mut rows,
        "REV-history-copy-forward",
        json!([
            "groups",
            ["peers", [80, 81, 82, 83]],
            ["add", [{
                "id": [80, 0, 1], "time": 100, "text": "original",
                "author": 83, "flags": 2, "forward": forward
            }]],
            ["get", [80, 0, 1]],
            ["copy", [80, 0, 1], 42, 9, [80, 1, 17], "copy", 123, 512],
            ["get", [80, 0, 1]]
        ]),
        json!([
            [],
            original,
            [
                42,
                9,
                [[80, 1, 17], 123, "copy", null, null, null, 512, null],
                0,
                0,
                0,
                false
            ],
            original
        ]),
        json!([]),
    );
    check(rows);
}
