mod common;

fn distinguish(kind: &str, variants: &[&str]) {
    let mut inputs = Vec::new();
    for a in variants {
        for b in variants {
            inputs.push(format!("{kind}:{a}:{b}"));
        }
    }
    let args: Vec<_> = inputs.iter().map(String::as_str).collect();
    let actual = common::run("HistoryPayload", &args);
    for (i, value) in actual.iter().enumerate() {
        let equal = i / variants.len() == i % variants.len();
        assert_eq!(value, if equal { "true" } else { "false" }, "{}", args[i]);
    }
}

#[test]
fn plans_and_commits_distinguish_every_entry_field_and_write_payload() {
    let variants = [
        "base", "peer", "thread", "space", "anchor", "up", "down", "limit", "infer", "sparse",
        "implicit", "direct", "validate", "occupied", "absent", "content", "low", "high", "gone",
    ];
    distinguish("plan", &variants);
    distinguish("commit", &variants);
}

#[test]
fn page_identity_keeps_order_position_accuracy_and_errors() {
    distinguish(
        "answer",
        &[
            "base",
            "content",
            "order",
            "total",
            "offset",
            "inexact",
            "empty",
            "unchanged",
            "unavailable",
            "fail",
            "denied",
        ],
    );
}

#[test]
fn history_events_retain_tokens_and_commit_outcomes() {
    distinguish(
        "input",
        &[
            "want/base",
            "want/thread",
            "drop/base",
            "drop/thread",
            "answer/0/base",
            "answer/1/base",
            "answer/0/content",
            "read/1",
            "read/2",
            "gone/1",
            "gone/2",
            "failed/1",
            "failed/2",
            "done/3",
            "done/4",
            "guard/3",
            "race/3",
            "stale/3",
            "fire/3",
            "fire/4",
            "reset/17",
            "reset/18",
        ],
    );
}

#[test]
fn effects_retain_page_handles_and_phase_specific_payloads() {
    distinguish(
        "effects",
        &[
            "want/base",
            "want/limit",
            "want/up",
            "want/down",
            "want/base,drop/base",
            "want/base,answer/0/base",
            "want/base,answer/0/content",
            "want/base,answer/0/order",
            "want/base,answer/0/offset",
            "want/base,answer/0/base,read/1",
            "want/base,answer/0/base,read/1,gone/2",
            "want/base,answer/0/fail",
            "want/base,answer/0/denied",
        ],
    );
}

#[test]
fn confirmation_preserves_zero_handle_and_absent_handle_across_stale_callbacks() {
    let actual = common::run(
        "HistoryPayload",
        &[
            "flow:want/base,answer/0/base,answer/0/content,read/1,gone/1,gone/2,done/3",
            "flow:want/base,answer/0/unchanged,read/1,gone/2",
            "flow:want/base,answer/0/inexact,read/1,gone/2",
            "flow:want/base,answer/0/total,read/1,gone/2",
        ],
    );
    assert_eq!(actual, [
        "send/0/30/-4/9/2147483647/0;read/1/0/24..2147483646/[33, 30, 24];confirm/2/0/[29, 31, 27];commit/3/0/24..2147483646/[27, 31];timer/4/20000",
        "send/0/30/-4/9/2147483647/0;read/1/-/1..2147483646/[];confirm/2/-/[29, 31, 27];commit/3/-/1..2147483646/[27, 31]",
        "send/0/30/-4/9/2147483647/0;read/1/0/24..33/[33, 30, 24];confirm/2/0/[29, 31, 27];commit/3/0/24..33/[27, 31]",
        "send/0/30/-4/9/2147483647/0;read/1/0/1..2147483646/[33, 30, 24];confirm/2/0/[29, 31, 27];commit/3/0/1..2147483646/[27, 31]",
    ]);
}

#[test]
fn page_shape_and_direction_determine_guarded_closure() {
    let actual = common::run(
        "HistoryPayload",
        &[
            "flow:want/occupied,answer/0/empty",
            "flow:want/sparse,answer/0/inexact",
            "flow:want/implicit,answer/0/inexact",
            "flow:want/up,answer/0/content",
            "flow:want/down,answer/0/content",
            "flow:want/direct,answer/0/content",
            "flow:want/infer,answer/0/base",
        ],
    );
    assert_eq!(
        actual,
        [
            "send/0/30/-4/9/2147483647/0;read/1/0/2147483647..2147483646/[]",
            "send/0/30/-4/9/2147483647/0;read/1/0/1..2147483646/[33, 30, 24]",
            "send/0/30/-4/9/2147483647/0;read/1/0/1..2147483646/[33, 30, 24]",
            "send/0/9/-9/9/51/9;read/1/9/10..33/[33, 30, 24]",
            "send/0/51/0/9/51/10;read/1/9/24..50/[33, 30, 24]",
            "send/0/30/-4/9/2147483647/0;commit/1/9/24..2147483646/[]",
            "send/0/30/-4/9/2147483647/0;read/1/0/24..33/[33, 30, 24]",
        ]
    );
}
