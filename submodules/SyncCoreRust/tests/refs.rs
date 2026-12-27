mod common;

#[test]
fn newer_and_visible_wants_coalesce_while_stale_answers_are_ignored() {
    let actual = common::run("Refs", &[
        "w:r:41:2:b|w:r:41:1:b|w:r:41:2:v|w:r:41:5:b|w:r:41:4:v|a:0:900|a:1:901|k:0",
        "w:r:41:2:b|w:r:41:1:b|w:r:41:2:v|w:r:41:5:b|w:r:41:4:v|a:0:900|a:1:901|k:0|k:1|a:2:901|k:3",
    ]);
    assert_eq!(actual, [
        "send0:r41/2|-|-|-|-|commit1:r41/2=900|-|- W[r41/5v] R[1:r41/2b:c0] T[] N2",
        "send0:r41/2|-|-|-|-|commit1:r41/2=900|-|-|send2:r41/5|commit3:r41/5=901|- W[] R[] T[] N4",
    ]);
}

#[test]
fn visible_promotion_keeps_original_queue_position_across_reference_kinds() {
    let actual = common::run("Refs", &[
        "w:r:41:1:b|w:m:41:2:b|w:s:41:3:b|w:t:41:4:b|w:e:0:5:v|w:t:41:6:v|w:r:42:7:b",
        "w:r:41:1:b|w:m:41:2:b|w:s:41:3:b|w:t:41:4:b|w:e:0:5:v|w:t:41:6:v|w:r:42:7:b|d:m:41|a:0:70|k:4|d:s:41|a:3:71|k:7",
    ]);
    assert_eq!(actual, [
        "send0:r41/1|send1:m41/2|send2:s41/3|-|-|-|- W[t41/6v,e0/5v,r42/7b] R[0:r41/1b:r0,1:m41/2b:r0,2:s41/3b:r0] T[] N3",
        "send0:r41/1|send1:m41/2|send2:s41/3|-|-|-|-|cancel1+send3:t41/6|commit4:r41/1=70|send5:e0/5|cancel2+send6:r42/7|commit7:t41/6=71|- W[] R[5:e0/5v:r0,6:r42/7b:r0] T[] N8",
    ]);
}

#[test]
fn backoff_retries_latest_want_and_ignores_stale_timers() {
    let actual = common::run("Refs", &[
        "w:s:50:4:b|f:0|w:s:50:6:v|fire:99|fire:1|fire:1|f:2|w:r:50:2:b",
        "w:s:50:4:b|f:0|w:s:50:6:v|fire:99|fire:1|fire:1|f:2|w:r:50:2:b|fire:3|d:s:50|a:5:71|d:s:50",
    ]);
    assert_eq!(actual, [
        "send0:s50/4|timer1:200|-|-|send2:s50/6|-|timer3:400|send4:r50/2 W[s50/6v] R[4:r50/2b:r0] T[s50:3:2] N5",
        "send0:s50/4|timer1:200|-|-|send2:s50/6|-|timer3:400|send4:r50/2|send5:s50/6|cancel5|-|- W[] R[4:r50/2b:r0] T[] N6",
    ]);
}

#[test]
fn dropping_a_backed_off_key_invalidates_its_timer_and_failure_history() {
    let actual = common::run(
        "Refs",
        &[
            "w:e:0:0:v|f:0|d:e:0|fire:1",
            "w:e:0:0:v|f:0|d:e:0|fire:1|w:e:0:1:b|a:2:9",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:e0/0|timer1:200|-|- W[] R[] T[] N2",
            "send0:e0/0|timer1:200|-|-|send2:e0/1|commit3:e0/1=9 W[] R[3:e0/1b:c0] T[] N4",
        ]
    );
}

#[test]
fn too_old_commit_reasks_latest_generation_and_definite_failure_settles() {
    let actual = common::run("Refs", &[
        "w:t:42:9:b|a:0:90|w:t:42:11:v|old:1|a:2:92|d:t:42|w:t:42:13:b|x:3:400:IGNORED|k:3|x:4:403:FORBIDDEN|k:5",
    ]);
    assert_eq!(actual, [
        "send0:t42/9|commit1:t42/9=90|-|send2:t42/11|commit3:t42/11=92|-|-|-|send4:t42/13|reject5:t42/13=403:FORBIDDEN|- W[] R[] T[] N6",
    ]);
}

#[test]
fn hold_keeps_active_progress_and_waits_for_host_to_replay_background_want() {
    let actual = common::run(
        "Refs",
        &[
            "h:w:r:60:1:b|h:w:r:60:2:v|h:a:0:4|h:w:r:60:3:b|h:k:1",
            "h:w:r:60:1:b|h:w:r:60:2:v|h:a:0:4|h:w:r:60:3:b|h:k:1|w:r:60:3:b",
        ],
    );
    assert_eq!(
        actual,
        [
            "-|send0:r60/2|commit1:r60/2=4|-|- W[] R[] T[] N2",
            "-|send0:r60/2|commit1:r60/2=4|-|-|send2:r60/3 W[] R[2:r60/3b:r0] T[] N3",
        ]
    );
}

#[test]
fn flood_and_transient_failures_back_off_independent_keys() {
    let actual = common::run("Refs", &[
        "w:r:10:1:b|w:t:20:2:v|w:s:30:3:b|w:m:40:4:b|flood:0:900|f:1|a:0:99|fire:3|flood:6:1|fire:5",
    ]);
    assert_eq!(actual, [
        "send0:r10/1|send1:t20/2|send2:s30/3|-|timer3:200+send4:m40/4|timer5:200|-|send6:r10/1|timer7:400|send8:t20/2 W[r10/1b] R[2:s30/3b:r0,4:m40/4b:r0,8:t20/2v:r1] T[r10:7:2,t20:-:1] N9",
    ]);
}

#[test]
fn elapsed_timer_keeps_want_ready_for_a_slot_and_queued_drop_clears_its_want() {
    let actual = common::run("Refs", &[
        "w:e:0:7:v|f:0|w:r:1:1:b|w:m:2:1:b|w:s:3:1:b|w:t:4:1:b|fire:1",
        "w:e:0:7:v|f:0|w:r:1:1:b|w:m:2:1:b|w:s:3:1:b|w:t:4:1:b|fire:1|f:0|d:m:2|fire:1|x:5:410:GONE|d:t:4|k:6",
    ]);
    assert_eq!(actual, [
        "send0:e0/7|timer1:200|send2:r1/1|send3:m2/1|send4:s3/1|-|- W[e0/7v,t4/1b] R[2:r1/1b:r0,3:m2/1b:r0,4:s3/1b:r0] T[e0:-:1] N5",
        "send0:e0/7|timer1:200|send2:r1/1|send3:m2/1|send4:s3/1|-|-|-|cancel3+send5:e0/7|-|reject6:e0/7=410:GONE|-|- W[] R[2:r1/1b:r0,4:s3/1b:r0] T[] N7",
    ]);
}

#[test]
fn applied_and_too_old_commits_both_reset_retry_history() {
    let actual = common::run(
        "Refs",
        &[
            "w:r:70:1:v|f:0|fire:1|f:2|fire:3|a:4:18|f:5|w:r:70:2:v|k:5|f:6",
            "w:r:70:1:v|f:0|fire:1|f:2|fire:3|a:4:18|old:5|k:5|f:6",
        ],
    );
    assert_eq!(actual, [
        "send0:r70/1|timer1:200|send2:r70/1|timer3:400|send4:r70/1|commit5:r70/1=18|-|-|send6:r70/2|timer7:200 W[r70/2v] R[] T[r70:7:1] N8",
        "send0:r70/1|timer1:200|send2:r70/1|timer3:400|send4:r70/1|commit5:r70/1=18|send6:r70/1|-|timer7:200 W[r70/1v] R[] T[r70:7:1] N8",
    ]);
}

#[test]
fn dropping_during_commit_discards_queued_generation_and_backoff_history() {
    let actual = common::run(
        "Refs",
        &[
            "w:r:24:2:b|f:0|fire:1|a:2:5|w:r:24:3:v|d:r:24",
            "w:r:24:2:b|f:0|fire:1|a:2:5|w:r:24:3:v|d:r:24|a:3:99|k:3|w:r:24:4:b|a:2:11|f:4",
        ],
    );
    assert_eq!(actual, [
        "send0:r24/2|timer1:200|send2:r24/2|commit3:r24/2=5|-|- W[] R[3:r24/2b:c1] T[] N4",
        "send0:r24/2|timer1:200|send2:r24/2|commit3:r24/2=5|-|-|-|-|send4:r24/4|-|timer5:200 W[r24/4b] R[] T[r24:5:1] N6",
    ]);
}

#[test]
fn hold_defers_new_background_generation_and_runs_existing_retry_to_completion() {
    let actual = common::run(
        "Refs",
        &["w:m:12:9:b|f:0|h:w:m:12:10:b|h:fire:1|h:x:2:404:MISSING|h:k:3|w:m:12:10:b"],
    );
    assert_eq!(actual, [
        "send0:m12/9|timer1:200|-|send2:m12/9|reject3:m12/9=404:MISSING|-|send4:m12/10 W[] R[4:m12/10b:r0] T[] N5",
    ]);
}

#[test]
fn repeated_failures_reach_and_hold_the_retry_delay_cap() {
    let traces: Vec<_> = [24, 25, 26]
        .into_iter()
        .map(|failures| {
            let mut trace = String::from("last|w:e:0:3:v");
            for attempt in 0..failures {
                let request_token = attempt * 2;
                trace.push_str(&format!("|f:{request_token}"));
                if attempt + 1 < failures {
                    let timer_token = request_token + 1;
                    trace.push_str(&format!("|fire:{timer_token}"));
                }
            }
            trace
        })
        .collect();
    let inputs: Vec<_> = traces.iter().map(String::as_str).collect();
    let actual = common::run("Refs", &inputs);
    assert_eq!(
        actual,
        [
            "timer47:4800 W[e0/3v] R[] T[e0:47:24] N48",
            "timer49:5000 W[e0/3v] R[] T[e0:49:25] N50",
            "timer51:5000 W[e0/3v] R[] T[e0:51:26] N52",
        ]
    );
}
