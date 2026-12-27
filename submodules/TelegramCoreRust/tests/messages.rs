mod common;

use common::invoke;
use serde_json::json;

#[test]
fn core_uses_the_known_discussion_group_and_the_linked_comment() {
    let input = json!({
        "op":"core", "chat":"channel", "peer":"70", "namespace":0, "message":12,
        "stored":{"max":120,"read":99}, "link":18, "cached":false,
        "commentsPeer":"81", "knownThread":"9007199254740993"
    });
    let actual = invoke("thread", input);
    assert_eq!(
        actual,
        json!([
            "parallel",
            ["groupThread", "81", "9007199254740993"],
            ["around", 18]
        ])
    );
}

#[test]
fn complete_window_skips_even_a_linked_comment_fill() {
    let input = json!({
        "op":"open", "chat":"group", "peer":"20", "namespace":0, "message":33,
        "thread":"7", "link":28, "cached":true
    });
    let actual = invoke("thread", input);
    assert_eq!(actual, json!("discussionOnly"));
}

#[test]
fn empty_channel_fill_does_not_disprove_a_changed_discussion_peer() {
    let input = json!({
        "op":"match", "chat":"channel", "peer":"7", "namespace":0, "message":73,
        "serverPeer":"21", "serverThread":"84", "actualPeer":null, "actualThread":null
    });
    let actual = invoke("thread", input);
    assert_eq!(actual, json!(true));
}

#[test]
fn wrong_discussion_thread_requires_refill_even_at_the_same_anchor() {
    let input = json!({
        "op":"reconcile", "comments":true, "server":"oldest",
        "fill":"succeeded", "used":"oldest", "matches":false
    });
    let actual = invoke("thread", input);
    assert_eq!(actual, json!(["refill", "oldest"]));
}

#[test]
fn quote_spanning_an_empty_node_uses_local_utf16_ranges() {
    let input = json!({
        "nodes":[
            {"id":[[0],"title"],"text":"A🚀B"},
            {"id":[[1],"text"],"text":""},
            {"id":[[2],"cell",1,0],"text":"🌙C"}
        ],
        "quote":"B\n\n🌙", "offset":"3"
    });
    let actual = invoke("reply-quote", input);
    assert_eq!(
        actual,
        json!([
            [[[0], "title"], ["3", "4"]],
            [[[2], "cell", 1, 0], ["0", "2"]]
        ])
    );
}

#[test]
fn overlapping_quote_matches_break_an_offset_tie_in_reading_order() {
    let input = json!({
        "nodes":[{"id":[[5],"text"],"text":"abababa"}], "quote":"aba", "offset":"3"
    });
    let actual = invoke("reply-quote", input);
    assert_eq!(actual, json!([[[[5], "text"], ["2", "5"]]]));
}

#[test]
fn quote_selection_follows_node_order_and_ignores_stale_runs() {
    let input = json!({
        "nodes":[
            {"id":[[8],"captionText"],"text":"abcd"},
            {"id":[[2],"captionCredit"],"text":"ef"}
        ],
        "runs":[
            {"id":[[2],"captionCredit"],"range":["0","1"]},
            {"id":[[8],"text"],"range":["0","100"]},
            {"id":[[8],"captionText"],"range":["2","4"]}
        ]
    });
    let actual = invoke("reply-quote", input);
    assert_eq!(
        actual,
        json!([[[[8], "captionText"], "2"], [[[2], "captionCredit"], "1"]])
    );
}

#[test]
fn cross_peer_reply_is_explicit_even_when_topic_numbers_match() {
    let input = json!({
        "destinationPeerId":"99", "destinationIsForum":false, "destinationThreadId":"8",
        "replyPeerId":"98", "replyThreadId":"8"
    });
    let actual = invoke("replypeer", input);
    assert_eq!(actual, json!(true));
}

#[test]
fn forum_reply_distinguishes_adjacent_large_topic_ids() {
    let input = json!({
        "destinationPeerId":"17", "destinationIsForum":true, "destinationThreadId":"9007199254740992",
        "replyPeerId":"17", "replyThreadId":"9007199254740993"
    });
    let actual = invoke("replypeer", input);
    assert_eq!(actual, json!(true));
}

#[test]
fn missing_reply_topic_does_not_imply_another_forum_topic() {
    let input = json!({
        "destinationPeerId":"17", "destinationIsForum":true, "destinationThreadId":"7",
        "replyPeerId":"17", "replyThreadId":null
    });
    let actual = invoke("replypeer", input);
    assert_eq!(actual, json!(false));
}

#[test]
fn different_threads_in_a_non_forum_keep_the_peer_implicit() {
    let input = json!({
        "destinationPeerId":"17", "destinationIsForum":false, "destinationThreadId":"7",
        "replyPeerId":"17", "replyThreadId":"8"
    });
    let actual = invoke("replypeer", input);
    assert_eq!(actual, json!(false));
}

#[test]
fn album_limit_counts_from_the_start_of_each_run() {
    let input = json!({
        "groupingKeys":[null,"5","5","5","5","5","5","5","5","5","5","5","5","6","6"]
    });
    let actual = invoke("batches", input);
    assert_eq!(actual, json!([[0, 1], [1, 11], [11, 13], [13, 15]]));
}

#[test]
fn ungrouped_messages_split_identical_album_keys_and_send_individually() {
    let input = json!({"groupingKeys":["0","0",null,null,"0","0"]});
    let actual = invoke("batches", input);
    assert_eq!(actual, json!([[0, 2], [2, 3], [3, 4], [4, 6]]));
}

#[test]
fn albums_use_the_entire_grouping_key() {
    let input = json!({
        "groupingKeys":["9007199254740992","9007199254740993","9007199254740993","9007199254740992"]
    });
    let actual = invoke("batches", input);
    assert_eq!(actual, json!([[0, 1], [1, 3], [3, 4]]));
}

#[test]
fn duplicate_source_ids_and_repeated_release_do_not_consume_another_fill() {
    let input = json!({"steps":[
        {"register":"a","ids":[[0,"7",0,5],[0,"7",0,5]]},
        {"register":"b","ids":[[0,"7",0,5]]},
        {"release":"a"}, {"release":"a"},
        {"loading":[[0,"7",0,5]]},
        {"release":"b"},
        {"loading":[[0,"7",0,5]]}
    ]});
    let actual = invoke("pending-references", input);
    assert_eq!(actual, json!([true, true, [true], [false]]));
}

#[test]
fn pending_references_distinguish_peer_and_message_namespaces() {
    let input = json!({"steps":[
        {"register":"fill","ids":[[2,"42",0,19]]},
        {"loading":[[2,"42",0,19],[0,"42",0,19],[2,"42",1,19],[2,"43",0,19]]}
    ]});
    let actual = invoke("pending-references", input);
    assert_eq!(actual, json!([true, [true, false, false, false]]));
}

#[test]
fn releasing_one_account_does_not_clear_the_other_accounts_message() {
    let input = json!({"steps":[
        {"registry":"a","register":"first","ids":[[0,"4",0,10]]},
        {"registry":"b","register":"second","ids":[[0,"4",0,10]]},
        {"registry":"a","release":"first"},
        {"registry":"a","loading":[[0,"4",0,10]]},
        {"registry":"b","loading":[[0,"4",0,10]]}
    ]});
    let actual = invoke("pending-references", input);
    assert_eq!(actual, json!([true, true, [false], [true]]));
}
