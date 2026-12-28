mod common;
#[path = "common/retained.rs"]
mod retained;
use retained::{numbers, tokens};

#[test]
fn retain_cov_unique2_unshared_vs_retained_match() {
    let inputs = [
        "takePeers:1",
        "countersAdvance:1",
        "countersStarted:1",
        "countersOnVisible:1",
        "countersOnReadAll:1",
        "countersBackOff:1",
        "schedPutBack:1",
        "schedEnqNew:1",
        "schedEnqOld:1",
        "schedAdvance:1",
        "schedFinish:1",
        "schedDefinite:1",
        "schedTimer:1",
        "schedLease:1",
        "chatWAT:1",
        "topicAdv:1",
        "topicWAT:1",
        "outboxAdv:1",
        "outboxStd:1",
        "histReplace:1",
        "refsAdv:1",
        "readAdv:1",
        "onePaceBeforeStart:1",
        "onePaceDropped:1",
        "oneRearm:1",
        "oneFlush:1",
    ];
    retained::check("RetainCovUnique2", &inputs, |name, k, text| match name {
        "takePeers" => assert_eq!(numbers(text, "peer := "), [k + 10, k + 10, k + 20]),
        "countersAdvance" => assert_eq!(tokens(text, ".Stage."), ["committing", "request"]),
        "countersStarted" => {
            assert_eq!(tokens(text, ".Stage."), ["request"; 3]);
            assert_eq!(numbers(text, "token := { n := "), [2, 3, 51]);
        }
        "countersOnVisible" => {
            assert_eq!(tokens(text, ".Effect."), ["startTimer"]);
            assert_eq!(&numbers(text, "peer := ")[..3], &[11, 41, 51]);
        }
        "countersOnReadAll" => {
            assert_eq!(tokens(text, ".Effect."), ["send"]);
            assert_eq!(numbers(text, "nextToken := "), [52]);
        }
        "countersBackOff" => {
            assert_eq!(tokens(text, ".Effect."), ["startTimer", "send"]);
            assert_eq!(numbers(text, "nextToken := "), [53]);
        }
        "schedPutBack" => assert_eq!(numbers(text, "want := "), [100, 21]),
        "schedEnqNew" => assert_eq!(numbers(text, "want := "), [21, 31, 100, 11, 41]),
        "schedEnqOld" => assert_eq!(numbers(text, "want := "), [100, 21, 31, 11, 41]),
        "schedAdvance" => {
            assert_eq!(tokens(text, ".Effect."), ["advanced"]);
            assert_eq!(numbers(text, "token := { n := "), [51, 3]);
        }
        "schedFinish" | "schedDefinite" => {
            let done = name == "schedFinish";
            assert_eq!(tokens(text, ".Effect."), ["ended", "startTimer"]);
            assert_eq!(
                tokens(text, "Sched.Outcome."),
                [if done { "done" } else { "definite" }]
            );
            assert_eq!(
                tokens(text, "cooldown := "),
                [if done { "true" } else { "false" }, "true"]
            );
            assert!(text.ends_with(if done { "} 51] }" } else { "} 101] }" }));
        }
        "schedTimer" | "schedLease" => {
            let fired = name == "schedTimer";
            assert_eq!(
                tokens(text, "expired := "),
                [if fired { "false" } else { "true" }, "true"]
            );
            assert_eq!(text.contains("timer := none"), fired);
            assert!(text.ends_with("effects := #[] }"));
        }
        "chatWAT" | "topicWAT" => {
            assert!(text.ends_with("timer := none, failures := 1 }]"));
            assert_eq!(
                numbers(text, "peer := "),
                [if name == "chatWAT" { k + 100 } else { k + 1 }]
            );
        }
        "topicAdv" | "outboxAdv" | "histReplace" | "refsAdv" | "readAdv" | "outboxStd" => {
            assert_eq!(
                tokens(text, ".Stage."),
                [if name == "outboxStd" {
                    "request"
                } else {
                    "committing"
                }]
            );
            assert_eq!(numbers(text, "nextToken := "), [k + 11]);
            assert_eq!(numbers(text, "token := { n := "), [k + 10]);
        }
        "onePaceBeforeStart" | "oneRearm" => assert_eq!(text, "1/1"),
        "onePaceDropped" => assert_eq!(text, "0/0"),
        "oneFlush" => assert_eq!(text, "0/1"),
        _ => panic!("{name}"),
    });
}
