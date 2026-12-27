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
