#[path = "secret_out_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::*;

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    run_suite("linked-secret_out_documents", inputs)
}
fn double(value: f64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn document(id: i64, attributes: Value) -> Value {
    json!({"kind":"file","id":id,"mime":"app/x","size":321,"cloud":false,"thumb":null,"attributes":attributes})
}
fn every_attribute() -> Value {
    json!([
        ["name", "n.bin"],
        ["animated"],
        ["sticker", "s", ["name", "short"]],
        ["sticker", "i", ["id", 8]],
        ["sticker", "m", ["id", 9]],
        ["sticker", "o", ["other"]],
        ["sticker", "z", null],
        ["imageSize", 20, 30],
        ["video", 5.75, 40, 50, true],
        ["video", 6.0, 41, 51, false],
        ["audio", false, 8, null, null, null],
        ["audio", true, 7, "T", "P", "aabb"],
        ["linked"],
        ["large"],
        ["validated"],
        ["noPremium"],
        ["customEmoji"]
    ])
}
fn sticker(alt: &str, set: Option<&str>) -> Bytes {
    let set = match set {
        Some(name) => [words(&[0x861c_c8a0]), text(name)].concat(),
        None => words(&[0xffb6_2b95]),
    };
    [words(&[0x3a55_6302]), text(alt), set].concat()
}
fn attributes(layer: i32) -> Vec<Bytes> {
    let video = |round: u32, duration: u32, w: u32, h: u32| {
        if layer == 46 {
            words(&[0x5910_cccb, duration, w, h])
        } else {
            words(&[0x0ef0_2ce6, round, duration, w, h])
        }
    };
    vec![
        [words(&[0x1559_0068]), text("n.bin")].concat(),
        words(&[0x11b5_8939]),
        sticker("s", Some("short")),
        sticker("i", Some("cached_pack")),
        sticker("m", None),
        sticker("o", None),
        sticker("z", None),
        words(&[0x6c37_c15c, 20, 30]),
        video(1, 5, 40, 50),
        video(0, 6, 41, 51),
        words(&[0x9852_f9c6, 0, 8]),
        [
            words(&[0x9852_f9c6, 1024 | 1 | 2 | 4, 7]),
            text("T"),
            text("P"),
            tl_bytes(&[0xaa, 0xbb]),
        ]
        .concat(),
    ]
}
fn uploaded_document(
    layer: i32,
    mime: &str,
    thumb: &[u8],
    dimensions: [u32; 2],
    size: i64,
    list: &[Bytes],
) -> Bytes {
    let constructor = if layer >= 144 {
        0x6abd_9782
    } else {
        0x7afe_8ae2
    };
    let mut out = [
        words(&[constructor]),
        tl_bytes(thumb),
        words(&[dimensions[0], dimensions[1]]),
        text(mime),
    ]
    .concat();
    if layer >= 144 {
        out.extend(long(size));
    } else {
        out.extend(words(&[size as u32]));
    }
    out.extend(key_iv());
    out.extend(vector(list));
    out.extend(text(""));
    out
}

#[test]
fn uploaded_documents_translate_every_attribute_and_replace_media_with_the_server_file() {
    let layers = [46, 73, 101, 144];
    let inputs: Vec<_> = layers
        .iter()
        .map(|layer| {
            let mut file = document(41, every_attribute());
            file["thumb"] = json!([32, 24, false]);
            let mut op = send(0, *layer);
            op["file"] = upload(json!(["large", 7, 8, 9]), 5000);
            let spec = with(
                with(
                    with(message(41, "doc"), "media", file),
                    "grouping",
                    json!(77),
                ),
                "stored",
                json!(true),
            );
            let spec = with(
                spec,
                "attributes",
                json!([["muted", true], ["viaBot", "v", null], ["entities", []]]),
            );
            let mut value = input(
                chat(*layer),
                json!([spec]),
                json!([op]),
                vec![sent_file(70, 600)],
            );
            value["thumbnail"] = json!([6, 5, "0d0e"]);
            value["pack"] = json!([8, "cached_pack"]);
            value
        })
        .collect();
    let tail = [words(&[0x2dc1_73c8]), long(7), words(&[8, 9])].concat();
    for (output, layer) in run(&inputs).iter().zip(layers) {
        let mut expected = body(41, "doc");
        expected.flags = (1 << 9) | (1 << 5) | (1 << 11);
        expected.via = Some("v");
        expected.media = Some(uploaded_document(
            layer,
            "app/x",
            &[0x0d, 0x0e],
            [6, 5],
            5000,
            &attributes(layer),
        ));
        if layer > 46 {
            expected.flags |= (1 << 7) | (1 << 17);
            expected.entities = Some(vec![]);
            expected.group = Some(77);
        }
        assert_eq!(
            output["sent"],
            json!([packet(
                FILE,
                1,
                41,
                layered(layer, 0, expected.bytes(layer)),
                tail.clone()
            )]),
            "layer {layer}"
        );
        assert_eq!(
            output["messages"],
            json!([[
                1,
                41,
                [],
                70,
                "doc",
                [[
                    "file",
                    10,
                    600,
                    ["secret", 600, 601, 4096, 5000, 4, 161, 178],
                    "app/x",
                    1,
                    321,
                    17
                ]],
                [],
                1000,
                ""
            ]]),
            "layer {layer}"
        );
    }
}

#[test]
fn layer_eight_documents_and_layer_forty_six_voice_notes_have_their_own_shapes() {
    let mut unnamed = send(0, 8);
    unnamed["file"] = upload(json!(["remote", 1, 2]), 60);
    let mut named = send(0, 8);
    named["file"] = upload(json!(["remote", 1, 2]), 60);
    let mut voice = send(0, 46);
    voice["file"] = upload(json!(["remote", 1, 2]), 60);
    let music = json!([
        ["audio", false, 8, null, null, null],
        ["audio", true, 9, null, null, null]
    ]);
    let inputs = [
        input(
            basic(),
            json!([with(message(1, "a"), "media", document(1, json!([])))]),
            json!([unnamed]),
            vec![sent_at(1)],
        ),
        input(
            basic(),
            json!([with(
                message(2, "b"),
                "media",
                document(2, json!([["name", "f.txt"]]))
            )]),
            json!([named]),
            vec![sent_at(1)],
        ),
        input(
            chat(46),
            json!([with(
                message(3, "c"),
                "media",
                document(3, json!([["audio", true, 12, null, null, null]]))
            )]),
            json!([voice.clone()]),
            vec![sent_at(1)],
        ),
        input(
            chat(46),
            json!([with(message(4, "d"), "media", document(4, music))]),
            json!([voice]),
            vec![sent_at(1)],
        ),
        input(
            basic(),
            json!([with(message(5, "e"), "media", document(5, json!([])))]),
            json!([send(0, 8)]),
            vec![sent_at(1)],
        ),
    ];
    let outputs = run(&inputs);
    let layer8_document = |name: &str| {
        [
            words(&[0xb095_434b]),
            tl_bytes(&[]),
            words(&[0, 0]),
            text(name),
            text("app/x"),
            words(&[60]),
            key_iv(),
        ]
        .concat()
    };
    assert_eq!(
        outputs[0]["sent"][0]["plain"],
        json!(layer8(1, "a", layer8_document("file")))
    );
    assert_eq!(
        outputs[1]["sent"][0]["plain"],
        json!(layer8(2, "b", layer8_document("f.txt")))
    );
    let mut expected = body(3, "c");
    expected.flags = 1 << 9;
    expected.media = Some(
        [
            words(&[0x57e0_a9cb, 12]),
            text("app/x"),
            words(&[60]),
            key_iv(),
        ]
        .concat(),
    );
    assert_eq!(
        outputs[2]["sent"][0]["plain"],
        json!(layered(46, 0, expected.bytes(46)))
    );
    let mut expected = body(4, "d");
    expected.flags = 1 << 9;
    let list = [words(&[0x9852_f9c6, 0, 8]), words(&[0x9852_f9c6, 1024, 9])];
    expected.media = Some(uploaded_document(46, "app/x", &[], [0, 0], 60, &list));
    assert_eq!(
        outputs[3]["sent"][0]["plain"],
        json!(layered(46, 0, expected.bytes(46)))
    );
    assert_eq!(
        outputs[4]["sent"][0]["plain"],
        json!(layer8(5, "e", words(&[0x089f_5c4a])))
    );
}

#[test]
fn cloud_documents_without_an_upload_are_referenced_externally_with_their_cloud_thumbnail() {
    let cloud = |id: i64, thumb: Value| {
        let mut file = document(id, json!([["name", "x"]]));
        file["cloud"] = json!(true);
        file["thumb"] = thumb;
        file
    };
    let layers = [46, 73, 101, 144];
    let thumbs = [json!([80, 60, true]), json!([80, 60, false]), Value::Null];
    let cases: Vec<_> = layers
        .iter()
        .flat_map(|layer| thumbs.iter().map(move |thumb| (*layer, thumb)))
        .collect();
    let inputs: Vec<_> = cases
        .iter()
        .map(|(layer, thumb)| {
            let spec = with(
                with(message(51, "ext"), "media", cloud(51, (*thumb).clone())),
                "grouping",
                json!(5),
            );
            let spec = with(
                spec,
                "attributes",
                json!([["muted", true], ["viaBot", "v", null], ["entities", []]]),
            );
            input(
                chat(*layer),
                json!([spec]),
                json!([send(0, *layer)]),
                vec![sent_at(1)],
            )
        })
        .collect();
    let location = [
        words(&[0x53d6_9076, 4]),
        long(8_000_000_001),
        words(&[12]),
        long(-13),
    ]
    .concat();
    let present = [
        words(&[0x77bf_b61b]),
        text("s"),
        location,
        words(&[80, 60, 345]),
    ]
    .concat();
    let absent = [words(&[0x0e17_e23c]), text("s")].concat();
    for (output, (layer, thumb)) in run(&inputs).iter().zip(cases) {
        let thumb = if *thumb == thumbs[0] {
            present.clone()
        } else {
            absent.clone()
        };
        let mut expected = body(51, "ext");
        expected.flags = (1 << 9) | (1 << 5) | (1 << 11);
        expected.via = Some("v");
        expected.media = Some(
            [
                words(&[0xfa95_b0dd]),
                long(51),
                long(52),
                words(&[0]),
                text("app/x"),
                words(&[321]),
                thumb,
                words(&[5]),
                vector(&[[words(&[0x1559_0068]), text("x")].concat()]),
            ]
            .concat(),
        );
        if layer > 46 {
            expected.flags |= (1 << 7) | (1 << 17);
            expected.entities = Some(vec![]);
            expected.group = Some(5);
        }
        assert_eq!(
            output["sent"],
            json!([packet(
                TEXT,
                1,
                51,
                layered(layer, 0, expected.bytes(layer)),
                vec![]
            )]),
            "layer {layer}"
        );
    }
}

#[test]
fn documents_that_cannot_be_referenced_are_sent_as_bare_text() {
    let mut local = document(61, json!([]));
    local["cloud"] = json!(false);
    let mut unsized_cloud = document(62, json!([]));
    unsized_cloud["cloud"] = json!(true);
    unsized_cloud["size"] = Value::Null;
    let layers = [46, 73, 101, 144];
    let inputs: Vec<_> = layers
        .iter()
        .map(|layer| {
            input(
                chat(*layer),
                json!([
                    with(message(61, "l"), "media", local.clone()),
                    with(message(62, "u"), "media", unsized_cloud.clone())
                ]),
                json!([send(0, *layer), send(1, *layer)]),
                vec![sent_at(1), sent_at(2)],
            )
        })
        .collect();
    for (output, layer) in run(&inputs).iter().zip(layers) {
        assert_eq!(
            output["sent"][0]["plain"],
            json!(layered(layer, 0, body(61, "l").bytes(layer))),
            "layer {layer}"
        );
        assert_eq!(
            output["sent"][1]["plain"],
            json!(layered(layer, 1, body(62, "u").bytes(layer))),
            "layer {layer}"
        );
    }
}

fn places() -> Vec<(Value, Bytes)> {
    let contact = json!({"kind":"contact","phone":"+1","first":"Ann","last":"Lee"});
    let venue = json!({"kind":"map","lat":1.5,"long":-2.25,"venue":["T", "A", "P", "I"]});
    let bare = json!({"kind":"map","lat":1.5,"long":-2.25,"venue":["T", null, null, null]});
    let point = json!({"kind":"map","lat":3.5,"long":4.5,"venue":null});
    let page = json!({"kind":"webpage","id":9,"loaded":true,"url":"https://e.x/"});
    let venue_bytes = |strings: [&str; 4]| {
        let mut out = [words(&[0x8a0d_f56f]), double(1.5), double(-2.25)].concat();
        for value in strings {
            out.extend(text(value));
        }
        out
    };
    vec![
        (
            contact,
            [
                words(&[0x588a_0a97]),
                text("+1"),
                text("Ann"),
                text("Lee"),
                words(&[0]),
            ]
            .concat(),
        ),
        (venue, venue_bytes(["T", "A", "P", "I"])),
        (bare, venue_bytes(["T", "", "", ""])),
        (
            point,
            [words(&[0x3548_0a59]), double(3.5), double(4.5)].concat(),
        ),
        (page, [words(&[0xe505_11d8]), text("https://e.x/")].concat()),
    ]
}

#[test]
fn contacts_venues_points_and_loaded_links_encode_for_every_sequenced_layer() {
    let layers = [46, 73, 101, 144];
    let inputs: Vec<_> = layers
        .iter()
        .flat_map(|layer| {
            places().into_iter().map(move |(media, _)| {
                let spec = with(with(message(71, "p"), "media", media), "grouping", json!(3));
                let spec = with(
                    spec,
                    "attributes",
                    json!([["muted", true], ["viaBot", "v", null], ["entities", []]]),
                );
                input(
                    chat(*layer),
                    json!([spec]),
                    json!([send(0, *layer)]),
                    vec![sent_at(1)],
                )
            })
        })
        .collect();
    let outputs = run(&inputs);
    for (layer, chunk) in layers.iter().zip(outputs.chunks(5)) {
        for (output, (_, media)) in chunk.iter().zip(places()) {
            let mut expected = body(71, "p");
            expected.flags = (1 << 9) | (1 << 5) | (1 << 11);
            expected.via = Some("v");
            expected.media = Some(media);
            if *layer > 46 {
                expected.flags |= 1 << 7;
                expected.entities = Some(vec![]);
            }
            assert_eq!(
                output["sent"][0]["plain"],
                json!(layered(*layer, 0, expected.bytes(*layer))),
                "layer {layer}"
            );
        }
    }
}

#[test]
fn basic_layer_places_and_unready_links_fall_back_to_empty_media() {
    let mut inputs: Vec<_> = places()
        .into_iter()
        .map(|(media, _)| {
            input(
                basic(),
                json!([with(message(72, "q"), "media", media)]),
                json!([send(0, 8)]),
                vec![sent_at(1)],
            )
        })
        .collect();
    for media in [
        json!({"kind":"webpage","id":9,"loaded":false,"url":"https://e.x/"}),
        json!({"kind":"webpage","id":9,"loaded":true,"url":""}),
    ] {
        inputs.push(input(
            chat(144),
            json!([with(message(73, "w"), "media", media)]),
            json!([send(0, 144)]),
            vec![sent_at(1)],
        ));
    }
    let outputs = run(&inputs);
    for output in &outputs[..5] {
        assert_eq!(
            output["sent"][0]["plain"],
            json!(layer8(72, "q", words(&[0x089f_5c4a])))
        );
    }
    for output in &outputs[5..] {
        assert_eq!(
            output["sent"][0]["plain"],
            json!(layered(144, 0, body(73, "w").bytes(144)))
        );
    }
}

#[test]
fn a_sent_sticker_is_remembered_and_rejections_fail_the_message_and_drop_the_operation() {
    let mut file = document(81, json!([["sticker", "s", null]]));
    file["cloud"] = json!(true);
    let spec = with(
        with(message(81, "s"), "media", file),
        "forward",
        json!(true),
    );
    let inputs = [
        input(
            chat(144),
            json!([spec.clone()]),
            json!([send(0, 144)]),
            vec![sent_at(10)],
        ),
        input(
            chat(144),
            json!([spec.clone()]),
            json!([send(0, 144)]),
            vec![json!({"error":"ENCRYPTION_DECLINED"})],
        ),
        input(
            chat(144),
            json!([spec]),
            json!([send(0, 144)]),
            vec![json!({"error":"MSG_WAIT_FAILED"})],
        ),
    ];
    let outputs = run(&inputs);
    let media = json!([["file", 5, 81, ["other"], "app/x", 0, 321, 1]]);
    assert_eq!(outputs[0]["stickers"], json!([81]));
    assert_eq!(
        outputs[0]["messages"],
        json!([[1, 81, [], 10, "s", media, [], 1000, "sig"]])
    );
    assert_eq!(outputs[0]["log"], json!([[0, false, true, "message"]]));
    for output in &outputs[1..] {
        assert_eq!(output["stickers"], json!([81]));
        assert_eq!(
            output["messages"],
            json!([[1, 81, ["failed"], 1000, "s", media, [], 1000, "sig"]])
        );
        assert_eq!(output["log"], json!([]));
    }
}

#[test]
fn a_delivered_message_is_replayed_as_a_service_call_without_its_file() {
    let mut op = send(0, 144);
    op["file"] = upload(json!(["remote", 1, 2]), 5);
    op["delivered"] = json!(true);
    let inputs = [input(
        chat(144),
        json!([with(message(91, "r"), "media", document(91, json!([])))]),
        json!([op]),
        vec![sent_at(3)],
    )];
    let mut output = run(&inputs).remove(0);
    let actual = output["sent"][0]["head"].as_str().unwrap().to_string();
    let expected_head = head(SERVICE, 0, 91);
    assert_eq!(&actual[..40], &expected_head[..40]);
    assert_ne!(actual, expected_head);
    output["sent"][0]["head"] = json!(expected_head);
    let mut expected = body(91, "r");
    expected.flags = 1 << 9;
    expected.media = Some(uploaded_document(144, "app/x", &[], [0, 0], 5, &[]));
    assert_eq!(
        output["sent"],
        json!([packet(
            SERVICE,
            0,
            91,
            layered(144, 0, expected.bytes(144)),
            vec![]
        )])
    );
    assert_eq!(
        output["messages"],
        json!([[
            1,
            91,
            [],
            3,
            "r",
            [["file", 5, 91, ["other"], "app/x", 0, 321, 0]],
            [],
            1000,
            ""
        ]])
    );
}
