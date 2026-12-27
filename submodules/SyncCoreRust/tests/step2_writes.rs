mod common;

fn check(cases: &[(&str, &str)]) {
    let inputs: Vec<&str> = cases.iter().map(|case| case.0).collect();
    let observed = common::run("Step2Writes", &inputs);
    for ((input, expected), actual) in cases.iter().zip(&observed) {
        assert_eq!(actual, expected, "{input}");
    }
}

#[test]
fn step2_index_calls_observe_derived_behavior() {
    check(&[
        ("L1Call|zero", "SyncCore.Writes.L1Call.storeUpper []"),
        (
            "L1Call|repr|upper 3,9|0",
            "SyncCore.Writes.L1Call.storeUpper [3, 9]",
        ),
        (
            "L1Call|repr|hole 3.7.12 4 9|0",
            "SyncCore.Writes.L1Call.addHole { thread := 3, tag := 7, custom := 12 } 4 9",
        ),
        (
            "L1Call|repr|all 2 6|0",
            "SyncCore.Writes.L1Call.addHoleEverywhere 2 6",
        ),
        (
            "L1Call|repr|anchor 17|0",
            "SyncCore.Writes.L1Call.setAnchor 17",
        ),
        (
            "L1Call|repr|store 1.0.0 5,8 4:9|0",
            "SyncCore.Writes.L1Call.storeFill { thread := 1, tag := 0, custom := 0 } [5, 8] (4, 9)",
        ),
        (
            "L1Call|repr|delete 7,8|0",
            "SyncCore.Writes.L1Call.deleteIds [7, 8]",
        ),
        (
            "L1Call|repr|unverified 6|0",
            "SyncCore.Writes.L1Call.markUnverified [6]",
        ),
        (
            "L1Call|repr|close 0.7.0 2 5|0",
            "SyncCore.Writes.L1Call.closeRange { thread := 0, tag := 7, custom := 0 } 2 5",
        ),
        (
            "L1Call|repr|mark 3 1:4,6:9 11|0",
            "SyncCore.Writes.L1Call.raiseMark 3 [(1, 4), (6, 9)] 11",
        ),
        (
            "L1Call|repr|random 12,1|0",
            "SyncCore.Writes.L1Call.storeRandom [12, 1]",
        ),
        (
            "L1Call|repr|received 15|0",
            "SyncCore.Writes.L1Call.deleteAsReceived [15]",
        ),
        ("L1Call|repr|drop|0", "SyncCore.Writes.L1Call.dropAnchor"),
        (
            "L1Call|repr|invalidate|0",
            "SyncCore.Writes.L1Call.markUnverifiedAll",
        ),
        ("L1Call|eq|upper 3,9|upper 3,9", "11111"),
        ("L1Call|eq|hole 3.7.12 4 9|hole 3.7.12 4 9", "11111"),
        ("L1Call|eq|all 2 6|all 2 6", "11111"),
        ("L1Call|eq|anchor 17|anchor 17", "11111"),
        ("L1Call|eq|store 1.0.0 5,8 4:9|store 1.0.0 5,8 4:9", "11111"),
        ("L1Call|eq|delete 7,8|delete 7,8", "11111"),
        ("L1Call|eq|unverified 6|unverified 6", "11111"),
        ("L1Call|eq|close 0.7.0 2 5|close 0.7.0 2 5", "11111"),
        ("L1Call|eq|mark 3 1:4,6:9 11|mark 3 1:4,6:9 11", "11111"),
        ("L1Call|eq|random 12,1|random 12,1", "11111"),
        ("L1Call|eq|received 15|received 15", "11111"),
        ("L1Call|eq|drop|drop", "11111"),
        ("L1Call|eq|invalidate|invalidate", "11111"),
        ("L1Call|eq|upper 3,9|hole 3.7.12 4 9", "00100"),
        ("L1Call|eq|hole 3.7.12 4 9|all 2 6", "00100"),
        ("L1Call|eq|all 2 6|anchor 17", "00100"),
        ("L1Call|eq|anchor 17|store 1.0.0 5,8 4:9", "00100"),
        ("L1Call|eq|store 1.0.0 5,8 4:9|delete 7,8", "00100"),
        ("L1Call|eq|delete 7,8|unverified 6", "00100"),
        ("L1Call|eq|unverified 6|close 0.7.0 2 5", "00100"),
        ("L1Call|eq|close 0.7.0 2 5|mark 3 1:4,6:9 11", "00100"),
        ("L1Call|eq|mark 3 1:4,6:9 11|random 12,1", "00100"),
        ("L1Call|eq|random 12,1|received 15", "00100"),
        ("L1Call|eq|received 15|drop", "00100"),
        ("L1Call|eq|drop|invalidate", "00100"),
        ("L1Call|eq|invalidate|upper 3,9", "00100"),
        ("L1Call|eq|upper 3,9|upper 3,8", "00100"),
        ("L1Call|eq|upper 3,9|upper 3", "00100"),
        ("L1Call|eq|hole 3.7.12 4 9|hole 3.7.13 4 9", "00100"),
        ("L1Call|eq|hole 3.7.12 4 9|hole 3.7.12 5 9", "00100"),
        ("L1Call|eq|hole 3.7.12 4 9|hole 3.7.12 4 8", "00100"),
        ("L1Call|eq|all 2 6|all 1 6", "00100"),
        ("L1Call|eq|all 2 6|all 2 7", "00100"),
        ("L1Call|eq|anchor 17|anchor 16", "00100"),
        ("L1Call|eq|store 1.0.0 5,8 4:9|store 2.0.0 5,8 4:9", "00100"),
        ("L1Call|eq|store 1.0.0 5,8 4:9|store 1.1.0 5,8 4:9", "00100"),
        ("L1Call|eq|store 1.0.0 5,8 4:9|store 1.0.0 5 4:9", "00100"),
        ("L1Call|eq|store 1.0.0 5,8 4:9|store 1.0.0 5,8 3:9", "00100"),
        ("L1Call|eq|store 1.0.0 5,8 4:9|store 1.0.0 5,8 4:8", "00100"),
        ("L1Call|eq|delete 7,8|delete 7", "00100"),
        ("L1Call|eq|unverified 6|unverified -", "00100"),
        ("L1Call|eq|close 0.7.0 2 5|close 0.7.1 2 5", "00100"),
        ("L1Call|eq|close 0.7.0 2 5|close 0.7.0 3 5", "00100"),
        ("L1Call|eq|close 0.7.0 2 5|close 0.7.0 2 4", "00100"),
        ("L1Call|eq|mark 3 1:4,6:9 11|mark 4 1:4,6:9 11", "00100"),
        ("L1Call|eq|mark 3 1:4,6:9 11|mark 3 1:4,6:8 11", "00100"),
        ("L1Call|eq|mark 3 1:4,6:9 11|mark 3 1:4 11", "00100"),
        ("L1Call|eq|mark 3 1:4,6:9 11|mark 3 1:4,6:9 12", "00100"),
        ("L1Call|eq|random 12,1|random 1,12", "00100"),
        ("L1Call|eq|received 15|received -", "00100"),
        ("L1Call|tag|v|upper 3,9", "0 storeUpper [3, 9]"),
        ("L1Call|tag|l|upper 3,9", "0 storeUpper [3, 9]"),
        (
            "L1Call|tag|v|hole 3.7.12 4 9",
            "1 addHole { thread := 3, tag := 7, custom := 12 } 4 9",
        ),
        (
            "L1Call|tag|l|hole 3.7.12 4 9",
            "1 addHole { thread := 3, tag := 7, custom := 12 } 4 9",
        ),
        ("L1Call|tag|v|all 2 6", "2 addHoleEverywhere 2 6"),
        ("L1Call|tag|l|all 2 6", "2 addHoleEverywhere 2 6"),
        ("L1Call|tag|v|anchor 17", "3 setAnchor 17"),
        ("L1Call|tag|l|anchor 17", "3 setAnchor 17"),
        (
            "L1Call|tag|v|store 1.0.0 5,8 4:9",
            "4 storeFill { thread := 1, tag := 0, custom := 0 } [5, 8] (4, 9)",
        ),
        (
            "L1Call|tag|l|store 1.0.0 5,8 4:9",
            "4 storeFill { thread := 1, tag := 0, custom := 0 } [5, 8] (4, 9)",
        ),
        ("L1Call|tag|v|delete 7,8", "5 deleteIds [7, 8]"),
        ("L1Call|tag|l|delete 7,8", "5 deleteIds [7, 8]"),
        ("L1Call|tag|v|unverified 6", "6 markUnverified [6]"),
        ("L1Call|tag|l|unverified 6", "6 markUnverified [6]"),
        (
            "L1Call|tag|v|close 0.7.0 2 5",
            "7 closeRange { thread := 0, tag := 7, custom := 0 } 2 5",
        ),
        (
            "L1Call|tag|l|close 0.7.0 2 5",
            "7 closeRange { thread := 0, tag := 7, custom := 0 } 2 5",
        ),
        (
            "L1Call|tag|v|mark 3 1:4,6:9 11",
            "8 raiseMark 3 [(1, 4), (6, 9)] 11",
        ),
        (
            "L1Call|tag|l|mark 3 1:4,6:9 11",
            "8 raiseMark 3 [(1, 4), (6, 9)] 11",
        ),
        ("L1Call|tag|v|random 12,1", "9 storeRandom [12, 1]"),
        ("L1Call|tag|l|random 12,1", "9 storeRandom [12, 1]"),
        ("L1Call|tag|v|received 15", "10 deleteAsReceived [15]"),
        ("L1Call|tag|l|received 15", "10 deleteAsReceived [15]"),
        ("L1Call|tag|v|drop", "11 dropAnchor"),
        ("L1Call|tag|l|drop", "11 dropAnchor"),
        ("L1Call|tag|v|invalidate", "12 markUnverifiedAll"),
        ("L1Call|tag|l|invalidate", "12 markUnverifiedAll"),
    ]);
}

#[test]
fn step2_host_calls_observe_derived_behavior() {
    check(&[
        ("Call|zero", "SyncCore.Writes.Call.storeUpper []"),
        ("Call|repr|upper 3,9|0", "SyncCore.Writes.Call.storeUpper [3, 9]"),
        ("Call|repr|hole 3.7.12 4 9|0", "SyncCore.Writes.Call.addHole { thread := 3, tag := 7, custom := 12 } 4 9"),
        ("Call|repr|all 2 6|0", "SyncCore.Writes.Call.addHoleEverywhere 2 6"),
        ("Call|repr|anchor 17|0", "SyncCore.Writes.Call.setAnchor 17"),
        ("Call|repr|store 1.0.0 5,8 4:9|0", "SyncCore.Writes.Call.storeFill { thread := 1, tag := 0, custom := 0 } [5, 8] { lo := 4, hi := 9 }"),
        ("Call|repr|delete 7,8|0", "SyncCore.Writes.Call.deleteIds [7, 8]"),
        ("Call|repr|unverified 6|0", "SyncCore.Writes.Call.markUnverified [6]"),
        ("Call|repr|close 0.7.0 2 5|0", "SyncCore.Writes.Call.closeRange { thread := 0, tag := 7, custom := 0 } 2 5"),
        ("Call|repr|mark 3 1:4,6:9 11|0", "SyncCore.Writes.Call.raiseMark 3 [{ lo := 1, hi := 4 }, { lo := 6, hi := 9 }] 11"),
        ("Call|repr|random 12,1|0", "SyncCore.Writes.Call.storeRandom [12, 1]"),
        ("Call|repr|received 15|0", "SyncCore.Writes.Call.deleteAsReceived [15]"),
        ("Call|repr|drop|0", "SyncCore.Writes.Call.dropAnchor"),
        ("Call|repr|invalidate|0", "SyncCore.Writes.Call.markUnverifiedAll"),
        ("Call|eq|upper 3,9|upper 3,9", "11111"),
        ("Call|eq|hole 3.7.12 4 9|hole 3.7.12 4 9", "11111"),
        ("Call|eq|all 2 6|all 2 6", "11111"),
        ("Call|eq|anchor 17|anchor 17", "11111"),
        ("Call|eq|store 1.0.0 5,8 4:9|store 1.0.0 5,8 4:9", "11111"),
        ("Call|eq|delete 7,8|delete 7,8", "11111"),
        ("Call|eq|unverified 6|unverified 6", "11111"),
        ("Call|eq|close 0.7.0 2 5|close 0.7.0 2 5", "11111"),
        ("Call|eq|mark 3 1:4,6:9 11|mark 3 1:4,6:9 11", "11111"),
        ("Call|eq|random 12,1|random 12,1", "11111"),
        ("Call|eq|received 15|received 15", "11111"),
        ("Call|eq|drop|drop", "11111"),
        ("Call|eq|invalidate|invalidate", "11111"),
        ("Call|eq|upper 3,9|hole 3.7.12 4 9", "00100"),
        ("Call|eq|hole 3.7.12 4 9|all 2 6", "00100"),
        ("Call|eq|all 2 6|anchor 17", "00100"),
        ("Call|eq|anchor 17|store 1.0.0 5,8 4:9", "00100"),
        ("Call|eq|store 1.0.0 5,8 4:9|delete 7,8", "00100"),
        ("Call|eq|delete 7,8|unverified 6", "00100"),
        ("Call|eq|unverified 6|close 0.7.0 2 5", "00100"),
        ("Call|eq|close 0.7.0 2 5|mark 3 1:4,6:9 11", "00100"),
        ("Call|eq|mark 3 1:4,6:9 11|random 12,1", "00100"),
        ("Call|eq|random 12,1|received 15", "00100"),
        ("Call|eq|received 15|drop", "00100"),
        ("Call|eq|drop|invalidate", "00100"),
        ("Call|eq|invalidate|upper 3,9", "00100"),
        ("Call|eq|upper 3,9|upper 3,8", "00100"),
        ("Call|eq|upper 3,9|upper 3", "00100"),
        ("Call|eq|hole 3.7.12 4 9|hole 3.7.13 4 9", "00100"),
        ("Call|eq|hole 3.7.12 4 9|hole 3.7.12 5 9", "00100"),
        ("Call|eq|hole 3.7.12 4 9|hole 3.7.12 4 8", "00100"),
        ("Call|eq|all 2 6|all 1 6", "00100"),
        ("Call|eq|all 2 6|all 2 7", "00100"),
        ("Call|eq|anchor 17|anchor 16", "00100"),
        ("Call|eq|store 1.0.0 5,8 4:9|store 2.0.0 5,8 4:9", "00100"),
        ("Call|eq|store 1.0.0 5,8 4:9|store 1.1.0 5,8 4:9", "00100"),
        ("Call|eq|store 1.0.0 5,8 4:9|store 1.0.0 5 4:9", "00100"),
        ("Call|eq|store 1.0.0 5,8 4:9|store 1.0.0 5,8 3:9", "00100"),
        ("Call|eq|store 1.0.0 5,8 4:9|store 1.0.0 5,8 4:8", "00100"),
        ("Call|eq|delete 7,8|delete 7", "00100"),
        ("Call|eq|unverified 6|unverified -", "00100"),
        ("Call|eq|close 0.7.0 2 5|close 0.7.1 2 5", "00100"),
        ("Call|eq|close 0.7.0 2 5|close 0.7.0 3 5", "00100"),
        ("Call|eq|close 0.7.0 2 5|close 0.7.0 2 4", "00100"),
        ("Call|eq|mark 3 1:4,6:9 11|mark 4 1:4,6:9 11", "00100"),
        ("Call|eq|mark 3 1:4,6:9 11|mark 3 1:4,6:8 11", "00100"),
        ("Call|eq|mark 3 1:4,6:9 11|mark 3 1:4 11", "00100"),
        ("Call|eq|mark 3 1:4,6:9 11|mark 3 1:4,6:9 12", "00100"),
        ("Call|eq|random 12,1|random 1,12", "00100"),
        ("Call|eq|received 15|received -", "00100"),
        ("Call|tag|v|upper 3,9", "0 storeUpper [3, 9]"),
        ("Call|tag|l|upper 3,9", "0 storeUpper [3, 9]"),
        ("Call|tag|v|hole 3.7.12 4 9", "1 addHole { thread := 3, tag := 7, custom := 12 } 4 9"),
        ("Call|tag|l|hole 3.7.12 4 9", "1 addHole { thread := 3, tag := 7, custom := 12 } 4 9"),
        ("Call|tag|v|all 2 6", "2 addHoleEverywhere 2 6"),
        ("Call|tag|l|all 2 6", "2 addHoleEverywhere 2 6"),
        ("Call|tag|v|anchor 17", "3 setAnchor 17"),
        ("Call|tag|l|anchor 17", "3 setAnchor 17"),
        ("Call|tag|v|store 1.0.0 5,8 4:9", "4 storeFill { thread := 1, tag := 0, custom := 0 } [5, 8] { lo := 4, hi := 9 }"),
        ("Call|tag|l|store 1.0.0 5,8 4:9", "4 storeFill { thread := 1, tag := 0, custom := 0 } [5, 8] { lo := 4, hi := 9 }"),
        ("Call|tag|v|delete 7,8", "5 deleteIds [7, 8]"),
        ("Call|tag|l|delete 7,8", "5 deleteIds [7, 8]"),
        ("Call|tag|v|unverified 6", "6 markUnverified [6]"),
        ("Call|tag|l|unverified 6", "6 markUnverified [6]"),
        ("Call|tag|v|close 0.7.0 2 5", "7 closeRange { thread := 0, tag := 7, custom := 0 } 2 5"),
        ("Call|tag|l|close 0.7.0 2 5", "7 closeRange { thread := 0, tag := 7, custom := 0 } 2 5"),
        ("Call|tag|v|mark 3 1:4,6:9 11", "8 raiseMark 3 [{ lo := 1, hi := 4 }, { lo := 6, hi := 9 }] 11"),
        ("Call|tag|l|mark 3 1:4,6:9 11", "8 raiseMark 3 [{ lo := 1, hi := 4 }, { lo := 6, hi := 9 }] 11"),
        ("Call|tag|v|random 12,1", "9 storeRandom [12, 1]"),
        ("Call|tag|l|random 12,1", "9 storeRandom [12, 1]"),
        ("Call|tag|v|received 15", "10 deleteAsReceived [15]"),
        ("Call|tag|l|received 15", "10 deleteAsReceived [15]"),
        ("Call|tag|v|drop", "11 dropAnchor"),
        ("Call|tag|l|drop", "11 dropAnchor"),
        ("Call|tag|v|invalidate", "12 markUnverifiedAll"),
        ("Call|tag|l|invalidate", "12 markUnverifiedAll"),
    ]);
}

#[test]
fn step2_index_write_steps_observe_derived_behavior() {
    check(&[
        ("WriteStep|zero", "SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper [])"),
        ("WriteStep|repr|call anchor 4|0", "SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.setAnchor 4)"),
        ("WriteStep|repr|fill 3.0.0 8,9 2:9 5 1|0", "SyncCore.Writes.WriteStep.closeFill { thread := 3, tag := 0, custom := 0 } [8, 9] (2, 9) 5 true"),
        ("WriteStep|repr|raise 21|0", "SyncCore.Writes.WriteStep.raiseOverMainHoles 21"),
        ("WriteStep|eq|call anchor 4|call anchor 4", "11111"),
        ("WriteStep|eq|fill 3.0.0 8,9 2:9 5 1|fill 3.0.0 8,9 2:9 5 1", "11111"),
        ("WriteStep|eq|raise 21|raise 21", "11111"),
        ("WriteStep|eq|call anchor 4|fill 3.0.0 8,9 2:9 5 1", "00100"),
        ("WriteStep|eq|fill 3.0.0 8,9 2:9 5 1|raise 21", "00100"),
        ("WriteStep|eq|raise 21|call anchor 4", "00100"),
        ("WriteStep|eq|call anchor 4|call anchor 5", "00100"),
        ("WriteStep|eq|fill 3.0.0 8,9 2:9 5 1|fill 4.0.0 8,9 2:9 5 1", "00100"),
        ("WriteStep|eq|fill 3.0.0 8,9 2:9 5 1|fill 3.0.0 8 2:9 5 1", "00100"),
        ("WriteStep|eq|fill 3.0.0 8,9 2:9 5 1|fill 3.0.0 8,9 1:9 5 1", "00100"),
        ("WriteStep|eq|fill 3.0.0 8,9 2:9 5 1|fill 3.0.0 8,9 2:9 6 1", "00100"),
        ("WriteStep|eq|fill 3.0.0 8,9 2:9 5 1|fill 3.0.0 8,9 2:9 5 0", "00100"),
        ("WriteStep|eq|raise 21|raise 20", "00100"),
        ("WriteStep|tag|v|call anchor 4", "0 call SyncCore.Writes.L1Call.setAnchor 4"),
        ("WriteStep|tag|l|call anchor 4", "0 call SyncCore.Writes.L1Call.setAnchor 4"),
        ("WriteStep|tag|v|fill 3.0.0 8,9 2:9 5 1", "1 closeFill { thread := 3, tag := 0, custom := 0 } [8, 9] (2, 9) 5 true"),
        ("WriteStep|tag|l|fill 3.0.0 8,9 2:9 5 1", "1 closeFill { thread := 3, tag := 0, custom := 0 } [8, 9] (2, 9) 5 true"),
        ("WriteStep|tag|v|raise 21", "2 raiseOverMainHoles 21"),
        ("WriteStep|tag|l|raise 21", "2 raiseOverMainHoles 21"),
    ]);
}

#[test]
fn step2_host_write_steps_observe_derived_behavior() {
    check(&[
        ("Step|zero", "SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper [])"),
        ("Step|repr|call anchor 4|0", "SyncCore.Writes.Step.call (SyncCore.Writes.Call.setAnchor 4)"),
        ("Step|repr|fill 3.0.0 8,9 2:9 5 1|0", "SyncCore.Writes.Step.closeFill { thread := 3, tag := 0, custom := 0 } [8, 9] { lo := 2, hi := 9 } 5 true"),
        ("Step|repr|raise 21|0", "SyncCore.Writes.Step.raiseOverMainHoles 21"),
        ("Step|eq|call anchor 4|call anchor 4", "11111"),
        ("Step|eq|fill 3.0.0 8,9 2:9 5 1|fill 3.0.0 8,9 2:9 5 1", "11111"),
        ("Step|eq|raise 21|raise 21", "11111"),
        ("Step|eq|call anchor 4|fill 3.0.0 8,9 2:9 5 1", "00100"),
        ("Step|eq|fill 3.0.0 8,9 2:9 5 1|raise 21", "00100"),
        ("Step|eq|raise 21|call anchor 4", "00100"),
        ("Step|eq|call anchor 4|call anchor 5", "00100"),
        ("Step|eq|fill 3.0.0 8,9 2:9 5 1|fill 4.0.0 8,9 2:9 5 1", "00100"),
        ("Step|eq|fill 3.0.0 8,9 2:9 5 1|fill 3.0.0 8 2:9 5 1", "00100"),
        ("Step|eq|fill 3.0.0 8,9 2:9 5 1|fill 3.0.0 8,9 1:9 5 1", "00100"),
        ("Step|eq|fill 3.0.0 8,9 2:9 5 1|fill 3.0.0 8,9 2:9 6 1", "00100"),
        ("Step|eq|fill 3.0.0 8,9 2:9 5 1|fill 3.0.0 8,9 2:9 5 0", "00100"),
        ("Step|eq|raise 21|raise 20", "00100"),
        ("Step|tag|v|call anchor 4", "0 call SyncCore.Writes.Call.setAnchor 4"),
        ("Step|tag|l|call anchor 4", "0 call SyncCore.Writes.Call.setAnchor 4"),
        ("Step|tag|v|fill 3.0.0 8,9 2:9 5 1", "1 closeFill { thread := 3, tag := 0, custom := 0 } [8, 9] { lo := 2, hi := 9 } 5 true"),
        ("Step|tag|l|fill 3.0.0 8,9 2:9 5 1", "1 closeFill { thread := 3, tag := 0, custom := 0 } [8, 9] { lo := 2, hi := 9 } 5 true"),
        ("Step|tag|v|raise 21", "2 raiseOverMainHoles 21"),
        ("Step|tag|l|raise 21", "2 raiseOverMainHoles 21"),
    ]);
}

#[test]
fn step2_fill_outcomes_observe_derived_behavior() {
    check(&[
        ("FillOutcome|zero", "SyncCore.Writes.FillOutcome.guarded"),
        ("FillOutcome|repr|guarded|0", "SyncCore.Writes.FillOutcome.guarded"),
        ("FillOutcome|repr|raced|0", "SyncCore.Writes.FillOutcome.raced"),
        ("FillOutcome|repr|stale;raise 3|0", "SyncCore.Writes.FillOutcome.stale [SyncCore.Writes.WriteStep.raiseOverMainHoles 3]"),
        ("FillOutcome|repr|applied;call drop;raise 4|0", "SyncCore.Writes.FillOutcome.applied [SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor), SyncCore.Writes.WriteStep.raiseOverMainHoles 4]"),
        ("FillOutcome|eq|guarded|guarded", "11111"),
        ("FillOutcome|eq|raced|raced", "11111"),
        ("FillOutcome|eq|stale;raise 3|stale;raise 3", "11111"),
        ("FillOutcome|eq|applied;call drop;raise 4|applied;call drop;raise 4", "11111"),
        ("FillOutcome|eq|guarded|raced", "00100"),
        ("FillOutcome|eq|raced|stale;raise 3", "00100"),
        ("FillOutcome|eq|stale;raise 3|applied;call drop;raise 4", "00100"),
        ("FillOutcome|eq|applied;call drop;raise 4|guarded", "00100"),
        ("FillOutcome|eq|stale;raise 3|stale;raise 4", "00100"),
        ("FillOutcome|eq|stale;raise 3|stale", "00100"),
        ("FillOutcome|eq|applied;call drop;raise 4|applied;call drop", "00100"),
        ("FillOutcome|eq|stale;raise 3|applied;raise 3", "00100"),
        ("FillOutcome|tag|v|guarded", "0 guarded"),
        ("FillOutcome|tag|l|guarded", "0 guarded"),
        ("FillOutcome|tag|v|raced", "1 raced"),
        ("FillOutcome|tag|l|raced", "1 raced"),
        ("FillOutcome|tag|v|stale;raise 3", "2 stale [SyncCore.Writes.WriteStep.raiseOverMainHoles 3]"),
        ("FillOutcome|tag|l|stale;raise 3", "2 stale [SyncCore.Writes.WriteStep.raiseOverMainHoles 3]"),
        ("FillOutcome|tag|v|applied;call drop;raise 4", "3 applied [SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor), SyncCore.Writes.WriteStep.raiseOverMainHoles 4]"),
        ("FillOutcome|tag|l|applied;call drop;raise 4", "3 applied [SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor), SyncCore.Writes.WriteStep.raiseOverMainHoles 4]"),
    ]);
}

#[test]
fn step2_host_outcomes_observe_derived_behavior() {
    check(&[
        ("Outcome|zero", "SyncCore.Writes.Outcome.guarded"),
        ("Outcome|repr|guarded|0", "SyncCore.Writes.Outcome.guarded"),
        ("Outcome|repr|raced|0", "SyncCore.Writes.Outcome.raced"),
        ("Outcome|repr|stale;raise 3|0", "SyncCore.Writes.Outcome.stale [SyncCore.Writes.Step.raiseOverMainHoles 3]"),
        ("Outcome|repr|applied;call drop;raise 4|0", "SyncCore.Writes.Outcome.applied [SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor), SyncCore.Writes.Step.raiseOverMainHoles 4]"),
        ("Outcome|eq|guarded|guarded", "11111"),
        ("Outcome|eq|raced|raced", "11111"),
        ("Outcome|eq|stale;raise 3|stale;raise 3", "11111"),
        ("Outcome|eq|applied;call drop;raise 4|applied;call drop;raise 4", "11111"),
        ("Outcome|eq|guarded|raced", "00100"),
        ("Outcome|eq|raced|stale;raise 3", "00100"),
        ("Outcome|eq|stale;raise 3|applied;call drop;raise 4", "00100"),
        ("Outcome|eq|applied;call drop;raise 4|guarded", "00100"),
        ("Outcome|eq|stale;raise 3|stale;raise 4", "00100"),
        ("Outcome|eq|stale;raise 3|stale", "00100"),
        ("Outcome|eq|applied;call drop;raise 4|applied;call drop", "00100"),
        ("Outcome|eq|stale;raise 3|applied;raise 3", "00100"),
        ("Outcome|tag|v|guarded", "0 guarded"),
        ("Outcome|tag|l|guarded", "0 guarded"),
        ("Outcome|tag|v|raced", "1 raced"),
        ("Outcome|tag|l|raced", "1 raced"),
        ("Outcome|tag|v|stale;raise 3", "2 stale [SyncCore.Writes.Step.raiseOverMainHoles 3]"),
        ("Outcome|tag|l|stale;raise 3", "2 stale [SyncCore.Writes.Step.raiseOverMainHoles 3]"),
        ("Outcome|tag|v|applied;call drop;raise 4", "3 applied [SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor), SyncCore.Writes.Step.raiseOverMainHoles 4]"),
        ("Outcome|tag|l|applied;call drop;raise 4", "3 applied [SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor), SyncCore.Writes.Step.raiseOverMainHoles 4]"),
    ]);
}

#[test]
fn step2_reset_arguments_observe_derived_behavior() {
    check(&[
        ("ResetArgs|zero", "SyncCore.Writes.ResetArgs.unlisted false"),
        (
            "ResetArgs|repr|unlisted 1|0",
            "SyncCore.Writes.ResetArgs.unlisted true",
        ),
        (
            "ResetArgs|repr|chat 9 9,7 0|0",
            "SyncCore.Writes.ResetArgs.chat 9 [9, 7] false",
        ),
        (
            "ResetArgs|repr|past 9 9|0",
            "SyncCore.Writes.ResetArgs.channelPast 9 [9]",
        ),
        (
            "ResetArgs|repr|at 8 -|0",
            "SyncCore.Writes.ResetArgs.channelAt 8 []",
        ),
        (
            "ResetArgs|repr|moved 7 7,3 1 0|0",
            "SyncCore.Writes.ResetArgs.channelMoved 7 [7, 3] true false",
        ),
        (
            "ResetArgs|repr|noTop|0",
            "SyncCore.Writes.ResetArgs.channelNoTop",
        ),
        ("ResetArgs|eq|unlisted 1|unlisted 1", "11111"),
        ("ResetArgs|eq|chat 9 9,7 0|chat 9 9,7 0", "11111"),
        ("ResetArgs|eq|past 9 9|past 9 9", "11111"),
        ("ResetArgs|eq|at 8 -|at 8 -", "11111"),
        ("ResetArgs|eq|moved 7 7,3 1 0|moved 7 7,3 1 0", "11111"),
        ("ResetArgs|eq|noTop|noTop", "11111"),
        ("ResetArgs|eq|unlisted 1|chat 9 9,7 0", "00100"),
        ("ResetArgs|eq|chat 9 9,7 0|past 9 9", "00100"),
        ("ResetArgs|eq|past 9 9|at 8 -", "00100"),
        ("ResetArgs|eq|at 8 -|moved 7 7,3 1 0", "00100"),
        ("ResetArgs|eq|moved 7 7,3 1 0|noTop", "00100"),
        ("ResetArgs|eq|noTop|unlisted 1", "00100"),
        ("ResetArgs|eq|unlisted 1|unlisted 0", "00100"),
        ("ResetArgs|eq|chat 9 9,7 0|chat 8 9,7 0", "00100"),
        ("ResetArgs|eq|chat 9 9,7 0|chat 9 9 0", "00100"),
        ("ResetArgs|eq|chat 9 9,7 0|chat 9 9,7 1", "00100"),
        ("ResetArgs|eq|past 9 9|past 9 8", "00100"),
        ("ResetArgs|eq|past 9 9|past 8 9", "00100"),
        ("ResetArgs|eq|at 8 -|at 8 1", "00100"),
        ("ResetArgs|eq|at 8 -|at 7 -", "00100"),
        ("ResetArgs|eq|moved 7 7,3 1 0|moved 6 7,3 1 0", "00100"),
        ("ResetArgs|eq|moved 7 7,3 1 0|moved 7 7 1 0", "00100"),
        ("ResetArgs|eq|moved 7 7,3 1 0|moved 7 7,3 0 0", "00100"),
        ("ResetArgs|eq|moved 7 7,3 1 0|moved 7 7,3 1 1", "00100"),
        ("ResetArgs|tag|v|unlisted 1", "0 unlisted true"),
        ("ResetArgs|tag|l|unlisted 1", "0 unlisted true"),
        ("ResetArgs|tag|v|chat 9 9,7 0", "1 chat 9 [9, 7] false"),
        ("ResetArgs|tag|l|chat 9 9,7 0", "1 chat 9 [9, 7] false"),
        ("ResetArgs|tag|v|past 9 9", "2 channelPast 9 [9]"),
        ("ResetArgs|tag|l|past 9 9", "2 channelPast 9 [9]"),
        ("ResetArgs|tag|v|at 8 -", "3 channelAt 8 []"),
        ("ResetArgs|tag|l|at 8 -", "3 channelAt 8 []"),
        (
            "ResetArgs|tag|v|moved 7 7,3 1 0",
            "4 channelMoved 7 [7, 3] true false",
        ),
        (
            "ResetArgs|tag|l|moved 7 7,3 1 0",
            "4 channelMoved 7 [7, 3] true false",
        ),
        ("ResetArgs|tag|v|noTop", "5 channelNoTop"),
        ("ResetArgs|tag|l|noTop", "5 channelNoTop"),
    ]);
}

#[test]
fn step2_fill_commit_view_observe_derived_behavior() {
    check(&[
        ("FillCommitView|zero", "{ gapMoved := false, invalidated := false, shapeOk := false, filled := (0, 0), reconciles := false, cands := none, batch := [], confirmed := false, answer := [], next := 0, sp := { thread := 0, tag := 0, custom := 0 }, page := [], gone := [], newestAtSend := 0, reopened := [] }"),
        ("FillCommitView|repr|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|0", "{ gapMoved := true, invalidated := false, shapeOk := true, filled := (2, 9), reconciles := false, cands := some [3, 4], batch := [3], confirmed := true, answer := [8, 9], next := 10, sp := { thread := 0, tag := 0, custom := 0 }, page := [8], gone := [7], newestAtSend := 6, reopened := [] }"),
        ("FillCommitView|eq|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -", "11111"),
        ("FillCommitView|eq|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|0 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillCommitView|eq|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 1 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillCommitView|eq|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 0 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillCommitView|eq|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 3:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillCommitView|eq|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillCommitView|eq|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 ~ 3 1 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillCommitView|eq|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 3,4 4 1 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillCommitView|eq|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 3,4 3 0 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillCommitView|eq|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 3,4 3 1 8 10 0.0.0 8 7 6 -", "00100"),
        ("FillCommitView|eq|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 3,4 3 1 8,9 11 0.0.0 8 7 6 -", "00100"),
        ("FillCommitView|eq|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 3,4 3 1 8,9 10 1.0.0 8 7 6 -", "00100"),
        ("FillCommitView|eq|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 9 7 6 -", "00100"),
        ("FillCommitView|eq|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 6 6 -", "00100"),
        ("FillCommitView|eq|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 5 -", "00100"),
        ("FillCommitView|eq|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 3,4 3 1 8,9 10 0.0.0 8 7 6 2", "00100"),
    ]);
}

#[test]
fn step2_fill_read_observe_derived_behavior() {
    check(&[
        ("FillRead|zero", "{ gapMoved := false, invalidated := false, shapeOk := false, filled := { lo := 0, hi := 0 }, reconciles := false, candsRead := false, cands := [], batch := [], confirmed := false, answer := [], next := 0, sp := { thread := 0, tag := 0, custom := 0 }, page := [], gone := [], newestAtSend := 0, reopened := [] }"),
        ("FillRead|repr|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|0", "{ gapMoved := true, invalidated := false, shapeOk := true, filled := { lo := 2, hi := 9 }, reconciles := false, candsRead := true, cands := [3, 4], batch := [3], confirmed := true, answer := [8, 9], next := 10, sp := { thread := 0, tag := 0, custom := 0 }, page := [8], gone := [7], newestAtSend := 6, reopened := [] }"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -", "11111"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|0 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 1 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 0 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 3:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 1 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 0 3,4 3 1 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 1 3 3 1 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 1 3,4 4 1 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 1 3,4 3 0 8,9 10 0.0.0 8 7 6 -", "00100"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 1 3,4 3 1 8 10 0.0.0 8 7 6 -", "00100"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 1 3,4 3 1 8,9 11 0.0.0 8 7 6 -", "00100"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.1.0 8 7 6 -", "00100"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 9 7 6 -", "00100"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 6 6 -", "00100"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 5 -", "00100"),
        ("FillRead|eq|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 -|1 0 1 2:9 0 1 3,4 3 1 8,9 10 0.0.0 8 7 6 2", "00100"),
    ]);
}

#[test]
fn step2_close_view_observe_derived_behavior() {
    check(&[
        ("CloseView|zero", "{ proven := 0, keptHoles := [] }"),
        (
            "CloseView|repr|9 2:4,6:7|0",
            "{ proven := 9, keptHoles := [(2, 4), (6, 7)] }",
        ),
        ("CloseView|eq|9 2:4,6:7|9 2:4,6:7", "11111"),
        ("CloseView|eq|9 2:4,6:7|8 2:4,6:7", "00100"),
        ("CloseView|eq|9 2:4,6:7|9 2:4", "00100"),
    ]);
}

#[test]
fn step2_close_read_observe_derived_behavior() {
    check(&[
        ("CloseRead|zero", "{ proven := 0, keptHoles := [] }"),
        (
            "CloseRead|repr|9 2:4,6:7|0",
            "{ proven := 9, keptHoles := [{ lo := 2, hi := 4 }, { lo := 6, hi := 7 }] }",
        ),
        ("CloseRead|eq|9 2:4,6:7|9 2:4,6:7", "11111"),
        ("CloseRead|eq|9 2:4,6:7|8 2:4,6:7", "00100"),
        ("CloseRead|eq|9 2:4,6:7|9 2:4", "00100"),
    ]);
}

#[test]
fn step2_raise_view_observe_derived_behavior() {
    check(&[
        ("RaiseView|zero", "{ anchor := none, passed := [] }"),
        (
            "RaiseView|repr|5 2:4|0",
            "{ anchor := some 5, passed := [(2, 4)] }",
        ),
        ("RaiseView|eq|5 2:4|5 2:4", "11111"),
        ("RaiseView|eq|5 2:4|- 2:4", "00100"),
        ("RaiseView|eq|5 2:4|6 2:4", "00100"),
        ("RaiseView|eq|5 2:4|5 -", "00100"),
        ("RaiseView|eq|5 2:4|5 2:5", "00100"),
    ]);
}

#[test]
fn step2_raise_read_observe_derived_behavior() {
    check(&[
        ("RaiseRead|zero", "{ anchor := none, passed := [] }"),
        (
            "RaiseRead|repr|5 2:4|0",
            "{ anchor := some 5, passed := [{ lo := 2, hi := 4 }] }",
        ),
        ("RaiseRead|eq|5 2:4|5 2:4", "11111"),
        ("RaiseRead|eq|5 2:4|- 2:4", "00100"),
        ("RaiseRead|eq|5 2:4|6 2:4", "00100"),
        ("RaiseRead|eq|5 2:4|5 -", "00100"),
        ("RaiseRead|eq|5 2:4|5 2:5", "00100"),
    ]);
}

#[test]
fn step2_reset_view_observe_derived_behavior() {
    check(&[
        (
            "ResetView|zero",
            "{ anchor := none, newest := none, above := [] }",
        ),
        (
            "ResetView|repr|5 9 6,9|0",
            "{ anchor := some 5, newest := some 9, above := [6, 9] }",
        ),
        ("ResetView|eq|5 9 6,9|5 9 6,9", "11111"),
        ("ResetView|eq|5 9 6,9|- 9 6,9", "00100"),
        ("ResetView|eq|5 9 6,9|4 9 6,9", "00100"),
        ("ResetView|eq|5 9 6,9|5 - 6,9", "00100"),
        ("ResetView|eq|5 9 6,9|5 8 6,9", "00100"),
        ("ResetView|eq|5 9 6,9|5 9 6", "00100"),
    ]);
}

#[test]
fn step2_top_view_observe_derived_behavior() {
    check(&[
        ("TopView|zero", "{ anchor := none, lowestAbove := none }"),
        (
            "TopView|repr|5 9|0",
            "{ anchor := some 5, lowestAbove := some 9 }",
        ),
        ("TopView|eq|5 9|5 9", "11111"),
        ("TopView|eq|5 9|- 9", "00100"),
        ("TopView|eq|5 9|4 9", "00100"),
        ("TopView|eq|5 9|5 -", "00100"),
        ("TopView|eq|5 9|5 8", "00100"),
    ]);
}

#[test]
fn step2_top_arguments_observe_derived_behavior() {
    check(&[
        (
            "TopArgs|zero",
            "{ top := 0, confirms := false, newState := false }",
        ),
        (
            "TopArgs|repr|9 1 0|0",
            "{ top := 9, confirms := true, newState := false }",
        ),
        ("TopArgs|eq|9 1 0|9 1 0", "11111"),
        ("TopArgs|eq|9 1 0|8 1 0", "00100"),
        ("TopArgs|eq|9 1 0|9 0 0", "00100"),
        ("TopArgs|eq|9 1 0|9 1 1", "00100"),
    ]);
}

#[test]
fn step2_previous_view_observe_derived_behavior() {
    check(&[
        ("PrevView|zero", "{ start := 0, anchor := none }"),
        ("PrevView|repr|3 2|0", "{ start := 3, anchor := some 2 }"),
        ("PrevView|eq|3 2|3 2", "11111"),
        ("PrevView|eq|3 2|4 2", "00100"),
        ("PrevView|eq|3 2|3 -", "00100"),
        ("PrevView|eq|3 2|3 1", "00100"),
    ]);
}

#[test]
fn step2_reset_write_observe_derived_behavior() {
    check(&[
        ("ResetWrite|zero", "{ holes := [], tops := [], tail := [], anchor := [], close := [] }"),
        ("ResetWrite|repr|drop/random 1;upper 2/-/anchor 3/close 0.0.0 1 2|0", "{ holes := [SyncCore.Writes.L1Call.dropAnchor], tops := [SyncCore.Writes.L1Call.storeRandom [1], SyncCore.Writes.L1Call.storeUpper [2]], tail := [], anchor := [SyncCore.Writes.L1Call.setAnchor 3], close := [SyncCore.Writes.L1Call.closeRange { thread := 0, tag := 0, custom := 0 } 1 2] }"),
        ("ResetWrite|repr|-/-/-/-/-|0", "{ holes := [], tops := [], tail := [], anchor := [], close := [] }"),
        ("ResetWrite|eq|drop/random 1;upper 2/-/anchor 3/close 0.0.0 1 2|drop/random 1;upper 2/-/anchor 3/close 0.0.0 1 2", "11111"),
        ("ResetWrite|eq|-/-/-/-/-|-/-/-/-/-", "11111"),
        ("ResetWrite|eq|drop/random 1;upper 2/-/anchor 3/close 0.0.0 1 2|invalidate/random 1;upper 2/-/anchor 3/close 0.0.0 1 2", "00100"),
        ("ResetWrite|eq|drop/random 1;upper 2/-/anchor 3/close 0.0.0 1 2|drop/random 1/-/anchor 3/close 0.0.0 1 2", "00100"),
        ("ResetWrite|eq|drop/random 1;upper 2/-/anchor 3/close 0.0.0 1 2|drop/random 1;upper 2/received 4/anchor 3/close 0.0.0 1 2", "00100"),
        ("ResetWrite|eq|drop/random 1;upper 2/-/anchor 3/close 0.0.0 1 2|drop/random 1;upper 2/-/anchor 4/close 0.0.0 1 2", "00100"),
        ("ResetWrite|eq|drop/random 1;upper 2/-/anchor 3/close 0.0.0 1 2|drop/random 1;upper 2/-/anchor 3/-", "00100"),
    ]);
}

#[test]
fn step2_reset_calls_observe_derived_behavior() {
    check(&[
        ("ResetCalls|zero", "{ holes := #[], tops := #[], tail := #[], anchor := #[], close := #[] }"),
        ("ResetCalls|repr|drop/random 1;upper 2/-/anchor 3/close 0.0.0 1 2|0", "{ holes := #[SyncCore.Writes.Call.dropAnchor], tops := #[SyncCore.Writes.Call.storeRandom [1], SyncCore.Writes.Call.storeUpper [2]], tail := #[], anchor := #[SyncCore.Writes.Call.setAnchor 3], close := #[SyncCore.Writes.Call.closeRange { thread := 0, tag := 0, custom := 0 } 1 2] }"),
        ("ResetCalls|repr|-/-/-/-/-|0", "{ holes := #[], tops := #[], tail := #[], anchor := #[], close := #[] }"),
        ("ResetCalls|eq|drop/random 1;upper 2/-/anchor 3/close 0.0.0 1 2|drop/random 1;upper 2/-/anchor 3/close 0.0.0 1 2", "11111"),
        ("ResetCalls|eq|-/-/-/-/-|-/-/-/-/-", "11111"),
        ("ResetCalls|eq|drop/random 1;upper 2/-/anchor 3/close 0.0.0 1 2|invalidate/random 1;upper 2/-/anchor 3/close 0.0.0 1 2", "00100"),
        ("ResetCalls|eq|drop/random 1;upper 2/-/anchor 3/close 0.0.0 1 2|drop/random 1/-/anchor 3/close 0.0.0 1 2", "00100"),
        ("ResetCalls|eq|drop/random 1;upper 2/-/anchor 3/close 0.0.0 1 2|drop/random 1;upper 2/received 4/anchor 3/close 0.0.0 1 2", "00100"),
        ("ResetCalls|eq|drop/random 1;upper 2/-/anchor 3/close 0.0.0 1 2|drop/random 1;upper 2/-/anchor 4/close 0.0.0 1 2", "00100"),
        ("ResetCalls|eq|drop/random 1;upper 2/-/anchor 3/close 0.0.0 1 2|drop/random 1;upper 2/-/anchor 3/-", "00100"),
    ]);
}
