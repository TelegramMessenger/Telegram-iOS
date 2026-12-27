mod common;

use common::invoke;
use serde_json::json;

#[test]
fn a_clear_survives_only_without_an_active_draft() {
    let inputs = [
        json!({"op":"clear","clear":55}),
        json!({"op":"clear","clear":55,"timestamp":0}),
        json!({"op":"clear","clear":55,"timestamp":61}),
    ];
    let actual = common::batch("drafts", &inputs);
    assert_eq!(
        actual,
        [json!([55, 55]), json!([null, 0]), json!([null, 61])]
    );
}

#[test]
fn a_caret_after_an_emoji_survives_but_reversed_bounds_are_discarded() {
    let inputs = [
        json!({"op":"normalize","fields":{"t":"🚀","ts0":2,"ts1":2}}),
        json!({"op":"normalize","fields":{"t":"🚀","ts0":2,"ts1":0}}),
    ];
    let actual = common::batch("drafts", &inputs);
    assert_eq!(
        actual,
        [
            json!({"t":"🚀","s":0,"e":[],"ts0":2,"ts1":2}),
            json!({"t":"🚀","s":0,"e":[]})
        ]
    );
}

#[test]
fn legacy_reply_requires_all_three_coordinates_after_invalid_modern_reply() {
    let inputs = [
        json!({"op":"reply","fields":{"rep":false,"m.p":"9007199254740993","m.n":0,"m.i":19}}),
        json!({"op":"reply","fields":{"rep":false,"m.p":"9007199254740993","m.i":19}}),
    ];
    let actual = common::batch("drafts", &inputs);
    assert_eq!(actual, [json!(["9007199254740993", 0, 19]), json!(null)]);
}

#[test]
fn unknown_media_kind_falls_back_to_audio_but_a_missing_kind_fails() {
    let inputs = [
        json!({"op":"media","fields":{"t":-1,"s":18}}),
        json!({"op":"media","fields":{"s":18}}),
        json!({"op":"media","fields":{"t":1,"s":"bad"}}),
    ];
    let actual = common::batch("drafts", &inputs);
    assert_eq!(
        actual,
        [
            json!({"t":0,"s":18}),
            json!("invalid"),
            json!({"t":1,"s":0})
        ]
    );
}

#[test]
fn equality_distinguishes_adjacent_large_effect_ids() {
    let input = json!({
        "op":"equal",
        "fields":{"messageEffectId":"9007199254740992"},
        "other":{"messageEffectId":"9007199254740993"}
    });
    let actual = invoke("drafts", input);
    assert_eq!(actual, json!(false));
}

#[test]
fn malformed_entity_list_does_not_clear_scheduled_post_metadata() {
    let input = json!({
        "op":"normalize",
        "fields":{"e":false,"t":"caption","suggestedPost":{"timestamp":123}}
    });
    let actual = invoke("drafts", input);
    assert_eq!(
        actual,
        json!({"t":"caption","s":0,"e":[],"suggestedPost":{"timestamp":123}})
    );
}

#[test]
fn media_identity_requires_both_recording_kind_and_timestamp() {
    let inputs = [
        json!({"op":"mediaEqual","fields":{"t":1,"s":8},"other":{"t":1,"s":8}}),
        json!({"op":"mediaEqual","fields":{"t":1,"s":8},"other":{"t":0,"s":8}}),
        json!({"op":"mediaEqual","fields":{"t":1,"s":8},"other":{"t":1,"s":9}}),
    ];
    let actual = common::batch("drafts", &inputs);
    assert_eq!(actual, [json!(true), json!(false), json!(false)]);
}

#[test]
fn constructing_a_scheduled_post_keeps_the_draft_timestamp_and_bold_span() {
    let input = json!({
        "op":"construct","scheduled":100,
        "fields":{"t":"Go","e":[{"start":0,"end":2,"_rawValue":6}],"s":7}
    });
    let actual = invoke("drafts", input);
    assert_eq!(
        actual,
        json!({
            "text":"Go","entityCount":1,
            "stored":{"t":"Go","s":7,"e":[{"start":0,"end":2,"_rawValue":6}],"suggestedPost":{"timestamp":100}}
        })
    );
}

#[test]
fn structured_content_exposes_plain_text_without_flat_entities() {
    let input = json!({"op":"pageProjection","fields":{"t":"Hello 🌙"}});
    let actual = invoke("drafts", input);
    assert_eq!(actual, json!({"text":"Hello 🌙","entityCount":0}));
}

#[test]
fn a_modern_reply_subject_takes_priority_over_legacy_coordinates() {
    let input = json!({
        "op":"modernReply","peer":"91","namespace":1,"message":8,
        "fields":{"m.p":"12","m.n":0,"m.i":99}
    });
    let actual = invoke("drafts", input);
    assert_eq!(actual, json!(["91", 1, 8]));
}
