mod common;

#[test]
fn front_retry_keeps_only_ready_batch_members_and_reinserts_them_before_unrelated_work() {
    let batch =
        "front;hold,holdVisible,want:1:10,want:3:30,want:2:20,want:9:90,want:4:40,release,fail:0";
    let resumed = format!("{batch},fire:1,done:2");
    let actual = common::run("SchedulerEdges", &[batch, &resumed]);
    assert_eq!(
        actual,
        [
            concat!(
                "send0:1:10[3:30,2:20];timer1:200;send2:4:40[]|Q=2:20,3:30,1:10,9:90",
                "|R=2:4:40:0:0:false[]|W=1:1:retry:1,3:1:retry:1,2:1:retry:1|T=|H=visible|N=3"
            ),
            concat!(
                "send0:1:10[3:30,2:20];timer1:200;send2:4:40[];done:4:40;send3:2:20[]",
                "|Q=3:30,1:10,9:90|R=3:2:20:0:1:false[]|W=1:-:retry:1,3:-:retry:1,2:-:retry:1|T=|H=visible|N=4"
            ),
        ]
    );
}

#[test]
fn a_retrying_batch_member_carries_its_failure_history_into_the_whole_request() {
    let actual = common::run(
        "SchedulerEdges",
        &[concat!(
            "back;want:2:20,fail:0,hold,withdraw:2,want:1:10,want:2:21,want:3:30,",
            "fire:1,release,fail:2,fire:1"
        )],
    );
    assert_eq!(
        actual,
        [concat!(
            "send0:2:20[];timer1:200;send2:1:10[2:21,3:30];timer3:400",
            "|Q=1:10,2:21,3:30|R=|W=1:3:retry:2,2:3:retry:2,3:3:retry:2|T=|H=|N=4"
        )]
    );
}

#[test]
fn a_running_batch_member_blocks_idle_work_in_its_own_group_only() {
    let actual = common::run(
        "SchedulerEdges",
        &[
            "groups;hold,want:1:8,want:2:9,want:9:12,want:19:17,release",
            "groups;hold,want:1:8,want:2:9,want:9:12,want:19:17,release,commit:0,done:2,committed:2",
        ],
    );
    assert_eq!(
        actual,
        [
            concat!(
                "send0:1:8[2:9];send1:19:17[]|Q=9:12",
                "|R=0:1:8:0:0:false[2:9];1:19:17:0:0:false[]|W=|T=|H=|N=2"
            ),
            concat!(
                "send0:1:8[2:9];send1:19:17[];advance0/2:1;done:1:8;send3:9:12[]",
                "|Q=|R=1:19:17:0:0:false[];3:9:12:0:0:false[]|W=|T=|H=|N=4"
            ),
        ]
    );
}

#[test]
fn unwanting_a_batch_member_keeps_the_primary_request_running() {
    let running = "back;hold,want:1:10,want:2:20,release,want:2:21,unwant:2";
    let cancelled = format!("{running},want:2:22,unwant:1,done:0");
    let actual = common::run("SchedulerEdges", &[running, &cancelled]);
    assert_eq!(
        actual,
        [
            "send0:1:10[2:20]|Q=|R=0:1:10:0:0:false[2:20]|W=|T=|H=|N=1",
            "send0:1:10[2:20];cancel0;send1:2:22[]|Q=|R=1:2:22:0:0:false[]|W=|T=|H=|N=2",
        ]
    );
}

#[test]
fn dropping_either_slot_alias_cancels_requests_but_leaves_queued_work_and_commits() {
    let actual = common::run(
        "SchedulerEdges",
        &[
            "alias;want:10:8,want:11:6,drop:11,done:0",
            "alias;want:11:8,want:10:6,drop:10,done:0",
            "alias;want:10:8,want:11:6,commit:0,drop:11,done:1",
            "alias;want:10:8,want:11:6,commit:0,drop:11,committed:1",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:10:8[];cancel0;send1:11:6[]|Q=|R=1:11:6:0:0:false[]|W=|T=|H=|N=2",
            "send0:11:8[];cancel0;send1:10:6[]|Q=|R=1:10:6:0:0:false[]|W=|T=|H=|N=2",
            "send0:10:8[];advance0/1:10|Q=11:6|R=1:10:8:commit:0:false[]|W=|T=|H=|N=2",
            concat!(
                "send0:10:8[];advance0/1:10;done:10:8;send2:11:6[]",
                "|Q=|R=2:11:6:0:0:false[]|W=|T=|H=|N=3"
            ),
        ]
    );
}

#[test]
fn superseding_an_aliased_request_folds_its_want_into_the_replacement_key() {
    let actual = common::run(
        "SchedulerEdges",
        &[
            "supersede;want:10:40,want:11:5,done:0",
            "supersede;want:10:40,commit:0,want:11:5,committed:1",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:10:40[];cancel0;send1:11:40[]|Q=|R=1:11:40:0:0:false[]|W=|T=|H=|N=2",
            concat!(
                "send0:10:40[];advance0/1:10;done:10:40;send2:11:5[]",
                "|Q=|R=2:11:5:0:0:false[]|W=|T=|H=|N=3"
            ),
        ]
    );
}

#[test]
fn clearing_an_alias_ends_cooldown_and_dropping_it_ends_backoff() {
    let cooled = "cooldown;want:12:8,reject:0,want:13:6,drop:13,fire:0";
    let failed = format!("{cooled},clear:13,timer:13:20,fail:2,clear:12,fire:3");
    let dropped = format!("{failed},drop:12,fire:4");
    let actual = common::run("SchedulerEdges", &[cooled, &failed, &dropped]);
    assert_eq!(
        actual,
        [
            "send0:12:8[];rejected:12:8;timer1:70|Q=13:6|R=|W=12:1:cooldown:0|T=|H=|N=2",
            concat!(
                "send0:12:8[];rejected:12:8;timer1:70;send2:13:6[];timer3:20;timer4:200;fire3:13",
                "|Q=13:6|R=|W=13:4:retry:1|T=|H=|N=5"
            ),
            concat!(
                "send0:12:8[];rejected:12:8;timer1:70;send2:13:6[];timer3:20;timer4:200;fire3:13;send5:13:6[]",
                "|Q=|R=5:13:6:0:0:false[]|W=|T=|H=|N=6"
            ),
        ]
    );
}

#[test]
fn completing_a_request_preserves_an_active_delay_created_by_its_waiting_alias() {
    let active = "delay;want:12:8,fire:0,want:13:9,done:1";
    let resumed = format!("{active},fire:2,done:3");
    let actual = common::run("SchedulerEdges", &[active, &resumed]);
    assert_eq!(
        actual,
        [
            "timer0:80;send1:12:8[];timer2:80;done:12:8|Q=13:9|R=|W=13:2:retry:0|T=|H=|N=3",
            "timer0:80;send1:12:8[];timer2:80;done:12:8;send3:13:9[];done:13:9|Q=|R=|W=|T=|H=|N=4",
        ]
    );
}
