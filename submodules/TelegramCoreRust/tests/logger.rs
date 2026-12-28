mod common;

use serde_json::json;

#[test]
fn only_enabling_the_first_sink_or_disabling_the_last_toggles_network_logging() {
    for file_first in [true, false] {
        let actual = common::invoke(
            "logger",
            json!({"shared": false, "changes": [
                [file_first, false], [!file_first, false], [!file_first, false],
                [file_first, true], [!file_first, true], [!file_first, true]
            ]}),
        );
        assert_eq!(
            actual,
            json!({
                "flags": [
                    [true, true, true], [!file_first, file_first, true], [false, false, true],
                    [false, false, true], [file_first, !file_first, true], [true, true, true],
                    [true, true, true]
                ],
                "toggles": [false, true]
            })
        );
    }
}

#[cfg(not(debug_assertions))]
#[test]
fn unregistered_reads_create_distinct_silent_redacting_loggers() {
    for file in [true, false] {
        let actual = common::invoke("logger", json!({"shared": true, "changes": [[file, true]]}));
        assert_eq!(
            actual,
            json!({
                "flags": [[false, false, true], [file, !file, true]],
                "same": false, "next": [false, false, true], "toggles": [false, true, false]
            })
        );
    }
}
