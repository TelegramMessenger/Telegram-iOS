use super::*;

const MAX_ID: i32 = i32::MAX - 1;
const PEER: i64 = 101;

fn zone(thread: Option<i64>, tag: Option<u32>, custom: Option<&str>) -> Value {
    json!([thread, tag, custom])
}

fn main_history() -> Value {
    zone(None, None, None)
}

fn row(id: i32, timestamp: i32, thread: Option<i64>, tags: u32, custom: &[&str]) -> Value {
    json!([id, timestamp, thread, tags, custom])
}

fn request(rows: &mut Vec<Value>, id: &str, mode: &str, actions: Vec<Value>, reads: Value) {
    push(rows, id, json!(["spaces", mode, actions]), reads, json!([]));
}

fn anchored() -> Vec<Value> {
    vec![
        json!(["close", PEER, main_history(), 1, MAX_ID]),
        json!(["anchor", PEER, 10]),
        json!(["add", PEER, main_history(), 11, 11]),
    ]
}

#[test]
fn history_fills_hole_the_unproven_gap_of_each_space() {
    let mut rows = vec![];
    for mode in ["swift", "lean"] {
        let mut actions = anchored();
        actions.extend([
            json!([
                "store",
                PEER,
                "fill",
                [row(47, 600, None, 0, &[])],
                main_history(),
                50,
                55
            ]),
            json!(["holes", PEER, main_history(), 1, 65]),
            json!(["anchor-read", PEER]),
        ]);
        request(&mut rows, "SP01", mode, actions, json!([[[11, 46]], 10]));

        for space in [
            zone(Some(7), None, None),
            zone(None, Some(2), None),
            zone(Some(7), Some(2), None),
            zone(None, None, Some("aa")),
            zone(Some(7), Some(2), Some("aa")),
        ] {
            let mut actions = anchored();
            actions.extend([
                json!([
                    "store",
                    PEER,
                    "random",
                    [
                        row(20, 200, Some(7), 2, &["aa"]),
                        row(40, 100, Some(7), 2, &["aa"]),
                        row(46, 120, Some(8), 4, &["bb"])
                    ]
                ]),
                json!(["close", PEER, space, 1, MAX_ID]),
                json!(["newest", PEER, space, 10]),
                json!(["add", PEER, space, 45, 45]),
                json!([
                    "store",
                    PEER,
                    "fill",
                    [row(50, 300, Some(7), 2, &["aa"])],
                    space,
                    50,
                    55
                ]),
                json!(["holes", PEER, space, 1, 60]),
                json!(["newest", PEER, space, 10]),
            ]);
            request(
                &mut rows,
                "SP01",
                mode,
                actions,
                json!([40, [[41, 49]], 50]),
            );
        }

        let thread = zone(Some(7), None, None);
        let mut actions = anchored();
        actions.extend([
            json!(["close", PEER, thread, 1, MAX_ID]),
            json!(["mark", PEER, 7, 11, 43, 43]),
            json!([
                "store",
                PEER,
                "fill",
                [row(50, 300, Some(7), 0, &[])],
                thread,
                50,
                55
            ]),
            json!(["holes", PEER, thread, 1, 60]),
        ]);
        request(&mut rows, "SP01", mode, actions, json!([true, [[44, 49]]]));
    }
    check(rows);
}

#[test]
fn newest_space_members_are_selected_by_id_in_imported_history() {
    let id = "SP02";
    let mut rows = vec![];
    let mut messages: Vec<Value> = (1..20)
        .map(|id| row(id, 800 + id, Some(7), 4, &[]))
        .collect();
    messages.push(row(20, 1_000, Some(7), 6, &[]));
    messages.push(row(25, 700, Some(8), 2, &[]));
    messages.extend((26..66).map(|id| row(id, 600 + id, Some(8), 0, &[])));
    let tag_two = zone(None, Some(2), None);
    let tag_four = zone(None, Some(4), None);
    let unrelated_thread = zone(Some(93), None, None);
    request(
        &mut rows,
        id,
        "swift",
        vec![
            json!(["store", PEER, "random", messages]),
            json!(["newest", PEER, main_history(), 0]),
            json!(["newest", PEER, tag_two, 0]),
            json!(["newest", PEER, tag_four, 0]),
            json!(["newest", PEER, unrelated_thread, 0]),
            json!(["newest", PEER, tag_four, i32::MAX]),
        ],
        json!([65, 25, 20, null, 20]),
    );
    check(rows);
}

#[test]
fn retagging_holes_only_the_newly_joined_spaces() {
    let id = "SP03";
    let mut rows = vec![];
    for mode in ["swift", "lean"] {
        let mut actions = anchored();
        actions.push(json!([
            "store",
            PEER,
            "random",
            [row(30, 500, Some(7), 0, &["aa"])]
        ]));
        let joined = [
            zone(None, Some(2), None),
            zone(Some(7), Some(2), None),
            zone(None, Some(2), Some("aa")),
            zone(Some(7), Some(2), Some("aa")),
            zone(None, None, Some("bb")),
            zone(Some(7), None, Some("bb")),
            zone(None, Some(2), Some("bb")),
            zone(Some(7), Some(2), Some("bb")),
        ];
        let unchanged = [
            zone(None, None, Some("aa")),
            zone(Some(7), None, Some("aa")),
            zone(None, Some(4), Some("bb")),
        ];
        for space in joined.iter().chain(unchanged.iter()) {
            actions.push(json!(["close", PEER, space, 1, MAX_ID]));
        }
        actions.push(json!([
            "retag",
            PEER,
            row(30, 500, Some(7), 2, &["aa", "bb"])
        ]));
        for space in joined.iter().chain(unchanged.iter()) {
            actions.push(json!(["holes", PEER, space, 1, 31]));
        }
        actions.push(json!(["anchor-read", PEER]));
        let mut expect = vec![json!([[11, 29]]); joined.len()];
        expect.extend(vec![json!([]); unchanged.len()]);
        expect.push(json!(10));
        request(&mut rows, id, mode, actions, json!(expect));
    }
    check(rows);
}

#[test]
fn global_history_reset_targets_only_initialized_indexed_chats() {
    let mut rows = vec![];
    let untouched = 102_i64;
    let excluded_namespace = (1_i64 << 32) | 103;
    let not_indexed = 104_i64;
    request(
        &mut rows,
        "SP04",
        "swift",
        vec![
            json!(["chat", PEER]),
            json!(["chat", untouched]),
            json!(["chat", excluded_namespace]),
            json!(["close", PEER, main_history(), 1, MAX_ID, 1]),
            json!(["close", PEER, main_history(), 1, MAX_ID, 0]),
            json!(["close", excluded_namespace, main_history(), 1, MAX_ID, 1]),
            json!(["close", not_indexed, main_history(), 1, MAX_ID, 1]),
            json!(["initialized", PEER]),
            json!(["initialized", untouched]),
            json!(["initialized", excluded_namespace]),
            json!(["initialized", not_indexed]),
            json!(["reset-cloud-holes", [0], 1]),
            json!(["initialized", untouched]),
            json!(["holes", PEER, main_history(), 1, MAX_ID, 1]),
            json!(["holes", PEER, main_history(), 1, MAX_ID, 0]),
            json!(["holes", excluded_namespace, main_history(), 1, MAX_ID, 1]),
            json!(["holes", not_indexed, main_history(), 1, MAX_ID, 1]),
        ],
        json!([true, false, true, true, false, [[1, MAX_ID]], [], [], []]),
    );
    check(rows);
}

#[test]
fn in_order_history_and_broad_holes_use_seeded_tags_and_thread_marks() {
    let mut rows = vec![];
    for mode in ["swift", "lean"] {
        let thread = zone(Some(7), None, None);
        let thread_tag = zone(Some(7), Some(2), None);
        let custom = zone(None, None, Some("aa"));
        let custom_tag = zone(Some(7), Some(2), Some("aa"));
        request(
            &mut rows,
            "SP05",
            mode,
            vec![
                json!(["close", PEER, main_history(), 1, MAX_ID]),
                json!(["close", PEER, thread, 1, MAX_ID]),
                json!(["close", PEER, thread_tag, 1, MAX_ID]),
                json!(["close", PEER, custom, 1, MAX_ID]),
                json!(["close", PEER, custom_tag, 1, MAX_ID]),
                json!(["mark", PEER, 7, 1, 5, 5]),
                json!([
                    "store",
                    PEER,
                    "ordered",
                    [row(10, 100, Some(7), 2, &["aa"])]
                ]),
                json!(["anchor-read", PEER]),
                json!(["holes", PEER, main_history(), 1, 20]),
                json!(["holes", PEER, thread, 1, 20]),
                json!(["holes", PEER, thread_tag, 1, 20]),
                json!(["holes", PEER, custom, 1, 20]),
                json!(["holes", PEER, custom_tag, 1, 20]),
                json!(["all", PEER, 11, 16]),
                json!([
                    "store",
                    PEER,
                    "ordered",
                    [row(14, 120, Some(7), 2, &["aa"])]
                ]),
                json!(["anchor-read", PEER]),
                json!(["holes", PEER, custom, 11, 20]),
                json!(["holes", PEER, custom_tag, 11, 20]),
            ],
            json!([
                true,
                10,
                [[1, 9]],
                [[6, 9]],
                [[1, 9]],
                [[1, 9]],
                [[1, 9]],
                14,
                [[15, 16]],
                [[15, 16]]
            ]),
        );
    }
    check(rows);
}

#[test]
fn thread_tag_range_excludes_neighbours_and_respects_direction() {
    let mut rows = vec![];
    for mode in ["swift", "lean"] {
        let mut actions = anchored();
        actions.extend([
            json!(["all-ranges", PEER]),
            json!(["seeded", PEER, 7, 2]),
            json!(["holes", PEER, zone(Some(7), Some(2), None), 1, 7]),
            json!(["seeded", PEER, 7, 2]),
            json!([
                "store",
                PEER,
                "random",
                [
                    row(12, 120, Some(7), 2, &[]),
                    row(14, 140, Some(7), 2, &[]),
                    row(15, 150, Some(8), 2, &[]),
                    row(16, 160, Some(7), 2, &[]),
                    row(17, 170, Some(7), 4, &[])
                ]
            ]),
            json!(["thread-indices", PEER, 7, 2, 13, 17, 1, false]),
            json!(["thread-indices", PEER, 7, 2, 13, 17, 1, true]),
            json!(["thread-indices", PEER, 7, 2, 13, 17, 5, false]),
        ]);
        request(
            &mut rows,
            "SP06",
            mode,
            actions,
            json!([[[11, 11]], false, [[1, 7]], true, [14], [16], [14, 16]]),
        );
    }
    check(rows)
}

#[test]
fn edge_review_missing_custom_tag_mappings_preserve_other_hole_ranges() {
    let mut rows = vec![];

    let custom = zone(Some(12), None, Some("aa"));
    let tagged = zone(Some(12), Some(2), Some("aa"));
    request(
        &mut rows,
        "SP-ORPHAN",
        "swift",
        vec![
            json!(["close", PEER, main_history(), 1, MAX_ID]),
            json!(["close", PEER, custom, 1, MAX_ID]),
            json!(["close", PEER, tagged, 1, MAX_ID]),
            json!(["orphan-spaces", PEER, 12]),
            json!(["all", PEER, 3, 6]),
            json!(["holes", PEER, main_history(), 1, 10]),
            json!(["holes", PEER, custom, 1, 10]),
            json!(["holes", PEER, tagged, 1, 10]),
        ],
        json!([[true, true], [[3, 6]], [[3, 6]], [[3, 6]]]),
    );
    check(rows);
}
