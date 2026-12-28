mod common;
#[path = "common/retained.rs"]
mod retained;
use retained::{numbers, tokens};

#[test]
fn retain_cov_one_unique_and_shared_match() {
    let inputs = [
        "oneHold:1",
        "oneStep:1",
        "oneTimers:1",
        "oneLaunch:1",
        "oneHold:2",
        "oneStep:2",
        "oneTimers:2",
        "oneLaunch:2",
    ];
    retained::check("RetainCovOne", &inputs, |name, k, text| {
        let parts: Vec<_> = text.split('|').collect();
        let effects = tokens(text, "One.Effect.").join(" ");
        match name {
            "oneHold" => {
                assert_eq!(parts.len(), 12);
                assert_eq!(
                    parts[..8]
                        .iter()
                        .map(|p| p.split_whitespace().next().unwrap())
                        .collect::<Vec<_>>(),
                    [
                        "consumed", "consumed", "consumed", "pass", "pass", "consumed", "consumed",
                        "pass"
                    ]
                );
                assert_eq!(
                    tokens(text, "resumeHold := "),
                    ["true", "false", "true", "true"]
                );
                assert_eq!(effects,"machine machine machine machine machine machine reoffer reoffer reoffer reoffer reoffer reoffer reoffer reoffer refreshHeld released machine machine reoffer");
            }
            "oneStep" => {
                assert_eq!(parts.len(), 9);
                assert_eq!(parts[4], format!("some (One.Head.posted {})", k + 77));
                assert_eq!(
                    tokens(text, "resumeHold := "),
                    ["true", "false", "true", "true", "true", "true", "true", "true"]
                );
                assert_eq!(effects,"more channelResetsEnded more more more more more more more chainStarted machine");
            }
            "oneTimers" => {
                assert_eq!(parts.len(), 8);
                let original = [k + 200, k + 500, k + 400, k + 600];
                for (part, deadline) in parts.iter().zip([1150, 2150, 2250, 550]) {
                    assert_eq!(
                        numbers(part, "due := "),
                        [original.as_slice(), &[k + deadline]].concat()
                    );
                }
                assert_eq!(
                    numbers(parts[4], "due := "),
                    [200, 500, 400, 600, 1150, 30150, 5250, 550, 320, 450].map(|n| k + n)
                );
                assert_eq!(numbers(parts[6], "due := "), [k + 200]);
                assert_eq!(parts[7], format!("some {}", k + 100));
                assert_eq!(effects, "machine machine more more wake");
            }
            "oneLaunch" => {
                assert_eq!(parts.len(), 14);
                assert_eq!(parts[..3], ["1/1/3", "2/1/6", "1/2/3"]);
                assert_eq!(numbers(parts[13], "generation := "), [k + 1]);
                assert_eq!(effects,"machine machine machine machine machine reoffer reoffer reoffer reoffer reoffer reoffer reoffer reoffer refreshHeld released chainStarted machine machine refreshHeld machine machine chainEnded readFirstPage channelResetsEnded machine");
            }
            _ => panic!("{name}"),
        }
    });
}
