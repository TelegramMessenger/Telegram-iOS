use super::*;

fn rejects_changed_observations(rows: &[Value]) {
    let want = expected(rows);
    for (live, reopened) in [(0, 3), (1, 4)] {
        for (step, field, path, replacement) in [
            (live, "reads", &[3_usize][..], json!(null)),
            (live, "reads", &[3, 1, 2], json!(1)),
            (live, "reads", &[3, 2], json!(["unexpected log"])),
            (live, "reads", &[3, 2], json!(["sync"])),
            (live, "reads", &[4], json!(null)),
            (live, "reads", &[5], json!("unexpected row")),
            (live, "reads", &[6], json!(2)),
            (live, "events", &[], json!(["unexpected event"])),
            (reopened, "reads", &[0], json!(null)),
            (reopened, "reads", &[1], json!(null)),
            (reopened, "reads", &[2], json!(3)),
        ] {
            let mut changed = want.clone();
            let mut value = &mut changed[step][field];
            for &index in path {
                value = &mut value[index];
            }
            *value = replacement;
            assert!(compare(&want, &changed)
                .unwrap_err()
                .starts_with(&format!("{}/{} ", want[step]["case"], want[step]["step"])));
        }
    }
}

fn invariant(id: &str, hook: &str) {
    let layouts = [
        ("binary", 1, true, "ff00", "11"),
        ("compact", 4, false, "e001", "22"),
    ];
    let mut rows = vec![];
    for (layout, table, caches, first, second) in layouts {
        let state = json!([table, caches, 0, 4096]);
        let mut actions = vec![
            json!("queries"),
            json!("source"),
            json!(["begin"]),
            json!(["set", layout, "c0", first]),
            json!(["get", layout, "c0"]),
            json!(["get", layout, "c1"]),
            json!(["count", layout]),
        ];
        if hook == "endStats" {
            actions.push(json!(["statsBegin"]));
        }
        actions.extend([
            json!(["observeHook", hook, layout, caches]),
            json!(["get", layout, "c0"]),
            json!(["get", layout, "c1"]),
            json!(["count", layout]),
            json!(["set", layout, "c1", second]),
            json!(["commit"]),
        ]);
        if hook == "beginStats" {
            actions.push(json!(["statsEnd"]));
        }
        push(
            &mut rows,
            id,
            json!(actions),
            json!([first, null, 1, [state, state, []], first, null, 1]),
            json!([]),
        );
    }
    push(&mut rows, id, json!(["restart"]), json!([]), json!([]));
    for (layout, _, _, first, second) in layouts {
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
            json!([first, second, 2]),
            json!([]),
        );
    }
    rejects_changed_observations(&rows);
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
