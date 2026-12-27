mod common;

#[test]
fn validation_at_zero_or_above_the_local_mark_commits_the_server_mark() {
    let actual = common::run(
        "ReadState",
        &[
            "check:7:0,state:0:0:91,done:1",
            "check:7/3:13,state:0:14:99,stale:1",
        ],
    );
    assert_eq!(
        actual,
        [
            "validate:0:7,validated:1:7:0:91|0/0/0",
            "validate:0:7/3,validated:1:7/3:14:99|0/0/0",
        ]
    );
}

#[test]
fn server_behind_validation_promotes_the_highest_queued_mark_to_a_push() {
    let actual = common::run(
        "ReadState",
        &[
            "check:8:11,check:8:14,read:8:12,state:0:10:71,ack:1:72,done:2",
            "check:8:11,read:8:11,state:0:11:77,done:1",
        ],
    );
    assert_eq!(
        actual,
        [
            "validate:0:8,push:1:8:14,pushed:2:8:14:72|0/0/0",
            "validate:0:8,validated:1:8:11:77,push:2:8:11|0/1/0",
        ]
    );
}

#[test]
fn covered_changes_wait_for_neither_another_push_nor_another_validation() {
    let actual = common::run(
        "ReadState",
        &[
            "read:6:14,read:6:14,check:6:13,ack:0:17,read:6:9,done:1",
            "read:6:14,ack:0:17,read:6:22,read:6:16,stale:1,ack:2:18,done:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "push:0:6:14,pushed:1:6:14:17|0/0/0",
            "push:0:6:14,pushed:1:6:14:17,push:2:6:22,pushed:3:6:22:18|0/0/0",
        ]
    );
}

#[test]
fn dropping_a_thread_preserves_sibling_reads_and_ignores_cancelled_answers() {
    let actual = common::run(
        "ReadState",
        &[
            "read:9:3,read:9/1:4,read:9/2:5,drop:9/1,ack:1:8,read:9/1:6",
            "read:9/1:4,ack:0:30,read:9/1:5,drop:9/1,done:1",
        ],
    );
    assert_eq!(
        actual,
        [
            "push:0:9:3,push:1:9/1:4,push:2:9/2:5,cancel:1,push:3:9/1:6|0/3/0",
            "push:0:9/1:4,pushed:1:9/1:4:30|0/0/0",
        ]
    );
}

#[test]
fn a_commit_holds_capacity_until_finished_and_recently_changed_keys_start_first() {
    let actual = common::run(
        "ReadState",
        &[
            "read:1:5,read:2:6,read:3:7,check:4:8,read:5:9,read:4:10,ack:0:88",
            "read:1:5,read:2:6,read:3:7,check:4:8,read:5:9,read:4:10,ack:0:88,done:3,drop:2",
        ],
    );
    assert_eq!(actual, [
        "push:0:1:5,push:1:2:6,push:2:3:7,pushed:3:1:5:88|2/3/0",
        "push:0:1:5,push:1:2:6,push:2:3:7,pushed:3:1:5:88,push:4:4:10,cancel:1,push:5:5:9|0/3/0",
    ]);
}

#[test]
fn timer_retries_merge_changes_and_reset_failure_count_after_a_commit() {
    let actual = common::run(
        "ReadState",
        &[
            "read:4:8,fail:0,read:4:12,timer:1,wait:2:60,timer:1",
            "read:4:8,fail:0,read:4:12,timer:1,wait:2:60,timer:3,ack:4:50,done:5,read:4:14,fail:6",
        ],
    );
    assert_eq!(actual, [
        "push:0:4:8,timer:1:200,push:2:4:12,timer:3:400|1/0/1",
        "push:0:4:8,timer:1:200,push:2:4:12,timer:3:400,push:4:4:12,pushed:5:4:12:50,push:6:4:14,timer:7:200|1/0/1",
    ]);
}

#[test]
fn stale_timers_and_wrong_stage_results_cannot_act_on_a_recreated_slot() {
    let actual = common::run("ReadState", &[
        "read:5:4,fail:0,drop:5,timer:1",
        "read:5:4,fail:0,drop:5,read:5:2,timer:1,done:2,ack:0:10,ack:2:11,fail:3,stale:0,done:3",
    ]);
    assert_eq!(
        actual,
        [
            "push:0:5:4,timer:1:200|0/0/0",
            "push:0:5:4,timer:1:200,push:2:5:2,pushed:3:5:2:11|0/0/0",
        ]
    );
}

#[test]
fn definite_failure_settles_only_the_rejected_mark() {
    let actual = common::run(
        "ReadState",
        &[
            "check:2/5:17,deny:0:403:PRIVATE,done:1",
            "read:2:4,read:2:6,deny:0:400:INVALID,stale:1",
        ],
    );
    assert_eq!(
        actual,
        [
            "validate:0:2/5,rejected:1:2/5:17:403:PRIVATE|0/0/0",
            "push:0:2:4,rejected:1:2:4:400:INVALID,push:2:2:6|0/1/0",
        ]
    );
}

#[test]
fn retry_timer_readies_a_slot_without_evicting_an_inflight_request() {
    let actual = common::run(
        "ReadState",
        &[
            "check:1:2,read:2:3,read:3:4,read:4:5,fail:0,timer:3",
            "check:1:2,read:2:3,read:3:4,read:4:5,fail:0,timer:3,drop:2,state:5:1:6",
        ],
    );
    assert_eq!(
        actual,
        [
            "validate:0:1,push:1:2:3,push:2:3:4,timer:3:200,push:4:4:5|1/3/1",
            "validate:0:1,push:1:2:3,push:2:3:4,timer:3:200,push:4:4:5,cancel:1,validate:5:1,push:6:1:2|0/3/1",
        ]
    );
}
