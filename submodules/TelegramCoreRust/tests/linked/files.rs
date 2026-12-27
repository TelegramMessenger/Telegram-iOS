use crate::common::batch;
use serde_json::{json, Value};

fn file(mime: &str, attributes: Value, actions: Value) -> Value {
    json!({
        "namespace": 5, "id": 11, "resource": 14, "mime": mime, "size": null,
        "attributes": attributes, "thumbnails": [], "alternatives": [], "actions": actions
    })
}

fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = batch("linked-files", &inputs);
    for ((input, result), expected) in inputs.iter().zip(actual).zip(expected) {
        assert_eq!(result, expected, "linked-files input {input}");
    }
}

fn name(text: &str) -> Value {
    json!({"t":0, "fn":text})
}

#[test]
fn first_filename_controls_pass_detection_but_all_names_are_indexed() {
    let pass = name("Boarding.PKPass");
    let receipt = name("receipt.txt");
    let binary = "application/octet-stream";
    let observe = json!({"op":"pass"});
    check(vec![
        (
            file(
                binary,
                json!([pass, {"t":6}, receipt]),
                json!([
                    observe, {"op":"size","value":1048576}, observe,
                    {"op":"size","value":1048577}, observe,
                    {"op":"size","value":0}, {"op":"attributes","value":[receipt,pass]}, observe
                ]),
            ),
            json!([
                ["Boarding.PKPass", "Boarding.PKPass receipt.txt", true, true],
                ["Boarding.PKPass", "Boarding.PKPass receipt.txt", true, true],
                [
                    "Boarding.PKPass",
                    "Boarding.PKPass receipt.txt",
                    true,
                    false
                ],
                ["receipt.txt", "receipt.txt Boarding.PKPass", false, false]
            ]),
        ),
        (
            file("application/vnd.apple.pkpass", json!([]), json!([observe])),
            json!([[null, null, true, true]]),
        ),
        (
            file(
                "application/vnd.apple.PKPASS",
                json!([name("ticket.pkpass.zip")]),
                json!([observe]),
            ),
            json!([["ticket.pkpass.zip", "ticket.pkpass.zip", false, false]]),
        ),
        (
            file(binary, json!([name(""), pass, name("")]), json!([observe])),
            json!([["", "Boarding.PKPass ", false, false]]),
        ),
        (
            file(binary, json!([name("")]), json!([observe])),
            json!([["", null, false, false]]),
        ),
    ]);
}

#[test]
fn sticker_size_limit_and_secret_tgs_rules_are_independent_of_chat_validation() {
    let sticker = json!({"t":1,"dt":"⭐"});
    let animated = json!({"t":3});
    let tgs = "application/x-tgsticker";
    let observe = json!({"op":"sticker"});
    let secret = json!({"op":"display","namespace":3,"id":42});
    let user = json!({"op":"display","namespace":0,"id":42});
    let motion = json!([sticker, animated, name("motion.tgs")]);
    let mut encrypted = file(tgs, motion.clone(), json!([observe, secret]));
    encrypted["namespace"] = json!(10);
    let mut webm = file("video/webm", json!([sticker, animated]), json!([observe]));
    webm["namespace"] = json!(10);
    check(vec![
        (
            file(
                "image/webp",
                json!([sticker]),
                json!([
                    observe, {"op":"size","value":307199}, observe,
                    {"op":"size","value":307200}, observe, {"op":"size","value":307201}, observe
                ]),
            ),
            json!([
                [true, true, false, false, false, null],
                [true, true, false, false, false, null],
                [true, false, false, false, false, null],
                [true, false, false, false, false, null]
            ]),
        ),
        (
            file(
                tgs,
                motion,
                json!([
                    observe, user, secret,
                    {"op":"attributes","value":[name("other.bin"),{"t":8},{"t":2,"w":24,"h":30}]},
                    observe, secret, {"op":"attributes","value":[sticker,animated]}, observe, secret
                ]),
            ),
            json!([
                [true, false, true, true, false, [512, 512]],
                true,
                false,
                [false, false, false, true, false, [24, 30]],
                true,
                [true, true, true, false, false, null],
                true
            ]),
        ),
        (
            encrypted,
            json!([[false, false, false, false, false, null], true]),
        ),
        (webm, json!([[true, true, true, false, true, null]])),
    ]);
}

#[test]
fn first_duration_dimensions_and_video_flags_follow_separate_attribute_orders() {
    let track = json!({"t":5,"iv":0,"du":21,"ti":"Track"});
    let voice = json!({"t":5,"iv":1,"du":2});
    let video = json!({"t":4,"dur":{"double":2.5},"w":640,"h":360,"f":2,"vc":"av01"});
    let round = json!({"t":4,"du":7,"w":240,"h":240,"f":3,"prs":128});
    let image = json!({"t":2,"w":100,"h":50});
    let media = |attrs| file("video/mp4", attrs, json!([{"op":"media"}]));
    check(vec![
        (
            media(json!([])),
            json!([[false, false, false, false, null, null, null]]),
        ),
        (
            media(json!([track])),
            json!([[true, false, false, false, null, 21, null]]),
        ),
        (
            media(json!([voice, track])),
            json!([[true, true, false, false, null, 2, null]]),
        ),
        (
            media(json!([image, voice])),
            json!([[false, true, false, false, null, 2, [100, 50]]]),
        ),
        (
            media(json!([track, video, voice, round])),
            json!([[false, true, true, false, null, 21, [640, 360]]]),
        ),
        (
            media(json!([round, video, track])),
            json!([[false, false, true, true, 128, 7, [240, 240]]]),
        ),
        (
            media(json!([image, video, round])),
            json!([[false, false, true, false, null, 2.5, [100, 50]]]),
        ),
        (
            media(json!([{"t":4,"prs":0},image,voice])),
            json!([[false, true, true, false, 0, 0, [0, 0]]]),
        ),
    ]);
}

#[test]
fn premium_uses_first_emoji_but_template_uses_first_emoji_with_a_pack() {
    let bare = json!({"t":10,"dt":"⭐","ip":{"bool":false},"sc":{"bool":true}});
    let template =
        json!({"t":10,"ip":{"bool":true},"sc":{"bool":false},"pr":[1269403972611866647_i64,2]});
    let regular =
        json!({"t":10,"ip":{"bool":false},"sc":{"bool":false},"pr":[1269403972611866648_i64,2]});
    let mono = json!({"t":10,"sc":{"bool":true},"pr":[9,2]});
    let emoji = |mime, attrs| file(mime, attrs, json!([{"op":"emoji"}]));
    check(vec![
        (
            emoji("video/webm", json!([])),
            json!([[false, false, false, false, false, false, false]]),
        ),
        (
            emoji("video/webm", json!([bare])),
            json!([[true, false, true, true, false, false, false]]),
        ),
        (
            emoji("image/webp", json!([template])),
            json!([[true, true, false, false, false, true, true]]),
        ),
        (
            emoji("image/png", json!([bare, template])),
            json!([[true, false, false, false, false, false, true]]),
        ),
        (
            emoji("video/webm", json!([regular, mono])),
            json!([[true, false, true, true, false, false, false]]),
        ),
        (
            emoji("image/webp", json!([mono, regular])),
            json!([[true, true, false, false, false, true, true]]),
        ),
        (
            emoji("video/webm", json!([{"t":1}])),
            json!([[false, false, false, true, true, false, false]]),
        ),
    ]);
}

#[test]
fn first_matching_cloud_effect_is_independent_of_no_premium() {
    let local = json!({"id":12,"w":50,"h":50});
    let cloud = |id, spec| json!({"id":id,"w":40,"h":30,"dc":2,"hash":3,"spec":spec});
    let effect = |attrs, thumbnails| {
        let mut input = file("video/webm", attrs, json!([{"op":"effect"}]));
        input["thumbnails"] = thumbnails;
        input
    };
    check(vec![
        (
            effect(json!([]), json!([local, cloud(13, "F")])),
            json!([[false, false, null]]),
        ),
        (
            effect(json!([{"t":9}]), json!([])),
            json!([[true, false, null]]),
        ),
        (
            effect(
                json!([{"t":10},{"t":9}]),
                json!([local, cloud(14, "m"), cloud(15, "f"), cloud(16, "f")]),
            ),
            json!([[true, true, 15]]),
        ),
        (
            effect(json!([]), json!([cloud(16, "f"), cloud(15, "f")])),
            json!([[false, true, 16]]),
        ),
    ]);
}

fn with_alternative(actions: Value, attributes: Value) -> Value {
    let mut input = file("video/mp4", attributes, actions);
    let mut alternative = file("video/webm", json!([name("alternate.webm")]), json!([]));
    alternative["id"] = json!(22);
    alternative["resource"] = json!(23);
    input["alternatives"] = json!([alternative]);
    input["size"] = json!(9_007_199_254_740_993_i64);
    input
}

#[test]
fn copies_preserve_nested_media_and_leave_original_untouched() {
    let mut input = with_alternative(
        json!([
            {"op":"thumbnail","value":[2,3,255]}, {"op":"resource","value":33},
            {"op":"size","value":null}, {"op":"attributes","value":[{"t":6}]},
            {"op":"state"}, {"op":"original"}, {"op":"state"}
        ]),
        json!([name("original.mp4")]),
    );
    input["thumbnails"] = json!([{"id":20,"w":40,"h":30},{"id":21,"w":80,"h":60}]);
    let thumbnails = json!([[40, 30], [80, 60]]);
    let alternatives = json!([[22, "alternate.webm"]]);
    check(vec![(
        input,
        json!([
            [
                false,
                5,
                11,
                33,
                "video/mp4",
                null,
                null,
                true,
                [2, 3, 255],
                thumbnails,
                alternatives
            ],
            [
                true,
                5,
                11,
                14,
                "video/mp4",
                9_007_199_254_740_993_i64,
                "original.mp4",
                false,
                null,
                thumbnails,
                alternatives
            ]
        ]),
    )]);
}

#[test]
fn legacy_duration_modern_precedence_and_zero_optionals_survive_their_respective_formats() {
    let video = json!({"t":4,"du":7,"dur":{"double":2.5},"w":640,"h":360,"f":2,
                       "prs":0,"ct":{"double":0.0},"vc":"hvc1"});
    let legacy =
        json!({"t":4,"du":7,"w":320,"h":240,"f":3,"prs":512,"ct":{"double":1.25},"vc":"av01"});
    let state = json!([
        false,
        5,
        11,
        14,
        "video/mp4",
        9_007_199_254_740_993_i64,
        null,
        false,
        null,
        [],
        [[22, "alternate.webm"]]
    ]);
    let restored = |action| {
        with_alternative(
            json!([{"op":"initialize"},action,{"op":"state"},{"op":"videos"}]),
            json!([video]),
        )
    };
    check(vec![
        (
            file(
                "video/mp4",
                json!([legacy,video,{"t":4}]),
                json!([{"op":"videos"}]),
            ),
            json!([[
                [7, 320, 240, 3, 512, 1.25, "av01"],
                [2.5, 640, 360, 2, 0, 0, "hvc1"],
                [0, 0, 0, 0, null, null, null]
            ]]),
        ),
        (
            restored(json!({"op":"codable"})),
            json!([state, [[2.5, 640, 360, 2, 0, 0, "hvc1"]]]),
        ),
        (
            restored(json!({"op":"flat","index":2,"id":11})),
            json!([state, [[2.5, 640, 360, 2, null, null, "hvc1"]]]),
        ),
    ]);
}
