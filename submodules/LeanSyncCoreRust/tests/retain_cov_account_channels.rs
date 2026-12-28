mod common;
#[path = "common/retained.rs"]
mod retained;
use retained::{numbers, tokens};

#[test]
fn retain_cov_account_channels_unique_and_shared_match() {
    let inputs = [
        "acctSeq:1",
        "acctAndThen:1",
        "acctExtPlan:1",
        "acctStep:1",
        "chanAndThen:1",
        "chanSeq:1",
        "chanDirect:1",
        "acctSeq:2",
        "acctExtPlan:2",
        "chanDirect:2",
    ];
    retained::check(
        "RetainCovAccountChannels",
        &inputs,
        |name, k, text| match name {
            "acctSeq" => {
                assert_eq!(numbers(text, "content := "), [k + 7; 3]);
                assert_eq!(numbers(text, "pts := "), [k + 11]);
                assert_eq!(numbers(text, "qts := "), [k + 10]);
                assert!(text.contains(&format!(
                    "merges := #[{}, {}, {}, {}]",
                    k + 1,
                    k + 2,
                    k + 3,
                    k + 4
                )));
                assert!(text
                    .ends_with("advanced := true, missingUpdates := false, hadReset := false })"));
            }
            "acctExtPlan" => {
                assert_eq!(tokens(text, "PlanOrigin."), ["difference"; 3]);
                assert_eq!(
                    numbers(text, "pts := "),
                    [k + 10, k + 15, k + 10, k + 10, k + 10, k + 15]
                );
            }
            "chanSeq" => {
                assert_eq!(
                    numbers(text, "pts := "),
                    [k + 10, k + 9, k + 9, k + 9, k + 10]
                );
                assert_eq!(
                    tokens(text, "afterHole := "),
                    ["false", "true", "false", "false", "true"]
                );
                assert_eq!(numbers(text, "content := "), [k + 1, k + 4, k + 1]);
            }
            "acctAndThen" => assert_eq!(tokens(text, ".Effect."), ["status", "probe"]),
            "chanAndThen" => assert_eq!(tokens(text, ".Effect."), ["resetsSettled", "readState"]),
            "acctStep" => {
                assert_eq!(
                    tokens(text, ".Effect."),
                    [
                        "dispatch",
                        "runCustom",
                        "replayPrebuilt",
                        "barrierPassed",
                        "runCustom"
                    ]
                );
                assert_eq!(numbers(text, "nextToken := "), [3, 3, 3, 2, 3, 2]);
            }
            "chanDirect" => {
                assert_eq!(
                    tokens(text, ".Effect."),
                    [
                        "send",
                        "send",
                        "commit",
                        "commit",
                        "commit",
                        "startTimer",
                        "readState",
                        "send",
                        "readState",
                        "readState",
                        "readState"
                    ]
                );
                assert_eq!(
                    numbers(text, "nextToken := "),
                    [3, 3, 3, 3, 3, 3, 2, 3, 3, 3, 4].map(|n| n + k)
                );
            }
            _ => panic!("{name}"),
        },
    );
}
