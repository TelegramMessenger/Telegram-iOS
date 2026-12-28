use serde_json::{json, Value};
use std::{env, fs, path::PathBuf};

fn read(domain: &str, name: &str) -> Vec<Value> {
    let path = PathBuf::from(env::var_os("TELEGRAM_CORE_TRACE_ROOT").unwrap())
        .join(format!("{domain}.{name}"));
    let text = fs::read_to_string(&path).unwrap();
    assert_eq!(text.lines().count(), 1, "{}", path.display());
    let (suite, inputs, outputs): (String, Vec<Value>, Vec<Value>) =
        serde_json::from_str(&text).unwrap();
    assert_eq!(suite, format!("linked-{domain}"));
    assert!(!inputs.is_empty());
    assert_eq!(inputs.len(), outputs.len());
    outputs
}

fn discussion(peer: i64, thread: i32) -> Value {
    let packet = [
        0x446972fdu32.to_le_bytes().as_slice(),
        0x27bcbbfcu32.to_le_bytes().as_slice(),
        &peer.to_le_bytes(),
        &(peer + 2000).to_le_bytes(),
        &thread.to_le_bytes(),
    ]
    .concat();
    json!({"messages.getDiscussionMessage": [packet]})
}

#[test]
fn thread_refreshes_send_only_the_expected_discussion_packets() {
    let group = discussion(42, 20);
    for (name, expected) in [
        ("reading_without_a_server_peer_or_in_a_local_namespace_queues_nothing", vec![json!({})]),
        ("releasing_the_context_before_a_read_completes_keeps_the_read_queued_without_revalidating", vec![group.clone()]),
        ("comment_reads_advance_the_source_post_and_count_down_unread_comments", vec![group.clone(), discussion(42, 21)]),
        ("stored_thread_counters_follow_the_read_position_but_clear_only_without_any_hole_above", vec![group; 3]),
        ("the_forum_is_marked_read_only_on_the_read_after_its_last_topic_was_saved_as_read", vec![discussion(43, 20)]),
    ] {
        let outputs = read("botweb_threads", name);
        let actual: Vec<_> = outputs.iter().map(|output| &output["requests"]).collect();
        assert_eq!(actual, expected.iter().collect::<Vec<_>>(), "{name}");
    }
}

#[test]
fn call_cleanup_failures_do_not_mark_the_call_state_as_failed() {
    for (name, count) in [
        (
            "a_successful_kick_is_sent_again_while_a_failed_one_is_forgotten",
            1,
        ),
        (
            "failed_cleanups_are_not_repeated_and_requests_while_one_runs_are_merged",
            1,
        ),
        (
            "members_missing_from_the_server_list_are_removed_again_after_every_success",
            1,
        ),
        (
            "the_member_list_is_checked_every_ten_seconds_until_the_context_is_released",
            2,
        ),
        ("the_state_is_created_from_the_first_accepted_key_block", 1),
    ] {
        let outputs = read("calls_e2e", name);
        assert_eq!(outputs.len(), count);
        for output in outputs {
            assert_eq!(output["failed"], json!([false]), "{name}");
        }
    }
    let rejected = read(
        "calls_e2e",
        "polled_blocks_advance_the_offset_and_a_rejected_block_marks_the_failure",
    );
    assert_eq!(rejected.len(), 1);
    assert_eq!(rejected[0]["failed"], json!([false, true]));
}
