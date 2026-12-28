mod common;
#[path = "common/retained.rs"]
mod retained;
use retained::{numbers, tokens};

#[test]
fn retain_cov_counters_sched_unique_and_shared_match() {
    let inputs = [
        "countersAndThen:1",
        "countersHelpers:1",
        "countersOps:1",
        "schedAndThen:1",
        "schedOps:1",
        "countersHelpers:2",
        "countersOps:2",
        "schedOps:2",
    ];
    retained::check(
        "RetainCovCountersSched",
        &inputs,
        |name, k, text| match name {
            "countersAndThen" | "schedAndThen" => {
                assert_eq!(tokens(text, ".Effect."), ["cancel", "startTimer"]);
                assert_eq!(numbers(text, "nextToken := "), [k + 51]);
            }
            "countersHelpers" => {
                assert_eq!(
                    tokens(text, "Counters.Request."),
                    ["confirm", "fill", "readAll", "confirm"]
                );
                assert_eq!(
                    numbers(text, "peer := "),
                    [10, 10, 20, 30, 10, 10, 20, 40, 40, 50, 60, 40, 40, 70, 70, 40, 40]
                        .map(|n| n + k)
                );
            }
            "countersOps" => {
                assert_eq!(
                    tokens(text, ".Effect."),
                    [
                        "startTimer",
                        "send",
                        "startTimer",
                        "send",
                        "send",
                        "send",
                        "send"
                    ]
                );
                assert_eq!(
                    numbers(text, "nextToken := "),
                    [51, 51, 51, 51, 53, 51, 50, 51].map(|n| n + k)
                );
            }
            "schedOps" => {
                assert_eq!(
                    tokens(text, ".Effect."),
                    [
                        "advanced",
                        "ended",
                        "startTimer",
                        "ended",
                        "ended",
                        "startTimer",
                        "ended",
                        "fired"
                    ]
                );
                assert_eq!(
                    numbers(text, "nextToken := "),
                    [51, 50, 50, 51, 50, 51, 50, 50, 50, 50, 50, 50].map(|n| n + k)
                );
            }
            _ => panic!("{name}"),
        },
    );
}
