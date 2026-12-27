use super::*;

fn holes_case(case: &str, mode: &str, reads: Value) {
    let mut rows = vec![];
    push(&mut rows, case, json!(["holegaps", mode]), reads, json!([]));
    check(rows);
}

#[test]
fn upgraded_tag_is_seeded_once_without_reopening_the_main_chat() {
    let last = i32::MAX - 1;
    holes_case(
        "DG01",
        "upgrade",
        json!([
            [],
            [0],
            [[1, last]],
            [[1, 9], [21, last]],
            [[1, 7], [16, last]],
            [0]
        ]),
    );
}

#[test]
fn thread_holes_fan_out_to_seeded_tags_and_include_both_neighbors() {
    let stored = [[2, 4], [9, 10], [17, 20]];
    holes_case(
        "DG02",
        "thread",
        json!([stored, stored, [2, 3, 4, 9, 10], true, 9, false]),
    );
}

#[test]
fn anchor_round_trip_distinguishes_unknown_from_explicitly_incomplete() {
    let mut rows = vec![];
    let case = "DG03";
    let states = json!(["none", 16385, "missing"]);
    push(
        &mut rows,
        case,
        json!(["holegaps", "write"]),
        states.clone(),
        json!([]),
    );
    push(&mut rows, case, json!(["restart"]), json!([]), json!([]));
    push(
        &mut rows,
        case,
        json!(["holegaps", "read"]),
        states,
        json!([]),
    );
    check(rows);
}

#[test]
fn external_hole_updates_compare_counts_and_preserve_snapshots() {
    holes_case(
        "DG04",
        "external",
        json!([[false, true, false, true, true], [2, 5], [5], 0]),
    );
}

#[test]
fn hole_descriptions_identify_space_and_direction_and_chat_list_order_uses_time() {
    let peer = "3:Id(rawValue: 517)";
    let hole = format!(
        "hole: peer(peerId: {peer}, namespace: 0, threadId: nil), direction: aroundId({peer}:0_25)"
    );
    holes_case(
        "DG05",
        "describe",
        json!([
            [
                ".everywhere",
                ".tag4",
                ".customTag04ca",
                ".customTag04ca_tag4"
            ],
            format!("{hole}, space: .customTag04ca_tag4, count: 15, userId: Optional(7)"),
            hole,
            format!("ChatListHole({peer}:0_25, 90)"),
            true,
            false,
            false,
            false,
            false
        ]),
    );
}
