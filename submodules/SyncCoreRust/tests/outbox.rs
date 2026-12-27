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

#[test]
fn transient_and_flood_wait_retries_share_a_curve_that_caps_at_five_seconds() {
    let mut script = String::from("a:r:1:5:5");
    let delays = [
        200, 400, 600, 800, 1_000, 1_200, 1_400, 1_600, 1_800, 2_000, 2_200, 2_400, 2_600, 2_800,
        3_000, 3_200, 3_400, 3_600, 3_800, 4_000, 4_200, 4_400, 4_600, 4_800, 5_000, 5_000,
    ];
    let mut effects = vec![String::from("send0:r1:5-5")];
    for (attempt, delay) in delays.into_iter().enumerate() {
        let request = attempt * 2;
        let timer = request + 1;
        if attempt % 2 == 0 {
            script.push_str(&format!(",f:{request}"));
        } else {
            script.push_str(&format!(",fw:{request}:900"));
        }
        effects.push(format!("timer{timer}:{delay}"));
        if attempt + 1 < delays.len() {
            script.push_str(&format!(",t:{timer}"));
            effects.push(format!("send{}:r1:5-5", request + 2));
        }
    }

    let actual = common::run("Outbox", &[&script]);

    assert_eq!(
        actual,
        [format!(
            "E={}|Q=r1:5-5|R=|W=r1:51:26|N=52",
            effects.join(",")
        )]
    );
}

#[test]
fn removing_a_backed_off_slot_forgets_its_timer_waiting_entries_and_failures() {
    let actual = common::run(
        "Outbox",
        &["a:r:2:7:7,a:r:2:8:8,f:0,x:r:2,t:1,a:r:2:9:9,ok:0:99,f:2,t:1,t:3"],
    );

    assert_eq!(actual, [
        "E=send0:r2:7-7,timer1:200,send2:r2:9-9,timer3:200,send4:r2:9-9|Q=|R=4/4:request:r2:9-9:1|W=r2:-:1|N=5",
    ]);
}

#[test]
fn removing_a_request_cancels_it_but_removing_a_commit_only_clears_queued_work() {
    let actual = common::run(
        "Outbox",
        &[
            "a:r:2:7:7,a:r:2:8:8,a:c:2:5:5,x:r:2,ok:0:90,c:0,a:r:2:9:9",
            "a:v:1:7:7,ok:0:90,a:v:1:8:8,x:v:1,a:v:1:9:9,a:c:1:10:10,c:0,d:1:500,c:1",
        ],
    );

    assert_eq!(actual, [
        "E=send0:r2:7-7,send1:c2:5-5,cancel0,send2:r2:9-9|Q=|R=1/1:request:c2:5-5:0,2/2:request:r2:9-9:0|W=|N=3",
        "E=send0:v1:7-7,ok1/0:v1:7-7:90,send2:c1:10-10,send3:v1:9-9|Q=|R=2/2:request:c1:10-10:0,3/3:request:v1:9-9:0|W=|N=4",
    ]);
}

#[test]
fn app_log_delay_expires_during_foreground_work_and_covers_the_append_queue() {
    let actual = common::run(
        "Outbox",
        &["a:l:0:1:1,a:l:0:2:2,a:b:3:4:4,a:c:8:9:9,t:0,ok:2:90,c:3,ok:4:91,c:5"],
    );

    assert_eq!(actual, [
        "E=timer0:30000,send1:b3:4-4,send2:c8:9-9,ok3/2:c8:9-9:90,send4:l:1-1,ok5/4:l:1-1:91,send6:l:2-2|Q=|R=1/1:request:b3:4-4:0,6/6:request:l:2-2:0|W=|N=7",
    ]);
}

#[test]
fn delayed_slot_coalesces_flood_wait_retries_without_starting_another_debounce_timer() {
    let actual = common::run(
        "Outbox",
        &["a:p:4:20:20,t:0,fw:1:900,a:p:4:21:22,a:p:4:19:19,t:2,ok:3:42,c:4"],
    );

    assert_eq!(
        actual,
        ["E=timer0:2000,send1:p4:20-20,timer2:200,send3:p4:19-22,ok4/3:p4:19-22:42|Q=|R=|W=|N=5",]
    );
}

#[test]
fn saved_sticker_jobs_keep_distinct_queue_entries_across_retry_and_commits() {
    let actual = common::run(
        "Outbox",
        &["a:s:0:1:1,a:s:0:2:2,a:s:0:3:3,a:s:0:2:2,fw:0:7,t:1,ok:2:1,c:3,ok:4:2,c:5"],
    );

    assert_eq!(actual, [
        "E=send0:s:1-1,timer1:200,send2:s:1-1,ok3/2:s:1-1:1,send4:s:2-2,ok5/4:s:2-2:2,send6:s:3-3|Q=|R=6/6:request:s:3-3:0|W=|N=7",
    ]);
}
