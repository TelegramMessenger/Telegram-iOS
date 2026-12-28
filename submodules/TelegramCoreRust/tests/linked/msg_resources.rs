use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_resources";

fn res(kind: &str, id: i64) -> Value {
    json!([kind, id])
}
fn rep(kind: &str, id: i64, side: i32) -> Value {
    json!([[kind, id], side, side])
}
fn case(from: Value, to: Value, seed: &[Value], check: &[Value]) -> Value {
    json!({"from":from,"to":to,"seed":seed,"check":check})
}
fn file(res: Value, extra: Value) -> Value {
    let mut spec = json!({"res":res});
    spec.as_object_mut()
        .unwrap()
        .extend(extra.as_object().unwrap().clone());
    json!({"file":spec})
}

fn image_cases() -> Vec<Value> {
    let image = |reps: Value| json!({"image":{"reps":reps}});
    let seeds = [res("local", 1), res("local", 2)];
    let checks = [
        res("local", 1),
        res("local", 2),
        res("cloud", 11),
        res("cloud", 12),
    ];
    let to = |side: i32| image(json!([rep("cloud", 11, side), rep("cloud", 12, 900)]));
    let from = image(json!([rep("local", 2, 800), rep("local", 1, 100)]));
    vec![
        case(from.clone(), to(103), &seeds, &checks),
        case(from.clone(), to(104), &seeds, &checks),
        case(from.clone(), to(97), &seeds, &checks),
        case(from, to(96), &seeds, &checks),
        case(
            image(json!([rep("peerPhoto", 3, 800)])),
            image(json!([rep("cloud", 13, 800)])),
            &[res("peerPhoto", 3)],
            &[res("peerPhoto", 3), res("cloud", 13)],
        ),
        case(
            image(json!([rep("cloud", 4, 800)])),
            image(json!([rep("cloud", 14, 800)])),
            &[res("cloud", 4)],
            &[res("cloud", 4), res("cloud", 14)],
        ),
        case(
            image(json!([rep("secret", 5, 800)])),
            image(json!([rep("cloud", 15, 800)])),
            &[res("secret", 5)],
            &[res("secret", 5), res("cloud", 15)],
        ),
        case(
            json!({"image":{"reps":[],"video":{"res":["local",6],"size":1,"mime":"v/a"}}}),
            json!({"image":{"reps":[],"video":{"res":["cloud",16],"size":2,"mime":"v/a"}}}),
            &[res("local", 6)],
            &[res("local", 6), res("cloud", 16)],
        ),
        case(
            image(json!([])),
            file(res("cloud", 17), json!({})),
            &[res("local", 7)],
            &[res("local", 7), res("cloud", 17)],
        ),
    ]
}

fn file_cases() -> Vec<Value> {
    let from = |extra: Value| file(res("local", 1), extra);
    let to = |extra: Value| file(res("cloud", 11), extra);
    let seeds = [res("local", 1), res("local", 2), res("local", 3)];
    let checks = [res("cloud", 11), res("cloud", 12), res("cloud", 13)];
    let previews =
        |id: i64, kind: &str| json!({"previews":[[[kind,id],90,90]],"thumbs":[[kind,id + 1]]});
    let mut cases = vec![
        case(
            from(previews(2, "local")),
            to(previews(12, "cloud")),
            &seeds,
            &checks,
        ),
        case(
            from(json!({"size":1,"mime":"a/b"})),
            to(json!({"size":2,"mime":"a/b"})),
            &seeds,
            &checks,
        ),
        case(
            from(json!({"size":1,"mime":"a/b"})),
            to(json!({"size":2,"mime":"c/d"})),
            &seeds,
            &checks,
        ),
        case(
            from(json!({"thumbs":[["local",2]]})),
            to(json!({"thumbs":[["local",2]]})),
            &seeds,
            &[res("local", 2), res("cloud", 11)],
        ),
    ];
    let mut skipped = cases[0].clone();
    skipped["skipPreviews"] = json!(true);
    cases.push(skipped);
    let mut framed = case(
        from(json!({})),
        to(json!({})),
        &[res("local", 1)],
        &[res("cloud", 11)],
    );
    framed["frames"] = json!([res("local", 1)]);
    cases.push(framed);
    cases
}

fn paid_cases() -> Vec<Value> {
    let item = |kind: &str, id: i64| json!({"file":{"res":[kind,id]}});
    vec![case(
        json!({"paid":[item("local", 1), "preview", item("local", 3)]}),
        json!({"paid":[item("cloud", 11), item("cloud", 12), "preview"]}),
        &[res("local", 1), res("local", 2), res("local", 3)],
        &[res("cloud", 11), res("cloud", 12), res("local", 3)],
    )]
}

fn rich_cases() -> Vec<Value> {
    let media = |kind: &str, block: &str, id: i64| {
        if block == "image" {
            json!([block, {"image":{"reps":[[[kind,id],800,800]]}}])
        } else {
            json!([block, {"file":{"res":[kind,id]}}])
        }
    };
    let tree = |kind: &str, base: i64| {
        let m = |block: &str, offset: i64| media(kind, block, base + offset);
        json!([
            m("image", 1),
            m("video", 2),
            m("audio", 3),
            m("document", 4),
            ["collage", [m("image", 5)]],
            ["slideshow", [m("video", 6)]],
            ["details", [m("image", 7)]],
            ["cover", m("image", 8)],
            ["postEmbed", [m("image", 9)]],
            ["quote", [m("image", 10)]],
            ["list", ["text", "unknown", [m("image", 11)]]],
            ["divider"]
        ])
    };
    let seeds: Vec<Value> = (1..=11).map(|x| res("local", x)).collect();
    let checks: Vec<Value> = (101..=111).map(|x| res("cloud", x)).collect();
    let mut cases = vec![
        json!({"richFrom":tree("local", 0),"richTo":tree("cloud", 100),"seed":seeds,"check":checks}),
    ];
    let one = |from: Value, to: Value| json!({"richFrom":from,"richTo":to,"seed":[["local",1],["local",2]],"check":[["cloud",101],["cloud",102]]});
    let inner = |kind: &str, id: i64| media(kind, "image", id);
    cases.push(one(
        json!([inner("local", 1), inner("local", 2)]),
        json!([inner("cloud", 101)]),
    ));
    for block in [
        "image",
        "video",
        "audio",
        "document",
        "collage",
        "slideshow",
        "details",
        "cover",
        "postEmbed",
        "quote",
        "list",
    ] {
        let wrapped = match block {
            "image" | "video" | "audio" | "document" => media("local", block, 1),
            "cover" => json!([block, inner("local", 1)]),
            "list" => json!([block, [[inner("local", 1)]]]),
            _ => json!([block, [inner("local", 1)]]),
        };
        cases.push(one(
            json!([wrapped, inner("local", 2)]),
            json!([["divider"], inner("cloud", 102)]),
        ));
    }
    cases.push(one(
        json!([["list", [[inner("local", 1)]]]]),
        json!([["list", [[inner("cloud", 101)], "text"]]]),
    ));
    cases.push(one(
        json!([["list", [[inner("local", 1)], [inner("local", 2)]]]]),
        json!([["list", ["text", [inner("cloud", 102)]]]]),
    ));
    cases.push(one(
        json!([["list", ["text", [inner("local", 2)]]]]),
        json!([["list", [[inner("cloud", 101)], [inner("cloud", 102)]]]]),
    ));
    cases
}

fn observe(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    assert_eq!(inputs.len(), expected.len());
    let actual = crate::common::batch(SUITE, &inputs);
    assert_eq!(actual.len(), inputs.len());
    for (index, (actual, expected)) in actual.into_iter().zip(expected).enumerate() {
        assert_eq!(actual, expected, "case {index} {}", inputs[index]);
    }
}

#[test]
fn image_resources_move_to_the_sent_representations() {
    observe(
        image_cases(),
        vec![
            json!(["-", "-", "local 1", "local 2"]),
            json!(["local 1", "-", "-", "local 2"]),
            json!(["-", "-", "local 1", "local 2"]),
            json!(["local 1", "-", "-", "local 2"]),
            json!(["-", "peerPhoto 3"]),
            json!(["cloud 4", "cloud 4"]),
            json!(["secret 5", "secret 5"]),
            json!(["-", "local 6"]),
            json!(["local 7", "-"]),
        ],
    );
}

#[test]
fn file_previews_thumbnails_and_first_frames_follow_the_upload() {
    observe(
        file_cases(),
        vec![
            json!(["local 1", "local 2", "local 3"]),
            json!(["local 1", "-", "-"]),
            json!(["-", "-", "-"]),
            json!(["local 2", "local 1"]),
            json!(["local 1", "-", "-"]),
            json!(["local 1", "frame 1"]),
        ],
    );
}

#[test]
fn paid_media_pairs_only_full_items() {
    observe(paid_cases(), vec![json!(["local 1", "-", "local 3"])]);
}

#[test]
fn rich_page_media_follows_blocks_of_the_same_kind() {
    observe(
        rich_cases(),
        vec![
            json!([
                "local 1", "local 2", "local 3", "local 4", "local 5", "local 6", "local 7",
                "local 8", "local 9", "local 10", "local 11"
            ]),
            json!(["-", "-"]),
            json!(["-", "local 2"]),
            json!(["-", "local 2"]),
            json!(["-", "local 2"]),
            json!(["-", "local 2"]),
            json!(["-", "local 2"]),
            json!(["-", "local 2"]),
            json!(["-", "local 2"]),
            json!(["-", "local 2"]),
            json!(["-", "local 2"]),
            json!(["-", "local 2"]),
            json!(["-", "local 2"]),
            json!(["-", "-"]),
            json!(["-", "-"]),
            json!(["-", "local 2"]),
        ],
    );
}
