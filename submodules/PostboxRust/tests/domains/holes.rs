use super::*;
use std::collections::BTreeSet;

const LAST_ID: i32 = i32::MAX - 1;

fn step(rows: &mut Vec<Value>, id: &str, op: Value, reads: Value) {
    push(rows, id, op, reads, json!([]));
}

fn tx(rows: &mut Vec<Value>, id: &str, actions: Value, reads: Value) {
    let mut op = vec![json!("holes"), json!("tx")];
    op.extend(actions.as_array().unwrap().iter().cloned());
    step(rows, id, Value::Array(op), reads);
}

fn interest(rows: &mut Vec<Value>, id: &str, peer: i32, snapshot: Value) {
    step(
        rows,
        id,
        json!(["holes", "interest", peer, 0, null, 20]),
        json!([snapshot]),
    );
}

fn drain(rows: &mut Vec<Value>, id: &str, snapshots: Value) {
    step(rows, id, json!(["holes", "drain"]), snapshots);
}

#[test]
fn hole_ranges_merge_clip_split_and_keep_thread_containment_semantics() {
    let mut rows = vec![];
    let id = "HO01";
    tx(
        &mut rows,
        id,
        json!([
            ["upper", 900, 0, null, 10, 10],
            ["contains", 900, 0, null, 9],
            ["start", 900, 0, null, 10],
            ["list", 900, 0, null, [], 1, LAST_ID],
            ["open", 900, 0, null, [], 0, 3],
            ["open", 900, 0, null, [], 4, 7],
            ["open", 900, 0, null, [], 5, 6],
            ["list", 900, 0, null, [], 1, 12],
            ["close", 900, 0, null, [], 3, 5],
            ["contains", 900, 0, null, 0],
            ["contains", 900, 0, null, i32::MIN],
            ["contains", 900, 0, null, 2],
            ["contains", 900, 0, null, 3],
            ["contains", 900, 0, null, 6],
            ["contains", 900, 0, null, 7],
            ["contains", 900, 0, null, 8],
            ["list", 900, 0, null, [], 2, 6],
            ["list", 900, 1, null, [], 1, 12]
        ]),
        json!([
            {".everywhere": [1, 9]},
            [],
            [[1, 7]],
            {}, {},
            {".everywhere": [1, 2]},
            {},
            {".everywhere": [6, 7]},
            {".everywhere": [6, 7]},
            {},
            [[2, 2], [6, 6]],
            []
        ]),
    );
    tx(
        &mut rows,
        id,
        json!([
            ["initialized", 900, 0, 33, []],
            ["close", 900, 0, 33, [], 1, LAST_ID],
            ["initialized", 900, 0, 33, []],
            ["open", 900, 0, 33, [], 20, 40],
            ["open", 900, 0, 33, [], 50, 100],
            ["contains", 900, 0, 33, 10],
            ["contains", 900, 0, 33, 40],
            ["contains", 900, 0, 33, 100],
            ["all", 900, 0, null, [], 41, 49],
            ["list", 900, 0, 33, [], 1, LAST_ID],
            ["list", 900, 0, null, [], 1, LAST_ID],
            ["start", 900, 0, null, 51],
            ["list", 900, 0, 33, [], 1, LAST_ID],
            ["list", 900, 0, null, [], 1, LAST_ID]
        ]),
        json!([
            false, true,
            {".everywhere": [20, 40]},
            {".everywhere": [50, 100]},
            {},
            [[20, 100]],
            [[1, 2], [6, 7], [41, 49]],
            [[51, 100]], []
        ]),
    );
    step(&mut rows, id, json!(["restart"]), json!([]));
    tx(
        &mut rows,
        id,
        json!([
            ["list", 900, 0, 33, [], 1, LAST_ID],
            ["list", 900, 0, null, [], 1, LAST_ID],
            ["list", 901, 0, null, [], 1, LAST_ID],
            ["open", 900, 0, null, [], LAST_ID, i32::MAX],
            ["list", 900, 0, null, [], 1, LAST_ID],
            ["contains", 900, 0, null, i32::MAX]
        ]),
        json!([[[51, 100]], [], [[1, LAST_ID]], [[LAST_ID, LAST_ID]], {}]),
    );
    check(rows);
}

fn encode_ranges(set: &BTreeSet<i32>, lo: i32, hi: i32) -> Value {
    let mut ranges: Vec<[i32; 2]> = vec![];
    for &i in set.range(lo..=hi) {
        if let Some(range) = ranges.last_mut() {
            if range[1] + 1 == i {
                range[1] = i;
                continue;
            }
        }
        ranges.push([i, i]);
    }
    json!(ranges)
}

#[test]
fn custom_tag_holes_follow_independent_sets_and_preserve_space_isolation() {
    let mut rows = vec![];
    let id = "HO02";
    let spaces = [
        (903, 0, None, json!(["00"])),
        (903, 0, None, json!(["00", 2])),
        (903, 0, None, json!(["00", 4])),
        (903, 0, Some(7), json!(["00"])),
        (903, 0, Some(7), json!(["00", 2])),
        (903, 0, Some(8), json!(["00", 2])),
        (903, 0, None, json!(["0000", 2])),
        (903, 1, None, json!(["00", 2])),
        (904, 0, None, json!(["00", 2])),
    ];
    let mut model: Vec<BTreeSet<i32>> = spaces
        .iter()
        .map(|(_, _, thread, _)| {
            if thread.is_some() {
                (1..=32).collect()
            } else {
                BTreeSet::new()
            }
        })
        .collect();
    let mut seed_actions = vec![];
    let mut seed_reads = vec![];
    for (i, (peer, ns, thread, tag)) in spaces.iter().enumerate() {
        if *ns == 0 {
            seed_actions.push(json!(["initialized", peer, ns, thread, tag]));
            seed_reads.push(json!(false));
        }
        seed_actions.push(json!(["list", peer, ns, thread, tag, 1, 32]));
        seed_reads.push(encode_ranges(&model[i], 1, 32));
        seed_actions.push(json!(["initialized", peer, ns, thread, tag]));
        seed_reads.push(json!(true));
    }
    tx(&mut rows, id, json!(seed_actions), json!(seed_reads));
    let mut seed = 0x7503_7401_u64;
    let mut next = || {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
        (seed >> 32) as usize
    };
    for round in 0..3 {
        if round > 0 {
            step(&mut rows, id, json!(["restart"]), json!([]));
        }
        for _ in 0..24 {
            let mut actions = vec![];
            let mut reads = vec![];
            for _ in 0..(1 + next() % 4) {
                let i = next() % spaces.len();
                let (peer, ns, thread, tag) = &spaces[i];
                let a = (next() % 33) as i32;
                let b = (next() % 33) as i32;
                let (lo, hi) = (a.min(b), a.max(b));
                let open = next() % 2 == 0;
                let action = if open { "open" } else { "close" };
                actions.push(json!([action, peer, ns, thread, tag, lo, hi]));
                for id in lo.max(1)..=hi {
                    if open {
                        model[i].insert(id);
                    } else {
                        model[i].remove(&id);
                    }
                }
            }
            for (i, (peer, ns, thread, tag)) in spaces.iter().enumerate() {
                actions.push(json!(["list", peer, ns, thread, tag, 1, 32]));
                reads.push(encode_ranges(&model[i], 1, 32));
            }
            tx(&mut rows, id, json!(actions), json!(reads));
        }
    }
    check(rows);
}

#[test]
fn initialized_custom_tag_space_gets_broad_hole_additions_and_survives_history_start() {
    let mut rows = vec![];
    let id = "HO03";
    tx(
        &mut rows,
        id,
        json!([
            ["close", 905, 0, null, [], 1, LAST_ID],
            ["close", 905, 0, 7, [], 1, LAST_ID],
            ["close", 905, 0, 7, ["aa"], 1, LAST_ID],
            ["close", 905, 0, 7, ["aa", 2], 1, LAST_ID],
            ["all", 905, 0, null, [], 5, 12],
            ["start", 905, 0, null, 8],
            ["list", 905, 0, null, [], 1, 32],
            ["list", 905, 0, 7, [], 1, 32],
            ["list", 905, 0, 7, ["aa"], 1, 32],
            ["list", 905, 0, 7, ["aa", 2], 1, 32],
            ["initialized", 905, 0, 8, ["aa"]]
        ]),
        json!([[[8, 12]], [[8, 12]], [[5, 12]], [], false]),
    );
    check(rows);
}

#[test]
fn unread_hole_replay_reports_remaining_range_and_ignores_other_namespaces() {
    let mut rows = vec![];
    let id = "HO04";
    tx(
        &mut rows,
        id,
        json!([
            ["messages", 400, 0, null, 12, 39],
            ["close", 400, 0, null, [], 12, LAST_ID],
            ["readState", 400, 0, 12, 39, 27],
            ["readState", 400, 7, 0, 0, 0]
        ]),
        json!([]),
    );
    let initial = json!([[400, 0, null, ["range", 1, 11]], []]);
    interest(&mut rows, id, 400, initial);
    tx(
        &mut rows,
        id,
        json!([["applyRead", 400, 0, 13], ["open", 401, 0, null, [], 4, 5]]),
        json!([]),
    );
    drain(&mut rows, id, json!([]));
    tx(
        &mut rows,
        id,
        json!([
            ["close", 400, 0, null, [], 10, 11],
            ["messages", 400, 0, null, 10, 11]
        ]),
        json!([]),
    );
    let partial = json!([[400, 0, null, ["range", 1, 9]], []]);
    drain(&mut rows, id, json!([partial]));
    step(&mut rows, id, json!(["restart"]), json!([]));
    interest(&mut rows, id, 400, partial);
    tx(
        &mut rows,
        id,
        json!([["close", 400, 0, null, [], 1, 9]]),
        json!([]),
    );
    drain(&mut rows, id, json!([[null, []]]));
    check(rows);
}

#[test]
fn unread_hole_anchor_does_not_move_back_when_missing_history_is_filled() {
    for (id, read) in [("HO05", 0), ("HO06", 100)] {
        let mut rows = vec![];
        let mut actions = vec![
            json!(["messages", 402, 0, null, 1000, 1060]),
            json!(["close", 402, 0, null, [], 1000, LAST_ID]),
        ];
        if read > 0 {
            actions.push(json!(["close", 402, 0, null, [], 1, read]));
        }
        actions.push(json!(["readState", 402, 0, read, 1060, 1060 - read]));
        tx(&mut rows, id, json!(actions), json!([]));
        interest(
            &mut rows,
            id,
            402,
            json!([[402, 0, null, ["range", 1, 999]], []]),
        );
        tx(
            &mut rows,
            id,
            json!([
                ["messages", 402, 0, null, 940, 999],
                ["close", 402, 0, null, [], 940, 999]
            ]),
            json!([]),
        );
        drain(&mut rows, id, json!([[null, []]]));
        check(rows);
    }
}

#[test]
fn media_of_interest_includes_the_read_anchor_and_updates_after_edits() {
    let mut rows = vec![];
    let id = "HO07";
    tx(
        &mut rows,
        id,
        json!([
            ["peer", 410, "Chat"],
            ["message", 410, 0, null, 1, [[null, "before"]]],
            ["message", 410, 0, null, 2, [[null, "anchor"]]],
            ["message", 410, 0, null, 3, [[88, "shared"]]],
            ["message", 410, 0, null, 4, [[88, "shared"]]],
            ["message", 410, 0, null, 5, [[null, "after"]]],
            ["close", 410, 0, null, [], 1, LAST_ID],
            ["readState", 410, 0, 2, 5, 3]
        ]),
        json!([]),
    );
    interest(
        &mut rows,
        id,
        410,
        json!([
            null,
            [
                [2, "anchor", "Chat", false],
                [3, "shared", "Chat", false],
                [4, "shared", "Chat", false]
            ]
        ]),
    );
    tx(
        &mut rows,
        id,
        json!([["updateMedia", 410, 88, "shared-updated"]]),
        json!([]),
    );
    drain(
        &mut rows,
        id,
        json!([[
            null,
            [
                [2, "anchor", "Chat", false],
                [3, "shared-updated", "Chat", false],
                [4, "shared-updated", "Chat", false]
            ]
        ]]),
    );
    tx(
        &mut rows,
        id,
        json!([["edit", 410, 0, null, 2, []], ["peer", 410, "Renamed"]]),
        json!([]),
    );
    let renamed = json!([
        null,
        [
            [3, "shared-updated", "Renamed", false],
            [4, "shared-updated", "Renamed", false],
            [5, "after", "Renamed", false]
        ]
    ]);
    drain(&mut rows, id, json!([renamed]));
    step(&mut rows, id, json!(["restart"]), json!([]));
    interest(&mut rows, id, 410, renamed);
    tx(
        &mut rows,
        id,
        json!([["readState", 410, 0, 5, 5, 0]]),
        json!([]),
    );
    drain(&mut rows, id, json!([[null, []]]));
    step(&mut rows, id, json!(["holes", "stop"]), json!([]));
    check(rows);
}

#[test]
fn custom_tag_views_seed_holes_and_load_independently_of_tag_masks() {
    let mut rows = vec![];
    let id = "HO08";
    tx(
        &mut rows,
        id,
        json!([
            ["initialized", 906, 0, 7, ["aa"]],
            ["initialized", 906, 0, 7, ["aa", 2]]
        ]),
        json!([false, false]),
    );
    for tag in [json!(["aa"]), json!(["aa", 2])] {
        step(
            &mut rows,
            id,
            json!(["holes", "tagView", 906, 0, 7, tag]),
            json!([true, []]),
        );
    }
    tx(
        &mut rows,
        id,
        json!([
            ["initialized", 906, 0, 7, ["aa"]],
            ["initialized", 906, 0, 7, ["aa", 2]],
            ["close", 906, 0, 7, ["aa"], 1, LAST_ID]
        ]),
        json!([true, true]),
    );
    step(
        &mut rows,
        id,
        json!(["holes", "tagView", 906, 0, 7, ["aa"]]),
        json!([false, []]),
    );
    step(
        &mut rows,
        id,
        json!(["holes", "tagView", 906, 0, 7, ["aa", 2]]),
        json!([true, []]),
    );
    tx(
        &mut rows,
        id,
        json!([["close", 906, 0, 7, ["aa", 2], 1, LAST_ID]]),
        json!([]),
    );
    step(
        &mut rows,
        id,
        json!(["holes", "tagView", 906, 0, 7, ["aa", 2]]),
        json!([false, []]),
    );
    check(rows);
}
