mod common;

#[test]
fn chat_commit_without_content_keeps_capacity_until_the_guard_returns() {
    let actual = common::run(
        "ListHost",
        &[
            "c.want:0:10,c.want:1:30,c.same:0,c.drop:0:10,c.done:0",
            "c.want:0:10,c.want:1:30,c.same:0,c.drop:0:10,c.gone:1,c.same:2,c.done:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "c.send:0:0/10,c.commit:1:0/10:false|1/0|0/0",
            "c.send:0:0/10,c.commit:1:0/10:false,c.send:2:1/30,c.commit:3:1/30:false|0/0|0/0",
        ]
    );
}

#[test]
fn highest_chat_boundary_wins_and_equal_indices_choose_the_newest_request() {
    let actual = common::run(
        "ListHost",
        &[
            "c.want:0:1,c.want:1:90,c.want:0:80,c.drop:0:1",
            "c.want:0:1,c.want:1:90,c.want:0:90,c.want:1:90,c.drop:0:1",
        ],
    );
    assert_eq!(
        actual,
        [
            "c.send:0:0/1,c.cancel:0,c.send:1:1/90|2/0|0/0",
            "c.send:0:0/1,c.cancel:0,c.send:1:0/90|2/0|0/0",
        ]
    );
}

#[test]
fn topic_backoff_frees_a_peer_for_another_boundary_and_ignores_wrong_stages() {
    let actual = common::run(
        "ListHost",
        &[
            "t.want:5,t.want:5:77,t.moved:0,t.confirmFail:0,t.fail:0,t.timer:1",
            "t.want:5,t.want:5:77,t.stale:0,t.timer:1,t.fail:2,t.fail:4",
        ],
    );
    assert_eq!(actual, [
        "t.send:0:5/top,t.timer:1:200,t.send:2:5/77|0/0|2/1",
        "t.send:0:5/top,t.timer:1:200,t.send:2:5/77,t.timer:3:200,t.send:4:5/top,t.timer:5:400|0/0|2/2",
    ]);
}

#[test]
fn a_cancelled_topic_slot_goes_to_the_most_recent_ready_peer() {
    let actual = common::run(
        "ListHost",
        &[
            "t.want:1,t.want:2,t.want:3,t.want:4,t.want:5,t.want:4,t.drop:2,t.stale:1",
            "t.want:1,t.want:2,t.want:3,t.want:4,t.want:5,t.drop:5,t.drop:2",
        ],
    );
    assert_eq!(
        actual,
        [
            "t.send:0:1/top,t.send:1:2/top,t.send:2:3/top,t.cancel:1,t.send:3:5/top|0/0|4/0",
            "t.send:0:1/top,t.send:1:2/top,t.send:2:3/top,t.cancel:1,t.send:3:4/top|0/0|3/0",
        ]
    );
}

#[test]
fn chat_and_topic_tokens_are_independent_even_when_retry_timers_overlap() {
    let actual = common::run(
        "ListHost",
        &[
            "c.want:0:5,t.want:5,c.fail:0,t.stale:0,c.timer:1,t.drop:5,t.timer:1,c.stale:2",
            "t.want:5,c.want:0:5,t.fail:0,c.stale:0,t.timer:1,c.drop:0:5,c.timer:1,t.drop:5",
        ],
    );
    assert_eq!(actual, [
        "c.send:0:0/5,t.send:0:5/top,c.timer:1:200,t.timer:1:200,c.send:2:0/5,c.timer:3:400|1/1|0/0",
        "t.send:0:5/top,c.send:0:0/5,t.timer:1:200,c.timer:1:200,t.send:2:5/top,t.cancel:2|0/0|0/0",
    ]);
}
