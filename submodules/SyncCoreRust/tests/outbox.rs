mod common;

#[test]
fn pending_foreground_debounce_blocks_background_until_the_slot_is_removed() {
    let actual = common::run(
        "Outbox",
        &["a:p:0:8:8,a:b:4:5:5", "a:p:0:8:8,a:b:4:5:5,x:p:0,t:0"],
    );

    assert_eq!(
        actual,
        [
            "E=timer0:2000|Q=p0:8-8,b4:5-5|R=|W=p0:0:0|N=1",
            "E=timer0:2000,send1:b4:5-5|Q=|R=1/1:request:b4:5-5:0|W=|N=2",
        ]
    );
}

#[test]
fn covered_ranges_are_ignored_and_pending_ranges_merge_while_the_head_commits() {
    let actual = common::run(
        "Outbox",
        &[
            "a:c:3:10:12,a:c:3:11:11,a:c:3:15:17,a:c:3:13:14,a:c:3:14:16,ok:0:42,ok:1:30,c:0",
            "a:c:3:10:12,a:c:3:11:11,a:c:3:15:17,a:c:3:13:14,a:c:3:14:16,ok:0:42,ok:1:30,c:0,c:1",
        ],
    );

    assert_eq!(
        actual,
        [
            "E=send0:c3:10-12,ok1/0:c3:10-12:42|Q=c3:13-17|R=1/0:commit:c3:10-12:0|W=|N=2",
            "E=send0:c3:10-12,ok1/0:c3:10-12:42,send2:c3:13-17|Q=|R=2/2:request:c3:13-17:0|W=|N=3",
        ]
    );
}

#[test]
fn superseded_pin_request_rearms_only_its_own_folder_timer() {
    let actual = common::run(
        "Outbox",
        &["a:p:1:7:7,a:p:2:9:9,t:0,a:p:1:8:8,ok:2:22,t:0,t:1,t:3"],
    );

    assert_eq!(actual, [
        "E=timer0:2000,timer1:2000,send2:p1:7-7,cancel2,timer3:2000,send4:p2:9-9,send5:p1:7-8|Q=|R=4/4:request:p2:9-9:0,5/5:request:p1:7-8:0|W=p1:-:0,p2:-:0|N=6",
    ]);
}

#[test]
fn retry_rejoins_a_full_queue_ahead_of_newer_entries_in_its_slot() {
    let actual = common::run(
        "Outbox",
        &["a:r:1:4:4,a:r:1:5:5,a:c:2:7:7,a:v:3:9:9,a:s:0:1:1,f:0,t:3,ok:1:20,c:5"],
    );

    assert_eq!(actual, [
        "E=send0:r1:4-4,send1:c2:7-7,send2:v3:9-9,timer3:200,send4:s:1-1,ok5/1:c2:7-7:20,send6:r1:4-4|Q=r1:5-5|R=2/2:request:v3:9-9:0,4/4:request:s:1-1:0,6/6:request:r1:4-4:1|W=r1:-:1|N=7",
    ]);
}

#[test]
fn successful_commit_resets_backoff_and_a_definite_failure_does_not_retry() {
    let actual = common::run(
        "Outbox",
        &["a:r:2:8:8,a:r:2:9:9,f:0,t:1,f:2,t:3,ok:4:6,c:5,f:6,t:1,t:7,d:8:403,c:9"],
    );

    assert_eq!(actual, [
        "E=send0:r2:8-8,timer1:200,send2:r2:8-8,timer3:400,send4:r2:8-8,ok5/4:r2:8-8:6,send6:r2:9-9,timer7:200,send8:r2:9-9,reject9/8:r2:9-9:403:denied|Q=|R=|W=|N=10",
    ]);
}
