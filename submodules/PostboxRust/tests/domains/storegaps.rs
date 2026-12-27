use super::*;

struct StoreGapsTrace {
    case: &'static str,
    rows: Vec<Value>,
}

impl StoreGapsTrace {
    fn new(case: &'static str) -> Self {
        Self {
            case,
            rows: Vec::new(),
        }
    }

    fn step(&mut self, name: &str, actions: Vec<Value>, reads: Value) {
        let mut op = vec![json!("storegaps"), json!(name)];
        op.extend(actions);
        push(
            &mut self.rows,
            self.case,
            Value::Array(op),
            reads,
            json!([]),
        );
    }

    fn restart(&mut self) {
        push(
            &mut self.rows,
            self.case,
            json!(["restart"]),
            json!([]),
            json!([]),
        );
    }

    fn check(self) {
        check(self.rows);
    }
}

#[test]
fn value_box_memory_connections_leave_disk_state_untouched() {
    let mut trace = StoreGapsTrace::new("D02-storegaps-memory");
    trace.step(
        "memory-only",
        vec![
            json!(["open", "memory", 1, [["01", "abcd"]]]),
            json!(["hasDatabase"]),
            json!(["open", "memory", 1, []]),
            json!(["hasDatabase"]),
        ],
        json!([[[], [["01", "abcd"]]], false, [[], []], false]),
    );
    trace.step(
        "disk-and-memory",
        vec![
            json!(["open", "owner", 1, [["01", "0011"]]]),
            json!(["open", "memory", 3, [["01", "ff"], ["02", "80"]]]),
            json!(["state", 3]),
            json!(["open", "nonowner", 1, []]),
        ],
        json!([
            [[], [["01", "0011"]]],
            [[], [["01", "ff"], ["02", "80"]]],
            "previous",
            [[["01", "0011"]], [["01", "0011"]]]
        ]),
    );
    trace.restart();
    trace.step(
        "disk-and-memory",
        vec![json!(["open", "nonowner", 1, []]), json!(["state", 1])],
        json!([[[["01", "0011"]], [["01", "0011"]]], "current"]),
    );
    trace.check();
}

#[test]
fn value_box_successful_owner_open_and_current_migration_clear_stale_exports() {
    let mut trace = StoreGapsTrace::new("D02-storegaps-staging");
    let rows = json!([["01", "abcd"]]);
    trace.step(
        "stale",
        vec![
            json!(["open", "owner", 2, rows]),
            json!(["stage"]),
            json!(["open", "nonowner", 2, []]),
            json!(["hasStage"]),
            json!(["open", "owner", 2, []]),
            json!(["hasStage"]),
            json!(["stage"]),
            json!(["migrate", 3]),
            json!(["hasStage"]),
            json!(["state", 2]),
        ],
        json!([
            [[], rows],
            true,
            [rows, rows],
            true,
            [rows, rows],
            false,
            true,
            ["alreadyCurrent"],
            false,
            "current"
        ]),
    );
    trace.check();
}

#[test]
fn value_box_export_recovers_from_synthetic_filesystem_obstructions() {
    let mut trace = StoreGapsTrace::new("D02-storegaps-export");
    let rows = json!([["01", "01"], ["02", "c3a900"]]);
    for (fault, reason) in [
        (
            "stage-file",
            "exportPrepared: the export directory could not be created",
        ),
        (
            "attach-directory",
            "exported: the export could not be attached",
        ),
        (
            "reopen-directory",
            "verified: the export could not be opened",
        ),
        (
            "active-journal",
            "sourceSidecarsRemoved: the database has a rollback journal",
        ),
        (
            "rename-missing-export",
            "renamed: rename failed with errno 2",
        ),
    ] {
        trace.step(
            fault,
            vec![
                json!(["open", "owner", 1, rows]),
                json!(["fault", fault]),
                json!(["state", 3]),
                json!(["open", "nonowner", 1, []]),
                json!(["migrate", 3]),
                json!(["state", 2]),
                json!(["open", "nonowner", 2, []]),
            ],
            json!([
                [[], rows],
                [true, ["failed", "previous", reason], false],
                "previous",
                [rows, rows],
                ["migrated", "previous"],
                "current",
                [rows, rows]
            ]),
        );
    }
    trace.step(
        "cold-journal",
        vec![
            json!(["open", "owner", 1, rows]),
            json!(["fault", "cold-journal"]),
            json!(["state", 2]),
            json!(["open", "nonowner", 2, []]),
        ],
        json!([
            [[], rows],
            [true, ["migrated", "previous"], false],
            "current",
            [rows, rows]
        ]),
    );
    trace.check();
}

#[test]
fn value_box_wal_aware_reads_and_missing_file_errors() {
    let mut trace = StoreGapsTrace::new("D02-storegaps-wal");
    let plain = json!([["01", "01"], ["02", "ff"]]);
    let encrypted = json!([["02", "0102"], ["f0", ""]]);
    trace.step(
        "absent",
        vec![json!(["absent"])],
        json!([[true, 14, 14, 14]]),
    );
    trace.step(
        "plain",
        vec![json!(["wal", 0, plain])],
        json!([[true, 0, plain]]),
    );
    trace.step(
        "encrypted",
        vec![json!(["wal", 1, encrypted])],
        json!([[true, 0, encrypted]]),
    );
    trace.restart();
    trace.step(
        "plain",
        vec![json!(["open", "nonowner", 0, []])],
        json!([[plain, plain]]),
    );
    trace.step(
        "encrypted",
        vec![json!(["open", "nonowner", 1, []])],
        json!([[encrypted, encrypted]]),
    );
    trace.check();
}

#[test]
fn value_box_legacy_duplicate_copy_preserves_rows_and_allows_followup_writes() {
    let mut trace = StoreGapsTrace::new("D02-storegaps-constraint");
    let rows = json!([["00", "1234"], ["01", "abcd"], ["02", "ff"]]);
    trace.step(
        "legacy",
        vec![json!(["legacy"])],
        json!([[[true, true, true, true, true], rows]]),
    );
    trace.restart();
    trace.step(
        "legacy",
        vec![json!(["open", "nonowner", 0, []])],
        json!([[rows, rows]]),
    );
    trace.check();
}

#[test]
fn edge_review_inaccessible_rollback_journal_blocks_replacement_and_allows_retry() {
    let mut trace = StoreGapsTrace::new("JOURNAL-DENIED");
    let rows = json!([["01", "fe02"], ["02", "0000ff"]]);
    trace.step(
        "journal",
        vec![
            json!(["open", "owner", 1, rows]),
            json!(["fault", "inaccessible-journal"]),
            json!(["state", 3]),
        ],
        json!([
            [[], rows],
            [
                true,
                [
                    "failed",
                    "previous",
                    "sourceSidecarsRemoved: the database has a rollback journal"
                ],
                false
            ],
            "previous"
        ]),
    );
    trace.restart();
    trace.step(
        "journal",
        vec![
            json!(["open", "nonowner", 1, []]),
            json!(["migrate", 3]),
            json!(["state", 2]),
            json!(["open", "nonowner", 2, []]),
        ],
        json!([
            [rows, rows],
            ["migrated", "previous"],
            "current",
            [rows, rows]
        ]),
    );
    trace.check();
}
