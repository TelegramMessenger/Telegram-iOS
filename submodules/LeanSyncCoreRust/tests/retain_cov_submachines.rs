mod common;
#[path = "common/retained.rs"]
mod retained;
use retained::{numbers, tokens};

#[test]
fn retain_cov_submachines_unique_and_shared_match() {
    let inputs = [
        "chatList:1",
        "refs:1",
        "readState:1",
        "history:1",
        "topicList:1",
        "outbox:1",
        "priority:1",
        "refresh:1",
        "chatList:2",
        "refs:2",
        "readState:2",
        "history:2",
        "priority:2",
        "refresh:2",
    ];
    retained::check("RetainCovSubmachines", &inputs, |name, k, text| {
        let effects = match name {
            "chatList" => "cancel startTimer send cancel send",
            "refs" | "topicList" | "outbox" => "cancel startTimer",
            "readState" => "cancel startTimer send",
            "history" => "cancel startTimer send send send send",
            "priority" => "status release status hold startTimer status release release status hold startTimer release",
            "refresh" => "startTimer startTimer send startTimer send startTimer send startTimer",
            _ => panic!("{name}"),
        };
        assert_eq!(tokens(text, ".Effect.").join(" "), effects);
        match name {
            "priority" => assert_eq!(numbers(text, "capMillis := "), vec![1000 + k; 7]),
            "topicList" => assert_eq!(numbers(text, "nextToken := "), [k + 21; 2]),
            "outbox" => assert_eq!(numbers(text, "nextToken := "), [k + 21; 3]),
            "history" => assert_eq!(
                numbers(text, "nextToken := "),
                [21, 21, 21, 23, 20].map(|n| n + k)
            ),
            "refresh" => assert_eq!(numbers(text, "nextToken := "), [k + 11, k + 11, k + 10]),
            _ => assert_eq!(
                numbers(text, "nextToken := "),
                [k + 21, k + 21, k + 21, k + 20]
            ),
        }
    });
}
