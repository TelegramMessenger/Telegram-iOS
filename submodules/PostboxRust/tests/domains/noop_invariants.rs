use super::*;

fn invariant(id: &str, hook: &str) {
    let mut rows = vec![];
    for (layout, table, caches) in [("binary", 1, true), ("compact", 4, false)] {
        let state = json!([table, caches, 0, 4096]);
        let mut actions = vec![
            json!("queries"),
            json!("source"),
            json!(["begin"]),
            json!(["set", layout, "c0", "ff00"]),
            json!(["get", layout, "c0"]),
        ];
        if hook == "endStats" {
            actions.push(json!(["statsBegin"]));
        }
        actions.extend([
            json!(["observeHook", hook, layout, caches]),
            json!(["get", layout, "c0"]),
            json!(["get", layout, "c1"]),
            json!(["set", layout, "c1", "11"]),
            json!(["commit"]),
        ]);
        if hook == "beginStats" {
            actions.push(json!(["statsEnd"]));
        }
        push(
            &mut rows,
            id,
            json!(actions),
            json!(["ff00", [state, state, []], "ff00", null]),
            json!([]),
        );
    }
    push(&mut rows, id, json!(["restart"]), json!([]), json!([]));
    for layout in ["binary", "compact"] {
        push(
            &mut rows,
            id,
            json!([
                "queries",
                "source",
                ["get", layout, "c0"],
                ["get", layout, "c1"],
                ["count", layout]
            ]),
            json!(["ff00", "11", 2]),
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn base_cache_clear_preserves_entries_and_silence() {
    invariant("HOOK-CLEAR", "clear");
}

#[test]
fn base_cache_age_preserves_entries_and_silence() {
    invariant("HOOK-AGE", "age");
}

#[test]
fn base_before_commit_preserves_entries_and_silence() {
    invariant("HOOK-COMMIT", "beforeCommit");
}

#[test]
fn begin_statistics_preserves_entries_and_silence() {
    invariant("HOOK-BEGIN-STATS", "beginStats");
}

#[test]
fn end_statistics_preserves_entries_and_silence() {
    invariant("HOOK-END-STATS", "endStats");
}
