#[path = "secret_out_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    run_suite("linked-secret_out_messages", inputs)
}
fn entity(constructor: u32, offset: u32) -> Bytes {
    words(&[constructor, offset, 1])
}
fn entities(layer: i32) -> Vec<Bytes> {
    let mut out = vec![
        entity(0xfa04_579d, 1),
        entity(0x6f63_5b0d, 2),
        entity(0x6cef_8ac7, 3),
        entity(0x6ed0_2538, 4),
        entity(0x64e4_75c2, 5),
        entity(0xbd61_0bc9, 6),
        entity(0x826f_8b60, 7),
        entity(0x28a2_0571, 8),
        [entity(0x7392_4be0, 9), text("")].concat(),
        [entity(0x76a6_d327, 10), text("u://x")].concat(),
    ];
    if layer >= 101 {
        out.push(entity(0xbf06_93d4, 13));
        out.push(entity(0x020d_f5d0, 14));
        out.push(entity(0x9c4e_7e8b, 15));
    }
    if layer >= 144 {
        out.push(entity(0x32ca_960f, 18));
        out.push([entity(0xc8cf_05f8, 19), long(9_007_199_254_740_995)].concat());
    }
    out
}
fn entity_specs() -> Value {
    let kinds = [
        "unknown",
        "mention",
        "hashtag",
        "botCommand",
        "url",
        "email",
        "bold",
        "italic",
        "code",
        "pre",
        "textUrl",
        "textMention",
        "phone",
        "strike",
        "quote",
        "underline",
        "bankCard",
        "ton",
        "spoiler",
        "customEmoji",
        "date",
        "custom",
    ];
    json!(kinds
        .iter()
        .enumerate()
        .map(|(i, kind)| json!([i, i + 1, kind]))
        .collect::<Vec<_>>())
}

#[test]
fn text_messages_carry_timer_reply_bot_mute_and_the_entities_each_layer_supports() {
    let rich = |via: Value| {
        with(
            with(message(12, "rich"), "grouping", json!(55)),
            "attributes",
            json!([
                ["autoremove", 60],
                ["reply", 0],
                via,
                ["muted", true],
                ["entities", entity_specs()]
            ]),
        )
    };
    let layers = [46, 73, 101, 144];
    let inputs: Vec<_> = layers
        .iter()
        .map(|layer| {
            let via = if *layer < 101 {
                json!(["viaBot", "named", null])
            } else {
                json!(["viaBot", null, 88])
            };
            input(
                chat(*layer),
                json!([message(11, "root"), rich(via)]),
                json!([send(0, *layer), send(1, *layer)]),
                vec![sent_at(2000), sent_at(2001)],
            )
        })
        .collect();
    for (output, layer) in run(&inputs).iter().zip(layers) {
        let mut second = body(12, "rich");
        second.ttl = 60;
        second.reply = Some(11);
        second.flags = (1 << 3) | (1 << 5) | (1 << 11);
        second.via = Some(if layer < 101 { "named" } else { "helper_bot" });
        if layer > 46 {
            second.flags |= 1 << 7;
            second.entities = Some(entities(layer));
        }
        assert_eq!(
            output,
            &json!({"completed":true,"thumbnailSources":[],"stickers":[],
                "sent":[
                    packet(TEXT, 0, 11, layered(layer, 0, body(11, "root").bytes(layer)), vec![]),
                    packet(TEXT, 1, 12, layered(layer, 1, second.bytes(layer)), vec![])],
                "log":[[0,false,true,"message"],[1,false,true,"message"]],
                "messages":[
                    [1,11,[],2000,"root",[],[],1000,""],
                    [2,12,[],2001,"rich",[],[60],1000,""]]}),
            "layer {layer}"
        );
    }
}

#[test]
fn a_basic_layer_chat_sends_only_the_text_and_replies_without_gids_are_dropped() {
    let target = json!({"gid":null,"time":900,"text":"legacy","attributes":[],"media":null,
        "grouping":null,"forward":false,"stored":false});
    let rich = with(
        message(21, "plain"),
        "attributes",
        json!([
            ["reply", 0],
            ["viaBot", null, 77],
            ["muted", false],
            ["entities", [[0, 1, "bold"]]]
        ]),
    );
    let inputs = [
        input(basic(), json!([rich]), json!([send(0, 8)]), vec![]),
        input(
            chat(144),
            json!([target, rich]),
            json!([send(1, 144)]),
            vec![sent_at(5)],
        ),
    ];
    let mut inputs = inputs.to_vec();
    inputs[0]["messages"] = json!([
        message(20, "root"),
        with(message(21, "plain"), "attributes", json!([["reply", 0]]))
    ]);
    inputs[0]["ops"] = json!([send(1, 8)]);
    inputs[0]["replies"] = json!([sent_at(5)]);
    let outputs = run(&inputs);
    assert_eq!(
        outputs[0]["sent"],
        json!([packet(
            TEXT,
            0,
            21,
            layer8(21, "plain", words(&[0x089f_5c4a])),
            vec![]
        )])
    );
    assert_eq!(outputs[0]["log"], json!([]));
    let mut expected = body(21, "plain");
    expected.flags = 1 << 7;
    expected.entities = Some(vec![entity(0xbd61_0bc9, 0)]);
    assert_eq!(
        outputs[1]["sent"],
        json!([packet(
            TEXT,
            0,
            21,
            layered(144, 0, expected.bytes(144)),
            vec![]
        )])
    );
}

fn image(id: i64) -> Value {
    json!({"kind":"image","id":id,"reps":[[10, 12], [640, 480]]})
}
fn photo(layer: i32, thumb: &[u8], dimensions: [u32; 2], size: u32) -> Bytes {
    let constructor = if layer == 8 { 0x3279_8a8c } else { 0xf1fa_8d78 };
    let mut out = [
        words(&[constructor]),
        tl_bytes(thumb),
        words(&[dimensions[0], dimensions[1], 640, 480, size]),
        key_iv(),
    ]
    .concat();
    if layer > 8 {
        out.extend(text(""));
    }
    out
}

#[test]
fn uploaded_photos_use_the_largest_size_and_the_prepared_thumbnail_and_group_from_layer_73() {
    let layers = [8, 46, 73, 101, 144];
    let inputs: Vec<_> = layers
        .iter()
        .map(|layer| {
            let picture = with(
                with(message(31, "cap"), "media", image(3)),
                "grouping",
                json!(66),
            );
            let prepared = *layer != 46;
            let mut op = send(0, *layer);
            op["file"] = upload(json!(["regular", 900, 3, "md5", -5]), 2222);
            let chat = if *layer == 8 { basic() } else { chat(*layer) };
            let mut value = input(
                chat,
                json!([with(picture, "stored", json!(prepared))]),
                json!([op]),
                vec![sent_file(7, 500)],
            );
            value["thumbnail"] = json!([3, 4, "c0c1c2"]);
            value
        })
        .collect();
    let tail = [
        words(&[0x64bd_0306]),
        long(900),
        words(&[3]),
        text("md5"),
        words(&[(-5i32) as u32]),
    ]
    .concat();
    for (output, layer) in run(&inputs).iter().zip(layers) {
        let media = if layer == 46 {
            photo(layer, &[], [90, 90], 2222)
        } else {
            photo(layer, &[0xc0, 0xc1, 0xc2], [3, 4], 2222)
        };
        let plain = if layer == 8 {
            layer8(31, "cap", media)
        } else {
            let mut expected = body(31, "cap");
            expected.flags = 1 << 9;
            expected.media = Some(media);
            if layer > 46 {
                expected.flags |= 1 << 17;
                expected.group = Some(66);
            }
            layered(layer, 0, expected.bytes(layer))
        };
        let sources = if layer == 46 { json!([]) } else { json!([3]) };
        assert_eq!(output["thumbnailSources"], sources, "layer {layer}");
        assert_eq!(
            output["sent"],
            json!([packet(FILE, 0, 31, plain, tail.clone())]),
            "layer {layer}"
        );
        assert_eq!(
            output["messages"],
            json!([[
                1,
                31,
                [],
                7,
                "cap",
                [["image", 7, 3, [[10, 12, ["other"]], [640, 480, ["other"]]]]],
                [],
                1000,
                ""
            ]]),
            "layer {layer}"
        );
    }
}

#[test]
fn muted_bot_photos_keep_their_flags_and_carry_entities_from_layer_73() {
    let layers = [46, 73, 101, 144];
    let inputs: Vec<_> = layers
        .iter()
        .map(|layer| {
            let spec = with(
                with(message(32, "cap"), "media", image(3)),
                "stored",
                json!(true),
            );
            let spec = with(
                spec,
                "attributes",
                json!([
                    ["muted", true],
                    ["viaBot", "v", null],
                    ["entities", [[0, 1, "bold"]]]
                ]),
            );
            let mut op = send(0, *layer);
            op["file"] = upload(json!(["remote", 1, 2]), 2222);
            let mut value = input(
                chat(*layer),
                json!([spec]),
                json!([op]),
                vec![sent_file(7, 500)],
            );
            value["thumbnail"] = json!([3, 4, "c0"]);
            value
        })
        .collect();
    let remote = [words(&[0x5a17_b5e5]), long(1), long(2)].concat();
    for (output, layer) in run(&inputs).iter().zip(layers) {
        let mut expected = body(32, "cap");
        expected.flags = (1 << 9) | (1 << 5) | (1 << 11);
        expected.via = Some("v");
        expected.media = Some(photo(layer, &[0xc0], [3, 4], 2222));
        if layer > 46 {
            expected.flags |= 1 << 7;
            expected.entities = Some(vec![entity(0xbd61_0bc9, 0)]);
        }
        assert_eq!(
            output["sent"],
            json!([packet(
                FILE,
                1,
                32,
                layered(layer, 0, expected.bytes(layer)),
                remote.clone()
            )]),
            "layer {layer}"
        );
    }
}

#[test]
fn photos_without_an_upload_or_a_size_and_unprepared_thumbnails_degrade() {
    let empty = json!({"kind":"image","id":4,"reps":[]});
    let mut no_upload = send(0, 144);
    no_upload["file"] = Value::Null;
    let mut no_size = send(0, 144);
    no_size["file"] = upload(json!(["remote", 1, 2]), 10);
    let mut unprepared = send(0, 144);
    unprepared["file"] = upload(json!(["large", 901, 4, 6]), 10);
    let inputs = [
        input(
            chat(144),
            json!([with(message(1, "a"), "media", image(5))]),
            json!([no_upload]),
            vec![sent_at(1)],
        ),
        input(
            chat(144),
            json!([with(message(2, "b"), "media", empty)]),
            json!([no_size]),
            vec![sent_at(1)],
        ),
        input(
            chat(144),
            json!([with(
                with(message(3, "c"), "media", image(6)),
                "stored",
                json!(true)
            )]),
            json!([unprepared]),
            vec![sent_file(1, 3)],
        ),
    ];
    let outputs = run(&inputs);
    let plain = |id: i64, value: &str| layered(144, 0, body(id, value).bytes(144));
    assert_eq!(
        outputs[0]["sent"],
        json!([packet(TEXT, 0, 1, plain(1, "a"), vec![])])
    );
    let remote = [words(&[0x5a17_b5e5]), long(1), long(2)].concat();
    assert_eq!(
        outputs[1]["sent"],
        json!([packet(FILE, 0, 2, plain(2, "b"), remote)])
    );
    let mut expected = body(3, "c");
    expected.flags = 1 << 9;
    expected.media = Some(photo(144, &[], [90, 90], 10));
    let large = [words(&[0x2dc1_73c8]), long(901), words(&[4, 6])].concat();
    assert_eq!(
        outputs[2]["sent"],
        json!([packet(
            FILE,
            0,
            3,
            layered(144, 0, expected.bytes(144)),
            large
        )])
    );
    assert_eq!(outputs[2]["thumbnailSources"], json!([3]));
}

#[test]
fn a_vanished_message_or_one_without_a_gid_becomes_a_deletion_of_a_random_id() {
    let without_gid = json!({"gid":null,"time":1000,"text":"g","attributes":[],"media":null,
        "grouping":null,"forward":false,"stored":false});
    let inputs = [
        input(
            chat(144),
            json!([]),
            json!([send(-1, 144)]),
            vec![sent_at(1)],
        ),
        input(
            chat(144),
            json!([without_gid]),
            json!([send(0, 144)]),
            vec![sent_at(1)],
        ),
        input(basic(), json!([]), json!([send(-1, 46)]), vec![sent_at(1)]),
    ];
    for (index, output) in run(&inputs).iter().enumerate() {
        let sent = &output["sent"];
        assert_eq!(sent.as_array().unwrap().len(), 1);
        assert_eq!(sent[0]["method"], SERVICE);
        let random = &sent[0]["head"].as_str().unwrap()[40..];
        let plain = sent[0]["plain"].as_str().unwrap();
        assert_eq!(plain.matches(random).count(), 1);
        let (prefix, length) = if index == 2 {
            (
                hex(&words(&[0xaa48_327d])) + random + &hex(&tl_bytes(&[0; 15])),
                0,
            )
        } else {
            (layered(144, 0, words(&[0x7316_4160])) + random, 0)
        };
        let prefix = prefix + &hex(&words(&[0x6561_4304, VECTOR, 1]));
        assert_eq!(&plain[..prefix.len() + length], prefix);
        assert_eq!(plain.len(), prefix.len() + 16);
        assert_eq!(output["messages"], json!([]));
        let log = if index == 2 {
            json!([])
        } else {
            json!([[0, false, true, "delete"]])
        };
        assert_eq!(output["log"], log);
    }
}

#[test]
fn a_chat_without_state_leaves_message_and_standalone_operations_queued() {
    let chat = with(chat(144), "noState", json!(true));
    let standalone = json!({"layer":144,"delivered":false,"standalone":{"gid":5,"text":"s","attributes":[],"media":null,"file":null,"stored":false}});
    let inputs = [
        input(
            chat.clone(),
            json!([message(1, "m")]),
            json!([send(0, 144)]),
            vec![],
        ),
        input(chat, json!([]), json!([standalone]), vec![]),
    ];
    let outputs = run(&inputs);
    for (output, name) in outputs.iter().zip(["message", "standalone"]) {
        assert_eq!(output["completed"], false);
        assert_eq!(output["sent"], json!([]));
        assert_eq!(output["log"], json!([[0, true, false, name]]));
    }
}
