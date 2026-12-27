mod common;

use common::invoke;
use serde_json::json;

#[test]
fn cached_and_progressive_sticker_thumbnails_keep_their_metadata() {
    let input = json!({
        "datacenterId": 9, "thumbVersion": 12,
        "sizes": [
            {"kind": "cached", "type": "a", "width": 96, "height": 72, "bytes": [4, 8]},
            {"kind": "progressive", "type": "v", "width": 320, "height": 240, "sizes": [3, 14, 14]},
            {"kind": "regular", "type": "s", "width": 40, "height": 50, "size": 80}
        ]
    });
    let actual = invoke("stickers", input);
    assert_eq!(
        actual,
        json!({
            "immediate": null,
            "representations": [
                {"dimensions": [96, 72], "hint": 1, "progressiveSizes": [], "immediate": null, "datacenterId": 9, "thumbVersion": 12, "volumeId": null, "localId": null},
                {"dimensions": [320, 240], "hint": 2, "progressiveSizes": [3, 14, 14], "immediate": null, "datacenterId": 9, "thumbVersion": 12, "volumeId": null, "localId": null},
                {"dimensions": [40, 50], "hint": 0, "progressiveSizes": [], "immediate": null, "datacenterId": 9, "thumbVersion": 12, "volumeId": null, "localId": null}
            ]
        })
    );
}

#[test]
fn sticker_thumbnail_uses_last_path_and_ignores_later_stripped_bytes() {
    let input = json!({
        "datacenterId": 7, "thumbVersion": null,
        "sizes": [
            {"kind": "path", "type": "j", "bytes": [31]},
            {"kind": "empty", "type": "s"},
            {"kind": "path", "type": "j", "bytes": [0, 170, 255]},
            {"kind": "stripped", "type": "i", "bytes": [8, 9]}
        ]
    });
    let actual = invoke("stickers", input);
    assert_eq!(
        actual,
        json!({"immediate": [0, 170, 255], "representations": []})
    );
}

#[test]
fn unknown_hint_defaults_to_generic_and_zero_version_remains_present() {
    let input = json!({
        "datacenterId": 1, "thumbVersion": 0,
        "sizes": [
            {"kind": "regular", "type": "V", "width": 6, "height": 3, "size": 1},
            {"kind": "path", "type": "j", "bytes": []}
        ]
    });
    let actual = invoke("stickers", input);
    assert_eq!(
        actual,
        json!({
            "immediate": [],
            "representations": [
                {"dimensions": [6, 3], "hint": 0, "progressiveSizes": [], "immediate": null, "datacenterId": 1, "thumbVersion": 0, "volumeId": null, "localId": null}
            ]
        })
    );
}
