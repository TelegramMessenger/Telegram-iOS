mod common;

fn check_identity(family: &str, count: usize) {
    let expected = (0..count)
        .map(|i| i.to_string())
        .collect::<Vec<_>>()
        .join("/");
    let inputs = ["0", "18446744073709551616"].map(|n| format!("{family}:{n}"));
    let actual = common::run("AccountPayload", &inputs.each_ref().map(String::as_str));
    assert_eq!(actual, [expected.as_str(); 2]);
}

#[test]
fn first_launch_uses_distinct_page_limits_and_main_app_gap_policy() {
    assert_eq!(
        common::run("AccountPayload", &["defaults:2000", "defaults:0"]),
        ["50/32/2000/0", "50/32/2000/"]
    );
}

#[test]
fn pushed_groups_distinguish_reset_coverage_order_source_and_nested_edits() {
    check_identity("push", 16);
}

#[test]
fn slice_and_final_replies_distinguish_message_update_state_and_content() {
    check_identity("reply", 20);
}

#[test]
fn poll_commit_and_chain_callbacks_keep_absence_distinct_from_zero() {
    check_identity("callback", 39);
}

#[test]
fn effect_identity_includes_batch_token_request_limits_and_event_order() {
    check_identity("effect", 44);
}
