use serde_json::{json, Value};
use std::{collections::BTreeMap, env, fs, path::Path, process::Command, time::Duration};
use wait_timeout::ChildExt;

fn backend_paths() -> Vec<String> {
    let swift = || {
        env::var("POSTBOX_SWIFT")
            .unwrap_or_else(|_| ".build/postbox-conformance/swift/debug/PostboxProbe".into())
    };
    let candidate =
        || env::var("POSTBOX_CANDIDATE").expect("set POSTBOX_CANDIDATE to an executable");
    match env::var("POSTBOX_BACKEND").as_deref().unwrap_or("swift") {
        "swift" => vec![swift()],
        "candidate" => vec![candidate()],
        "both" => vec![swift(), candidate()],
        name => panic!("unsupported backend {name}"),
    }
}

#[path = "support/reply.rs"]
mod reply;

fn compare(expected: &[Value], observed: &[Value]) -> Result<(), String> {
    reply::compare(expected, observed)?;
    export_values("POSTBOX_OBSERVED", observed);
    Ok(())
}

fn swift_failure_id(stderr: &str) -> Option<&'static str> {
    let mut found = stderr.lines().filter_map(|line| match line {
        "Postbox/SqliteValueBox.swift:37: Fatal error: SqliteValueBox: BEGIN IMMEDIATE failed: database is locked" => Some("transaction.begin.busy"),
        "Postbox/AdaptedPostboxEncoder.swift:15: Fatal error" => Some("raw_object.encode.unsupported"),
        "Postbox/AdaptedPostboxDecoder.swift:24: Fatal error" => Some("raw_object.decode.unsupported"),
        _ => None,
    });
    let first = found.next()?;
    found.next().is_none().then_some(first)
}

fn export_rows(rows: &[Value]) {
    export_values("POSTBOX_EXPORT", rows);
}

fn export_values(variable: &str, rows: &[Value]) {
    if let Some(folder) = env::var_os(variable) {
        let name = std::thread::current().name().unwrap().replace("::", ".");
        let file = std::path::PathBuf::from(folder).join(format!("{name}.jsonl"));
        use std::io::Write;
        let mut out = fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(file)
            .unwrap();
        for row in rows {
            writeln!(out, "{row}").unwrap();
        }
    }
}

fn normalize_observation(case: &str, op: &Value, root: &Path, reply: &mut Value) {
    let reads = &mut reply["reads"];
    match case {
        "PT01" if op[2] == "copy" => {
            assert_eq!(
                reads[7],
                json!([false, true, 0]),
                "failed copy must retain the partial and emit no completion"
            );
            reads[7] = json!(true);
        }
        "PT06" => {
            let [already, unchanged] = reads[0][1].as_array().unwrap().as_slice() else {
                panic!("expected two distinct migration counters")
            };
            reads[0][1] = json!(already
                .as_u64()
                .unwrap()
                .checked_add(unchanged.as_u64().unwrap())
                .unwrap());
        }
        "PT07" => {
            assert_eq!(reads[1], "finished");
            assert_eq!(reads[3], "stopped");
            reads[1] = json!(true);
            reads[3] = json!(true);
        }
        "D02-rotation-snapshots" if op[2][0] == "rotationSnapshots" => {
            reads[0][0] = json!(reads[0][0].as_u64().expect("WAL size") > 0);
        }
        "TA04" => {
            let [before, after] = reads[1].as_array().unwrap().as_slice() else {
                panic!("expected both commit sequences")
            };
            reads[1] = json!(after.as_i64().unwrap() > before.as_i64().unwrap());
        }
        "KEY-PAIR" => filtered_pages::normalize_hashes(reads),
        "VE02" => {
            for row in reads.as_array_mut().unwrap() {
                let [global, local, raw] = row.as_array().unwrap().as_slice() else {
                    panic!("expected three in-process hashes")
                };
                raw.as_str().unwrap().parse::<i64>().unwrap();
                *row = json!([global == raw, local == raw]);
            }
        }
        "VE03" => {
            for row in reads.as_array_mut().unwrap() {
                let hashes = row[3].as_array().expect("per-key hashes");
                let positions = row[0].as_array().unwrap();
                assert_eq!(hashes.len(), op[2].as_array().unwrap().len());
                assert_eq!(positions.len(), hashes.len());
                for (i, hash) in hashes.iter().enumerate() {
                    hash.as_str().unwrap().parse::<i64>().unwrap();
                    let first = usize::try_from(positions[i].as_u64().unwrap()).unwrap();
                    assert!(first <= i);
                    assert_eq!(
                        hash, &hashes[first],
                        "equal key at index {i} has a different hash"
                    );
                }
                row[3] = json!(true);
            }
        }
        "VCK03" => {
            let included = json!(["conditional", 0, null, null]);
            assert_eq!(reads[0], json!([["none"], included, false]));
            assert_eq!(reads[1], included);
            reads[0] = json!([true, true, true]);
            reads[1] = json!(true);
        }
        _ => {}
    }
    if case == "P1M04" {
        let source = fs::read("/System/Library/CoreServices/SystemVersion.plist").unwrap();
        assert!(!source.is_empty());
        let bytes = source
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect::<String>();
        assert_eq!(reads[0], bytes);
        reads[0] = json!("source bytes");
    }
    if case == "P2D62" {
        let hashes = reads[1].as_array().unwrap();
        assert_eq!(hashes.len(), 2);
        hashes[0].as_str().unwrap().parse::<i64>().unwrap();
        assert_eq!(hashes[0], hashes[1]);
        reads[1] = json!([0, 0]);
    }
    if case == "media-cache" && op[1] == "cache" {
        let prefix = root.join("db/media");
        let relative = Path::new(reads[0].as_str().unwrap())
            .strip_prefix(&prefix)
            .unwrap();
        reads[0] = json!(relative);
    }
    if case == "WAL-PATH" {
        let code = reads[1].as_i64().unwrap();
        assert_eq!(reads[2], code);
        assert!(
            [10, 14].contains(&(code & 255)),
            "unexpected SQLite code {code}"
        );
        reads[1] = json!([10, 14]);
        reads[2] = json!([10, 14]);
    }
    if case == "E03" && (op[2] == "seed" || op[2] == "read") {
        if op[2] == "seed" {
            let prefix = root.join("db/encryption-probe/media");
            for i in 0..2 {
                let relative = Path::new(reads[i].as_str().unwrap())
                    .strip_prefix(&prefix)
                    .unwrap();
                reads[i] = json!(relative);
            }
        }
        let index = if op[2] == "seed" { 2 } else { 1 };
        let pair = reads[index].as_array().unwrap();
        assert_eq!(pair.len(), 2);
        for identity in pair {
            assert_eq!(identity.as_array().unwrap().len(), 2);
            for field in identity.as_array().unwrap() {
                field.as_str().unwrap().parse::<u64>().unwrap();
            }
        }
        assert_eq!(pair[0], pair[1], "alias no longer shares the primary file");
        reads[index] = json!([0, 0]);
    }
}

fn run_batch(exe: &str, root: &Path, rows: &[Value]) -> Vec<Value> {
    let input = root.join("requests");
    let output = root.join("replies");
    let mut requests = String::new();
    for row in rows {
        let mut request = row.clone();
        request.as_object_mut().unwrap().remove("expect").unwrap();
        requests.push_str(&request.to_string());
        requests.push('\n');
    }
    fs::write(&input, requests).unwrap();
    let mut command = Command::new(exe);
    if rows[0]["op"][0] == "mediaaudit" && rows[0]["op"][1] == "copy" {
        command.env("TMPDIR", root);
    }
    let busy = rows[0]["op"] == json!(["storeaudit", "strictBusy"]);
    let failure = rows.len() == 1
        && (busy || (rows[0]["op"][0] == "misc" && rows[0]["op"][1] == "rawCodable"));
    let swift_failure = failure
        && env::var("POSTBOX_BACKEND").as_deref() != Ok("candidate")
        && backend_paths()[0] == exe;
    let errors = root.join("diagnostic");
    if swift_failure {
        command
            .stderr(fs::File::create(&errors).unwrap())
            .env("SWIFT_BACKTRACE", "enable=no");
    }
    if busy || rows[0]["op"] == json!(["storeaudit", "strict"]) {
        command.env("POSTBOX_PROBE_STRICT_TRANSACTIONS", "1");
    } else {
        command.env_remove("POSTBOX_PROBE_STRICT_TRANSACTIONS");
    }
    let profiles = env::var_os("POSTBOX_PROFILES").map(std::path::PathBuf::from);
    if let Some(folder) = &profiles {
        command.env(
            "LLVM_PROFILE_FILE",
            folder.join(if swift_failure {
                "%p-%m%c.profraw"
            } else {
                "%p-%m.profraw"
            }),
        );
    }
    let mut child = command
        .arg(root.join("db"))
        .arg(if rows[0]["step"] == 1 {
            "create"
        } else {
            "reopen"
        })
        .stdin(fs::File::open(input).unwrap())
        .stdout(fs::File::create(&output).unwrap())
        .spawn()
        .unwrap_or_else(|e| panic!("start {exe}: {e}"));
    let deadline = match rows[0]["case"].as_str() {
        Some("D02-owner-timeout" | "D02-migration-timeout" | "CORE-TRIM") => 350,
        Some("D11-scheduled") => 60,
        Some("P2C-PITR-03" | "P2C-PITR-06" | "P2C-PITR-07" | "P2MB65" | "P2A07" | "P1M07") => 90,
        _ => 35,
    };
    let Some(status) = child.wait_timeout(Duration::from_secs(deadline)).unwrap() else {
        let _ = child.kill();
        let _ = child.wait();
        panic!("{exe} timeout at batch starting {}", rows[0]);
    };
    let normalized = if swift_failure {
        let diagnostic = fs::read_to_string(errors).unwrap();
        assert!(
            status.code().is_none(),
            "Swift failure expected, got {status}: {diagnostic}"
        );
        assert_eq!(
            fs::metadata(&output).unwrap().len(),
            0,
            "reply before termination"
        );
        let error = swift_failure_id(&diagnostic)
            .unwrap_or_else(|| panic!("unexpected Swift failure: {diagnostic}"));
        Some(
            json!({"version":rows[0]["version"],"case":rows[0]["case"],"step":rows[0]["step"],
            "status":"error","error":error,"reads":[],"events":[]}),
        )
    } else {
        None
    };
    if rows.last().unwrap()["op"][0] == "interrupt" {
        let after = rows.last().unwrap()["op"].get(3) == Some(&json!("afterCommit"));
        assert_eq!(status.code(), Some(if after { 78 } else { 77 }));
    } else if !swift_failure {
        assert!(
            status.success(),
            "{exe} {status} at batch starting {}",
            rows[0]
        );
    }
    if status.success() || swift_failure {
        if let Some(folder) = profiles {
            fs::write(
                folder.join(format!("{}.completed", child.id())),
                format!("{}:{}", rows[0]["case"], rows[0]["step"]),
            )
            .unwrap();
        }
    }
    if let Some(reply) = normalized {
        return vec![reply];
    }
    assert!(fs::metadata(&output).unwrap().len() <= 8_388_608);
    let mut replies: Vec<Value> = fs::read_to_string(output)
        .unwrap()
        .lines()
        .map(|s| serde_json::from_str(s).unwrap_or_else(|e| panic!("{e}: {s}")))
        .collect();
    export_values("POSTBOX_RAW_REPLIES", &replies);
    for (row, reply) in rows.iter().zip(&mut replies) {
        normalize_observation(row["case"].as_str().unwrap(), &row["op"], root, reply);
    }
    replies
}

fn expected(rows: &[Value]) -> Vec<Value> {
    rows.iter()
        .enumerate()
        .map(|(i, row)| {
            assert_eq!(row["version"], 1);
            assert_eq!(row["step"], i + 1);
            assert_eq!(row["case"], rows[0]["case"]);
            let mut reply = row["expect"].clone();
            for k in ["case", "version", "step"] {
                reply[k] = row[k].clone();
            }
            reply
        })
        .collect()
}

fn check(rows: Vec<Value>) {
    assert!(!rows.is_empty());
    export_rows(&rows);
    let want = expected(&rows);
    let paths = backend_paths();
    let replay = |first: &str, second: &str| {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let mut start = 0;
        for (index, batch) in rows
            .split_inclusive(|r| r["op"][0] == "restart")
            .enumerate()
        {
            let exe = if index % 2 == 0 { first } else { second };
            let replies = run_batch(exe, dir.path(), batch);
            compare(&want[start..start + batch.len()], &replies)
                .unwrap_or_else(|e| panic!("{exe}: {e}"));
            start += batch.len();
        }
        assert_eq!(start, want.len());
    };
    for exe in &paths {
        replay(exe, exe);
    }
    if let [swift, candidate] = paths.as_slice() {
        if rows[..rows.len() - 1]
            .iter()
            .any(|r| r["op"][0] == "restart")
        {
            replay(swift, candidate);
            replay(candidate, swift);
        }
    }
}

#[path = "domains/preferences.rs"]
mod preferences;

#[test]
fn preferences_commit_events_and_reopen() {
    check(preferences::commit_and_reopen());
}

#[test]
fn preferences_round_trip_between_writers() {
    let mut rows = Vec::new();
    for (op, reads) in [
        (
            json!(["tx", ["put", "10", "00ff"], ["put", "1000", "aa"]]),
            json!([]),
        ),
        (json!(["restart"]), json!([])),
        (
            json!([
                "tx",
                ["get", "10"],
                ["get", "1000"],
                ["delete", "10"],
                ["put", "1000", "bb"]
            ]),
            json!(["00ff", "aa"]),
        ),
        (json!(["restart"]), json!([])),
        (
            json!(["tx", ["get", "10"], ["get", "1000"]]),
            json!([null, "bb"]),
        ),
    ] {
        push(&mut rows, "P04", op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn detects_broken_observations() {
    let diagnostic = "Postbox/AdaptedPostboxDecoder.swift:24: Fatal error";
    assert_eq!(swift_failure_id(&format!("{diagnostic} extra")), None);
    assert_eq!(
        swift_failure_id(&format!("{diagnostic}\n{diagnostic}")),
        None
    );
    assert_eq!(
        swift_failure_id("Postbox/SqliteValueBox.swift:40: Assertion failed"),
        None
    );
    let good = expected(&preferences::commit_and_reopen());
    for (i, field, value) in [
        (4, "events", json!([])),
        (5, "events", json!([])),
        (8, "reads", json!([null, "aa"])),
        (1, "step", json!(3)),
        (1, "reads", json!(["aa", null, "bb", []])),
    ] {
        let mut bad = good.clone();
        bad[i][field] = value;
        assert!(compare(&good, &bad)
            .unwrap_err()
            .starts_with(&format!("\"P01\"/{} ", i + 1)));
    }
    assert!(compare(&good, &good[..8]).is_err());
    assert!(compare(&good[..8], &good).is_err());
}

fn push(rows: &mut Vec<Value>, id: &str, op: Value, reads: Value, events: Value) {
    rows.push(json!({"version":1,"case":id,"step":rows.len()+1,"op":op,"expect":{"status":"ok","reads":reads,"events":events}}));
}

#[test]
fn exact_coding_bytes_and_independent_decoding() {
    let mut rows = vec![];
    for (n, s, bytes) in [
        (-42, "é", "016e00d6ffffff01730402000000c3a9017a0b"),
        (i32::MIN, "", "016e000000008001730400000000017a0b"),
        (
            i32::MAX,
            "\u{feff}é",
            "016e00ffffff7f01730405000000efbbbfc3a9017a0b",
        ),
        (0, "a\0b", "016e000000000001730403000000610062017a0b"),
    ] {
        push(
            &mut rows,
            "C01",
            json!([
                "encode",
                n,
                s.as_bytes()
                    .iter()
                    .map(|b| format!("{b:02x}"))
                    .collect::<String>()
            ]),
            json!([bytes]),
            json!([]),
        );
        push(
            &mut rows,
            "C01",
            json!(["decode", bytes]),
            json!([n, s, true]),
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn generated_preference_transactions() {
    let mut state = BTreeMap::<String, String>::new();
    let mut rows = vec![];
    let mut seed = 0x50_42_01_u64;
    let mut next = || {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
        seed >> 32
    };
    let snapshot = |db: &BTreeMap<String, String>| {
        db.iter()
            .filter(|(k, _)| k.as_str() <= "03")
            .map(|(k, v)| (k.clone(), v.clone()))
            .collect::<BTreeMap<_, _>>()
    };
    for round in 0..4 {
        if round > 0 {
            push(&mut rows, "P02", json!(["restart"]), json!([]), json!([]));
        }
        push(
            &mut rows,
            "P02",
            json!(["watch", "01", "02", "03"]),
            json!([]),
            json!([snapshot(&state)]),
        );
        for step in 0..128 {
            if step == 120 {
                push(&mut rows, "P02", json!(["unwatch"]), json!([]), json!([]));
            }
            let mut ops = vec![json!("tx")];
            let mut reads = vec![];
            let mut changed = false;
            let committed = state.clone();
            for _ in 0..(1 + next() % 6) {
                let key = format!("{:02x}", 1 + next() % 6);
                let old = state.get(&key).cloned();
                let data = format!("{:02x}", next() % 8);
                let action = next() % 5;
                match action {
                    0 => {
                        ops.push(json!(["get", key]));
                        reads.push(json!(old));
                    }
                    1 => {
                        ops.push(json!(["scan"]));
                        reads.push(json!(committed.values().collect::<Vec<_>>()));
                    }
                    2 => {
                        ops.push(json!(["delete", key]));
                        state.remove(&key);
                    }
                    _ => {
                        let name = if action == 3 {
                            reads.push(json!(old));
                            "replace"
                        } else {
                            "put"
                        };
                        ops.push(json!([name, key, data]));
                        state.insert(key.clone(), data);
                    }
                }
                changed |= key.as_str() <= "03" && old.as_ref() != state.get(&key);
            }
            let events = if changed && step < 120 {
                json!([snapshot(&state)])
            } else {
                json!([])
            };
            push(
                &mut rows,
                "P02",
                Value::Array(ops),
                Value::Array(reads),
                events,
            );
        }
    }
    check(rows);
}

#[test]
fn callback_order() {
    let mut rows = vec![];
    push(
        &mut rows,
        "T01",
        json!(["callbacks"]),
        json!(["body", "first", "second", "result", "next"]),
        json!([]),
    );
    check(rows);
}

#[test]
fn interruption_before_commit_preserves_previous_value() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P03",
        json!(["tx", ["put", "01", "aa"]]),
        json!([]),
        json!([]),
    );
    push(
        &mut rows,
        "P03",
        json!(["interrupt", "01", "ff"]),
        json!([]),
        json!([]),
    );
    push(
        &mut rows,
        "P03",
        json!(["tx", ["get", "01"]]),
        json!(["aa"]),
        json!([]),
    );
    export_rows(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let want = expected(&rows);
        let first = run_batch(&exe, dir.path(), &rows[..2]);
        compare(&want[..1], &first).unwrap();
        let after = run_batch(&exe, dir.path(), &rows[2..]);
        compare(&want[2..], &after).unwrap();
    }
}

#[path = "domains/chats.rs"]
mod chats;

#[path = "domains/history.rs"]
mod history;

#[path = "domains/messages.rs"]
mod messages;

#[path = "domains/media.rs"]
mod media;

#[path = "domains/storage.rs"]
mod storage;

#[path = "domains/counters.rs"]
mod counters;

#[path = "domains/lists.rs"]
mod lists;

#[path = "domains/coding.rs"]
mod coding;

#[path = "domains/upgrades.rs"]
mod upgrades;

#[path = "domains/ops.rs"]
mod ops;

#[path = "domains/peers.rs"]
mod peers;

#[path = "domains/stories.rs"]
mod stories;

#[path = "domains/adapted.rs"]
mod adapted;

#[path = "domains/references.rs"]
mod references;

#[path = "domains/files.rs"]
mod files;

#[path = "domains/tags.rs"]
mod tags;

#[path = "domains/threads.rs"]
mod threads;

#[path = "domains/durability.rs"]
mod durability;

#[path = "domains/index.rs"]
mod index;

#[path = "domains/content.rs"]
mod content;

#[path = "domains/encryption.rs"]
mod encryption;

#[path = "domains/folders.rs"]
mod folders;

#[path = "domains/global.rs"]
mod global;

#[path = "domains/misc.rs"]
mod misc;

#[path = "domains/legacy.rs"]
mod legacy;

#[path = "domains/states.rs"]
mod states;

#[path = "domains/timing.rs"]
mod timing;

#[path = "domains/windows.rs"]
mod windows;

#[path = "domains/external.rs"]
mod external;

#[path = "domains/fetch.rs"]
mod fetch;

#[path = "domains/groups.rs"]
mod groups;

#[path = "domains/holes.rs"]
mod holes;

#[path = "domains/pages.rs"]
mod pages;

#[path = "domains/anchor.rs"]
mod anchor;

#[path = "domains/codec.rs"]
mod codec;

#[path = "domains/queries.rs"]
mod queries;

#[path = "domains/ranges.rs"]
mod ranges;

#[path = "domains/cache.rs"]
mod cache;

#[path = "domains/early.rs"]
mod early;

#[path = "domains/holdback.rs"]
mod holdback;

#[path = "domains/maintenance.rs"]
mod maintenance;

#[path = "domains/purge.rs"]
mod purge;

#[path = "domains/convert.rs"]
mod convert;

#[path = "domains/drafts.rs"]
mod drafts;

#[path = "domains/reindex.rs"]
mod reindex;

#[path = "domains/partial.rs"]
mod partial;

#[path = "domains/recovery.rs"]
mod recovery;

#[path = "domains/replay.rs"]
mod replay;

#[path = "domains/unread.rs"]
mod unread;

#[path = "domains/values.rs"]
mod values;

#[path = "domains/identity.rs"]
mod identity;

#[path = "domains/open.rs"]
mod open;

#[path = "domains/protected.rs"]
mod protected;

#[path = "domains/replaychats.rs"]
mod replaychats;

#[path = "domains/retention.rs"]
mod retention;

#[path = "domains/spaces.rs"]
mod spaces;

#[path = "domains/watchers.rs"]
mod watchers;

#[path = "domains/collections.rs"]
mod collections;

#[path = "domains/mediaextra.rs"]
mod mediaextra;

#[path = "domains/tableextra.rs"]
mod tableextra;

#[path = "domains/tagextra.rs"]
mod tagextra;

#[path = "domains/txextra.rs"]
mod txextra;

#[path = "domains/codegaps.rs"]
mod codegaps;

#[path = "domains/mediagaps.rs"]
mod mediagaps;

#[path = "domains/badgegaps.rs"]
mod badgegaps;

#[path = "domains/listgaps.rs"]
mod listgaps;

#[path = "domains/messagegaps.rs"]
mod messagegaps;

#[path = "domains/peergaps.rs"]
mod peergaps;

#[path = "domains/postgaps.rs"]
mod postgaps;

#[path = "domains/threadgaps.rs"]
mod threadgaps;

#[path = "domains/historygaps.rs"]
mod historygaps;

#[path = "domains/storegaps.rs"]
mod storegaps;

#[path = "domains/chatgaps.rs"]
mod chatgaps;

#[path = "domains/filegaps.rs"]
mod filegaps;

#[path = "domains/queuegaps.rs"]
mod queuegaps;

#[path = "domains/storygaps.rs"]
mod storygaps;

#[path = "domains/viewgaps.rs"]
mod viewgaps;

#[path = "domains/holegaps.rs"]
mod holegaps;

#[path = "domains/taggaps.rs"]
mod taggaps;

#[path = "domains/rulegaps.rs"]
mod rulegaps;

#[path = "domains/refreshgaps.rs"]
mod refreshgaps;

#[path = "domains/corelast.rs"]
mod corelast;

#[path = "domains/countlast.rs"]
mod countlast;

#[path = "domains/viewlast.rs"]
mod viewlast;

#[path = "domains/chatlast.rs"]
mod chatlast;

#[path = "domains/historylast.rs"]
mod historylast;

#[path = "domains/medialast.rs"]
mod medialast;

#[path = "domains/peerlast.rs"]
mod peerlast;

#[path = "domains/taglast.rs"]
mod taglast;

#[path = "domains/messagelast.rs"]
mod messagelast;

#[path = "domains/storeedge.rs"]
mod storeedge;

#[path = "domains/valueedge.rs"]
mod valueedge;

#[path = "domains/interestedge.rs"]
mod interestedge;

#[path = "domains/mediaedge.rs"]
mod mediaedge;

#[path = "domains/openedge.rs"]
mod openedge;

#[path = "domains/chataudit.rs"]
mod chataudit;

#[path = "domains/codeaudit.rs"]
mod codeaudit;

#[path = "domains/countaudit.rs"]
mod countaudit;

#[path = "domains/storeaudit.rs"]
mod storeaudit;

#[path = "domains/historyaudit.rs"]
mod historyaudit;

#[path = "domains/mediaaudit.rs"]
mod mediaaudit;

#[path = "domains/messageaudit.rs"]
mod messageaudit;

#[path = "domains/opaudit.rs"]
mod opaudit;

#[path = "domains/peeraudit.rs"]
mod peeraudit;

#[path = "domains/fileaudit.rs"]
mod fileaudit;

#[path = "domains/tagaudit.rs"]
mod tagaudit;

#[path = "domains/leasenext.rs"]
mod leasenext;

#[path = "domains/sqlnext.rs"]
mod sqlnext;

#[path = "domains/walnext.rs"]
mod walnext;

#[path = "domains/partialnext.rs"]
mod partialnext;

#[path = "domains/snapshotnext.rs"]
mod snapshotnext;

#[path = "domains/coding_boundaries.rs"]
mod coding_boundaries;

#[path = "domains/hole_boundaries.rs"]
mod hole_boundaries;

#[path = "domains/hole_matrix.rs"]
mod hole_matrix;

#[path = "domains/list_boundaries.rs"]
mod list_boundaries;

#[path = "domains/list_matrix.rs"]
mod list_matrix;

#[path = "domains/message_boundaries.rs"]
mod message_boundaries;

#[path = "domains/message_matrix.rs"]
mod message_matrix;

#[path = "domains/peer_boundaries.rs"]
mod peer_boundaries;

#[path = "domains/peer_matrix.rs"]
mod peer_matrix;

#[path = "domains/queue_boundaries.rs"]
mod queue_boundaries;

#[path = "domains/queue_matrix.rs"]
mod queue_matrix;

#[path = "domains/story_boundaries.rs"]
mod story_boundaries;

#[path = "domains/coding_matrix.rs"]
mod coding_matrix;

#[path = "domains/storage_matrix.rs"]
mod storage_matrix;

#[path = "domains/story_matrix.rs"]
mod story_matrix;

#[path = "domains/unread_matrix.rs"]
mod unread_matrix;

#[path = "domains/preference_matrix.rs"]
mod preference_matrix;

#[path = "domains/single_checks.rs"]
mod single_checks;

#[path = "domains/history_checks.rs"]
mod history_checks;

#[path = "domains/database_checks.rs"]
mod database_checks;

#[path = "domains/view_checks.rs"]
mod view_checks;

#[path = "domains/media_checks.rs"]
mod media_checks;

#[path = "domains/index_checks.rs"]
mod index_checks;

#[path = "domains/phase1_media.rs"]
mod phase1_media;

#[path = "domains/phase1_storage.rs"]
mod phase1_storage;

#[path = "domains/phase1_chat_tx.rs"]
mod phase1_chat_tx;

#[path = "domains/phase1_hist_mig.rs"]
mod phase1_hist_mig;

#[path = "domains/phase2_media_a.rs"]
mod phase2_media_a;

#[path = "domains/phase2_media_storage_b.rs"]
mod phase2_media_storage_b;

#[path = "domains/phase2_index_counters_c.rs"]
mod phase2_index_counters_c;

#[path = "domains/phase2_history_misc_d.rs"]
mod phase2_history_misc_d;

#[path = "domains/phase3_public_api.rs"]
mod phase3_public_api;

#[path = "domains/phase3_migrations.rs"]
mod phase3_migrations;

#[path = "domains/phase3_storage_format.rs"]
mod phase3_storage_format;

#[path = "domains/ordering_review.rs"]
mod ordering_review;

#[path = "domains/storage_review.rs"]
mod storage_review;

#[path = "domains/current_bugs.rs"]
mod current_bugs;

#[path = "domains/api_values.rs"]
mod api_values;

#[path = "domains/api_history.rs"]
mod api_history;

#[path = "domains/api_media.rs"]
mod api_media;

#[path = "domains/api_tx.rs"]
mod api_tx;

#[path = "domains/portable_errors.rs"]
mod portable_errors;

#[path = "domains/portable_media.rs"]
mod portable_media;

#[path = "domains/portable_wal.rs"]
mod portable_wal;

#[path = "domains/portable_hooks.rs"]
mod portable_hooks;

#[path = "domains/noop_invariants.rs"]
mod noop_invariants;

#[test]
fn committed_before_ack_survives_process_exit_and_replay_is_silent() {
    let mut rows = vec![];
    let id = "P05";
    for (op, reads, events) in [
        (
            json!(["tx", ["put", "01", "aa"], ["put", "0100", "cc"]]),
            json!([]),
            json!([]),
        ),
        (
            json!(["interrupt", "01", "00ff", "afterCommit"]),
            json!([]),
            json!([]),
        ),
        (
            json!(["watch", "01", "0100"]),
            json!([]),
            json!([{"01":"00ff", "0100":"cc"}]),
        ),
        (
            json!(["tx", ["get", "01"], ["get", "0100"], ["get", "02"]]),
            json!(["00ff", "cc", null]),
            json!([]),
        ),
        (json!(["tx", ["put", "01", "00ff"]]), json!([]), json!([])),
        (
            json!(["tx", ["delete", "01"]]),
            json!([]),
            json!([{"0100":"cc"}]),
        ),
        (json!(["restart"]), json!([]), json!([])),
        (
            json!(["tx", ["get", "01"], ["get", "0100"]]),
            json!([null, "cc"]),
            json!([]),
        ),
    ] {
        push(&mut rows, id, op, reads, events);
    }
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        for (batch, replies) in [
            (&rows[..2], &want[..1]),
            (&rows[2..7], &want[2..7]),
            (&rows[7..], &want[7..]),
        ] {
            compare(replies, &run_batch(&exe, dir.path(), batch)).unwrap();
        }
    }
}

#[path = "domains/process_media.rs"]
mod process_media;

#[path = "domains/recovery_boundaries.rs"]
mod recovery_boundaries;

#[path = "domains/reach_media.rs"]
mod reach_media;
#[path = "domains/reach_lifetime.rs"]
mod reach_lifetime;

#[path = "domains/overload_effects.rs"]
mod overload_effects;

#[path = "domains/filtered_pages.rs"]
mod filtered_pages;
