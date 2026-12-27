mod common;

#[test]
fn stale_tokens_and_wrong_phase_inputs_do_not_advance_the_poll() {
    let actual = common::run(
        "Account",
        &["app,launch,fail:0,read:55:9/2/100/1:7,read:0:10/3/200/9:4,empty:0:400:11:90,applied:1:99"],
    );
    assert_eq!(
        actual,
        ["read:0;diff:1:10/3/200/9:4|catching|10/3/200/9|[poll@1]|2|0"]
    );
}

#[test]
fn retry_preserves_the_original_request_after_the_store_changes() {
    let actual = common::run(
        "Account",
        &["app,launch,read:0:10/3/200/9:4,fail:1,store:20/5/310/18,timer:1,timer:2,fail:3,timer:4"],
    );
    assert_eq!(
        actual,
        ["read:0;diff:1:10/3/200/9:4;timer:2:200;diff:3:10/3/200/9:4;timer:4:400;diff:5:10/3/200/9:4|catching|20/5/310/18|[poll@5]|6|0"]
    );
}

#[test]
fn retry_delay_caps_at_five_seconds() {
    let actual = common::run("Account", &["retry,0", "retry,24", "retry,25", "retry,100"]);
    assert_eq!(actual, ["0", "4800", "5000", "5000"]);
}

#[test]
fn the_extension_keeps_date_and_sequence_and_does_not_deliver_events() {
    let actual = common::run(
        "Account",
        &[
            "app,launch,read:0:10/3/200/9:-,empty:1:240:12:42,applied:2:7,chain:3:0,dispatch:4:-",
            "extension,launch,read:0:10/3/200/9:-,empty:1:240:12:42,applied:2:7,chain:3:0,dispatch:4:-",
        ],
    );
    assert_eq!(
        actual,
        [
            "read:0;diff:1:10/3/200/9:-;commit:2:10/3/200/9>10/3/240/12:[42];end:3:[7];status:idle;dispatch:4:[7]|idle|10/3/240/12|[]|5|0",
            "read:0;diff:1:10/3/200/9:-;commit:2:10/3/200/9>10/3/200/9:[42];status:idle|idle|10/3/200/9|[]|3|0",
        ]
    );
}

#[test]
fn a_reset_that_leaves_no_state_bootstraps_only_in_the_main_app() {
    let actual = common::run(
        "Account",
        &[
            "app,launch,read:0:10/3/200/9:-,tooLong:1:59,timer:2,reset:3:-,read:4:-:-",
            "extension,launch,read:0:10/3/200/9:-,tooLong:1:59,timer:2,reset:3:-,read:4:-:-",
        ],
    );
    assert_eq!(
        actual,
        [
            "read:0;diff:1:10/3/200/9:-;wait:2:1;reset:3:59;read:4;first:5:50/32|catching|-|[poll@5]|6|1",
            "read:0;diff:1:10/3/200/9:-;status:idle|idle|10/3/200/9|[]|2|0",
        ]
    );
}

#[test]
fn barrier_cancels_one_duplicate_and_probes_again_after_queued_work() {
    let actual = common::run(
        "Account",
        &["app,barrier:7,barrier:7,barrier:8,removeBarrier:7,custom:91,probed:0,customDone:0,customDone:1,probed:2"],
    );
    assert_eq!(
        actual,
        ["probe:0;custom:1:91;probe:2;passed:[7,8]:[]|catching|-|[]|3|0"]
    );
}

#[test]
fn rejected_prebuilt_replay_adopts_found_state_and_starts_the_queued_operation() {
    let actual = common::run(
        "Account",
        &["app,prebuilt:80,custom:5,reject:0:20/4/300/7,customDone:1"],
    );
    assert_eq!(
        actual,
        ["replay:0:80;custom:1:5|catching|20/4/300/7|[]|2|0"]
    );
}

#[test]
fn rejected_difference_rebases_the_poll_and_retains_event_delivery_order() {
    let actual = common::run(
        "Account",
        &[concat!(
            "app,launch,read:0:10/3/200/9:-,slice:1:11/4/205/10:60,applied:2:7,",
            "read:3:11/4/205/10:-,difference:4:12/4/209/11:61,reject:5:20/5/310/18,",
            "read:6:20/5/310/18:-,empty:7:320:19:62,applied:8:8,chain:9:0,dispatch:10:-"
        )],
    );
    assert_eq!(
        actual,
        [concat!(
            "read:0;diff:1:10/3/200/9:-;commit:2:10/3/200/9>11/4/205/10:[60];read:3;",
            "diff:4:11/4/205/10:-;commit:5:11/4/205/10>12/4/209/11:[61];read:6;",
            "diff:7:20/5/310/18:-;commit:8:20/5/310/18>20/5/320/19:[62];end:9:[8];",
            "status:idle;dispatch:10:[7];dispatch:11:[8]|idle|20/5/320/19|[dispatch@11]|12|0"
        )]
    );
}

#[test]
fn first_launch_retries_a_missing_commit_and_ignores_the_old_batch_completion() {
    let actual = common::run(
        "Account",
        &[concat!(
            "app,launch,read:0:-:8,firstPage:1:5/0/99/2,reset:2:-,",
            "firstPage:1:99/0/101/9,timer:3,firstPage:4:6/0/100/3,reset:3:99/0/101/9,",
            "reset:5:6/0/100/3,read:6:6/0/100/3:8"
        )],
    );
    assert_eq!(
        actual,
        [concat!(
            "read:0;first:1:50/32;install:2:1:5/0/99/2;timer:3:200;",
            "first:4:50/32;install:5:4:6/0/100/3;read:6;diff:7:6/0/100/3:8|catching|6/0/100/3|[poll@7]|8|0"
        )]
    );
}

#[test]
fn duplicate_authorization_error_ends_the_poll_but_a_different_rpc_code_retries() {
    let actual = common::run(
        "Account",
        &[
            concat!(
                "app,launch,read:0:10/3/200/9:4,slice:1:11/3/201/10:60,applied:2:7,",
                "read:3:11/3/201/10:4,rpc:4:406:AUTH_KEY_DUPLICATED,chain:5:0,dispatch:5:-"
            ),
            "app,launch,read:0:10/3/200/9:4,rpc:1:500:AUTH_KEY_DUPLICATED,timer:2",
            "extension,launch,read:0:10/3/200/9:4,rpc:1:406:AUTH_KEY_DUPLICATED",
        ],
    );
    assert_eq!(
        actual,
        [
            concat!(
                "read:0;diff:1:10/3/200/9:4;commit:2:10/3/200/9>11/3/201/10:[60];read:3;",
                "diff:4:11/3/201/10:4;end:5:[7];status:idle;dispatch:6:[7]|idle|11/3/201/10|[dispatch@6]|7|0"
            ),
            "read:0;diff:1:10/3/200/9:4;timer:2:200;diff:3:10/3/200/9:4|catching|10/3/200/9|[poll@3]|4|0",
            "read:0;diff:1:10/3/200/9:4;status:idle|idle|10/3/200/9|[]|2|0",
        ]
    );
}

#[test]
fn discarded_extension_commit_restarts_from_the_latest_store_and_ignores_late_success() {
    let actual = common::run(
        "Account",
        &[concat!(
            "extension,launch,read:0:10/3/200/9:-,custom:9,difference:1:11/4/209/11:60,",
            "store:20/5/310/18,discard:2,applied:2:77,read:3:20/5/310/18:6,",
            "empty:4:320:19:61,applied:5:13,customDone:6"
        )],
    );
    assert_eq!(
        actual,
        [concat!(
            "read:0;diff:1:10/3/200/9:-;commit:2:10/3/200/9>11/4/200/9:[60];read:3;",
            "diff:4:20/5/310/18:6;commit:5:20/5/310/18>20/5/310/18:[61];",
            "status:idle;custom:6:9|idle|20/5/310/18|[]|7|0"
        )]
    );
}

#[test]
fn early_channel_completion_joins_poll_events_and_duplicate_completion_is_ignored() {
    let actual = common::run(
        "Account",
        &[concat!(
            "app,launch,read:0:10/3/200/9:-,channels:91,empty:1:210:10:60,applied:2:8,",
            "custom:44,channels:10,chain:3:1,channels:99,dispatch:4:-"
        )],
    );
    assert_eq!(
        actual,
        [concat!(
            "read:0;diff:1:10/3/200/9:-;commit:2:10/3/200/9>10/3/210/10:[60];end:3:[8];",
            "status:idle;dispatch:4:[8,10];custom:5:44|idle|10/3/210/10|[custom44@5]|6|0"
        )]
    );
}

#[test]
fn taken_chain_stays_catching_up_until_channel_completion_arrives() {
    let actual = common::run(
        "Account",
        &[
            "app,launch,read:0:10/3/200/9:-,empty:1:210:10:60,applied:2:-,chain:3:1",
            "app,launch,read:0:10/3/200/9:-,empty:1:210:10:60,applied:2:-,chain:3:1,channels:55,channels:66,dispatch:4:-",
        ],
    );
    assert_eq!(
        actual,
        [
            "read:0;diff:1:10/3/200/9:-;commit:2:10/3/200/9>10/3/210/10:[60];end:3:[]|catching|10/3/210/10|[]|4|0",
            concat!(
                "read:0;diff:1:10/3/200/9:-;commit:2:10/3/200/9>10/3/210/10:[60];end:3:[];",
                "status:idle;dispatch:4:[55]|idle|10/3/210/10|[]|5|0"
            ),
        ]
    );
}

#[test]
fn discarded_batch_repolls_from_old_state_while_forced_poll_retains_applied_events() {
    let actual = common::run(
        "Account",
        &[
            "app,store:10/3/200/9,push:11:56:90,timer:0,discard:1,applied:1:7,read:2:10/3/200/9:-",
            "app,store:10/3/200/9,push:11:56:90,timer:0,force:1:8",
        ],
    );
    assert_eq!(
        actual,
        [
            "timer:0:0;commit:1:10/3/200/9>11/3/200/9:[90];read:2;diff:3:10/3/200/9:-|catching|10/3/200/9|[poll@3]|4|0",
            "timer:0:0;commit:1:10/3/200/9>11/3/200/9:[90];read:2|catching|11/3/200/9|[poll@2,dispatch]|3|0",
        ]
    );
}
