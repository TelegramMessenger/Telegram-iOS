use serde_json::{json, Value};

const FOREVER: i64 = 2147483647;

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}

fn run(actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-engine_notify_settings",
        &[json!({"actions": actions})],
    )[0]
    .clone()
}

fn topic_push(previews: Option<bool>, mute_until: Option<u32>, sound: Vec<u8>) -> Vec<u8> {
    let mut flags = (1 << 3) | (1 << 8);
    let mut fields = vec![];
    if let Some(show) = previews {
        flags |= 1 << 0;
        fields.extend(words(&[if show { 0x997275b5 } else { 0xbc799737 }]));
    }
    if let Some(until) = mute_until {
        flags |= 1 << 2;
        fields.extend(words(&[until]));
    }
    [
        words(&[0x84be5b93, 0x5c467992, 0x27bcbbfc, 82, 0, 2082, 0, 5]),
        words(&[0xcacb6ae2, flags]),
        fields,
        sound,
        words(&[0x97e8bebe]),
    ]
    .concat()
}

fn default_sound() -> Vec<u8> {
    words(&[0x97e8bebe])
}

fn pending(
    mute: Value,
    previews: &str,
    sound: Value,
    stories: u32,
    hide: u32,
    story_sound: Value,
) -> Value {
    json!([mute, previews, sound, stories, hide, story_sound])
}

#[test]
fn toggling_and_editing_a_topic_pushes_its_stored_settings() {
    let result = run(json!([
        [
            "seed",
            [["peer", [2, 82]], ["thread", [2, 82], 5, "default"]]
        ],
        ["toggle", [2, 82], 5],
        ["sent", 1],
        ["toggle", [2, 82], 5],
        ["sent", 2],
        ["toggle", [2, 82], 5],
        ["sent", 3],
        ["previews", [2, 82], 5, "hide"],
        ["sent", 4],
        ["sound", [2, 82], 5, 99],
        ["sent", 5],
        ["threadSettings", [2, 82], 5],
        ["toggle", [2, 82], 6],
        ["previews", [2, 82], 6, "show"],
        ["sound", [2, 82], 6, "none"],
        ["mute", [2, 82], 6, 0],
        ["threadSettings", [2, 82], 6]
    ]));
    assert_eq!(
        result["trace"],
        json!([
            pending(json!(FOREVER), "hide", json!(99), 0, 0, json!("default")),
            null
        ])
    );
    let ringtone = [words(&[0xff6c8049]), 99i64.to_le_bytes().to_vec()].concat();
    assert_eq!(
        result["requests"],
        json!([
            topic_push(None, Some(FOREVER as u32), default_sound()),
            topic_push(None, Some(0), default_sound()),
            topic_push(None, Some(FOREVER as u32), default_sound()),
            topic_push(Some(false), Some(FOREVER as u32), default_sound()),
            topic_push(Some(false), Some(FOREVER as u32), ringtone)
        ])
    );
}

#[test]
fn a_topic_mute_equal_to_the_chat_mute_falls_back_to_the_default() {
    let result = run(json!([
        [
            "seed",
            [
                ["peer", [2, 82]],
                ["current", [2, 82], FOREVER, "default"],
                ["thread", [2, 82], 5, "default"]
            ]
        ],
        ["mute", [2, 82], 5, FOREVER],
        ["sent", 1],
        ["threadSettings", [2, 82], 5],
        ["mute", [2, 82], 5, 0],
        ["sent", 2],
        ["threadSettings", [2, 82], 5],
        ["mute", [2, 82], 5, null],
        ["sent", 3],
        ["seed", [["current", [2, 82], "unmuted", "default"]]],
        ["mute", [2, 82], 5, null],
        ["sent", 4],
        ["threadSettings", [2, 82], 5],
        ["muteFor", [2, 82], 5, 3600],
        ["sent", 5]
    ]));
    let trace = result["trace"].as_array().unwrap();
    let topic = |mute: Value| pending(mute, "default", json!("default"), 0, 0, json!("default"));
    assert_eq!(
        trace[..3],
        [
            topic(json!("default")),
            topic(json!("unmuted")),
            topic(json!("default"))
        ]
    );
    let until = trace[3][0].as_i64().unwrap();
    assert!(until >= trace[3][1].as_i64().unwrap() + 3600);
    assert!(until <= trace[3][2].as_i64().unwrap() + 3600);
    assert_eq!(
        result["requests"].as_array().unwrap()[..4],
        [
            json!(topic_push(None, None, default_sound())),
            json!(topic_push(None, Some(0), default_sound())),
            json!(topic_push(None, Some(0), default_sound())),
            json!(topic_push(None, None, default_sound()))
        ]
    );
    assert_eq!(
        result["requests"][4],
        json!(topic_push(None, Some(until as u32), default_sound()))
    );
}

#[test]
fn toggling_a_chat_starts_from_its_current_or_global_mute_state() {
    let result = run(json!([
        [
            "seed",
            [
                ["global", false],
                ["peer", [0, 5]],
                ["peer", [0, 6]],
                ["peer", [1, 81]],
                ["peer", [0, 8]],
                ["current", [0, 6], "default", "default"],
                ["current", [1, 81], "default", "default"],
                ["current", [0, 8], 500, "default"]
            ]
        ],
        ["toggle", [0, 404], null],
        ["pending", [0, 404]],
        ["toggle", [0, 5], null],
        ["pending", [0, 5]],
        ["toggle", [0, 6], null],
        ["pending", [0, 6]],
        ["toggle", [1, 81], null],
        ["pending", [1, 81]],
        ["toggle", [0, 8], null],
        ["pending", [0, 8]]
    ]));
    let chat = |mute: Value| pending(mute, "default", json!("default"), 0, 0, json!("default"));
    assert_eq!(
        result["trace"],
        json!([
            null,
            chat(json!(FOREVER)),
            chat(json!("unmuted")),
            chat(json!(FOREVER)),
            chat(json!("unmuted"))
        ])
    );
    assert_eq!(result["requests"], json!([]));
}

#[test]
fn settings_without_a_current_value_start_from_the_defaults() {
    let result = run(json!([
        ["seed", [["peer", [0, 9]]]],
        ["mute", [0, 9], null, null],
        ["pending", [0, 9]],
        ["mute", [0, 9], null, 0],
        ["pending", [0, 9]],
        ["mute", [0, 9], null, FOREVER],
        ["pending", [0, 9]],
        ["previews", [0, 9], null, "show"],
        ["pending", [0, 9]],
        ["sound", [0, 9], null, "none"],
        ["pending", [0, 9]],
        ["storiesMuted", [0, 9], "muted"],
        ["pending", [0, 9]],
        ["hideSender", [0, 9], "hide"],
        ["pending", [0, 9]],
        ["storySound", [0, 9], 7],
        ["pending", [0, 9]],
        ["muteFor", [0, 9], null, 60]
    ]));
    let trace = result["trace"].as_array().unwrap();
    let base = json!("default");
    assert_eq!(
        json!(trace[..8]),
        json!([
            pending(
                json!("default"),
                "default",
                base.clone(),
                0,
                0,
                base.clone()
            ),
            pending(
                json!("unmuted"),
                "default",
                base.clone(),
                0,
                0,
                base.clone()
            ),
            pending(json!(FOREVER), "default", base.clone(), 0, 0, base.clone()),
            pending(json!(FOREVER), "show", base.clone(), 0, 0, base.clone()),
            pending(json!(FOREVER), "show", json!("none"), 0, 0, base.clone()),
            pending(json!(FOREVER), "show", json!("none"), 2, 0, base.clone()),
            pending(json!(FOREVER), "show", json!("none"), 2, 1, base.clone()),
            pending(json!(FOREVER), "show", json!("none"), 2, 1, json!(7))
        ])
    );
    let until = trace[8][0].as_i64().unwrap();
    assert!(until >= trace[8][1].as_i64().unwrap() + 60);
    assert!(until <= trace[8][2].as_i64().unwrap() + 60);
}

#[test]
fn a_secret_chat_toggle_edits_the_user_but_other_edits_stay_on_the_secret_chat() {
    let result = run(json!([
        [
            "seed",
            [
                ["peer", [0, 5]],
                ["peer", [3, 7], [0, 5]],
                ["current", [0, 5], 500, "muted"]
            ]
        ],
        ["mute", [3, 7], null, FOREVER],
        ["pending", [3, 7]],
        ["pending", [0, 5]],
        ["previews", [3, 7], null, "hide"],
        ["pending", [3, 7]],
        ["sound", [3, 7], null, 4],
        ["pending", [3, 7]],
        ["storiesMuted", [3, 7], "unmuted"],
        ["pending", [3, 7]],
        ["hideSender", [3, 7], "show"],
        ["pending", [3, 7]],
        ["storySound", [3, 7], 8],
        ["pending", [3, 7]],
        ["pending", [0, 5]],
        ["toggle", [3, 7], null],
        ["pending", [0, 5]]
    ]));
    let base = json!("default");
    assert_eq!(
        result["trace"],
        json!([
            pending(json!(FOREVER), "default", base.clone(), 2, 0, base.clone()),
            null,
            pending(json!(500), "hide", base.clone(), 2, 0, base.clone()),
            pending(json!(500), "default", json!(4), 2, 0, base.clone()),
            pending(json!(500), "default", base.clone(), 1, 0, base.clone()),
            pending(json!(500), "default", base.clone(), 2, 2, base.clone()),
            pending(json!(500), "default", base.clone(), 2, 0, json!(8)),
            null,
            pending(
                json!("unmuted"),
                "default",
                base.clone(),
                2,
                0,
                base.clone()
            )
        ])
    );
}

#[test]
fn story_mute_follows_the_chat_then_the_global_setting_then_the_top_chats() {
    let result = run(json!([
        ["resolved", "muted", null, []],
        ["resolved", "unmuted", null, []],
        ["resolved", "unmuted", "muted", []],
        ["resolved", "muted", "unmuted", []],
        ["resolved", "default", "default", []],
        ["resolved", "default", null, [7]],
        ["resolved", "default", null, [1, 2, 3, 4, 7]],
        ["resolved", "default", null, [1, 2, 3, 4, 5, 7]]
    ]));
    assert_eq!(
        result["trace"],
        json!([true, false, true, false, true, false, false, true])
    );
}

#[test]
fn each_kind_of_edit_can_be_the_first_one_a_chat_ever_gets() {
    let result = run(json!([
        [
            "seed",
            [
                ["peer", [0, 21]],
                ["peer", [0, 22]],
                ["peer", [0, 23]],
                ["peer", [0, 24]]
            ]
        ],
        ["storiesMuted", [0, 21], "muted"],
        ["pending", [0, 21]],
        ["hideSender", [0, 22], "hide"],
        ["pending", [0, 22]],
        ["sound", [0, 23], null, 6],
        ["pending", [0, 23]],
        ["storySound", [0, 24], 7],
        ["pending", [0, 24]]
    ]));
    let base = json!("default");
    assert_eq!(
        result["trace"],
        json!([
            pending(
                json!("unmuted"),
                "default",
                base.clone(),
                2,
                0,
                base.clone()
            ),
            pending(
                json!("unmuted"),
                "default",
                base.clone(),
                0,
                1,
                base.clone()
            ),
            pending(json!("unmuted"), "default", json!(6), 0, 0, base.clone()),
            pending(json!("unmuted"), "default", base.clone(), 0, 0, json!(7))
        ])
    );
}
