mod common;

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
    let outputs = common::run("RetainCovUnique2", &inputs);
    for (input, output) in inputs.iter().zip(outputs.iter()) {
        assert_eq!(output, "ok", "{input}: {output}");
    }
}
