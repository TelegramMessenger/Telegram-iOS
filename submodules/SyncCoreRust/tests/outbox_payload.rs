mod common;

#[test]
fn slot_and_entry_identity_keep_each_key_and_each_range_endpoint() {
    let actual = common::run(
        "OutboxPayload",
        &[
            "slot draft.8.- draft.8.-",
            "slot draft.8.- draft.8.0",
            "slot draft.8.0 draft.9.0",
            "slot draft.8.0 draft.8.1",
            "slot remove.8 story.8",
            "slot remove.8 remove.9",
            "slot pin.0 pin.1",
            "slot keywords.7 keywords.8",
            "slot locale gifs",
            "entry keywords.7/1/9 keywords.7/1/9",
            "entry keywords.7/1/9 keywords.8/1/9",
            "entry keywords.7/1/9 keywords.7/2/9",
            "entry keywords.7/1/9 keywords.7/1/18446744073709551616",
        ],
    );
    assert_eq!(
        actual,
        [
            "true", "false", "false", "false", "false", "false", "false", "false", "false", "true",
            "false", "false", "false",
        ]
    );
}

#[test]
fn answer_identity_keeps_payload_order_and_distinguishes_failure_kinds() {
    let actual = common::run(
        "OutboxPayload",
        &[
            "answer ok/3.15.15.4 ok/3.15.15.4",
            "answer ok/3.15.15.4 ok/4.15.15.4",
            "answer ok/3.15.15.4 ok/3.15.4.15",
            "answer ok/3.15.15.4 ok/3.15.4",
            "answer ok/3 ok/3.0",
            "answer ok/3 transient",
            "answer transient flood/0",
            "answer flood/40 flood/40",
            "answer flood/40 flood/41",
            "answer definite/403/CHAT_ADMIN_REQUIRED definite/403/CHAT_ADMIN_REQUIRED",
            "answer definite/403/CHAT_ADMIN_REQUIRED definite/400/CHAT_ADMIN_REQUIRED",
            "answer definite/403/CHAT_ADMIN_REQUIRED definite/403/CHANNEL_PRIVATE",
            "answer definite/403/CHAT_ADMIN_REQUIRED transient",
        ],
    );
    assert_eq!(
        actual,
        [
            "true", "false", "false", "false", "false", "false", "false", "true", "false", "true",
            "false", "false", "false",
        ]
    );
}

#[test]
fn input_identity_keeps_the_pull_bit_and_correlates_each_callback_kind() {
    let actual = common::run(
        "OutboxPayload",
        &[
            "input add:gifs/12/14:pull add:gifs/12/14:pull",
            "input add:gifs/12/14:pull add:gifs/12/14:change",
            "input add:gifs/12/14:pull add:gifs/13/14:pull",
            "input remove:draft.7.- remove:draft.7.0",
            "input answer:0:ok/8.9 answer:0:ok/8.9",
            "input answer:0:ok/8.9 answer:1:ok/8.9",
            "input answer:0:ok/8.9 answer:0:ok/8.10",
            "input answer:18446744073709551616:transient answer:0:transient",
            "input done:3 done:3",
            "input done:3 done:4",
            "input done:3 timer:3",
            "input timer:4 timer:4",
            "input timer:4 timer:5",
        ],
    );
    assert_eq!(
        actual,
        [
            "true", "false", "false", "false", "true", "false", "false", "false", "true", "false",
            "false", "true", "false",
        ]
    );
}

#[test]
fn effect_identity_keeps_request_and_commit_tokens_and_the_nested_plan() {
    let actual = common::run(
        "OutboxPayload",
        &[
            "effect send:9:pin.0/4/6 send:9:pin.0/4/6",
            "effect send:9:pin.0/4/6 send:9:pin.0/4/7",
            "effect send:9:pin.0/4/6 send:10:pin.0/4/6",
            "effect commit:12:9:pin.0/4/6:ok/2.7.8 commit:12:9:pin.0/4/6:ok/2.7.8",
            "effect commit:12:9:pin.0/4/6:ok/2.7.8 commit:13:9:pin.0/4/6:ok/2.7.8",
            "effect commit:12:9:pin.0/4/6:ok/2.7.8 commit:12:10:pin.0/4/6:ok/2.7.8",
            "effect commit:12:9:pin.0/4/6:ok/2.7.8 commit:12:9:pin.1/4/6:ok/2.7.8",
            "effect commit:12:9:pin.0/4/6:ok/2.7.8 commit:12:9:pin.0/4/6:ok/2.8.7",
            "effect commit:12:9:pin.0/4/6:ok/2.7.8 commit:12:9:pin.0/4/6:definite/409/conflict",
            "effect commit:12:9:pin.0/4/6:definite/409/conflict commit:12:9:pin.0/4/6:definite/409/conflict",
            "effect commit:12:9:pin.0/4/6:definite/409/conflict commit:12:9:pin.0/4/7:definite/409/conflict",
            "effect commit:12:9:pin.0/4/6:definite/409/conflict commit:12:9:pin.0/4/6:definite/409/denied",
            "effect timer:2:2000 timer:2:2000",
            "effect timer:2:2000 timer:2:2001",
            "effect timer:2:2000 timer:3:2000",
            "effect timer:2:2000 cancel:2",
            "effect cancel:2 cancel:2",
            "effect cancel:2 cancel:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "true", "false", "false", "true", "false", "false", "false", "false", "false", "true",
            "false", "false", "true", "false", "false", "false", "true", "false",
        ]
    );
}

#[test]
fn chat_and_zero_thread_commit_separate_draft_ranges_and_payloads() {
    let actual = common::run(
        "OutboxPayload",
        &[concat!(
            "flow add:draft.7.-/4/4:change,add:draft.7.0/5/5:change,",
            "add:draft.7.-/18446744073709551616/18446744073709551616:change,",
            "timer:0,timer:1,answer:2:ok/41.8.8.2,done:2,answer:4:ok/99.3,",
            "done:4,answer:3:ok/11.9.0,answer:3:transient"
        )],
    );
    assert_eq!(
        actual,
        [concat!(
            "timer:0:2000,timer:1:2000,send:2:draft.7.-/4/18446744073709551616,",
            "send:3:draft.7.0/5/5,commit:4:2:draft.7.-/4/18446744073709551616:ok/41.8.8.2,",
            "commit:5:3:draft.7.0/5/5:ok/11.9.0|queue=|running=commit:5:3:draft.7.0/5/5|next=6"
        )]
    );
}

#[test]
fn cancelled_pin_callback_cannot_replace_the_fresh_rejection_or_advance_its_commit() {
    let actual = common::run(
        "OutboxPayload",
        &[concat!(
            "flow add:pin.3/9/9:change,timer:0,add:pin.3/11/13:change,",
            "answer:1:ok/2.9,timer:2,answer:3:definite/409/FOLDER_CHANGED,",
            "add:pin.3/14/14:change,timer:5,done:3,done:4"
        )],
    );
    assert_eq!(
        actual,
        [concat!(
            "timer:0:2000,send:1:pin.3/9/9,cancel:1,timer:2:2000,send:3:pin.3/9/13,",
            "commit:4:3:pin.3/9/13:definite/409/FOLDER_CHANGED,timer:5:2000,",
            "send:6:pin.3/14/14|queue=|running=request:6:6:pin.3/14/14|next=7"
        )]
    );
}

#[test]
fn background_keywords_keep_language_ranges_separate_across_removal() {
    let actual = common::run(
        "OutboxPayload",
        &[concat!(
            "flow add:remove.7/1/1:change,add:keywords.4/2/2:pull,add:keywords.4/5/5:pull,",
            "add:keywords.0/3/3:pull,add:locale/4/4:pull,answer:0:ok/9,done:1,",
            "remove:keywords.4,answer:2:ok/22.4,answer:3:ok/23.0,done:5"
        )],
    );
    assert_eq!(
        actual,
        [concat!(
            "send:0:remove.7/1/1,commit:1:0:remove.7/1/1:ok/9,",
            "send:2:keywords.4/2/5,send:3:keywords.0/3/3,send:4:locale/4/4,",
            "cancel:2,commit:5:3:keywords.0/3/3:ok/23.0|queue=|running=request:4:4:locale/4/4|next=6"
        )]
    );
}
