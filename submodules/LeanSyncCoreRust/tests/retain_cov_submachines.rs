mod common;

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
    let outputs = common::run("RetainCovSubmachines", &inputs);
    for (input, output) in inputs.iter().zip(outputs.iter()) {
        assert_eq!(output, "ok", "{input}: {output}");
    }
}
