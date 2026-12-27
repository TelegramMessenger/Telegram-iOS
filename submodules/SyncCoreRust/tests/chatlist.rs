mod common;

#[test]
fn highest_index_compares_timestamp_then_message_then_peer_across_folders() {
    let actual = common::run(
        "ChatList",
        &[
            "highest",
            "highest 0,50,91,6 1,51,0,1",
            "highest 0,50,11,88 1,50,12,2",
            "highest 1,50,12,2 0,50,12,3",
        ],
    );
    assert_eq!(actual, ["none", "1@51:0:1", "1@50:12:2", "0@50:12:3"]);
}

#[test]
fn equal_indices_keep_the_first_candidate_and_folder_is_part_of_identity() {
    let actual = common::run(
        "ChatList",
        &[
            "highest 1,30 0,30",
            "highest 0,30 1,30",
            "want:0,30 want:1,30 want:0,30 drop:0,30",
        ],
    );
    assert_eq!(
        actual,
        [
            "1@30:0:1",
            "0@30:0:1",
            "send0:0@30|-|-|cancel0+send1:1@30/1/0"
        ]
    );
}

#[test]
fn a_newer_pending_hole_waits_for_commit_then_skips_a_lower_index() {
    let actual = common::run(
        "ChatList",
        &[
            "want:0,1 want:1,99 want:0,9 page:0:0 apply:1 unchanged:2 gone:3",
            "want:0,1 want:0,8 want:1,8 drop:0,1",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:0@1|-|-|write1:0@1:0|send2:1@99|write3:1@99:none|send4:0@9/1/0",
            "send0:0@1|-|-|cancel0+send1:1@8/2/0"
        ]
    );
}

#[test]
fn cancelled_and_out_of_phase_callbacks_cannot_close_another_hole() {
    let actual = common::run(
        "ChatList",
        &[
            "want:0,55 drop:0,55 want:1,55 page:0:90 apply:1 page:1:91 gone:0 unchanged:2 apply:2",
            "want:1,50 page:0:3 drop:1,50 want:0,88 apply:0 gone:1",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:0@55|cancel0|send1:1@55|-|-|write2:1@55:91|-|-|-/0/0",
            "send0:1@50|write1:1@50:3|-|-|-|send2:0@88/1/0"
        ]
    );
}

#[test]
fn retry_count_is_per_hole_and_a_completed_commit_clears_it() {
    let actual = common::run(
        "ChatList",
        &[
            "want:1,70 want:0,30 denied:0 offline:2 fire:1 stale:4 fire:3",
            "want:0,6 stale:0 fire:1 page:2:44 gone:3 want:0,6 offline:4",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:1@70|-|timer1:200+send2:0@30|timer3:200|send4:1@70|timer5:400|send6:0@30/2/2",
            "send0:0@6|timer1:200|send2:0@6|write3:0@6:44|-|send4:0@6|timer5:200/1/1"
        ]
    );
}

#[test]
fn withdrawal_before_and_after_timer_expiry_changes_the_next_retry_delay() {
    let actual = common::run(
        "ChatList",
        &[
            "want:0,7 stale:0 drop:0,7 want:0,7 fire:1 denied:2",
            "want:0,7 stale:0 drop:0,7 fire:1 want:0,7 denied:2",
            "want:0,7 stale:0 drop:0,7 fire:99",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:0@7|timer1:200|-|-|send2:0@7|timer3:400/1/1",
            "send0:0@7|timer1:200|-|-|send2:0@7|timer3:200/1/1",
            "send0:0@7|timer1:200|-|-/0/1"
        ]
    );
}

#[test]
fn an_expired_backoff_behind_an_active_page_is_discarded_on_withdrawal() {
    let actual = common::run(
        "ChatList",
        &[
            "want:0,50 want:1,20 offline:0 fire:1 drop:0,50",
            "want:0,50 want:1,20 offline:0 fire:1 fire:1 page:2:42 apply:3 offline:4",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:0@50|-|timer1:200+send2:1@20|-|-/1/0",
            "send0:0@50|-|timer1:200+send2:1@20|-|-|write3:1@20:42|send4:0@50|timer5:400/1/1"
        ]
    );
}

#[test]
fn the_full_index_distinguishes_neighbouring_pages_during_cancellation_and_commit() {
    let actual = common::run(
        "ChatList",
        &[
            "inspect want:0,50,9,3 want:0,50,9,4 want:0,50,10,1 drop:0,50,9,4",
            "inspect want:0,50,9,3 want:0,50,9,4 want:0,50,10,1 drop:0,50,9,3",
            "inspect want:0,50,9,3 want:0,50,9,4 page:0:12 drop:0,50,9,3",
            "inspect want:0,50,9,3 want:0,50,9,4 page:0:12 drop:0,50,9,3 gone:1",
        ],
    );
    assert_eq!(
        actual,
        [
            "request0#0=0@50:9:3/0@50:10:1//1",
            "request0#1=0@50:10:1/0@50:10:1//2",
            "commit#1=0@50:9:3/0@50:9:4//2",
            "request0#2=0@50:9:4/0@50:9:4//3",
        ]
    );
}

#[test]
fn reappearing_during_a_commit_does_not_duplicate_a_guarded_write() {
    let actual = common::run(
        "ChatList",
        &[
            "want:1,80 unchanged:0 drop:1,80 want:1,80 apply:1 apply:1 want:1,80",
            "want:0,7 page:0:77 want:1,80 drop:0,7 want:0,7 denied:1 gone:1",
            "want:0,7 page:0:77 want:1,80 drop:1,80 unchanged:0 apply:1",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:1@80|write1:1@80:none|-|-|-|-|send2:1@80/1/0",
            "send0:0@7|write1:0@7:77|-|-|-|-|send2:1@80/1/0",
            "send0:0@7|write1:0@7:77|-|-|-|-/0/0",
        ]
    );
}

#[test]
fn two_expired_backoffs_wait_for_the_busy_commit_then_resume_in_index_order() {
    let actual = common::run("ChatList", &[
        "inspect want:1,60 want:0,90 want:0,20 stale:0 offline:2 page:4:11 fire:1 fire:3",
        "inspect want:1,60 want:0,90 want:0,20 stale:0 offline:2 page:4:11 fire:3 fire:1 apply:5",
        "inspect want:1,60 want:0,90 want:0,20 stale:0 offline:2 page:4:11 fire:3 fire:1 apply:5 drop:0,90",
    ]);
    assert_eq!(
        actual,
        [
            "commit#5=0@20:0:1/0@90:0:1/0@90:0:1=1:ready,1@60:0:1=1:ready/6",
            "request1#6=0@90:0:1/0@90:0:1/0@90:0:1=1:ready,1@60:0:1=1:ready/7",
            "request1#7=1@60:0:1/1@60:0:1/1@60:0:1=1:ready/8",
        ]
    );
}

#[test]
fn flood_waits_use_the_same_per_hole_backoff_and_ignore_late_answers() {
    let actual = common::run(
        "ChatList",
        &[
            "want:0,9 flood:0:0 page:0:19 fire:1 flood:2:9999 fire:1 unchanged:2 fire:3",
            "want:1,9 flood:0:120 want:0,8 drop:1,9 fire:1 drop:0,8 want:1,9 stale:3",
            "want:0,9 drop:0,9 flood:0:90 stale:0 gone:0 fire:0",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:0@9|timer1:200|-|send2:0@9|timer3:400|-|-|send4:0@9/1/1",
            "send0:1@9|timer1:200|send2:0@8|-|-|cancel2|send3:1@9|timer4:200/1/1",
            "send0:0@9|cancel0|-|-|-|-/0/0",
        ]
    );
}

#[test]
fn retry_delay_saturates_at_five_seconds_while_failure_count_keeps_growing() {
    let actual = common::run("ChatList", &["retry 0", "retry 1", "retry 26", "retry 51"]);
    assert_eq!(
        actual,
        [
            "/request0#0=1@80:0:1/1@80:0:1//1",
            "1:200/request1#2=1@80:0:1/1@80:0:1/1@80:0:1=1:ready/3",
            "47:4800,49:5000,51:5000/request26#52=1@80:0:1/1@80:0:1/1@80:0:1=26:ready/53",
            "97:5000,99:5000,101:5000/request51#102=1@80:0:1/1@80:0:1/1@80:0:1=51:ready/103",
        ]
    );
}

#[test]
fn an_unwanted_timed_hole_expires_without_clearing_another_pending_retry() {
    let actual = common::run(
        "ChatList",
        &[
            "inspect want:1,15 want:0,12 denied:0 offline:2 drop:1,15",
            "inspect want:1,15 want:0,12 denied:0 offline:2 drop:1,15 fire:1",
            "inspect want:1,15 want:0,12 denied:0 offline:2 drop:1,15 fire:1 fire:3 drop:0,12",
        ],
    );
    assert_eq!(
        actual,
        [
            "-/-/0@12:0:1=1:3,1@15:0:1=1:1/4",
            "-/-/0@12:0:1=1:3/4",
            "-/-//5",
        ]
    );
}
