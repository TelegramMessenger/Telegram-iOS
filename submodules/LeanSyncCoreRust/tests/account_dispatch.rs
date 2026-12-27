mod common;

fn check(scenario: &str, tail: &str) {
    let chain = concat!(
        "read/0|send/1/20.2.100.5/44|answer/1/slice/30.4.109.7/80|",
        "difference/2/80/30.4.109.7|fetch/:write/2/true//30.4.109.7:true|",
        "applied/2/71/true|read/3|send/4/30.4.109.7/0|answer/4/empty/119/9/81|",
        "difference/5/81/30.4.119.9|fetch/71:write/5/false/71/30.4.119.9:true|",
        "applied/5/72/false|end/6/71,72|fetch/71:chain/6/71,72:true|"
    );
    assert_eq!(
        common::run("AccountDispatch", &[scenario]),
        [format!("{chain}{tail}")]
    );
}

#[test]
fn untaken_chain_delivers_both_commits_before_probing_joined_barrier() {
    check(
        "free",
        concat!(
            "idle|dispatch/7/71,72|deliver/71,72:dispatch/7:true|",
            "probe/8|barrier/91,92/501:probe/8:true|passed/91,92/501|-"
        ),
    );
}

#[test]
fn early_reset_joins_chain_in_one_delivery_and_ignores_stale_receipt() {
    check(
        "early",
        concat!(
            "early/73|idle|dispatch/7/71,72,73|deliver/71,72,73:dispatch/7:true|",
            "probe/8|barrier/91,92/501:probe/8:true|passed/91,92/501|-"
        ),
    );
}

#[test]
fn late_reset_queues_separate_delivery_and_both_receipts_reach_barrier_in_order() {
    check(
        "late",
        concat!(
            "dispatch/7/71,72|deliver/71,72:dispatch/7:true|idle|deliver/71,72:dispatch/7:true|",
            "dispatch/8/73|deliver/73:dispatch/8:true|probe/9|barrier/91,92/501,502:probe/9:true|",
            "passed/91,92/501,502|-"
        ),
    );
}
