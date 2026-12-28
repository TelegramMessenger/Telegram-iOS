mod common;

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
    let outputs = common::run("RetainCovCountersSched", &inputs);
    for (input, output) in inputs.iter().zip(outputs.iter()) {
        assert_eq!(output, "ok", "{input}: {output}");
    }
}
