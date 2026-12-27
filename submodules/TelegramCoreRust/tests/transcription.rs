mod common;

use common::{batch, invoke};
use serde_json::json;

#[test]
fn one_mebibyte_is_allowed_and_larger_files_fail_before_duration_checks() {
    let inputs = [
        json!({"header":"OggS","padding":1048572,"duration":"1"}),
        json!({"header":"OggS","padding":1048573,"duration":"1"}),
        json!({"header":"","padding":1048577,"duration":"nan"}),
    ];
    assert_eq!(
        batch("transcription", &inputs),
        [json!("valid"), json!("tooBig"), json!("tooBig")]
    );
}

#[test]
fn duration_must_be_finite_and_between_one_second_and_thirty_minutes() {
    let inputs = ["0.999", "1", "1800", "1800.001", "inf", "-inf", "nan"]
        .map(|duration| json!({"header":"OggS","duration":duration}));
    assert_eq!(
        batch("transcription", &inputs),
        [
            json!("invalidAudio"),
            json!("valid"),
            json!("valid"),
            json!("tooLong"),
            json!("invalidAudio"),
            json!("invalidAudio"),
            json!("invalidAudio")
        ]
    );
}

#[test]
fn ogg_signature_must_be_complete_case_sensitive_and_at_the_start() {
    let inputs = ["", "Ogg", "oggs", "xOggS", "OggSdata"]
        .map(|header| json!({"header":header,"duration":"12"}));
    assert_eq!(
        batch("transcription", &inputs),
        [
            json!("invalidAudio"),
            json!("invalidAudio"),
            json!("invalidAudio"),
            json!("invalidAudio"),
            json!("valid")
        ]
    );
    assert_eq!(
        invoke("transcription", json!({"header":"bad","duration":"1801"})),
        json!("tooLong")
    );
}

#[test]
fn wait_time_must_fit_a_nonnegative_signed_integer() {
    let inputs = ["0", "42", "2147483647", "2147483648", "-1", "1s", ""]
        .map(|seconds| json!({"error":format!("FLOOD_WAIT_{seconds}")}));
    assert_eq!(
        batch("transcription", &inputs),
        [
            json!("limitExceeded(0)"),
            json!("limitExceeded(42)"),
            json!("limitExceeded(2147483647)"),
            json!("generic"),
            json!("generic"),
            json!("generic"),
            json!("generic")
        ]
    );
}

#[test]
fn server_errors_preserve_actionable_failure_reasons() {
    let inputs = [
        "INPUT_FILE_INVALID",
        "AUDIO_FILE_TOO_BIG",
        "AUDIO_FILE_INVALID",
        "MSG_VOICE_TOO_LONG",
        "PREMIUM_ACCOUNT_REQUIRED",
        "TRANSCRIPTION_FAILED",
        "UNKNOWN",
    ]
    .map(|error| json!({"error":error}));
    assert_eq!(
        batch("transcription", &inputs),
        [
            json!("inputFileInvalid"),
            json!("tooBig"),
            json!("invalidAudio"),
            json!("tooLong"),
            json!("premiumRequired"),
            json!("failed"),
            json!("generic")
        ]
    );
}

#[test]
fn audio_validation_and_server_errors_match_the_shared_records() {
    let records =
        include_str!("../SwiftTests/TelegramCoreRustTests/Fixtures/transcription/cases.jsonl");
    let rows: Vec<serde_json::Value> = records
        .lines()
        .map(|line| serde_json::from_str(line).unwrap())
        .collect();
    assert_eq!(rows.len(), 35);
    let inputs: Vec<_> = rows.iter().map(|row| row["input"].clone()).collect();
    let observed = batch("transcription", &inputs);
    for (value, row) in observed.iter().zip(rows) {
        assert_eq!(value, row.get("expected").unwrap(), "{}", row["id"]);
    }
}

#[cfg(feature = "linked")]
mod stream {
    use super::*;
    use serde_json::Value;

    fn event(source: &str, id: i64, text: &str, pending: bool) -> Value {
        json!({"source":source,"id":id,"text":text,"pending":pending})
    }

    fn check(actions: &[Value], expected: Value) {
        assert_eq!(
            invoke("transcription-stream", json!({"actions":actions})),
            expected
        );
    }

    #[test]
    fn early_final_wins_over_later_partials_and_duplicate_finals_for_the_same_id() {
        check(
            &[
                event("update", 7, "wrong", false),
                event("update", 8, "draft", true),
                event("update", 8, "first final", false),
                event("update", 8, "late", true),
                event("update", 8, "second final", false),
                event("request", 8, "pending", true),
            ],
            json!([[8, "first final", false], ["completed"]]),
        );
    }

    #[test]
    fn confirmed_request_overrides_early_updates_and_closes_the_stream() {
        check(
            &[
                event("update", -18, "early", false),
                event("request", -18, "confirmed", false),
                event("update", -18, "after", false),
                json!({"error":"TRANSCRIPTION_FAILED"}),
            ],
            json!([[-18, "confirmed", false], ["completed"]]),
        );
    }

    #[test]
    fn latest_early_pending_update_replaces_the_request_and_only_matching_ids_advance_it() {
        check(
            &[
                event("update", i64::MAX, "one", true),
                event("update", i64::MAX, "two", true),
                event("request", i64::MAX, "", true),
                event("update", 0, "unrelated", false),
                event("update", i64::MAX, "three", true),
                event("update", i64::MAX, "done 🎙️", false),
            ],
            json!([
                [i64::MAX, "two", true],
                [i64::MAX, "three", true],
                [i64::MAX, "done 🎙️", false],
                ["completed"]
            ]),
        );
    }

    #[test]
    fn request_errors_terminate_without_replaying_unconfirmed_updates() {
        check(
            &[
                event("update", 3, "unknown", false),
                json!({"error":"FLOOD_WAIT_17"}),
            ],
            json!([["error", "limitExceeded(17)"]]),
        );
        check(
            &[
                event("request", 5, "working", true),
                json!({"error":"TRANSCRIPTION_FAILED"}),
                event("update", 5, "late", false),
            ],
            json!([[5, "working", true], ["error", "failed"]]),
        );
    }
}
