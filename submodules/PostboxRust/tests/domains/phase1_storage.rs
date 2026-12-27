// Phase 1 D02 Storage & recovery conformance tests
use super::*;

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
    let mut rows = vec![];
    push(
        &mut rows,
        "P1-D02-non-utf8-errors",
        json!(["p1storage", "non-utf8-errors"]),
        json!([true, true, false, 19]),
        json!([]),
    );
    check(rows);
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
        json!([true, true, true, true]),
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
        json!([true, true, true]),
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
        json!([true, true]),
        json!([]),
    );
    check(rows);
}

#[test]
fn sqlite_open_nil_pagesize_and_close_skip() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P1-D02-auto-ext-edge",
        json!(["p1storage", "auto-ext-edge"]),
        json!([0, true]),
        json!([]),
    );
    check(rows);
}

#[test]
fn probe_encryption_slow_warning() {
    let mut rows = vec![];
    push(
        &mut rows,
        "P1-D02-slow-probe-warning",
        json!(["p1storage", "slow-probe-warning"]),
        json!([true, true]),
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
