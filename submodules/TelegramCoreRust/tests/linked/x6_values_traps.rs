use serde_json::{json, Value};

const CASES: &[(&str, &str, u32, &str)] = &[
    ("uninitialized_logger", "Log.swift", 120, ""),
    ("ad_decode", "AdMessageAttribute.swift", 35, ""),
    ("ad_encode", "AdMessageAttribute.swift", 39, ""),
    ("code", "Authorization.swift", 710, ""),
    ("record", "AccountManager.swift", 57, ""),
    ("privacy", "PrivacySettings.swift", 389, ""),
    ("theme_postbox", "ChatThemes.swift", 53, ""),
    ("theme_codable", "ChatThemes.swift", 68, ""),
    ("theme_id", "ChatThemes.swift", 147, ""),
    ("theme_api", "ChatThemes.swift", 191, ""),
    ("gift_attribute", "StarGifts.swift", 635, ""),
    ("gift", "StarGifts.swift", 1357, ""),
    ("presence", "Peer.swift", 397, ""),
    ("peer", "Peer.swift", 605, "Unknown peer type"),
    ("media", "Media.swift", 261, ""),
    ("compose", "AiComposeChatStyle.swift", 238, ""),
    ("flatbuffers", "FlatBuffersUtils.swift", 31, ""),
    (
        "flatbuffers_media",
        "TelegramMedia_FlatBuffers.swift",
        40,
        "",
    ),
    ("buffered", "TelegramEngineResources.swift", 81, ""),
];

#[test]
fn crashes_on_impossible_values() {
    super::require_linked_backend();
    let inputs: Vec<Value> = CASES.iter().map(|x| json!({"case": x.0})).collect();
    let actual = crate::common::batch("linked-x6_values_traps", &inputs);
    let actual: Vec<Value> = CASES
        .iter()
        .zip(actual)
        .map(|(x, result)| json!([x.0, result]))
        .collect();
    let expected: Vec<Value> = CASES
        .iter()
        .map(|x| {
            json!([
                x.0,
                super::expected_trap(
                    "x6_values_traps",
                    x.0,
                    json!({"trap": [format!("TelegramCore/{}", x.1), x.2, x.3]})
                )
            ])
        })
        .collect();
    assert_eq!(actual, expected);
}
