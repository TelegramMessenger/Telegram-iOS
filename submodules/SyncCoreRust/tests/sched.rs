mod common;

#[test]
fn ranked_and_table_policies_break_ties_differently_and_newest_moves_merged_wants() {
    let actual = common::run(
        "Sched",
        &[
            "ranked;h,w:10:5,w:20:2,w:30:2,l,e:0:0:d",
            "table;h,w:10:5,w:20:2,w:30:2,l,e:0:0:d",
            "newest;h,w:1:11,w:2:22,w:1:30,l",
        ],
    );

    assert_eq!(
        actual,
        [
            "E=send0:30:2[],end:30:2:done,send1:20:2[]|Q=10:5|R=1:20:2:0:live:0|W=|T=|N=2",
            "E=send0:20:2[],end:20:2:done,send1:30:2[]|Q=10:5|R=1:30:2:0:live:0|W=|T=|N=2",
            "E=send0:1:30[]|Q=2:22|R=0:1:30:0:live:0|W=|T=|N=1",
        ]
    );
}

#[test]
fn expired_lease_frees_group_capacity_but_keeps_its_own_key_busy() {
    let actual = common::run(
        "Sched",
        &[
            "lease;w:1:10,w:1:11,w:2:20,t:0,t:0",
            "lease;w:1:10,w:1:11,w:2:20,t:0,t:0,e:0:0:d,t:1",
        ],
    );

    assert_eq!(actual, [
        "E=send0:1:10[],timer0:15,send1:2:20[],timer1:15|Q=1:11|R=0:1:10:0:expired:0,1:2:20:0:live:0|W=|T=|N=2",
        "E=send0:1:10[],timer0:15,send1:2:20[],timer1:15,end:1:10:done,send2:1:11[],timer2:15|Q=|R=1:2:20:0:expired:0,2:1:11:0:live:0|W=|T=|N=3",
    ]);
}

#[test]
fn scheduler_backs_off_every_batch_member_and_finishes_them_after_commit() {
    let actual = common::run(
        "Sched",
        &[
            "batch;h,w:1:5,w:3:6,w:2:7,w:4:8,l,e:0:0:f",
            "batch;h,w:1:5,w:3:6,w:2:7,w:4:8,l,e:0:0:f,t:1,e:2:0:d,e:3:0:c,e:4:0:d,e:4:c:d",
        ],
    );

    assert_eq!(actual, [
        "E=send0:1:5[3:6+2:7],timer1:200,send2:4:8[]|Q=1:5,3:6,2:7,4:8|R=2:4:8:0:live:0|W=1:1:retry:1,3:1:retry:1,2:1:retry:1|T=|N=3",
        "E=send0:1:5[3:6+2:7],timer1:200,send2:4:8[],end:4:8:done,send3:1:5[3:6+2:7],advance3/4:1,end:1:5:done|Q=|R=|W=|T=|N=5",
    ]);
}

#[test]
fn dropping_a_slot_keeps_its_cooldown_and_clearing_it_still_obeys_group_capacity() {
    let actual = common::run(
        "Sched",
        &[
            "cooldown;w:1:10,e:0:0:d,w:1:11,x:1",
            "cooldown;w:1:10,e:0:0:d,w:1:11,x:1,w:2:20,clear:1,e:2:0:d,t:1,t:3",
        ],
    );

    assert_eq!(actual, [
        "E=send0:1:10[],end:1:10:done,timer1:500|Q=1:11|R=|W=1:1:cooldown:0|T=|N=2",
        "E=send0:1:10[],end:1:10:done,timer1:500,send2:2:20[],end:2:20:done,timer3:500,send4:1:11[]|Q=|R=4:1:11:0:live:0|W=|T=|N=5",
    ]);
}

#[test]
fn supersession_cancels_an_advanced_request_and_preserves_a_commit() {
    let actual = common::run(
        "Sched",
        &["supersede;w:1:10,e:0:0:n:2,e:0:0:d,w:1:12,e:2:0:c,u:1,w:1:13,e:3:0:d,e:3:c:d"],
    );

    assert_eq!(actual, [
        "E=send0:1:10[],advance0/1:1,cancel1,send2:1:12[],advance2/3:1,end:1:12:done,send4:1:13[]|Q=|R=4:1:13:0:live:0|W=|T=|N=5",
    ]);
}

#[test]
fn atomic_steps_start_once_and_domain_timer_fires_only_once_while_held() {
    let actual = common::run(
        "Sched",
        &[
            "atomic;w:1:10,u:1,timer:7:600,w:2:20",
            "ranked;h,timer:7:600,w:1:10,t:0,t:0,l",
        ],
    );

    assert_eq!(
        actual,
        [
            "E=timer0:600,send1:2:20[]|Q=|R=1:2:20:0:live:0|W=|T=0:7|N=2",
            "E=timer0:600,fire0:7,send1:1:10[]|Q=|R=1:1:10:0:live:0|W=|T=|N=2",
        ]
    );
}

#[test]
fn shared_delay_ignores_covered_requests_and_does_not_restart_on_upgrade() {
    let actual = common::run(
        "Sched",
        &[
            "delay;w:10:5,w:11:5,w:10:8,w:11:7,w:20:1",
            "delay;w:10:5,w:11:5,w:10:8,t:0,w:11:7,w:11:9,t:0,e:1:0:d,t:2",
        ],
    );
    assert_eq!(actual, [
        "E=timer0:35,timer1:35|Q=10:8,20:1|R=|W=20:1:retry:0,10:0:retry:0|T=|N=2",
        "E=timer0:35,send1:10:8[],timer2:35,end:10:8:done,send3:11:9[]|Q=|R=3:11:9:0:live:0|W=11:-:retry:0|T=|N=4",
    ]);
}

#[test]
fn preemption_requires_a_better_rank_in_the_same_slot_and_cannot_cancel_a_commit() {
    let actual = common::run(
        "Sched",
        &[
            "preempt;w:10:5,w:11:5,w:21:1",
            "preempt;w:10:5,w:11:3,e:0:0:d,e:1:0:c,w:12:1,x:10,e:2:c:d",
        ],
    );
    assert_eq!(actual, [
        "E=send0:10:5[]|Q=11:5,21:1|R=0:10:5:0:live:0|W=|T=|N=1",
        "E=send0:10:5[],cancel0,send1:11:3[],advance1/2:11,end:11:3:done,send3:12:1[]|Q=|R=3:12:1:0:live:0|W=|T=|N=4",
    ]);
}

#[test]
fn retry_again_can_replace_the_payload_and_preserve_or_reset_failure_history() {
    let actual = common::run(
        "Sched",
        &[
            "retry;w:4:9,e:0:0:r,t:1,e:2:0:again:3:keep,e:3:0:f",
            "retry;w:4:9,e:0:0:r,t:1,e:2:0:again:-:reset,e:3:0:f",
            "retry;w:4:9,w:5:2,e:0:0:again:7:reset",
        ],
    );
    assert_eq!(actual, [
        "E=send0:4:9[],timer1:200,send2:4:9[],send3:4:3[],timer4:400|Q=4:3|R=|W=4:4:retry:2|T=|N=5",
        "E=send0:4:9[],timer1:200,send2:4:9[],send3:4:9[],timer4:200|Q=4:9|R=|W=4:4:retry:1|T=|N=5",
        "E=send0:4:9[],send1:4:7[]|Q=5:2|R=1:4:7:0:live:0|W=|T=|N=2",
    ]);
}

#[test]
fn uncancellable_job_pauses_after_a_definite_error_and_needs_a_new_want() {
    let actual = common::run(
        "Sched",
        &[
            "pause;w:3:7,u:3,x:3,e:0:0:r,t:1",
            "pause;w:3:7,e:0:0:r,w:3:8,clear:3,t:0",
        ],
    );
    assert_eq!(
        actual,
        [
            "E=send0:3:7[],end:3:7:definite,timer1:90|Q=|R=|W=3:-:retry:0|T=|N=2",
            "E=send0:3:7[],end:3:7:definite,timer1:90|Q=3:8|R=|W=3:1:retry:0|T=|N=2",
        ]
    );
}

#[test]
fn persistent_interest_restarts_after_cooldown_until_withdrawn_without_cancelling() {
    let actual = common::run(
        "Sched",
        &[
            "interest;w:7:5,e:0:0:d,t:1,withdraw:7,e:2:0:d,t:3",
            "interest;w:7:5,e:0:0:f,withdraw:7,t:1",
        ],
    );
    assert_eq!(actual, [
        "E=send0:7:5[],end:7:5:done,timer1:70,send2:7:5[],end:7:5:done,timer3:70|Q=|R=|W=|T=|N=4",
        "E=send0:7:5[],timer1:200|Q=|R=|W=7:-:retry:1|T=|N=2",
    ]);
}

#[test]
fn background_waits_for_both_queued_and_running_foreground_despite_free_capacity() {
    let actual = common::run(
        "Sched",
        &[
            "idle;h,w:0:5,w:1:8,w:2:9,l,e:0:0:f,e:1:0:d",
            "idle;h,w:0:5,w:1:8,w:2:9,l,e:0:0:f,e:1:0:d,t:2,e:3:0:d",
        ],
    );
    assert_eq!(actual, [
        "E=send0:1:8[],send1:2:9[],timer2:200,end:2:9:done|Q=0:5,1:8|R=|W=1:2:retry:1|T=|N=3",
        "E=send0:1:8[],send1:2:9[],timer2:200,end:2:9:done,send3:1:8[],end:1:8:done,send4:0:5[]|Q=|R=4:0:5:0:live:0|W=|T=|N=5",
    ]);
}

#[test]
fn held_classes_do_not_reserve_group_capacity_and_releases_are_independent() {
    let actual = common::run("Sched", &[
        "lanes;hold:0,hold:1,hold:2,hold:4,hold:5,w:0:7,w:11:8,w:22:9,w:34:10,w:45:11,w:3:2,release:0,release:1,release:2,release:4,release:5,e:0:0:d",
        "lanes;h,h,w:3:10,w:13:20,w:14:30,l,l",
    ]);
    assert_eq!(actual, [
        "E=send0:3:2[],send1:11:8[],send2:22:9[],send3:34:10[],send4:45:11[],end:3:2:done,send5:0:7[]|Q=|R=1:11:8:0:live:0,2:22:9:0:live:0,3:34:10:0:live:0,4:45:11:0:live:0,5:0:7:0:live:0|W=|T=|N=6",
        "E=send0:14:30[],send1:3:10[]|Q=13:20|R=0:14:30:0:live:0,1:3:10:0:live:0|W=|T=|N=2",
    ]);
}

#[test]
fn simultaneous_same_key_jobs_are_distinguished_by_token_and_stage() {
    let actual = common::run(
        "Sched",
        &[
            "parallel;w:1:2,w:1:3,w:1:4,w:1:5,e:1:0:d,e:1:0:f",
            "parallel;w:1:2,w:1:3,w:1:4,e:0:0:c,u:1,e:2:0:r,e:2:c:d",
        ],
    );
    assert_eq!(actual, [
        "E=send0:1:2[],send1:1:3[],end:1:3:done,send2:1:5[]|Q=|R=0:1:2:0:live:0,2:1:5:0:live:0|W=|T=|N=3",
        "E=send0:1:2[],send1:1:3[],advance0/2:1,end:1:2:done|Q=|R=1:1:3:0:live:0|W=|T=|N=3",
    ]);
}

#[test]
fn keep_requeues_consumed_wants_behind_pending_work_and_merges_without_moving() {
    let actual = common::run(
        "Sched",
        &[
            "keep;w:1:7,w:2:8,e:0:0:f,t:1,e:2:0:d",
            "keep;w:1:7,w:1:2,w:2:8,h,e:0:0:f",
            "keep;w:1:7,w:1:9,w:2:8,h,e:0:0:f",
        ],
    );
    assert_eq!(actual, [
        "E=send0:1:7[],timer1:200,send2:2:8[],end:2:8:done,send3:1:7[]|Q=|R=3:1:7:0:live:1|W=1:-:retry:1|T=|N=4",
        "E=send0:1:7[],timer1:200|Q=1:7,2:8|R=|W=1:1:retry:1|T=|N=2",
        "E=send0:1:7[],timer1:200|Q=1:9,2:8|R=|W=1:1:retry:1|T=|N=2",
    ]);
}

#[test]
fn shown_retry_is_withdrawable_while_a_definite_answer_ends_without_backoff() {
    let actual = common::run(
        "Sched",
        &[
            "shown;w:1:9,w:2:8,e:0:0:f,withdraw:1,t:1,e:2:0:r",
            "shown;w:1:9,w:2:8,e:0:0:f,t:1,e:2:0:r,e:3:0:r",
        ],
    );
    assert_eq!(actual, [
        "E=send0:1:9[],timer1:200,send2:2:8[],end:2:8:definite|Q=|R=|W=1:-:retry:1|T=|N=3",
        "E=send0:1:9[],timer1:200,send2:2:8[],end:2:8:definite,send3:1:9[],end:1:9:definite|Q=|R=|W=|T=|N=4",
    ]);
}

#[test]
fn domain_arrival_clocks_can_fire_out_of_order_without_releasing_held_wants() {
    let actual = common::run(
        "Sched",
        &[
            "arrival;h,timer:4:40,w:4:1,timer:4:100,timer:4:40,w:4:9,t:2,t:0,t:2,l,t:1,e:3:0:d",
            "arrival;timer:7:0,timer:7:500,w:7:9,u:7,t:2,t:0,t:0",
            "arrival;w:1:1,e:0:0:d,w:1:2,e:1:0:r",
        ],
    );
    assert_eq!(actual, [
        "E=timer0:40,timer1:100,timer2:40,fire2:4,fire0:4,send3:4:9[],fire1:4,end:4:9:done|Q=|R=|W=|T=|N=4",
        "E=timer0:0,timer1:500,send2:7:9[],cancel2,fire0:7|Q=|R=|W=|T=1:7|N=3",
        "E=send0:1:1[],end:1:1:done,send1:1:2[],end:1:2:definite|Q=|R=|W=|T=|N=2",
    ]);
}

#[test]
fn lease_delay_cooldown_and_domain_timer_share_tokens_without_stealing_each_others_fires() {
    let actual = common::run(
        "Sched",
        &[
            "clock;w:1:2,timer:1:10,t:1,t:0,w:2:4,t:3,t:2,e:2:0:d,w:1:7,t:5,t:2,t:4",
            "clock;w:1:2,t:0,e:1:0:n:1,w:2:3,t:3,t:1,e:1:0:d",
        ],
    );
    assert_eq!(actual, [
        "E=timer0:10,timer1:10,fire1:1,send2:1:2[],timer2:25,timer3:10,send4:2:4[],timer4:25,end:1:2:done,timer5:60,send6:1:7[],timer6:25|Q=|R=4:2:4:0:expired:0,6:1:7:0:live:0|W=2:-:retry:0|T=|N=7",
        "E=timer0:10,send1:1:2[],timer1:25,advance1/2:1,timer3:10|Q=2:3|R=2:1:2:1:live:0|W=2:-:retry:0,1:-:retry:0|T=|N=4",
    ]);
}

#[test]
fn batch_retry_forgets_withdrawn_members_only_when_the_shared_timer_fires() {
    let actual = common::run(
        "Sched",
        &[
            "batch;h,w:1:1,w:2:2,l,e:0:0:f,u:2",
            "batch;h,w:1:1,w:2:2,l,e:0:0:f,u:2,t:1",
            "batch;h,w:1:1,w:2:2,l,e:0:0:f,u:2,w:2:7,t:1",
        ],
    );
    assert_eq!(actual, [
        "E=send0:1:1[2:2],timer1:200|Q=1:1|R=|W=1:1:retry:1,2:1:retry:1|T=|N=2",
        "E=send0:1:1[2:2],timer1:200,send2:1:1[]|Q=1:1|R=2:1:1:0:live:1|W=1:-:retry:1|T=|N=3",
        "E=send0:1:1[2:2],timer1:200,send2:1:1[2:7]|Q=1:1,2:7|R=2:1:1:0:live:1|W=1:-:retry:1,2:-:retry:1|T=|N=3",
    ]);
}

#[test]
fn stale_tokens_and_duplicate_fires_preserve_every_state_field_and_effect() {
    let actual = common::run("Sched", &[
        "clock;w:1:4,t:0,e:1:0:c,timer:3:50;w:1:4,t:0,e:1:0:c,timer:3:50,t:0,t:1,e:1:0:r,e:2:0:f",
        "arrival;timer:9:10,t:0;timer:9:10,t:0,t:0,t:3",
        "batch;h,w:1:2,w:2:3,l,e:0:0:f;h,w:1:2,w:2:3,l,e:0:0:f,e:0:0:d,t:0",
        "lanes;hold:4,w:4:8,w:11:5;hold:4,w:4:8,w:11:5,hold:4,release:2",
    ]);
    assert_eq!(actual, ["state=true effects=true"; 4]);
}

#[test]
fn holds_pending_batch_members_and_domain_deadlines_have_distinct_observable_contracts() {
    let actual = common::run(
        "Sched",
        &[
            "lanes;hold:1;hold:2",
            "batch;h,w:1:5,w:2:8,l;h,w:1:5,w:2:9,l",
            "arrival;timer:9:10;timer:9:50",
            "arrival;timer:9:10;timer:8:10",
            "lease;w:1:1;w:1:1,t:0",
            "retry;w:1:1,e:0:0:r;w:1:1,e:0:0:f",
        ],
    );
    assert_eq!(
        actual,
        [
            "state=false effects=true",
            "state=false effects=false",
            "state=true effects=false",
            "state=false effects=true",
            "state=false effects=true",
            "state=true effects=true",
        ]
    );
}
