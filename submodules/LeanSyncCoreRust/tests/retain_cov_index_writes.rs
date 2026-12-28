mod common;

#[test]
fn retain_cov_index_writes_unique_and_shared_match() {
    let inputs = [
        "otherSpaces:1",
        "r2:1",
        "threadOccurrences:1",
        "inOrderHoles:1",
        "decideRandom:1",
        "decideInOrder:1",
        "decideUpper:1",
        "decideFill:1",
        "decideClear:1",
        "decideRetag:1",
        "decideSentInPlace:1",
        "writesFill:1",
        "writesHost:1",
        "writesPrev:1",
        "smoke:1",
        "otherSpaces:2",
        "decideFill:2",
        "decideClear:2",
        "writesFill:2",
        "writesHost:2",
    ];
    let outputs = common::run("RetainCovIndexWrites", &inputs);
    for (input, output) in inputs.iter().zip(outputs.iter()) {
        assert_eq!(output, "ok", "{input}: {output}");
    }
}
