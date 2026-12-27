mod common;

#[test]
fn expired_lease_releases_capacity_while_an_aliased_delay_and_cooldown_keep_the_slot() {
    let expired = concat!(
        "leased;step;want:10:5,timer:10:7,fire:1,fire:0,want:11:9,want:1:11,",
        "fire:2,fire:3,fire:2"
    );
    let resumed = format!("{expired},done:2,clear:11,done:4,fire:5,fire:6");
    let actual = common::run("SchedulerGeneric", &[expired, &resumed]);
    assert_eq!(
        actual,
        [
            concat!(
                "timer:0/30;timer:1/7;fire:1:10;send:2:10/5[];timer:2/90;timer:3/30;send:4:1/11[]",
                "|Q=11/9|R=2:10/5:0:0:true[];4:1/11:0:0:false[]|W=11:-:wait:0|T=|H=false|N=5"
            ),
            concat!(
                "timer:0/30;timer:1/7;fire:1:10;send:2:10/5[];timer:2/90;timer:3/30;send:4:1/11[];",
                "done:10/5;timer:5/70;done:1/11;send:6:11/9[];timer:6/90",
                "|Q=|R=6:11/9:0:0:true[]|W=|T=|H=false|N=7"
            ),
        ]
    );
}

#[test]
fn retained_batch_retry_discards_the_withdrawn_member_when_its_timer_fires() {
    let expired = concat!(
        "retained;step;hold,want:1:5,want:2:7,release,hold,want:2:17,fail:0,",
        "unwant:2,want:3:13,timer:2:1,fire:1,fire:2"
    );
    let committed = format!("{expired},release,commit:3,done:3,done:4,committed:4");
    let actual = common::run("SchedulerGeneric", &[expired, &committed]);
    assert_eq!(
        actual,
        [
            concat!(
                "send:0:1/5[2/7];timer:1/200;timer:2/1;fire:2:2",
                "|Q=1/5,3/13|R=|W=1:-:wait:1|T=|H=true|N=3"
            ),
            concat!(
                "send:0:1/5[2/7];timer:1/200;timer:2/1;fire:2:2;send:3:1/5[];",
                "advance:3/4:1;done:1/5;send:5:3/13[]",
                "|Q=3/13|R=5:3/13:0:0:false[]|W=|T=|H=false|N=6"
            ),
        ]
    );
}

#[test]
fn preemption_frees_a_slot_for_its_best_pending_want_and_protects_a_commit() {
    let pending = concat!(
        "priority;step;want:10:50,want:11:10,want:12:29,want:10:2,want:13:1,",
        "commit:2,want:14:0,done:0,done:3"
    );
    let dropped = format!("{pending},committed:3,drop:10,done:4");
    let actual = common::run("SchedulerGeneric", &[pending, &dropped]);
    assert_eq!(
        actual,
        [
            concat!(
                "send:0:10/50[];cancel:0;send:1:11/10[];cancel:1;send:2:13/1[];advance:2/3:13",
                "|Q=12/29,10/2,14/0|R=3:13/1:commit:0:false[]|W=|T=|H=false|N=4"
            ),
            concat!(
                "send:0:10/50[];cancel:0;send:1:11/10[];cancel:1;send:2:13/1[];advance:2/3:13;",
                "done:13/1;send:4:14/0[];cancel:4;send:5:10/2[]",
                "|Q=12/29|R=5:10/2:0:0:false[]|W=|T=|H=false|N=6"
            ),
        ]
    );
}

#[test]
fn replacement_requeues_at_the_policy_end_and_only_clears_its_own_failure_history() {
    let events = "step;want:4:40,want:5:50,hold,fail:0,fire:1,release,again:2:70";
    let front = format!("front;{events}");
    let back = format!("back;{events}");
    let keep = format!("keep;{events}");
    let actual = common::run("SchedulerGeneric", &[&front, &back, &keep]);
    let back_observation = concat!(
        "send:0:4/40[];timer:1/200;send:2:5/50[];send:3:4/40[]",
        "|Q=5/70|R=3:4/40:0:1:false[]|W=4:-:wait:1|T=|H=false|N=4"
    );
    assert_eq!(
        actual,
        [
            concat!(
                "send:0:4/40[];timer:1/200;send:2:4/40[];send:3:4/70[]",
                "|Q=5/50|R=3:4/70:0:0:false[]|W=|T=|H=false|N=4"
            ),
            back_observation,
            back_observation,
        ]
    );
}

#[test]
fn atomic_inputs_remove_pending_work_before_any_request_starts() {
    let events = "want:1:5,timer:1:3,want:2:2,withdraw:1,want:3:4,fire:0,fire:1";
    let step = format!("batch;step;{events}");
    let batch = format!("batch;batch;{events}");
    let actual = common::run("SchedulerGeneric", &[&step, &batch]);
    assert_eq!(
        actual,
        [
            "send:0:1/5[];timer:1/3;fire:1:1|Q=2/2,3/4|R=0:1/5:0:0:false[]|W=|T=|H=false|N=2",
            "timer:0/3;fire:0:1;send:1:2/2[]|Q=3/4|R=1:2/2:0:0:false[]|W=|T=|H=false|N=2",
        ]
    );
}

#[test]
fn definite_pause_survives_cooldown_clear_and_keeps_domain_timer_identity() {
    let actual = common::run(
        "SchedulerGeneric",
        &[concat!(
            "paused;step;want:7:90,want:7:93,want:8:4,reject:0,clear:7,done:2,",
            "fire:1,unwant:7,drop:7,timer:7:5,reject:3,fire:4"
        )],
    );
    assert_eq!(
        actual,
        [concat!(
            "send:0:7/90[];reject:7/90;timer:1/45;send:2:8/4[];done:8/4;send:3:7/93[];",
            "timer:4/5;reject:7/93;timer:5/45;fire:4:7|Q=|R=|W=7:5:wait:0|T=|H=false|N=6"
        )]
    );
}
