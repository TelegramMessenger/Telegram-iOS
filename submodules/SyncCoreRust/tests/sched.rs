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
