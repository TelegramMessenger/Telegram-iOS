use super::*;

const MIGRATION_PHASES: &[&str] = &[
    "sourceOpened",
    "checkpointed",
    "exclusive",
    "exportPrepared",
    "exported",
    "verified",
    "sourceSidecarsRemoved",
    "renamed",
    "sourceClosed",
    "cleanedUp",
];

struct RecoveryTrace {
    case: &'static str,
    rows: Vec<Value>,
}

impl RecoveryTrace {
    fn new(case: &'static str) -> Self {
        Self {
            case,
            rows: Vec::new(),
        }
    }

    fn step(&mut self, store: &str, actions: Vec<Value>, observed: Value) {
        let mut op = vec![json!("recovery"), json!(store)];
        op.extend(actions);
        push(
            &mut self.rows,
            self.case,
            Value::Array(op),
            observed,
            json!([]),
        );
    }

    fn open(
        &mut self,
        store: &str,
        parameters: &Value,
        mode: &str,
        writes: Value,
        observed: Value,
    ) {
        self.step(
            store,
            vec![json!(["open", parameters, mode, null, null, writes])],
            json!([observed]),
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
fn value_box_recovery_classifies_sqlite_results_and_scopes_file_removal() {
    let mut trace = RecoveryTrace::new("D02-recovery-policy");
    let mut actions = Vec::new();
    let mut reads = Vec::new();
    for (code, mismatch, transient, retry) in [
        (0, false, false, false),
        (1, false, false, false),
        (5, false, true, true),
        (261, false, true, true),
        (6, false, true, true),
        (7, false, true, false),
        (8, false, false, false),
        (9, false, true, false),
        (10, false, true, false),
        (522, false, true, false),
        (11, false, false, false),
        (13, false, true, false),
        (14, false, true, false),
        (15, false, true, true),
        (16, false, false, false),
        (26, true, false, false),
    ] {
        actions.push(json!(["classify", code]));
        reads.push(json!([mismatch, transient, retry]));
    }
    actions.extend([
        json!(["errnoPolicy"]),
        json!(["seedSides"]),
        json!(["clearFiles"]),
    ]);
    reads.extend([
        json!([false, false, false, false, false, false, false, false, true, true, true]),
        json!(2),
        json!([false, false, false, false, true, true]),
    ]);
    trace.step("policy", actions, json!(reads));
    trace.check();
}

#[test]
fn value_box_recovery_marks_wal_only_unavailable_and_detects_replaced_handles() {
    let mut trace = RecoveryTrace::new("D02-recovery-unavailable");
    let current = json!([34, null, true]);
    let rotating = json!([34, 17, true]);
    trace.step(
        "wal-only",
        vec![
            json!(["keyCodes", rotating]),
            json!(["walOnly"]),
            json!(["keyCodes", current]),
            json!(["keyCodes", rotating]),
            json!(["migrate", rotating]),
        ],
        json!([
            [["missing"], [null, null, null]],
            false,
            [["unavailable", 16], [16, 16, null]],
            [["unavailable", 16], [16, 16, 16]],
            ["unavailable", 16]
        ]),
    );
    trace.step(
        "stale",
        vec![json!(["stale"])],
        json!([[true, true, true, false, true, true, true, true]]),
    );
    trace.step("lock", vec![json!(["lock"])], json!([[true, false, true]]));
    trace.check();
}

#[test]
fn value_box_temporary_open_under_lock_leaves_database_intact() {
    let mut trace = RecoveryTrace::new("D02-recovery-busy");
    trace.open(
        "busy",
        &Value::Null,
        "owner",
        json!([["01", "1234"]]),
        json!([true, [], [], [["01", "1234"]]]),
    );
    trace.step(
        "busy",
        vec![json!(["busy"]), json!(["rollbackMode"])],
        json!([[true, true, true, false, true], [true, true]]),
    );
    trace.open(
        "busy",
        &Value::Null,
        "reader",
        json!([]),
        json!([true, [], [], [["01", "1234"]]]),
    );
    trace.check();
}

#[test]
fn value_box_recovery_recreation_requires_owner_mode() {
    let mut trace = RecoveryTrace::new("D02-recovery-owner");
    let old = json!([17, null, true]);
    let new = json!([34, null, true]);
    trace.open(
        "owned",
        &old,
        "owner",
        json!([["01", "aaaa"], ["02", ""]]),
        json!([true, [], [], [["01", "aaaa"], ["02", ""]]]),
    );
    for mode in ["nonOwner", "temporary", "reader"] {
        trace.open("owned", &new, mode, json!([]), json!([false, [], [], []]));
    }
    trace.open(
        "owned",
        &Value::Null,
        "reader",
        json!([]),
        json!([false, [], [], []]),
    );
    trace.open(
        "owned",
        &old,
        "reader",
        json!([]),
        json!([true, [], [], [["01", "aaaa"], ["02", ""]]]),
    );
    trace.open(
        "owned",
        &new,
        "owner",
        json!([["03", "bbbb"]]),
        json!([true, [], [], [["03", "bbbb"]]]),
    );
    trace.restart();
    trace.step(
        "owned",
        vec![
            json!(["state", old]),
            json!(["state", new]),
            json!(["exportExists"]),
        ],
        json!([["unreadable"], ["current"], false]),
    );
    trace.open(
        "owned",
        &new,
        "reader",
        json!([]),
        json!([true, [], [], [["03", "bbbb"]]]),
    );
    trace.check();
}

#[test]
fn value_box_owner_open_recovers_from_space_and_phase_failures() {
    let mut trace = RecoveryTrace::new("D02-recovery-owner-fallback");
    let old = json!([17, null, true]);
    let rotating = json!([34, 17, true]);
    let current = json!([34, null, false]);
    for (store, source, state, stop, space, phases) in [
        (
            "disk-space",
            &old,
            "previous",
            Value::Null,
            json!(0),
            &MIGRATION_PHASES[..0],
        ),
        (
            "checkpoint",
            &Value::Null,
            "plaintext",
            json!("checkpointed"),
            Value::Null,
            &MIGRATION_PHASES[..2],
        ),
        (
            "export",
            &old,
            "previous",
            json!("exportPrepared"),
            Value::Null,
            &MIGRATION_PHASES[..4],
        ),
        (
            "verify",
            &old,
            "previous",
            json!("verified"),
            Value::Null,
            &MIGRATION_PHASES[..6],
        ),
    ] {
        trace.open(
            store,
            source,
            "owner",
            json!([["01", "0011"]]),
            json!([true, [], [], [["01", "0011"]]]),
        );
        let progress = if phases.is_empty() {
            json!([])
        } else {
            json!([0])
        };
        trace.step(
            store,
            vec![
                json!(["open", rotating, "owner", stop, space, [["02", "aabb"]]]),
                json!(["state", rotating]),
                json!(["exportExists"]),
            ],
            json!([
                [true, progress, phases, [["01", "0011"], ["02", "aabb"]]],
                [state],
                false
            ]),
        );
    }

    trace.restart();
    for store in ["disk-space", "checkpoint", "export", "verify"] {
        trace.open(
            store,
            &rotating,
            "owner",
            json!([]),
            json!([
                true,
                [0],
                MIGRATION_PHASES,
                [["01", "0011"], ["02", "aabb"]]
            ]),
        );
        trace.open(
            store,
            &current,
            "reader",
            json!([]),
            json!([true, [], [], [["01", "0011"], ["02", "aabb"]]]),
        );
    }
    trace.check();
}

#[test]
fn value_box_recovery_rejects_incomplete_encrypted_export() {
    let mut trace = RecoveryTrace::new("D02-recovery-export-verification");
    let old = json!([17, null, true]);
    let rotating = json!([34, 17, true]);
    let current = json!([34, null, false]);
    trace.open(
        "incomplete",
        &old,
        "owner",
        json!([["01", "aa"], ["02", "bbbb"]]),
        json!([true, [], [], [["01", "aa"], ["02", "bbbb"]]]),
    );
    trace.step(
        "incomplete",
        vec![
            json!(["incompleteExport", rotating]),
            json!(["exportExists"]),
            json!(["state", rotating]),
        ],
        json!([
            [
                [true, true],
                [
                    "failed",
                    ["previous"],
                    "verified: the export does not open with the new key"
                ]
            ],
            false,
            ["previous"]
        ]),
    );
    trace.open(
        "incomplete",
        &old,
        "reader",
        json!([]),
        json!([true, [], [], [["01", "aa"], ["02", "bbbb"]]]),
    );
    trace.step(
        "incomplete",
        vec![json!(["migrate", rotating]), json!(["state", current])],
        json!([["migrated", ["previous"]], ["current"]]),
    );
    trace.open(
        "incomplete",
        &current,
        "reader",
        json!([]),
        json!([true, [], [], [["01", "aa"], ["02", "bbbb"]]]),
    );
    trace.check();
}

#[test]
fn recovery_snapshot_late_wal_aborts_export_without_losing_committed_rows() {
    let mut trace = RecoveryTrace::new("D02-LATE-WAL");
    trace.open(
        "late",
        &Value::Null,
        "owner",
        json!([["01", "abcd"]]),
        json!([true, [], [], [["01", "abcd"]]]),
    );
    trace.step(
        "late",
        vec![
            json!(["lateWal", [15, null, true]]),
            json!(["exportExists"]),
        ],
        json!([
            [
                "failed",
                ["plaintext"],
                "sourceSidecarsRemoved: the database has a non-empty WAL"
            ],
            false
        ]),
    );
    trace.restart();
    trace.open(
        "late",
        &Value::Null,
        "reader",
        json!([]),
        json!([true, [], [], [["01", "abcd"]]]),
    );
    trace.check();
}

#[test]
fn recovery_snapshot_restored_after_export_reopens_with_previous_credentials() {
    let mut trace = RecoveryTrace::new("D02-RESTORED");
    trace.open(
        "restore",
        &json!([7, null, true]),
        "owner",
        json!([["01", "abcd"]]),
        json!([true, [], [], [["01", "abcd"]]]),
    );
    trace.step(
        "restore",
        vec![
            json!(["restoredSource", [12, 7, true]]),
            json!(["state", [12, 7, true]]),
        ],
        json!([[true, "abcd"], ["previous"]]),
    );
    trace.restart();
    trace.open(
        "restore",
        &json!([7, null, true]),
        "reader",
        json!([]),
        json!([true, [], [], [["01", "abcd"]]]),
    );
    trace.check();
}

impl RecoveryTrace {
    fn seed(&mut self, store: &str, parameters: &Value) {
        self.open(
            store,
            parameters,
            "owner",
            json!([["01", "abcd"]]),
            json!([true, [], [], [["01", "abcd"]]]),
        );
    }

    fn check_files(self, mut inspect: impl FnMut(usize, &Path)) {
        export_rows(&self.rows);
        let want = expected(&self.rows);
        for exe in backend_paths() {
            let dir = tempfile::tempdir().unwrap();
            let db = dir.path().join("db");
            fs::create_dir(&db).unwrap();
            let mut start = 0;
            for (index, batch) in self
                .rows
                .split_inclusive(|r| r["op"][0] == "restart")
                .enumerate()
            {
                let replies = run_batch(&exe, dir.path(), batch);
                compare(&want[start..start + batch.len()], &replies)
                    .unwrap_or_else(|e| panic!("{exe}: {e}"));
                start += batch.len();
                inspect(index, &db.join("recovery"));
            }
        }
    }
}

#[test]
fn rotation_parity_owner_recovers_at_every_phase() {
    let mut trace = RecoveryTrace::new("D02-rotation-phases");
    let target = json!([34, 17, true]);
    let rename = MIGRATION_PHASES
        .iter()
        .position(|phase| *phase == "renamed")
        .unwrap();
    for (source_state, source) in [
        ("previous", json!([17, null, true])),
        ("plaintext", Value::Null),
    ] {
        for (index, phase) in MIGRATION_PHASES.iter().enumerate() {
            let store = format!("{source_state}-{index}");
            let installed = index >= rename;
            let phases = if installed {
                MIGRATION_PHASES
            } else {
                &MIGRATION_PHASES[..=index]
            };
            let state = if installed { "current" } else { source_state };
            let rows = json!([["01", "abcd"], ["02", "1234"]]);
            trace.seed(&store, &source);
            trace.step(
                &store,
                vec![
                    json!(["open", target, "owner", phase, null, [["02", "1234"]]]),
                    json!(["state", target]),
                    json!(["exportExists"]),
                ],
                json!([[true, [0], phases, rows], [state], false]),
            );
            let progress = if installed { json!([]) } else { json!([0]) };
            let retry = if installed {
                &MIGRATION_PHASES[..0]
            } else {
                MIGRATION_PHASES
            };
            trace.open(
                &store,
                &target,
                "owner",
                json!([]),
                json!([true, progress, retry, rows]),
            );
            trace.step(
                &store,
                vec![json!(["state", target]), json!(["exportExists"])],
                json!([["current"], false]),
            );
        }
    }
    trace.check();
}

#[test]
fn rotation_parity_neither_key_matches() {
    let mut trace = RecoveryTrace::new("D02-rotation-neither");
    let source = json!([17, null, true]);
    let wrong = json!([34, 51, true]);
    trace.seed("reader", &source);
    trace.open(
        "reader",
        &wrong,
        "reader",
        json!([]),
        json!([false, [], [], []]),
    );
    trace.step(
        "reader",
        vec![json!(["state", source])],
        json!([["current"]]),
    );
    trace.seed("owner", &source);
    trace.open(
        "owner",
        &wrong,
        "owner",
        json!([]),
        json!([true, [], [], []]),
    );
    trace.step("owner", vec![json!(["state", wrong])], json!([["current"]]));
    trace.check();
}

#[test]
fn rotation_parity_direct_keying_and_reader_force_policy() {
    let mut trace = RecoveryTrace::new("D02-rotation-reader");
    let forced = json!([34, null, true]);
    let optional = json!([34, null, false]);
    trace.seed("plain", &Value::Null);
    trace.seed("encrypted", &forced);
    trace.step(
        "encrypted",
        vec![json!(["state", forced]), json!(["exportExists"])],
        json!([["current"], false]),
    );
    trace.restart();
    for store in ["plain", "encrypted"] {
        trace.open(
            store,
            &optional,
            "reader",
            json!([]),
            json!([true, [], [], [["01", "abcd"]]]),
        );
    }
    trace.open(
        "plain",
        &forced,
        "reader",
        json!([]),
        json!([false, [], [], []]),
    );
    trace.step(
        "plain",
        vec![json!(["state", forced])],
        json!([["plaintext"]]),
    );
    trace.open(
        "encrypted",
        &forced,
        "owner",
        json!([]),
        json!([true, [], [], [["01", "abcd"]]]),
    );
    trace.check_files(|_, root| {
        let bytes = fs::read(root.join("encrypted/db_sqlite")).unwrap();
        assert_eq!(&bytes[..16], b"SQLite format 3\0");
    });
}

#[test]
fn rotation_parity_extensions_preserve_database_bytes() {
    let mut trace = RecoveryTrace::new("D02-rotation-extensions");
    let old = json!([17, null, true]);
    let target = json!([34, 17, true]);
    trace.seed("previous", &old);
    for mode in ["temporary", "nonOwner"] {
        let name = mode.to_ascii_lowercase();
        trace.seed(&format!("plain-{name}"), &Value::Null);
        trace.seed(&format!("wrong-{name}"), &old);
    }
    trace.restart();
    for mode in ["reader", "temporary", "nonOwner"] {
        trace.open(
            "previous",
            &json!([34, 17, mode != "reader"]),
            mode,
            json!([]),
            json!([true, [], [], [["01", "abcd"]]]),
        );
        trace.step(
            "previous",
            vec![json!(["state", target])],
            json!([["previous"]]),
        );
        if mode != "reader" {
            let name = mode.to_ascii_lowercase();
            let plain = format!("plain-{name}");
            let wrong = format!("wrong-{name}");
            trace.open(
                &plain,
                &json!([34, null, false]),
                mode,
                json!([]),
                json!([true, [], [], [["01", "abcd"]]]),
            );
            trace.step(
                &plain,
                vec![json!(["state", target])],
                json!([["plaintext"]]),
            );
            trace.open(
                &wrong,
                &json!([68, null, false]),
                mode,
                json!([]),
                json!([false, [], [], []]),
            );
            trace.step(&wrong, vec![json!(["state", old])], json!([["current"]]));
        }
    }
    let mut before = BTreeMap::new();
    trace.check_files(|index, root| {
        for name in [
            "previous",
            "plain-temporary",
            "plain-nonowner",
            "wrong-temporary",
            "wrong-nonowner",
        ] {
            let mut bytes = fs::read(root.join(name).join("db_sqlite")).unwrap();
            if name == "previous" {
                bytes.truncate(4096);
            }
            if index == 0 {
                before.insert(name, bytes);
            } else {
                assert!(before[name] == bytes, "{name} changed");
            }
        }
    });
}

#[test]
fn rotation_parity_garbage_file_survives_until_owner_recreates_it() {
    let mut trace = RecoveryTrace::new("D02-rotation-garbage");
    let target = json!([34, 17, true]);
    trace.restart();
    trace.step(
        "garbage",
        vec![
            json!(["keyCodes", target]),
            json!(["state", target]),
            json!(["migrate", target]),
        ],
        json!([
            [["unreadable"], [26, 26, 26]],
            ["unreadable"],
            ["unreadable"]
        ]),
    );
    trace.restart();
    trace.open(
        "garbage",
        &json!([34, 17, false]),
        "reader",
        json!([]),
        json!([false, [], [], []]),
    );
    trace.restart();
    trace.seed("garbage", &target);
    trace.step(
        "garbage",
        vec![json!(["state", target])],
        json!([["current"]]),
    );
    trace.check_files(|index, root| {
        let path = root.join("garbage/db_sqlite");
        let garbage = b"not a databas";
        match index {
            0 => {
                fs::create_dir_all(path.parent().unwrap()).unwrap();
                fs::write(path, garbage).unwrap();
            }
            1 | 2 => assert_eq!(fs::read(path).unwrap(), garbage),
            _ => {}
        }
    });
}

#[test]
fn rotation_parity_probe_and_migrate_helpers() {
    let mut trace = RecoveryTrace::new("D02-rotation-helpers");
    let target = json!([34, 17, true]);
    let old = json!([17, null, true]);
    let foreign = json!([51, null, true]);
    trace.seed("foreign", &foreign);
    trace.seed("previous", &old);
    trace.seed("plain", &Value::Null);
    trace.restart();
    trace.step(
        "missing",
        vec![json!(["state", target]), json!(["migrate", target])],
        json!([["missing"], ["missing"]]),
    );
    trace.step(
        "plain",
        vec![
            json!(["state", target]),
            json!(["migrate", [34, 17, false]]),
            json!(["state", target]),
            json!(["migrate", target]),
            json!(["state", target]),
        ],
        json!([
            ["plaintext"],
            ["plaintextKept"],
            ["plaintext"],
            ["migrated", ["plaintext"]],
            ["current"]
        ]),
    );
    trace.step(
        "previous",
        vec![
            json!(["state", target]),
            json!(["state", old]),
            json!(["migrate", target]),
            json!(["migrate", target]),
        ],
        json!([
            ["previous"],
            ["current"],
            ["migrated", ["previous"]],
            ["alreadyCurrent"]
        ]),
    );
    trace.step(
        "foreign",
        vec![json!(["state", target]), json!(["migrate", target])],
        json!([["unreadable"], ["unreadable"]]),
    );
    trace.restart();
    for (store, credentials) in [
        ("plain", json!([34, null, true])),
        ("previous", json!([34, null, true])),
        ("foreign", foreign),
    ] {
        trace.open(
            store,
            &credentials,
            "owner",
            json!([]),
            json!([true, [], [], [["01", "abcd"]]]),
        );
    }
    let mut before = Vec::new();
    trace.check_files(|index, root| {
        let path = root.join("foreign/db_sqlite");
        if index == 0 {
            before = fs::read(path).unwrap();
        } else if index == 1 {
            assert!(before == fs::read(path).unwrap(), "foreign store changed");
            assert!(!root.join("missing/db_sqlite").exists());
        }
    });
}

#[test]
fn rotation_parity_low_space_preserves_both_sources_until_retry() {
    let mut trace = RecoveryTrace::new("D02-rotation-space");
    let target = json!([34, 17, true]);
    let low = 32 * 1024 * 1024;
    let high = 128 * 1024 * 1024;
    for (state, source) in [
        ("previous", json!([17, null, true])),
        ("plaintext", Value::Null),
    ] {
        trace.seed(state, &source);
        trace.step(
            state,
            vec![
                json!(["open", target, "owner", null, low, []]),
                json!(["state", target]),
                json!(["exportExists"]),
            ],
            json!([[true, [], [], [["01", "abcd"]]], [state], false]),
        );
        push(
            &mut trace.rows,
            trace.case,
            json!([
                "durability",
                state,
                ["open", source, "owner", [["put", "01", "abcd"]]],
                ["migrate", target, null, low],
                ["probe", target],
                ["files"],
                ["migrate", target, null, high],
                ["open", [34, null, true], "owner", [["get", "01"]]],
            ]),
            json!([
                [true, [], []],
                [["failed", [state], "lowDiskSpace"], []],
                [state],
                [true, false],
                [["migrated", [state]], MIGRATION_PHASES],
                [true, [], ["abcd"]]
            ]),
            json!([]),
        );
        trace.step(
            state,
            vec![
                json!(["open", target, "owner", null, high, []]),
                json!(["state", target]),
                json!(["exportExists"]),
            ],
            json!([
                [true, [0], MIGRATION_PHASES, [["01", "abcd"]]],
                ["current"],
                false
            ]),
        );
    }
    trace.check();
}

fn rotation_snapshots(encrypted: bool, uncheckpointed: bool) {
    let source = if encrypted {
        json!([17, null, true])
    } else {
        Value::Null
    };
    let target = json!([34, 17, true]);
    let previous = if encrypted { "previous" } else { "plaintext" };
    let rows: Vec<String> = (1..=300)
        .map(|id| {
            (0..64)
                .map(|offset| format!("{:02x}", (id + offset * 31) as u8))
                .collect()
        })
        .collect();
    let records = json!([rows, ["item1"]]);
    let mut trace = RecoveryTrace::new("D02-rotation-snapshots");
    trace.step(
        "source",
        vec![json!([
            "rotationSnapshots",
            source,
            target,
            uncheckpointed,
            rows
        ])],
        json!([[uncheckpointed, MIGRATION_PHASES, records]]),
    );
    trace.restart();
    for &phase in MIGRATION_PHASES {
        let initial = match phase {
            "renamed" | "sourceClosed" | "cleanedUp" => "current",
            _ => previous,
        };
        trace.step(
            "source",
            vec![json!(["reopenSnapshot", target, phase, rows.len()])],
            json!([[[initial], records, ["current"], false]]),
        );
    }
    trace.check();
}

#[test]
fn rotation_snapshots_encrypted_checkpointed() {
    rotation_snapshots(true, false);
}

#[test]
fn rotation_snapshots_encrypted_with_committed_wal() {
    rotation_snapshots(true, true);
}

#[test]
fn rotation_snapshots_plaintext_checkpointed() {
    rotation_snapshots(false, false);
}

#[test]
fn rotation_snapshots_plaintext_with_committed_wal() {
    rotation_snapshots(false, true);
}
