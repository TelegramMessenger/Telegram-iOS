mod common;

fn check(cases: &[(&str, &str)]) {
    let inputs: Vec<_> = cases.iter().map(|(input, _)| *input).collect();
    let observed = common::run("AccountCalls", &inputs);
    for ((input, expected), actual) in cases.iter().zip(observed) {
        assert_eq!(actual, *expected, "{input}");
    }
}

#[test]
fn callback_handlers_leave_absent_and_unstarted_heads_untouched() {
    let callbacks = [
        "direct:read:0:1.2.3.4:0",
        "direct:fail:0",
        "direct:apply:0:7:1",
        "direct:reject:0:2.3.4.5",
        "direct:drop:0",
        "direct:timer:0",
        "direct:reset:0:1.2.3.4",
        "direct:chain:0:1",
        "direct:receipt:0:0",
        "direct:done:0",
        "direct:probe:0",
        "extension:read:0:-:-",
        "extension:page:0:2.3.4.5",
        "extension:apply:0:0:1",
        "extension:drop:0",
        "extension:reject:0:2.3.4.5",
    ];
    let mut cases = Vec::new();
    for callback in callbacks {
        cases.push((
            format!("app,{callback},state,launch"),
            "-/0/0/0/catching/-/-/|read0",
        ));
        cases.push((
            format!("app,queue:41,{callback},state,start"),
            "-/0/1/0/catching/-/-/|custom0:41",
        ));
    }
    check(
        &cases
            .iter()
            .map(|(input, result)| (input.as_str(), *result))
            .collect::<Vec<_>>(),
    );
}

#[test]
fn matching_tokens_do_not_authorize_callbacks_for_the_wrong_running_phase() {
    let wrong = "read:0:7.8.9.1:0,fail:0,apply:0:3:0,reject:0:2.3.4.5,drop:0,timer:0,reset:0:1.1.1.1,chain:0:1,receipt:0:7,probe:0";
    let app = format!("app,custom:8,{wrong},state,done:0,state");
    let ext = format!("ext,custom:8,{wrong},state,done:0,state");
    let expected = "custom0:8|0/1/1/0/catching/-/-/|-/1/0/0/catching/-/-/";
    check(&[
        (&app,expected),(&ext,expected),
        ("app,launch,done:0,chain:0:0,timer:0,reset:0:-,probe:0,receipt:0:-,read:0:-:-,state",
         "read0|page1:50.32|1/2/1/0/catching/-/-/"),
        ("ext,launch,read:9:-:-,read:0:1.2.3.4:0,long:0:9,drop:0,apply:1:4:0,read:1:-:-,fail:1,state",
         "read0|diff1:1.2.3.4:0|timer2:200|2/3/1/0/catching/1.2.3.4/-/"),
    ]);
}

#[test]
fn retry_backoff_saturates_on_actual_callbacks_and_preserves_zero_limit_and_basis() {
    let mut actions = vec![
        "ext".to_owned(),
        "launch".to_owned(),
        "read:0:1.2.3.4:0".to_owned(),
        "store:9.8.7.6".to_owned(),
    ];
    let mut expected = vec!["read0".to_owned(), "diff1:1.2.3.4:0".to_owned()];
    let delays = [
        200, 400, 600, 800, 1000, 1200, 1400, 1600, 1800, 2000, 2200, 2400, 2600, 2800, 3000, 3200,
        3400, 3600, 3800, 4000, 4200, 4400, 4600, 4800, 5000, 5000, 5000,
    ];
    for (index, delay) in delays.into_iter().enumerate() {
        let request = 2 * index + 1;
        let timer = request + 1;
        actions.push(format!("flood:{request}:9999"));
        actions.push(format!("timer:{request}"));
        actions.push(format!("timer:{timer}"));
        expected.push(format!("timer{timer}:{delay}"));
        expected.push(format!("diff{}:1.2.3.4:0", timer + 1));
    }
    actions.extend(["state", "rpc:55:406:AUTH_KEY_DUPLICATED", "state"].map(str::to_owned));
    expected.extend(
        [
            "55/56/1/0/catching/9.8.7.6/-/",
            "idle",
            "-/56/0/0/idle/9.8.7.6/-/",
        ]
        .map(str::to_owned),
    );
    check(&[(&actions.join(","), &expected.join("|"))]);
}

#[test]
fn first_page_retries_mismatched_answers_and_carries_failures_across_empty_installs() {
    check(&[
        ("app,launch,read:0:-:0,long:1:99,timer:2,rpc:3:406:AUTH_KEY_DUPLICATED,timer:4,page:5:1.2.3.4,reset:5:9.9.9.9,reset:6:-,state,timer:7,page:8:5.6.7.8,reset:9:6.7.8.9,state,read:10:6.7.8.9:-,fail:11",
         "read0|page1:50.32|timer2:200|page3:50.32|timer4:400|page5:50.32|install6:5:1.2.3.4|timer7:600|7/8/1/0/catching/-/-/|page8:50.32|install9:8:5.6.7.8|read10|10/11/1/0/catching/6.7.8.9/-/|diff11:6.7.8.9:-|timer12:200"),
        ("app,launch,read:0:-:-,extension:page:1:1.2.3.4,state",
         "read0|page1:50.32|idle|-/2/0/0/idle/-/-/"),
        ("app,launch,read:0:1.2.3.4:-,page:1:9.9.9.9,timer:2,state",
         "read0|diff1:1.2.3.4:-|timer2:200|diff3:1.2.3.4:-|3/4/1/0/catching/1.2.3.4/-/"),
    ]);
}

#[test]
fn consecutive_resets_retain_slice_events_until_a_successful_install_resets_the_count() {
    check(&[
        ("app,launch,read:0:1.2.3.4:-,slice:1:5.6.7.8:12:-:-,apply:2:0:0,read:3:5.6.7.8:9,long:4:0,reset:5:-,timer:5,timer:6,reset:6:9.8.7.6,state,read:7:9.8.7.6:-,long:8:4294967296,timer:9,reset:10:-,state,read:11:-:-,page:12:3.3.3.3,reset:13:4.4.4.4,state",
         "read0|diff1:1.2.3.4:-|diffWrite2:1.2.3.4>5.6.7.8:12::::-|read3|diff4:5.6.7.8:9|wait5:1|reset6:0|read7|7/8/1/1/catching/9.8.7.6/-/0|diff8:9.8.7.6:-|wait9:2|reset10:4294967296|read11|11/12/1/2/catching/-/-/0|page12:50.32|install13:12:3.3.3.3|read14|14/15/1/0/catching/4.4.4.4/-/0"),
        ("app,launch,read:0:1.1.1.1:-,long:1:8,timer:2,reset:3:2.2.2.2,read:4:2.2.2.2:-,rpc:5:406:AUTH_KEY_DUPLICATED,state,chain:6:0,state",
         "read0|diff1:1.1.1.1:-|wait2:1|reset3:8|read4|diff5:2.2.2.2:-|end6:|6/7/1/0/catching/2.2.2.2/-/|idle|-/7/0/0/idle/2.2.2.2/-/"),
    ]);
}

#[test]
fn full_and_slice_plans_keep_message_edit_dates_update_spans_and_payload_order() {
    let messages = "u.9.1.0.-.70+c.9.1.0.0.71+h.9.1.0.1.72+u.9.1.0.-.70";
    let updates = "10.0/edit/h.7.3.4.0.80/90+-/new/u.8.3.4.-.81/91+12.2/delete/3.1.3/0+-/web/-/92+0.0/other/-/93";
    let mut cases = vec![];
    for (mode, answer, planned, finish) in [
        (
            "app",
            "full",
            "10.11.12.13",
            "end3:0|3/4/1/0/catching/10.11.12.13/-/",
        ),
        (
            "app",
            "slice",
            "10.11.12.13",
            "read3|3/4/1/0/catching/10.11.12.13/-/0",
        ),
        ("ext", "full", "10.11.3.4", "idle|-/3/0/0/idle/10.11.3.4/-/"),
        (
            "ext",
            "slice",
            "10.11.3.4",
            "read3|3/4/1/0/catching/10.11.3.4/-/",
        ),
    ] {
        cases.push((
            format!("{mode},launch,read:0:1.2.3.4:0,store:8.7.6.5,{answer}:1:10.11.12.13:0:{messages}:{updates},apply:2:0:1,state"),
            format!("read0|diff1:1.2.3.4:0|diffWrite2:1.2.3.4>{planned}:0::{messages}:{updates}:-|{finish}"),
        ));
    }
    check(
        &cases
            .iter()
            .map(|(input, result)| (input.as_str(), result.as_str()))
            .collect::<Vec<_>>(),
    );
}

#[test]
fn extension_rejected_and_discarded_writes_restart_and_preserve_queued_work() {
    let mut cases = vec![];
    for (result, stored) in [
        ("reject:2:-", "-"),
        ("reject:2:8.8.8.8", "8.8.8.8"),
        ("drop:2", "7.7.7.7"),
    ] {
        cases.push((
            format!("ext,launch,read:0:1.2.3.4:4,empty:1:9:10:99,store:7.7.7.7,custom:72,{result},apply:2:7:0,state,read:3:-:-,state"),
            format!("read0|diff1:1.2.3.4:4|diffWrite2:1.2.3.4>1.2.3.4:99::::-|read3|3/4/2/0/catching/{stored}/-/|idle|custom4:72|4/5/1/0/idle/-/-/"),
        ));
    }
    check(
        &cases
            .iter()
            .map(|(input, result)| (input.as_str(), result.as_str()))
            .collect::<Vec<_>>(),
    );
}

#[test]
fn extension_delegates_all_prebuilt_outcomes_and_dispatches_only_written_events() {
    check(&[
        (
            "ext,store:1.2.3.4,replay:90,custom:8,apply:0:0:1,state,receipt:1:4,state",
            "replay0:90|send1:0|1/2/2/0/catching/1.2.3.4/-/|custom2:8|2/3/1/0/catching/1.2.3.4/-/",
        ),
        (
            "ext,store:1.2.3.4,replay:90,custom:8,drop:0,state",
            "replay0:90|custom1:8|1/2/1/0/catching/1.2.3.4/-/",
        ),
        (
            "ext,store:1.2.3.4,replay:90,custom:8,reject:0:-,state",
            "replay0:90|custom1:8|1/2/1/0/catching/-/-/",
        ),
    ]);
}

#[test]
fn channel_completion_before_and_after_chain_acceptance_handles_absence_and_zero() {
    let start = "app,launch,read:0:1.2.3.4:-,empty:1:7:8:0,apply:2:-:0";
    let effects = "read0|diff1:1.2.3.4:-|diffWrite2:1.2.3.4>1.2.7.8:0::::-|end3:";
    let mut cases = vec![];
    for (actions, expected) in [
        (
            "channels:-,state,chain:3:1,state",
            "3/4/1/0/catching/1.2.7.8/early:-/|idle|-/4/0/0/idle/1.2.7.8/-/",
        ),
        (
            "channels:8,channels:0,chain:3:1,state",
            "idle|send4:0|4/5/1/0/idle/1.2.7.8/-/",
        ),
        (
            "chain:3:1,state,channels:-,channels:9,state",
            "-/4/0/0/catching/1.2.7.8/waiting/|idle|-/4/0/0/idle/1.2.7.8/-/",
        ),
        (
            "chain:3:1,channels:0,receipt:4:0,channels:5,state",
            "idle|send4:0|-/5/0/0/idle/1.2.7.8/-/",
        ),
        ("chain:3:0,channels:0,state", "idle|-/4/0/0/idle/1.2.7.8/-/"),
    ] {
        cases.push((
            format!("{start},{actions}"),
            format!("{effects}|{expected}"),
        ));
    }
    check(
        &cases
            .iter()
            .map(|(input, result)| (input.as_str(), result.as_str()))
            .collect::<Vec<_>>(),
    );
}

#[test]
fn cancellation_removes_only_the_first_matching_subscriber_behind_running_work() {
    check(&[
        ("app,barrier:21,probe:1,state,custom:40,probe:0,done:1,probe:0,state,probe:2,probe:2,state",
         "probe0|0/1/1/0/catching/-/-/|custom1:40|probe2|2/3/1/0/catching/-/-/|pass:21:|-/3/0/0/catching/-/-/"),
        ("app,custom:1,barrier:4,barrier:5,barrier:6,barrier:7,barrier:6,remove:6,remove:11,replay:22,done:0,apply:1:77:0,receipt:2:0,probe:3,state",
         "custom0:1|replay1:22|send2:77|probe3|pass:4+5+7+6:0|-/4/0/0/catching/-/-/"),
        ("app,barrier:8,remove:8,probe:0,state",
         "probe0|pass::|-/1/0/0/catching/-/-/"),
    ]);
}

#[test]
fn absorbed_pushes_keep_source_order_but_commit_updates_by_span_then_date() {
    check(&[
        ("ext,store:1.2.3.4,dated:9:19:8:-/other/-/80,pts:8:18:3.1/web/-/30+2.1/delete/9.9/20,dated:7:17:0:-/other/-/70,timer:0,timer:1,apply:1:0:0,state,receipt:2:-,state",
         "timer0:0|batchWrite1:1.2.3.4>3.2.3.4:9+8+7:18+18+17+19::2.1/delete/9.9/20+3.1/web/-/30+-/other/-/70+-/other/-/80:0|send2:0|2/3/1/0/catching/3.2.3.4/-/|-/3/0/0/catching/3.2.3.4/-/"),
        ("app,store:1.2.3.4,dated:4:33:0:-/web/-/10,timer:0,store:7.8.9.1,apply:1:-:0,state",
         "timer0:0|batchWrite1:*>-:4:33::-/web/-/10:0|-/2/0/0/catching/7.8.9.1/-/"),
    ]);
}

#[test]
fn gap_timer_drops_late_pushes_and_only_its_current_token_can_restart_polling() {
    check(&[
        ("app,store:1.2.3.4,pts:8:18:3.1/web/-/30,timer:0,apply:1:-:0,pts:7:17:2.1/web/-/20,timer:1,state,timer:2,state",
         "timer0:0|batchWrite1:*>-:8::::-|timer2:2000|2/3/1/0/catching/1.2.3.4/-/|read3|3/4/1/0/catching/1.2.3.4/-/"),
        ("ext,store:1.2.3.4,pts:8:18:3.1/web/-/30,timer:0,apply:1:-:1,state",
         "timer0:0|batchWrite1:*>-:8::::-|read2|2/3/1/0/catching/1.2.3.4/-/"),
    ]);
}
