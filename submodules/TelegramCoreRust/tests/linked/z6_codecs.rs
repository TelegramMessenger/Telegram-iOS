#[allow(dead_code)]
#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-z6_codecs";

fn call(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

#[test]
fn store_message_rich_text_ignores_non_image_file_media_and_tags_images() {
    let only_poll = call(json!({"op": "storeMessageRichTextOtherMedia", "includeImage": false}));
    assert_eq!(only_poll, json!({"tags": 0, "globalTags": 0}));
    let with_image = call(json!({"op": "storeMessageRichTextOtherMedia", "includeImage": true}));
    assert_eq!(with_image, json!({"tags": 257, "globalTags": 0}));
}

#[test]
fn chat_input_instant_page_non_image_file_media_has_zero_natural_size_and_non_empty_content() {
    let out = call(json!({"op": "chatInputInstantPageNonImageMedia"}));
    assert_eq!(
        out,
        json!({
            "found": true,
            "count": 1,
            "width": 0,
            "height": 0,
            "isEmpty": false
        })
    );
}

#[test]
fn cloud_peer_photo_flatbuffers_resource_id_matches_swift_for_small_and_full() {
    let small = call(json!({"op": "cloudPeerPhotoFlatId", "spec": "small"}));
    assert_eq!(
        small,
        json!({
            "flatId": "telegram-peer-photo-size-2-9001-0-77-33",
            "swiftId": "telegram-peer-photo-size-2-9001-0-77-33"
        })
    );
    let full = call(json!({"op": "cloudPeerPhotoFlatId", "spec": "full"}));
    assert_eq!(
        full,
        json!({
            "flatId": "telegram-peer-photo-size-2-9001-1-77-33",
            "swiftId": "telegram-peer-photo-size-2-9001-1-77-33"
        })
    );
}

#[test]
fn instant_page_accessor_media_iterator_stops_when_media_has_no_id() {
    let after_valid = call(json!({"op": "instantPageAccessorNoneMedia", "validFirst": true}));
    assert_eq!(
        after_valid,
        json!({
            "mediaCount": 2,
            "yielded": [[0, 42]]
        })
    );
    let none_first = call(json!({"op": "instantPageAccessorNoneMedia", "validFirst": false}));
    assert_eq!(
        none_first,
        json!({
            "mediaCount": 1,
            "yielded": []
        })
    );
}

#[test]
fn localization_component_equality_checks_embedded_localization() {
    let out = call(json!({"op": "localizationComponentEquality"}));
    assert_eq!(out, json!({"same": true, "diffLocalization": false}));
}

#[test]
fn flatbuffers_none_union_throws_for_peer_access_hash_and_channel_info() {
    let out = call(json!({"op": "flatBuffersNoneUnion", "table": EMPTY_TABLE}));
    assert_eq!(
        out,
        json!({"accessHashThrew": true, "channelInfoThrew": true})
    );
    let unknown = call(json!({"op": "flatBuffersNoneUnion", "table": union_without_value(99)}));
    assert_eq!(
        unknown,
        json!({"accessHashThrew": true, "channelInfoThrew": true})
    );
}

#[test]
fn pixel_dimensions_cgsize_converts_on_ios() {
    let out = call(json!({"op": "pixelDimensionsCgSize", "w": 120.5, "h": 240.9}));
    if super::reference_platform() == "ios" {
        assert_eq!(
            out,
            json!({
                "platform": "ios",
                "width": 120,
                "height": 240,
                "cgWidth": 120,
                "cgHeight": 240
            })
        );
    } else {
        assert_eq!(out, json!({"platform": "macos"}));
    }
}

#[test]
fn recent_hashtag_item_round_trips_through_codable() {
    let out = call(json!({"op": "recentHashtagItemCodable"}));
    assert_eq!(out, json!({"encoded": "", "reencoded": ""}));
}

#[test]
fn telegram_media_file_without_arep_decodes_empty_alternative_representations() {
    let without_arep = without(&file_record(9), &["arep"]);
    let out = call(json!({
        "op": "telegramMediaFileMissingArep",
        "record": hex(&without_arep)
    }));
    assert_eq!(
        out,
        json!({
            "altCount": 0,
            "mimeType": "a/b",
            "reencoded": hex(&file_record(9))
        })
    );
}

#[test]
fn validation_message_attribute_init_encodes_and_decodes_empty_record() {
    let out = call(json!({"op": "validationMessageAttribute"}));
    assert_eq!(out, json!({"encoded": "", "reencoded": ""}));
}

#[test]
fn cross_type_protocol_equality_returns_false() {
    let out = call(json!({"op": "crossTypeEquality"}));
    assert_eq!(
        out,
        json!({
            "communityVsUser": false,
            "communityVsSelf": true,
            "pollVsUnsupported": false,
            "pollVsSelf": true,
            "notifVsForeign": false,
            "notifVsSelf": true,
            "presenceVsForeign": false,
            "presenceVsSelf": true
        })
    );
}
