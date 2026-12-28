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
    use std::time::{SystemTime, UNIX_EPOCH};

    fn event(source: &str, id: i64, text: &str, pending: bool) -> Value {
        json!({"source":source,"id":id,"text":text,"pending":pending})
    }

    fn check(actions: &[Value], expected: Value) {
        assert_eq!(
            invoke("transcription-stream", json!({"actions":actions})),
            expected
        );
    }

    fn disposal(
        actions: &[Value],
        cancel_after_values: u32,
        on_request_dispose: &[Value],
        after_dispose: &[Value],
    ) -> Value {
        json!({
            "probe": "disposal",
            "actions": actions,
            "cancelAfterValues": cancel_after_values,
            "onRequestDispose": on_request_dispose,
            "afterDispose": after_dispose
        })
    }

    fn file_request(upload_reply: Value, rpc_reply: &str, initial_cooldown: i32) -> Value {
        json!({
            "kind": "transcribe",
            "header": "OggS",
            "padding": 12,
            "duration": 5,
            "initialCooldown": initial_cooldown,
            "replies": {
                "upload.saveFilePart": [upload_reply],
                "messages.transcribeAudioFile": [rpc_reply]
            }
        })
    }

    fn unix_seconds() -> u64 {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_secs()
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

    #[test]
    fn request_completion_after_a_pending_value_leaves_matching_updates_active() {
        check(
            &[
                event("request", 72, "draft", true),
                json!({"complete": "request"}),
                event("update", 73, "other final", false),
                event("update", 72, "accepted final", false),
            ],
            json!([
                [72, "draft", true],
                [72, "accepted final", false],
                ["completed"]
            ]),
        );
    }

    #[test]
    fn cancelling_before_a_reply_disposes_both_sources_without_a_terminal_event() {
        let late = [
            event("request", 51, "late acknowledgment", true),
            event("update", 51, "late final", false),
        ];
        assert_eq!(
            invoke("transcription-stream", disposal(&[], 0, &[], &late)),
            json!([["disposed", "request"], ["disposed", "update"]])
        );
    }

    #[test]
    fn cancelling_from_a_pending_callback_ignores_reentrant_replies_and_updates() {
        let id = -400;
        let input = disposal(
            &[event("request", id, "pending", true)],
            1,
            &[
                event("request", id, "reentrant acknowledgment", true),
                event("update", id, "reentrant final", false),
                json!({"error": "TRANSCRIPTION_FAILED"}),
            ],
            &[event("update", id, "late final", false)],
        );
        assert_eq!(
            invoke("transcription-stream", input),
            json!([
                [id, "pending", true],
                ["disposed", "request"],
                ["disposed", "update"]
            ])
        );
    }

    #[test]
    fn language_rpc_failure_completes_before_the_unanswered_request_deadline() {
        let observations = batch(
            "transcription-stream",
            &[
                json!({"probe": "languages", "errors": ["LANGUAGE_UNAVAILABLE"]}),
                json!({"probe": "languages", "errors": []}),
            ],
        );
        for observation in &observations {
            assert_eq!(observation["rpcCalls"], json!(1));
            assert_eq!(observation["trace"], json!([["next", []], ["completed"]]));
        }
        let error_ms = observations[0]["elapsedMilliseconds"].as_u64().unwrap();
        let timeout_ms = observations[1]["elapsedMilliseconds"].as_u64().unwrap();
        assert!(
            error_ms < 1_900,
            "RPC failure completed after {error_ms} ms"
        );
        assert!(
            (1_900..10_000).contains(&timeout_ms),
            "unanswered request completed after {timeout_ms} ms"
        );
    }

    #[test]
    fn file_upload_and_non_flood_rpc_errors_preserve_the_existing_trial_state() {
        let initial_cooldown = 1_900_000_000;
        let uploaded = json!([0xb5, 0x75, 0x72, 0x99]);
        let cases = [
            (
                json!("AUDIO_FILE_TOO_BIG"),
                "TRANSCRIPTION_FAILED",
                "generic",
                0,
            ),
            (
                uploaded.clone(),
                "INPUT_FILE_INVALID",
                "inputFileInvalid",
                1,
            ),
            (
                uploaded.clone(),
                "PREMIUM_ACCOUNT_REQUIRED",
                "premiumRequired",
                1,
            ),
            (uploaded, "FLOOD_WAIT_2147483648", "generic", 1),
        ];
        let inputs: Vec<_> = cases
            .iter()
            .map(|(upload, rpc, _, _)| file_request(upload.clone(), rpc, initial_cooldown))
            .collect();
        let outputs = batch("linked-z9_transcription", &inputs);
        for ((_, stimulus, error, rpc_calls), output) in cases.into_iter().zip(outputs) {
            assert_eq!(
                output,
                json!({
                    "values": [],
                    "error": error,
                    "remainingCount": 0,
                    "hasCooldown": true,
                    "cooldownUntilTime": initial_cooldown,
                    "uploadParts": 1,
                    "rpcCalls": rpc_calls
                }),
                "{stimulus}"
            );
        }
    }

    #[test]
    fn file_flood_wait_starts_at_the_wall_clock_and_clamps_at_int32_max() {
        let uploaded = json!([0xb5, 0x75, 0x72, 0x99]);
        let before = unix_seconds();
        let outputs = batch(
            "linked-z9_transcription",
            &[
                file_request(uploaded.clone(), "FLOOD_WAIT_0", 10),
                file_request(uploaded, "FLOOD_WAIT_2147483647", 10),
            ],
        );
        let after = unix_seconds();
        let zero_wait = outputs[0]["cooldownUntilTime"].as_u64().unwrap();
        assert!((before..=after).contains(&zero_wait), "{zero_wait}");
        for (output, error, cooldown) in [
            (&outputs[0], "limitExceeded(0)", zero_wait),
            (&outputs[1], "limitExceeded(2147483647)", i32::MAX as u64),
        ] {
            assert_eq!(
                output,
                &json!({
                    "values": [],
                    "error": error,
                    "remainingCount": 0,
                    "hasCooldown": true,
                    "cooldownUntilTime": cooldown,
                    "uploadParts": 1,
                    "rpcCalls": 1
                })
            );
        }
    }
}
