mod common;

#[test]
fn topic_order_breaks_timestamp_ties_by_message_then_thread() {
    let actual = common::run(
        "TopicList",
        &[
            "above:2/1/1:1/99/99",
            "above:2/1/99:2/2/1",
            "above:2/2/3:2/2/2",
            "above:2/2/3:2/2/3",
            "above:2/2/2:2/2/3",
        ],
    );
    assert_eq!(actual, ["true", "false", "true", "false", "false"]);
}

#[test]
fn confirmation_matches_the_entire_boundary_and_removes_only_confirmed_ids() {
    let actual = common::run(
        "TopicList",
        &[
            "want:2@8/5/3,page:0:99:4:5:6,gone:1:2@8/5/4:4",
            "want:2@8/5/3,page:0:99:4:5:6,gone:1:2@8/5/4:4,gone:1:2@8/5/3:5:6,done:2",
            "want:2,page:0:70:3:4,gone:1:2,done:2",
        ],
    );
    assert_eq!(
        actual,
        [
            "send:0:2@8/5/3,confirm:1:2@8/5/3:[4/5/6]|1/1/0",
            "send:0:2@8/5/3,confirm:1:2@8/5/3:[4/5/6],commit:2:2@8/5/3:99:[5/6]|0/0/0",
            "send:0:2,confirm:1:2:[3/4],commit:2:2:70:[]|0/0/0",
        ]
    );
}

#[test]
fn cancelling_confirmation_starts_queued_boundary_but_commits_finish_on_their_own() {
    let actual = common::run(
        "TopicList",
        &[
            "want:1,want:1@9/8/7,page:0:61:4,drop:1,gone:1:1:4",
            "want:1,want:1@9/8/7,page:0:61,drop:1",
            "want:1,want:1@9/8/7,page:0:61,drop:1,moved:1",
        ],
    );
    assert_eq!(
        actual,
        [
            "send:0:1,confirm:1:1:[4],cancel:1,send:2:1@9/8/7|1/1/0",
            "send:0:1,commit:1:1:61:[]|1/1/0",
            "send:0:1,commit:1:1:61:[],send:2:1@9/8/7|1/1/0",
        ]
    );
}

#[test]
fn failed_confirmation_discards_the_page_and_restarts_the_whole_fill() {
    let actual = common::run(
        "TopicList",
        &[
            "want:8,page:0:71:5,retry:1,gone:1:8:5,timer:2,page:3:72,done:4",
            "want:8,page:0:71:5,retry:1,timer:2,stale:3,timer:4,fail:5",
        ],
    );
    assert_eq!(
        actual,
        [
            "send:0:8,confirm:1:8:[5],timer:2:200,send:3:8,commit:4:8:72:[]|0/0/0",
            "send:0:8,confirm:1:8:[5],timer:2:200,send:3:8,timer:4:400,send:5:8,timer:6:600|1/0/1",
        ]
    );
}

#[test]
fn returning_before_retry_expiry_preserves_failures_but_returning_later_resets_them() {
    let actual = common::run(
        "TopicList",
        &[
            "want:3,fail:0,drop:3,want:3,timer:1,fail:2",
            "want:3,fail:0,drop:3,timer:1,want:3,fail:2",
        ],
    );
    assert_eq!(
        actual,
        [
            "send:0:3,timer:1:200,send:2:3,timer:3:400|1/0/1",
            "send:0:3,timer:1:200,send:2:3,timer:3:200|1/0/1",
        ]
    );
}

#[test]
fn queued_duplicates_do_not_reorder_peers_or_block_a_ready_peer() {
    let actual = common::run(
        "TopicList",
        &[
            "want:1,want:2,want:3,want:4,want:5,want:4,want:1@5/1/2,drop:2,drop:3",
            "want:1,want:2,want:3,want:4,want:5,want:4,want:1@5/1/2,drop:1",
        ],
    );
    assert_eq!(
        actual,
        [
            "send:0:1,send:1:2,send:2:3,cancel:1,send:3:5,cancel:2,send:4:4|4/3/0",
            "send:0:1,send:1:2,send:2:3,cancel:0,send:3:1@5/1/2|5/3/0",
        ]
    );
}

#[test]
fn wrong_stage_and_unknown_tokens_cannot_finish_or_retry_a_fill() {
    let actual = common::run(
        "TopicList",
        &[
            "want:7,done:0,retry:0,gone:0:7:2,page:9:44,timer:0",
            "want:7,page:0:41:2,stale:1,done:1,gone:1:7:2,retry:2,gone:2:7:2,done:2",
        ],
    );
    assert_eq!(
        actual,
        [
            "send:0:7|1/1/0",
            "send:0:7,confirm:1:7:[2],commit:2:7:41:[2]|0/0/0",
        ]
    );
}
