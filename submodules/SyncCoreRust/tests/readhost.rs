mod common;

#[test]
fn host_initial_states_ignore_unknown_callbacks() {
    let actual = common::run(
        "ReadHost",
        &["refs", "read", "refs|d:19|t:0|k:0", "read|d:19:_|t:0|s:0"],
    );
    assert_eq!(
        actual,
        [
            "[] next=0 wanted=0 running=0 waiting=0",
            "[] next=0 wanted=0 running=0 waiting=0",
            "[-|-|-] next=0 wanted=0 running=0 waiting=0",
            "[-|-|-] next=0 wanted=0 running=0 waiting=0",
        ]
    );
}

#[test]
fn refs_host_keeps_visible_requests_and_later_accepts_replayed_background_wants() {
    let actual = common::run("ReadHost", &[
        "refs|w:held:41:7:background|w:held:41:8:visible|x:0:403|d:41|k:1|w:free:41:9:background",
    ]);
    assert_eq!(actual, [
        "[-|send0:41/8|reject1:41/8:403:FIXTURE|-|-|send2:41/9] next=3 wanted=0 running=1 waiting=0",
    ]);
}

#[test]
fn refs_host_reasks_a_rejected_commit_marked_too_old_and_ignores_retired_tokens() {
    let actual = common::run(
        "ReadHost",
        &["refs|w:free:42:1:visible|x:0:400|w:free:42:2:visible|o:1|k:1|f:2|d:42|t:3"],
    );
    assert_eq!(actual, [
        "[send0:42/1|reject1:42/1:400:FIXTURE|-|send2:42/2|-|timer3:200|-|-] next=4 wanted=0 running=0 waiting=0",
    ]);
}

#[test]
fn read_host_separates_peer_and_thread_and_advances_to_newer_mark() {
    let actual = common::run(
        "ReadHost",
        &["read|p:41:_:4|v:41:7:2|p:41:_:6|x:0:400|s:2|d:41:7|x:1:403"],
    );
    assert_eq!(actual, [
        "[push0:41/_:4|check1:41/7|-|reject2:41/_:4:400:FIXTURE|push3:41/_:6|cancel1|-] next=4 wanted=0 running=1 waiting=0",
    ]);
}

#[test]
fn read_host_timer_retries_the_latest_local_read_mark_once() {
    let actual = common::run(
        "ReadHost",
        &["read|v:44:0:4|f:0|p:44:0:7|t:0|t:1|t:1|x:2:403|k:3"],
    );
    assert_eq!(actual, [
        "[check0:44/0|timer1:200|-|-|push2:44/0:7|-|reject3:44/0:7:403:FIXTURE|-] next=4 wanted=0 running=0 waiting=0",
    ]);
}
