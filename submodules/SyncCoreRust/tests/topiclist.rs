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

#[test]
fn dropping_a_ready_backoff_forgets_its_failures_while_another_boundary_runs() {
    let actual = common::run(
        "TopicList",
        &["trace:want:11,want:11@8/5/3,fail:0,timer:1,check,drop:11,check,want:11,fail:2"],
    );

    assert_eq!(actual, [concat!(
        "send:0:11,timer:1:200,send:2:11@8/5/3~next=3;wanted=[11@8/5/3,11];running=[2:11@8/5/3:request:0];waiting=[11:-:1]|",
        "~next=3;wanted=[11@8/5/3];running=[2:11@8/5/3:request:0];waiting=[]|",
        "timer:3:200,send:4:11~next=5;wanted=[11,11@8/5/3];running=[4:11:request:0];waiting=[11@8/5/3:3:1]",
    )]);
}

#[test]
fn concurrent_backoffs_expire_independently_and_keep_failures_when_capacity_is_full() {
    let actual = common::run("TopicList", &[
        "trace:want:1,want:2,want:3,want:4,fail:0,fail:1,timer:5,timer:3,check,done:4,page:4:81,done:7",
    ]);

    assert_eq!(actual, [concat!(
        "send:0:1,send:1:2,send:2:3,timer:3:200,send:4:4,timer:5:200,send:6:2~next=7;wanted=[4,3,2,1];running=[2:3:request:0,4:4:request:0,6:2:request:1];waiting=[2:-:1,1:-:1]|",
        "commit:7:4:81:[],send:8:1~next=9;wanted=[3,2,1];running=[2:3:request:0,6:2:request:1,8:1:request:1];waiting=[2:-:1,1:-:1]",
    )]);
}

#[test]
fn late_callbacks_for_cancelled_requests_and_confirmations_cannot_restart_them() {
    let actual = common::run("TopicList", &[
        "trace:want:5@8/5/3,want:5@8/5/2,drop:5@8/5/3,page:0:99:4,fail:0,done:0,retry:0,gone:0:5@8/5/3:4,timer:0,check,page:1:42:7,drop:5@8/5/2,gone:2:5@8/5/2:7",
    ]);

    assert_eq!(actual, [concat!(
        "send:0:5@8/5/3,cancel:0,send:1:5@8/5/2~next=2;wanted=[5@8/5/2];running=[1:5@8/5/2:request:0];waiting=[]|",
        "confirm:2:5@8/5/2:[7],cancel:2~next=3;wanted=[];running=[];waiting=[]",
    )]);
}

#[test]
fn rewanting_a_committing_hole_does_not_replay_it_when_the_boundary_moves() {
    let actual = common::run("TopicList", &[
        "trace:want:9,page:0:70,want:9@7/6/5,drop:9,want:9,check,fail:1,gone:1:9:3,retry:1,done:0,moved:1",
    ]);

    assert_eq!(
        actual,
        [concat!(
        "send:0:9,commit:1:9:70:[]~next=2;wanted=[9,9@7/6/5];running=[1:9:commit:0];waiting=[]|",
        "send:2:9@7/6/5~next=3;wanted=[9@7/6/5];running=[2:9@7/6/5:request:0];waiting=[]",
    )]
    );
}

#[test]
fn a_moved_commit_clears_the_failures_of_a_retried_page_and_confirmation() {
    let actual = common::run("TopicList", &[
        "trace:want:8,fail:0:flood:90,timer:1,page:2:55:6,retry:3:definite:400,check,timer:4,page:5:56:7,gone:6:8:7,moved:7,want:8,fail:8",
    ]);

    assert_eq!(actual, [concat!(
        "send:0:8,timer:1:200,send:2:8,confirm:3:8:[6],timer:4:400~next=5;wanted=[8];running=[];waiting=[8:4:2]|",
        "send:5:8,confirm:6:8:[7],commit:7:8:56:[7],send:8:8,timer:9:200~next=10;wanted=[8];running=[];waiting=[8:9:1]",
    )]);
}

#[test]
fn topic_retry_delay_caps_without_losing_the_exact_failure_count() {
    let mut commands = vec!["want:8".to_owned()];
    for attempt in 0..26 {
        let request = 2 * attempt;
        if attempt > 0 {
            commands.push(format!("timer:{}", request - 1));
        }
        commands.push(if attempt % 2 == 0 {
            format!("fail:{request}:definite:400")
        } else {
            format!("fail:{request}:flood:15")
        });
    }
    let input = format!("trace:{}", commands.join(","));

    let actual = common::run("TopicList", &[&input]);

    assert_eq!(actual.len(), 1);
    let (effects, state) = actual[0].split_once('~').unwrap();
    let events: Vec<_> = effects.split(',').collect();
    assert_eq!(events.len(), 52);
    assert_eq!(
        &events[46..],
        &[
            "send:46:8",
            "timer:47:4800",
            "send:48:8",
            "timer:49:5000",
            "send:50:8",
            "timer:51:5000",
        ],
    );
    assert_eq!(state, "next=52;wanted=[8];running=[];waiting=[8:51:26]");
}
