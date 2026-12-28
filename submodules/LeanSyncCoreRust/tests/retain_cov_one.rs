mod common;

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
    let outputs = common::run("RetainCovOne", &inputs);
    for (input, output) in inputs.iter().zip(outputs.iter()) {
        assert_eq!(output, "ok", "{input}: {output}");
    }
}
