mod common;

#[test]
fn retain_cov_unique_unshared_vs_retained_match() {
    let inputs = [
        "spannedOf:1",
        "groupPtsSpans:1",
        "groupContainers:1",
        "chanOnStateRead:1",
        "chanOnAnswer:1",
        "chanOnCommitted:1",
        "chanOnTimerFired:1",
        "refsWantMerge:1",
        "refsWantMergeGt:1",
        "refsStarted:1",
        "readWantMerge:1",
        "readWantMergeGt:1",
        "readToPush:1",
        "chatOnUnwanted:1",
        "holdHistWant:1",
        "holdHistUnwant:1",
        "holdReadVal:1",
        "holdRefsWant:1",
        "holdRefsDrop:1",
        "holdOutAdd:1",
        "holdOutRem:1",
        "oneGlueEffects:1",
        "oneFireResume:1",
        "oneHead:1",
        "oneWithWake:1",
        "onePace:1",
        "histAroundRange:1",
        "histAroundRangeMiss:1",
        "histClosedBy:1",
    ];
    let outputs = common::run("RetainCovUnique", &inputs);
    for (input, output) in inputs.iter().zip(outputs.iter()) {
        assert_eq!(output, "ok", "{input}: {output}");
    }
}
