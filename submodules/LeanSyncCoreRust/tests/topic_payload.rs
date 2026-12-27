mod common;

fn distinguish(kind: &str, values: &[&str]) {
    let cases: Vec<_> = values
        .iter()
        .flat_map(|a| values.iter().map(move |b| format!("{kind}:{a}:{b}")))
        .collect();
    let args: Vec<_> = cases.iter().map(String::as_str).collect();
    let actual = common::run("TopicPayload", &args);
    for (index, result) in actual.iter().enumerate() {
        let expected = (index / values.len() == index % values.len()).to_string();
        assert_eq!(result, &expected, "{}", args[index]);
    }
}

#[test]
fn ordering_is_strict_and_lexicographic_with_unbounded_indices() {
    let indices = [
        "0.9.9",
        "1.0.9",
        "1.1.0",
        "1.1.1",
        "1.1.18446744073709551616",
        "1.18446744073709551616.0",
        "18446744073709551616.0.0",
    ];
    let cases: Vec<_> = indices
        .iter()
        .flat_map(|a| indices.iter().map(move |b| format!("above:{a}:{b}")))
        .collect();
    let args: Vec<_> = cases.iter().map(String::as_str).collect();
    let actual = common::run("TopicPayload", &args);
    for (index, result) in actual.iter().enumerate() {
        let expected = (index / indices.len() > index % indices.len()).to_string();
        assert_eq!(result, &expected, "{}", args[index]);
    }
    distinguish("index", &indices);
}

#[test]
fn hole_and_commit_plan_identity_keep_every_boundary_and_payload_field() {
    distinguish(
        "hole",
        &[
            "17@5.8.3", "18@5.8.3", "17@6.8.3", "17@5.9.3", "17@5.8.4", "17", "17@0.0.0",
        ],
    );
    distinguish(
        "plan",
        &[
            "17@5.8.3/0/7.5.7",
            "18@5.8.3/0/7.5.7",
            "17@6.8.3/0/7.5.7",
            "17@5.9.3/0/7.5.7",
            "17@5.8.4/0/7.5.7",
            "17/0/7.5.7",
            "17@5.8.3/1/7.5.7",
            "17@5.8.3/0/7.7.5",
            "17@5.8.3/0/7.5",
            "17@5.8.3/0/-",
        ],
    );
}

#[test]
fn answers_distinguish_handles_order_duplicates_and_error_detail() {
    distinguish(
        "answer",
        &[
            "page/0/9.5.9",
            "page/1/9.5.9",
            "page/0/9.9.5",
            "page/0/9.5",
            "page/0/-",
            "stale",
            "failed/transient",
            "failed/flood.3",
            "failed/flood.4",
            "failed/definite.403.CHANNEL_PRIVATE",
            "failed/definite.403.USER_BANNED",
            "failed/definite.400.CHANNEL_PRIVATE",
        ],
    );
}

#[test]
fn event_and_effect_identity_keep_tokens_outcomes_and_ordered_payloads() {
    distinguish(
        "input",
        &[
            "want/17@5.8.3",
            "want/17@5.8.4",
            "drop/17@5.8.3",
            "drop/17",
            "page/0/0/9.4",
            "page/1/0/9.4",
            "page/0/1/9.4",
            "page/0/0/4.9",
            "answer/0/stale",
            "fail/0/transient",
            "fail/0/flood.3",
            "gone/1/17@5.8.3/9.4",
            "gone/2/17@5.8.3/9.4",
            "gone/1/17@5.8.4/9.4",
            "gone/1/17@5.8.3/4.9",
            "retry/2/transient",
            "retry/1/transient",
            "retry/1/flood.1",
            "applied/2",
            "applied/3",
            "moved/2",
            "moved/3",
            "fire/2",
            "fire/3",
        ],
    );
    distinguish(
        "effect",
        &[
            "send/0/17@5.8.3",
            "send/1/17@5.8.3",
            "send/0/17@5.8.4",
            "confirm/1/17@5.8.3/9.4",
            "confirm/2/17@5.8.3/9.4",
            "confirm/1/17@5.8.4/9.4",
            "confirm/1/17@5.8.3/4.9",
            "commit/2/17@5.8.3/0/9.4",
            "commit/3/17@5.8.3/0/9.4",
            "commit/2/17/0/9.4",
            "commit/2/17@5.8.3/1/9.4",
            "commit/2/17@5.8.3/0/4.9",
            "timer/3/200",
            "timer/4/200",
            "timer/3/400",
            "cancel/3",
            "cancel/4",
        ],
    );
}

#[test]
fn confirmation_preserves_zero_content_and_rejects_each_mismatched_boundary() {
    let actual = common::run(
        "TopicPayload",
        &[
            "flow:want/17@5.8.3,page/0/0/7.4.7,gone/1/18@5.8.3/7,gone/1/17/7,gone/1/17@6.8.3/7,gone/1/17@5.9.3/7,gone/1/17@5.8.4/7,gone/0/17@5.8.3/7,gone/1/17@5.8.3/4.7",
            "flow:want/17@0.0.0,page/0/0/7.4.7,gone/1/17/-",
            "flow:want/17@0.0.0,page/0/0/7.4.7,gone/1/17@0.0.0/-",
            "flow:want/17,page/0/0/-,moved/1",
        ],
    );
    assert_eq!(
        actual,
        [
            "send/0/17@5.8.3;confirm/1/17@5.8.3/7.4.7;commit/2/17@5.8.3/0/4.7|3/1/1/0",
            "send/0/17@0.0.0;confirm/1/17@0.0.0/7.4.7|2/1/1/0",
            "send/0/17@0.0.0;confirm/1/17@0.0.0/7.4.7;commit/2/17@0.0.0/0/-|3/1/1/0",
            "send/0/17;commit/1/17/0/-|2/0/0/0",
        ],
    );
}

#[test]
fn a_failed_confirmation_replaces_its_content_and_ignores_old_callbacks() {
    let actual = common::run(
        "TopicPayload",
        &[
            "flow:want/17@5.8.3,page/0/42/9.4,retry/1/definite.403.CHANNEL_PRIVATE,gone/1/17@5.8.3/4,fire/1,fire/2,page/3/0/5.7,gone/1/17@5.8.3/4,gone/4/17@5.8.3/7,applied/5",
            "flow:want/17@5.8.3,page/0/42/9.4,drop/17@5.8.3,want/17,page/2/0/-,gone/1/17@5.8.3/4,moved/3",
        ],
    );
    assert_eq!(
        actual,
        [
            "send/0/17@5.8.3;confirm/1/17@5.8.3/9.4;timer/2/200;send/3/17@5.8.3;confirm/4/17@5.8.3/5.7;commit/5/17@5.8.3/0/7|6/0/0/0",
            "send/0/17@5.8.3;confirm/1/17@5.8.3/9.4;cancel/1;send/2/17;commit/3/17/0/-|4/0/0/0",
        ],
    );
}
