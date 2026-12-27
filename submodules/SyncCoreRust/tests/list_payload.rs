mod common;

fn distinguish(kind: &str, variants: &[&str]) {
    let inputs: Vec<_> = variants
        .iter()
        .flat_map(|a| variants.iter().map(move |b| format!("{kind}:{a}:{b}")))
        .collect();
    let args: Vec<_> = inputs.iter().map(String::as_str).collect();
    let actual = common::run("ListPayload", &args);
    for (index, result) in actual.iter().enumerate() {
        let identical = index / variants.len() == index % variants.len();
        assert_eq!(
            result,
            if identical { "true" } else { "false" },
            "{}",
            args[index]
        );
    }
}

#[test]
fn indexes_compare_timestamp_then_message_then_peer_with_strict_ties() {
    let actual = common::run(
        "ListPayload",
        &[
            "index:4294967296/0/0:4294967295/99/99",
            "index:40/17/0:40/16/9007199254740993",
            "index:40/17/9007199254740993:40/17/9007199254740994",
            "index:40/17/6:40/17/6",
            "index:0/0/0:1/0/0",
        ],
    );
    assert_eq!(
        actual,
        [
            "(4294967296, 0, 0)/true/false/false",
            "(40, 17, 0)/true/false/false",
            "(40, 17, 9007199254740993)/false/true/false",
            "(40, 17, 6)/false/false/true",
            "(0, 0, 0)/false/true/false",
        ]
    );
}

#[test]
fn hole_and_guarded_plan_identity_preserve_every_field_and_optional_content() {
    distinguish(
        "hole",
        &[
            "0/50/14/9",
            "1/50/14/9",
            "0/51/14/9",
            "0/50/15/9",
            "0/50/14/10",
        ],
    );
    distinguish(
        "plan",
        &[
            "0/50/14/9@0",
            "0/50/14/9@-",
            "0/50/14/9@9007199254740993",
            "1/50/14/9@0",
            "0/51/14/9@0",
            "0/50/15/9@0",
            "0/50/14/10@0",
        ],
    );
}

#[test]
fn answer_identity_distinguishes_payload_and_failure_details() {
    distinguish(
        "answer",
        &[
            "page/0",
            "page/9007199254740993",
            "same",
            "stale",
            "offline",
            "flood/0",
            "flood/30",
            "reject/403/FORBIDDEN",
            "reject/404/FORBIDDEN",
            "reject/403/INVALID",
        ],
    );
}

#[test]
fn callbacks_and_effects_retain_token_and_phase_specific_fields() {
    distinguish(
        "input",
        &[
            "want@0/50/14/9",
            "want@1/50/14/9",
            "drop@0/50/14/9",
            "drop@0/50/14/10",
            "answer@0@page/0",
            "answer@1@page/0",
            "answer@0@page/1",
            "answer@0@same",
            "applied@0",
            "applied@1",
            "gone@0",
            "fire@0",
            "fire@1",
        ],
    );
    distinguish(
        "effect",
        &[
            "send@0@0/50/14/9",
            "send@1@0/50/14/9",
            "send@0@1/50/14/9",
            "send@0@0/50/15/9",
            "write@0@0/50/14/9@0",
            "write@1@0/50/14/9@0",
            "write@0@1/50/14/9@0",
            "write@0@0/50/14/10@0",
            "write@0@0/50/14/9@-",
            "write@0@0/50/14/9@1",
            "timer@0@0",
            "timer@0@1000",
            "timer@1@1000",
            "cancel@0",
            "cancel@1",
        ],
    );
}

#[test]
fn page_and_not_modified_build_different_plans_without_accepting_stale_tokens() {
    let actual = common::run(
        "ListPayload",
        &[
            "flow:want@0/50/14/9,want@1/50/14/9,answer@9@page/8,answer@0@page/0,answer@0@same,gone@0,gone@1,answer@2@same,applied@3",
            "flow:want@1/60/5/7,answer@0@page/9007199254740993,applied@1",
            "flow:want@1/60/5/7,answer@0@same,gone@1",
        ],
    );
    assert_eq!(
        actual,
        [
            "send@0@0/50/14/9;-;-;write@1@0/50/14/9@0;-;-;send@2@1/50/14/9;write@3@1/50/14/9@-;-||4",
            "send@0@1/60/5/7;write@1@1/60/5/7@9007199254740993;-||2",
            "send@0@1/60/5/7;write@1@1/60/5/7@-;-||2",
        ]
    );
}

#[test]
fn cancellation_keeps_equal_indexes_in_other_folders_and_preserves_queue_order() {
    let actual = common::run(
        "ListPayload",
        &[
            "flow:want@0/90/20/19,want@1/90/20/19,want@0/90/20/20,want@1/90/21/1,drop@0/90/20/19,answer@0@page/88,drop@0/90/20/19,drop@1/90/21/1,answer@2@same",
            "flow:want@0/90/20/19,want@1/90/20/19,drop@1/90/20/19,answer@0@page/0,drop@0/90/20/19,gone@1",
        ],
    );
    assert_eq!(
        actual,
        [
            "send@0@0/90/20/19;-;-;-;cancel@0+send@1@1/90/21/1;-;-;cancel@1+send@2@0/90/20/20;write@3@0/90/20/20@-|0/90/20/20,1/90/20/19|4",
            "send@0@0/90/20/19;-;-;write@1@0/90/20/19@0;-;-||2",
        ]
    );
}
