mod common;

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
    let outputs = common::run("RetainCovAccountChannels", &inputs);
    for (input, output) in inputs.iter().zip(outputs.iter()) {
        assert_eq!(output, "ok", "{input}: {output}");
    }
}
