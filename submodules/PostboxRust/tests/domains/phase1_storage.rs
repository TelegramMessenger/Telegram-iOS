// Phase 1 D02 Storage & recovery conformance tests
use super::*;

fn p1storage_observe(
    id: &str,
    operation: &str,
    reads: Value,
    normalize: impl Fn(&[Value]) -> Value,
) {
    let mut rows = vec![];
    push(
        &mut rows,
        id,
        json!(["p1storage", operation]),
        reads,
        json!([]),
    );
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, dir.path(), &rows);
        let observed = replies[0]["reads"]
            .as_array()
            .expect("raw storage observations");
        replies[0]["reads"] = normalize(observed);
        compare(&want, &replies).unwrap_or_else(|error| panic!("{exe}: {error}"));
    }
}

fn unavailable(code: u32) -> String {
    format!("Database unavailable (sqlite result {code}), files left untouched")
}

#[test]
fn mapped_file_raw_read_and_write() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P1-D02-mapped-file",
        json!(["p1storage", "mapped-file"]),
        json!([
            32,
            "1122334455667788",
            "00000000112233445566778800000000",
            "0000000000000000"
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn coding_parse_data_raw_empty_data() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P1-D01-coding-empty-raw",
        json!(["p1storage", "coding-empty-raw"]),
        json!([true, "", "abcd"]),
        json!([]),
    );
    check(rows);
}

#[test]
fn sqlite_non_utf8_error_messages() {
    p1storage_observe(
        "P1-D02-non-utf8-errors",
        "non-utf8-errors",
        json!([true, true, false, 19]),
        |reads| {
            assert_eq!(reads.len(), 4);
            assert_eq!(reads[0], 1, "expected SQLITE_ERROR for the select");
            json!([true, reads[1].is_null(), reads[2], reads[3]])
        },
    );
}

#[test]
fn sqlite_blob_read_and_read_write() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P1-D02-blob-rw",
        json!(["p1storage", "blob-rw"]),
        json!([8, "03040506", 8, "05060708", "01ffeedd05060708"]),
        json!([]),
    );
    check(rows);
}

#[test]
fn open_probe_unavailable_and_cantopen() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P1-D02-open-probe-unavailable",
        json!(["p1storage", "open-probe-unavailable"]),
        json!([
            [false, [unavailable(14)]],
            [false, true, [unavailable(5)]],
            [false, true, [unavailable(14)]],
            [false, true, [unavailable(14)]]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn open_fresh_encryption_recovery() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P1-D02-open-fresh-recovery",
        json!(["p1storage", "open-fresh-recovery"]),
        json!([
            [false, true, [unavailable(14)]],
            [false, true, ["Encryption setup failed"]],
            [true, true, ["Encryption setup failed"]]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn open_probe_trystep_failures() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P1-D02-open-trystep-failures",
        json!(["p1storage", "open-trystep-failures"]),
        json!([
            [false, true, ["probeEncryption: tryStep result is 11"]],
            [
                false,
                true,
                [
                    "probeEncryption: tryStep result is 5",
                    "probeEncryption: database locked by another connection (5), retrying once",
                    "probeEncryption: tryStep result is 5"
                ]
            ]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn sqlite_open_nil_pagesize_and_close_skip() {
    p1storage_observe(
        "P1-D02-auto-ext-edge",
        "auto-ext-edge",
        json!([0, true]),
        |reads| {
            assert_eq!(reads.len(), 3);
            assert_eq!(reads[1], true, "expected the database to reopen");
            assert_eq!(
                reads[2],
                "Reencryption skipped: the connection could not be closed"
            );
            json!([reads[0], true])
        },
    );
}

#[test]
fn probe_encryption_slow_warning() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P1-D02-slow-probe-warning",
        json!(["p1storage", "slow-probe-warning"]),
        json!([true, ["probeEncryption: still waiting after 15 s"]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn reencryption_owner_lock_and_probes() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P1-D02-reencrypt-probes",
        json!(["p1storage", "reencrypt-probes"]),
        json!([true, [1, 1, 1, 1], 11, 26, 11, 14, true]),
        json!([]),
    );
    check(rows);
}

#[test]
fn reencryption_pipeline_failure_branches() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P1-D02-reencrypt-failures",
        json!(["p1storage", "reencrypt-failures"]),
        json!([
            ["sourceOpened", "full synchronization is unavailable"],
            ["exclusive", "the journal could not be kept in memory"],
            ["exclusive", "exclusive locking mode is unavailable"],
            ["exportPrepared", "the source schema could not be read"],
            ["exportPrepared", "the source schema could not be read"],
            ["exportPrepared", "the source schema could not be read"],
            ["verified", "the export kept a WAL"],
            ["verified", "the export could not be synchronized"],
            ["verified", "injected"],
            ["exclusive", "the journal could not be kept in memory"]
        ]),
        json!([]),
    );
    check(rows);
}
