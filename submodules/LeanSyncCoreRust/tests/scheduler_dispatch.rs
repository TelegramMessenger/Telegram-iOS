mod common;

#[test]
fn constructor_dispatch_extracts_each_command_and_preserves_nested_callback_fields() {
    let actual = common::run(
        "SchedulerDispatch",
        &[
            "inspect want:4:9.2",
            "inspect unwant:4",
            "inspect answer:17:3:next/18446744073709551616",
            "inspect answer:18:4:commit",
            "inspect answer:19:commit:done",
            "inspect answer:20:5:again/0.2/keep",
            "inspect answer:21:6:again/-/reset",
            "inspect answer:22:0:fail",
            "inspect answer:23:7:reject",
            "inspect fire:18446744073709551616",
            "inspect hold:visible",
            "inspect release:refs",
            "inspect timer:8:0",
            "inspect withdraw:0",
            "inspect drop:5",
            "inspect clear:7",
        ],
    );
    assert_eq!(
        actual,
        [
            "want:4/9.2",
            "unwant:4",
            "answer:17:3:next/18446744073709551616",
            "answer:18:4:commit",
            "answer:19:commit:done",
            "answer:20:5:again/0.2/true",
            "answer:21:6:again/-/false",
            "answer:22:0:transient",
            "answer:23:7:definite",
            "fire:18446744073709551616",
            "hold:visible:true",
            "hold:refs:false",
            "timer:8/0",
            "withdraw:0",
            "drop:5",
            "clear:7",
        ]
    );
}

#[test]
fn interleaved_timer_kinds_reschedule_only_their_jobs_and_advance_the_selected_token() {
    let waiting = concat!(
        "flow parallel want:1:7.2,want:2:8.4,want:3:9.1,hold:refs,want:4:13.6,",
        "answer:0:0:fail,answer:1:0:fail,timer:9:50,timer:8:12,fire:6,fire:3"
    );
    let resumed = format!(
        "{waiting},fire:4,release:refs,fire:8,answer:7:0:next/3,answer:7:0:done,\
         answer:10:0:done,answer:10:3:commit,answer:11:commit:done"
    );
    let actual = common::run("SchedulerDispatch", &[waiting, &resumed]);
    let effects = concat!(
        "send:0:1/7.2[];timer:0/30;send:1:2/8.4[];timer:1/30;send:2:3/9.1[];",
        "timer:3/200;timer:4/200;timer:5/50;timer:6/12;fire:6:8"
    );
    assert_eq!(
        actual,
        [
            format!("{effects}|Q=4/13.6,1/7.2,2/8.4|R=2:3/9.1:0:0:false[]|W=2:4:1:false,1:-:1:false|T=5:9|H=refs|N=7"),
            format!(
                "{effects};send:7:4/13.6[];send:8:1/7.2[];timer:8/30;send:9:2/8.4[];timer:9/30;\
                 advance:7/10:4;advance:10/11:4;end:4/13.6:done|Q=|\
                 R=2:3/9.1:0:0:false[];8:1/7.2:0:1:true[];9:2/8.4:0:1:false[]|W=2:-:1:false,1:-:1:false|T=5:9|H=|N=12"
            ),
        ]
    );
}

#[test]
fn clearing_an_unrelated_slot_preserves_both_cooldown_and_backoff() {
    let pending =
        "flow keep want:1:5.9,answer:0:0:done,want:1:6.8,want:2:7.7,answer:2:0:fail,drop:3,clear:3";
    let fired = format!("{pending},fire:1,fire:3,unwant:2");
    let cleared = format!("{pending},clear:1,fire:1,fire:3,unwant:2");
    let actual = common::run("SchedulerDispatch", &[pending, &fired, &cleared]);
    let effects = "send:0:1/5.9[];end:1/5.9:done;timer:1/25;send:2:2/7.7[];timer:3/200";
    let resumed = format!("{effects};send:4:1/6.8[];send:5:2/7.7[];cancel:5|Q=1/6.8|R=4:1/6.8:0:0:false[]|W=|T=|H=|N=6");
    assert_eq!(
        actual,
        [
            format!("{effects}|Q=1/6.8,2/7.7|R=|W=2:3:1:false,1:1:0:true|T=|H=|N=4"),
            resumed.clone(),
            resumed,
        ]
    );
}

#[test]
fn the_oldest_ready_policy_ranks_candidates_even_when_they_belong_to_other_groups() {
    let actual = common::run(
        "SchedulerDispatch",
        &[concat!(
            "flow rank hold:refs,hold:visible,want:10:7.0,want:20:8.4,want:21:9.2,want:30:11.1,",
            "release:visible,release:refs,answer:1:0:done"
        )],
    );
    assert_eq!(
        actual,
        [concat!(
            "send:0:30/11.1[];send:1:21/9.2[];send:2:10/7.0[];end:21/9.2:done;send:3:20/8.4[]",
            "|Q=|R=0:30/11.1:0:0:false[];2:10/7.0:0:0:false[];3:20/8.4:0:0:false[]|W=|T=|H=|N=4"
        )]
    );
}

#[test]
fn a_multistage_batch_replaces_only_the_primary_want_and_retains_member_order() {
    let actual = common::run(
        "SchedulerDispatch",
        &[concat!(
            "flow batch hold:refs,want:1:9.6,want:2:10.1,want:3:11.2,want:2:8.0,release:refs,",
            "want:4:15.6,answer:0:0:next/2,answer:0:0:commit,answer:1:2:again/12.4/reset,drop:4,answer:3:0:reject"
        )],
    );
    assert_eq!(
        actual,
        [concat!(
            "send:0:1/9.6[2/10.0,3/11.2];advance:0/1:1;send:2:4/15.6[];cancel:2;",
            "send:3:1/12.4[2/10.0,3/11.2];end:1/12.4:definite|Q=|R=|W=|T=|H=|N=4"
        )]
    );
}
