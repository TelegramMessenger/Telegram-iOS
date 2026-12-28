use super::*;

fn check_failure(case: &str, op: Value, error: &str) {
    check(vec![json!({"version":1, "case":case, "step":1, "op":op,
        "expect":{"status":"error","error":error,"reads":[],"events":[]}})]);
}

#[test]
fn strict_begin_reports_lock_contention() {
    check_failure(
        "ERR-STRICT-BEGIN",
        json!(["storeaudit", "strictBusy"]),
        "transaction.begin.busy",
    );
}

#[test]
fn raw_object_rejects_standard_json_encoding() {
    check_failure(
        "ERR-RAW-ENC",
        json!(["misc", "rawCodable", true, "01fe", -9]),
        "raw_object.encode.unsupported",
    );
}

#[test]
fn raw_object_rejects_standard_json_decoding() {
    check_failure(
        "ERR-RAW-DEC",
        json!(["misc", "rawCodable", false, "5b5d", 0]),
        "raw_object.decode.unsupported",
    );
}
