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
