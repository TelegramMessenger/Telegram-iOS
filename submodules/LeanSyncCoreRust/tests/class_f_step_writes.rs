mod common;

fn check(cases: &[(&str, &str)]) {
    let inputs: Vec<_> = cases.iter().map(|case| case.0).collect();
    let actual = common::run("ClassFStepWrites", &inputs);
    for ((input, expected), observed) in cases.iter().zip(actual) {
        assert_eq!(observed, *expected, "{input}");
    }
}

#[test]
fn index_retag_shared_and_fill_exclusive() {
    check(&[
        ("retag-shared:5", "add(0.6.0,8,14);add(0.7.0,8,14)|joined=2"),
        (
            "fill-excl:main:5",
            "anchor(10);stored(15);stored(7);add(0.0.0,11,6);add(6.0.0,11,6);add(6.1.0,11,6);add(0.1.0,11,6);anchor(15)",
        ),
        (
            "fill-excl:thread:5",
            "anchor(10);stored(15);stored(7);add(0.0.0,11,14);add(6.1.0,11,14);add(0.1.0,11,14);addIn(6.0.0,11,6)",
        ),
    ]);
}

#[test]
fn writes_rehole_outcome_shared_reset_calls_repr_and_topic_reset_shared() {
    let rc = "{ holes := #[SyncCore.Writes.Call.setAnchor 6, SyncCore.Writes.Call.setAnchor 7, SyncCore.Writes.Call.setAnchor 8], tops := #[], tail := #[], anchor := #[], close := #[] }";
    let expected_rc = format!("{rc}||{rc}|h=3");
    check(&[
        ("rehole-excl:5", "hole(0.0.0,7,12);hole(0.0.0,26,35);hole(0.0.0,17,17)"),
        ("outcome-shared:stale:5", "stale:anchor(10);raise(14)|orig=2"),
        ("outcome-shared:applied:5", "applied:anchor(10);raise(14)|orig=2"),
        ("resetcalls-repr:5", &expected_rc),
        (
            "topicreset-shared:5",
            "hole(12.0.0,9,2147483646);hole(12.6.0,9,2147483646);hole(12.7.0,9,2147483646);hole(12.8.0,9,2147483646)|tags=3",
        ),
    ]);
}
