use super::*;
use std::collections::BTreeSet;

const PEER: i32 = 900;
const LAST_ID: i32 = i32::MAX - 1;

struct HoleSpace {
    thread: Option<i64>,
    tag: Value,
}

impl HoleSpace {
    fn action(&self, name: &str, lower: i32, upper: i32) -> Value {
        json!([name, PEER, 0, self.thread, self.tag, lower, upper])
    }
}

fn observe(
    operation: &mut Vec<Value>,
    reads: &mut Vec<Value>,
    space: &HoleSpace,
    model: &BTreeSet<i32>,
    windows: &[(i32, i32)],
) {
    for &(lower, upper) in windows {
        let mut ranges: Vec<[i32; 2]> = Vec::new();
        for &id in model.range(lower..=upper) {
            if let Some(previous) = ranges.last_mut() {
                if previous[1] + 1 == id {
                    previous[1] = id;
                    continue;
                }
            }
            ranges.push([id, id]);
        }
        operation.push(space.action("list", lower, upper));
        reads.push(json!(ranges));
    }
}

fn scenario(id: &str, space: &str, initial: &str, edit: &str, query: &str, persistence: &str) {
    let space = match space {
        "chat" => HoleSpace {
            thread: None,
            tag: json!([]),
        },
        "regular_tag" => HoleSpace {
            thread: None,
            tag: json!([2]),
        },
        "topic" => HoleSpace {
            thread: Some(7),
            tag: json!([]),
        },
        "masked_custom_tag" => HoleSpace {
            thread: Some(7),
            tag: json!(["e2", 4]),
        },
        _ => unreachable!("unknown hole space"),
    };
    let initial_ranges: &[(i32, i32)] = match initial {
        "single_gap" => &[(4, 12), (14, 23), (28, 33)],
        "wide_gap" => &[(18, 23), (28, 33), (4, 12)],
        "adjacent_writes" => &[(4, 8), (9, 12), (16, 19), (20, 23), (28, 33)],
        "history_edges" => &[(28, 40), (17, 23), (1, 12)],
        _ => unreachable!("unknown initial hole layout"),
    };
    let (action, lower, upper) = match edit {
        "trim_right" => ("close", 21, 26),
        "split_left" => ("close", 9, 10),
        "bridge_gap" => ("open", 12, 18),
        "span_holes" => ("close", 11, 29),
        _ => unreachable!("unknown hole edit"),
    };
    let windows: &[(i32, i32)] = match query {
        "full_window" => &[(1, 40)],
        "clipped_windows" => &[(7, 10), (12, 20), (22, 31)],
        "point_windows" => &[(9, 9), (13, 13), (21, 21), (29, 29)],
        _ => unreachable!("unknown hole query"),
    };

    let mut model = BTreeSet::new();
    let mut rows = Vec::new();
    let mut operation = vec![
        json!("holes"),
        json!("tx"),
        space.action("close", 1, LAST_ID),
    ];
    let mut reads = Vec::new();
    for &(start, end) in initial_ranges {
        operation.push(space.action("open", start, end));
        model.extend(start..=end);
    }
    observe(&mut operation, &mut reads, &space, &model, windows);

    operation.push(space.action(action, lower, upper));
    if action == "open" {
        model.extend(lower..=upper);
    } else {
        model.retain(|&id| id < lower || id > upper);
    }
    match persistence {
        "same_transaction" => {}
        "after_commit" | "after_restart" => {
            push(&mut rows, id, json!(operation), json!(reads), json!([]));
            if persistence == "after_restart" {
                push(&mut rows, id, json!(["restart"]), json!([]), json!([]));
            }
            operation = vec![json!("holes"), json!("tx")];
            reads = Vec::new();
        }
        _ => unreachable!("unknown persistence boundary"),
    }
    observe(&mut operation, &mut reads, &space, &model, windows);
    observe(&mut operation, &mut reads, &space, &model, &[(0, 41)]);
    push(&mut rows, id, json!(operation), json!(reads), json!([]));
    check(rows);
}

include!(concat!(env!("OUT_DIR"), "/hole_matrix.rs"));
