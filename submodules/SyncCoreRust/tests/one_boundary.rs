mod common;

fn distinct(count: usize) -> String {
    (0..count)
        .map(|i| i.to_string())
        .collect::<Vec<_>>()
        .join("/")
}

#[test]
fn policies_and_start_gate_follow_the_process_kind() {
    assert_eq!(
        common::run("OneBoundary", &["init:0", "init:1"]),
        [
            "false/true/true/true/17/33/49/1000",
            "true/false/false/false/17/33/49/1000"
        ]
    );
}

#[test]
fn each_timer_routes_to_its_own_domain_and_preserves_both_token_and_duration() {
    let actual = common::run(
        "OneBoundary",
        &["domains:0", "machines:0", "machines:18446744073709551616"],
    );
    assert_eq!(actual, [distinct(11), distinct(11), distinct(11)]);
}

#[test]
fn history_conversion_preserves_negative_offset_empty_range_and_ordered_gone_ids() {
    assert_eq!(
        common::run("OneBoundary", &["history:23"]),
        ["17/15/13/8/0"]
    );
}

#[test]
fn page_commit_positions_reset_origins_and_optional_holes_are_part_of_input_identity() {
    assert_eq!(common::run("OneBoundary", &["inputs:0"]), [distinct(38)]);
}

#[test]
fn reoffers_hold_reasons_and_optional_deadlines_are_distinct() {
    assert_eq!(common::run("OneBoundary", &["effects:11"]), [distinct(31)]);
}

#[test]
fn state_equality_includes_each_clock_policy_queue_page_and_timer_field() {
    assert_eq!(common::run("OneBoundary", &["states:0"]), [distinct(52)]);
}

#[test]
fn head_origin_and_probe_channel_order_survive_equality_checks() {
    assert_eq!(
        common::run("OneBoundary", &["heads:5", "probe:4"]),
        [distinct(8), distinct(8)]
    );
}

#[test]
fn history_plan_identity_covers_both_endpoints_nested_entries_tokens_and_content() {
    assert_eq!(common::run("OneBoundary", &["plans:23"]), [distinct(18)]);
}
