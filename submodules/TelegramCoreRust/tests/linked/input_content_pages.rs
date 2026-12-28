use crate::common::batch;
use serde_json::{json, Value};

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let results = batch("linked-input_content_pages", &inputs);
    for ((input, expected), actual) in inputs.iter().zip(expected).zip(results) {
        assert_eq!(actual, expected, "input {input}");
    }
}

fn p(runs: Value) -> Value {
    json!({ "p": runs })
}

fn item(kind: u32, media: Value, width: u32, height: u32, spoiler: bool) -> Value {
    json!({"kind":kind,"media":media,"size":[width,height],"spoiler":spoiler})
}

fn media(items: Value, mode: &str, caption: Value) -> Value {
    json!({"media":items,"width":null,"align":1,"mode":mode,"caption":caption})
}

fn single(kind: u32, value: Value, width: u32, height: u32, caption: Value) -> Value {
    media(
        json!([item(kind, value, width, height, false)]),
        "mosaic",
        caption,
    )
}

fn cell(runs: Value, h: u32, v: u32, header: bool, col: u32, row: u32) -> Value {
    json!({"runs":runs,"bg":null,"h":h,"v":v,"header":header,"col":col,"row":row})
}

fn table(columns: Value, rows: Value, compact: bool, bordered: bool) -> Value {
    json!({"table":{"columns":columns,"rows":rows,"compact":compact,"bordered":bordered}})
}

fn row(cells: Value, header: bool) -> Value {
    json!({"height":null,"cells":cells,"header":header})
}

fn button(label: Value, action: Value, color: Value, link: bool) -> Value {
    json!({"label":label,"action":action,"color":color,"link":link})
}

fn image(id: u32, caption: Value, spoiler: bool) -> Value {
    json!(["image", ["image", id], caption, spoiler, null, null])
}

fn video(id: u32, caption: Value, spoiler: bool) -> Value {
    json!(["video", ["file", id], caption, spoiler, false, false])
}

fn text_item(text: Value, checked: Value) -> Value {
    json!(["text", text, checked, null])
}

#[test]
fn media_blocks_project_every_kind_into_page_blocks_and_restore_canonical_media() {
    let spoiled = media(
        json!([item(0, json!(["image", 11, 40, 30]), 40, 30, true)]),
        "mosaic",
        json!(["cap"]),
    );
    let film = single(1, json!(["video", 12, 64, 48]), 64, 48, json!([]));
    let sound = single(3, json!(["audio", 13]), 0, 0, json!(["song"]));
    let paper = single(4, json!(["document", 14]), 0, 0, json!([]));
    let place = |width: u32, height: u32| {
        single(2, json!(["map", 1.5, -2.5]), width, height, json!(["here"]))
    };
    let not_a_map = single(2, json!(["image", 15]), 0, 0, json!([]));
    let no_id = single(0, json!(["map", 0.5, 0.5]), 0, 0, json!([]));
    let album = media(
        json!([
            item(0, json!(["image", 16]), 0, 0, true),
            item(1, json!(["video", 17]), 0, 0, false),
            item(3, json!(["audio", 18]), 0, 0, false),
            item(2, json!(["map", 0.5, 0.5]), 0, 0, false)
        ]),
        "mosaic",
        json!(["album"]),
    );
    let slides = media(
        json!([
            item(0, json!(["image", 19]), 0, 0, false),
            item(1, json!(["video", 20]), 0, 0, true)
        ]),
        "slideshow",
        json!([]),
    );
    let blocks = json!([
        spoiled,
        film,
        sound,
        paper,
        place(100, 50),
        place(0, 0),
        not_a_map,
        no_id,
        album,
        slides
    ]);
    let page = json!([
        image(11, json!("cap"), true),
        video(12, json!(["empty"]), false),
        ["audio", ["file", 13], "song"],
        ["document", ["file", 14], ["empty"]],
        ["map", 1.5, -2.5, 15, [100, 50], "here"],
        ["map", 1.5, -2.5, 15, [600, 300], "here"],
        [
            "collage",
            [
                image(16, json!(["empty"]), true),
                video(17, json!(["empty"]), false)
            ],
            "album"
        ],
        [
            "slideshow",
            [
                image(19, json!(["empty"]), false),
                video(20, json!(["empty"]), true)
            ],
            ["empty"]
        ]
    ]);
    let restored_album = media(
        json!([
            item(0, json!(["image", 16]), 0, 0, true),
            item(1, json!(["video", 17]), 0, 0, false)
        ]),
        "mosaic",
        json!(["album"]),
    );
    let restored = json!([
        spoiled,
        film,
        sound,
        paper,
        place(0, 0),
        place(0, 0),
        restored_album,
        slides
    ]);
    let stored: Vec<Value> = [11, 16, 19]
        .iter()
        .map(|id| json!(["image", id]))
        .chain(
            [12, 13, 14, 17, 18, 20]
                .iter()
                .map(|id| json!(["file", id])),
        )
        .collect();
    check([
        (
            json!({"op":"forward","blocks":blocks}),
            json!({"page":page,"media":stored,"restored":restored}),
        ),
        (
            json!({"op":"single","media":["video",2,30,40]}),
            json!({"media":["video",2,30,40],"kind":1,"size":[3,4],"items":1,"width":null,"align":1,"mode":"mosaic","caption":0}),
        ),
    ]);
}

#[test]
fn text_blocks_keep_wrapper_order_captions_lists_tables_and_buttons_in_the_page() {
    let channel = 8589934597_i64;
    let runs = |restored: bool| {
        let other = if restored {
            json!("other")
        } else {
            json!({"t":"other","mention":channel})
        };
        json!([
            {"t":"all","a":["bold","italic","monospace","strikethrough","underline","spoiler"]},
            {"t":"user","mention":7},
            other,
            {"t":"link","url":"u"},
            {"t":"when","date":5},
            {"t":"e","emoji":[9,true,!restored]},
            {"t":"m","formula":"m","a":["bold"]},
            {"t":"\u{FFFC}","button":button(json!(["in"]), json!(["url","x"]), json!(0), false)}
        ])
    };
    let wrapped = json!(["spoiler", ["u", ["strike", ["fixed", ["i", ["b", "all"]]]]]]);
    let rich = json!([
        "concat",
        [
            wrapped,
            ["mention", "user", 7],
            "other",
            ["url", "link", "u"],
            ["date", "when", 5],
            ["emoji", 9, "e"],
            ["b", ["formula", "m"]],
            ["button", "in", ["url", "x"], 0, false]
        ]
    ]);
    let styled = |style: u32, text: &str| json!({"p":[text],"style":style});
    let listed = |marker: u32, text: &str, checked: Option<bool>| {
        let mut value = p(json!([text]));
        value["list"] = match checked {
            Some(flag) => json!([marker, 0, flag]),
            None => json!([marker, 0]),
        };
        value
    };
    let grid = |restored: bool| {
        let justified = if restored { 0 } else { 3 };
        table(
            if restored {
                json!([0, 0])
            } else {
                json!([4, 5])
            },
            json!([
                row(
                    json!([
                        cell(json!(["a"]), 0, 0, true, 1, 1),
                        cell(json!(["b"]), 1, 1, true, 1, 1)
                    ]),
                    true
                ),
                row(
                    json!([
                        cell(json!([]), 2, 2, false, 1, 1),
                        cell(json!(["d"]), justified, 0, false, 1, 1)
                    ]),
                    false
                )
            ]),
            true,
            false,
        )
    };
    let blocks = |restored: bool| {
        let language = if restored { json!("sw") } else { json!(" sw ") };
        let blank = if restored { json!(null) } else { json!("  ") };
        json!([
            p(runs(restored)),
            styled(1, "one"),
            styled(2, "two"),
            styled(3, "three"),
            listed(0, "a", None),
            listed(0, "b", None),
            listed(1, "c", None),
            listed(2, "d", Some(false)),
            {"code":["x"],"lang":language},
            {"code":[],"lang":blank},
            {"pull":["q"],"author":["who"]},
            {"quote":[p(json!(["in"]))],"collapsed":true,"author":["me"]},
            {"details":[p(json!(["body"]))],"title":["sum"],"expanded":false},
            grid(restored),
            {"buttons":[button(json!(["go"]), json!(["text"]), json!(2), true)],"align":1}
        ])
    };
    let page = json!([
        ["p", rich],
        ["heading", "one", 1],
        ["heading", "two", 2],
        ["heading", "three", 3],
        [
            "list",
            false,
            [
                text_item(json!("a"), json!(null)),
                text_item(json!("b"), json!(null))
            ]
        ],
        ["list", true, [text_item(json!("c"), json!(null))]],
        ["list", false, [text_item(json!("d"), json!(false))]],
        ["pre", "x", "sw"],
        ["pre", ["empty"], null],
        ["pull", "q", ["i", ["b", "who"]]],
        ["quote", [["p", "in"]], ["b", "me"], true],
        ["details", "sum", [["p", "body"]], false],
        [
            "table",
            ["empty"],
            [
                [["a", true, 0, 0, 1, 1], ["b", true, 1, 1, 1, 1]],
                [["empty", false, 2, 2, 1, 1], ["d", false, 0, 0, 1, 1]]
            ],
            false,
            false,
            true
        ],
        ["buttons", 1, [["go", ["text"], 2, true]]]
    ]);
    let cell_text = |mut value: Value| {
        value[12][2][1][0][0] = json!(["empty"]);
        value
    };
    check([(
        json!({"op":"forward","blocks":blocks(false)}),
        json!({"page":cell_text(page),"media":[],"restored":blocks(true)}),
    )]);
}

#[test]
fn received_page_shapes_flatten_nested_lists_clamp_levels_and_drop_unresolved_media() {
    let listed = |marker: u32, level: u32, text: &str, checked: Option<bool>| {
        let mut value = p(json!([text]));
        value["list"] = match checked {
            Some(flag) => json!([marker, level, flag]),
            None => json!([marker, level]),
        };
        value
    };
    let gone_image = json!(["image", ["image", 99], "", false]);
    let gone_video = json!(["video", ["file", 98], "", false]);
    let page = json!([
        [
            "list",
            true,
            [
                ["text", "a", null],
                [
                    "blocks",
                    [
                        ["p", "b1"],
                        ["p", "b2"],
                        [
                            "list",
                            false,
                            [["text", "c", true], ["blocks", [["p", "d"]], false]]
                        ],
                        ["quote", [["p", "q"]], ["empty"], null]
                    ],
                    true
                ],
                ["unknown"]
            ]
        ],
        ["heading", "low", 0],
        ["heading", "mid", 2],
        ["heading", "high", 7],
        gone_image,
        gone_video,
        ["audio", ["file", 97], ""],
        ["document", ["file", 96], ""],
        ["collage", [gone_image, gone_video, ["p", "x"]], "none"],
        ["slideshow", [], "none"],
        [
            "collage",
            [
                ["image", ["image", 1], "", true],
                ["p", "skipped"],
                ["video", ["file", 2], "", false]
            ],
            "kept"
        ],
        ["image", ["image", 1], "one", false],
        ["video", ["file", 2], "two", true],
        ["audio", ["file", 3], "three"],
        ["document", ["file", 4], "four"],
        [
            "table",
            [
                [[null, false, 0, 0, 0, 0], ["x", true, 2, 2, 3, 2]],
                [["y", false, 1, 1, 1, 1]]
            ],
            false,
            true
        ],
        ["table", [], true, false],
        ["header", "ignored"],
        ["divider"],
        [
            "p",
            [
                "concat",
                [
                    ["mention", "zero", 0],
                    ["mention", "negative", -3],
                    ["email", "mail", "a@b"],
                    ["marked", "mark"],
                    ["empty"],
                    ["b", ["empty"]],
                    ["b", ["concat", ["p", "q"]]],
                    ["button", "lbl", ["profile", 4], 1, true]
                ]
            ]
        ],
        ["p", ["empty"]],
        ["pre", "code", " raw "],
        ["pull", "t", ["b", ["i", "who"]]],
        ["formula", "z^2"],
        ["details", ["concat", ["ti", "tle"]], [["p", "in"]], true],
        ["buttons", 2, [["go", ["disabled"], null, false]]],
        ["quote", [], ["b", "auth"], true]
    ]);
    let files = json!([
        ["image", 1, 10, 20],
        ["video", 2, 30, 40],
        ["audio", 3],
        ["document", 4]
    ]);
    let styled = |style: u32, text: &str| json!({"p":[text],"style":style});
    let expected = json!([
        listed(1, 0, "a", None),
        listed(2, 0, "b1", Some(true)),
        listed(1, 0, "b2", None),
        listed(2, 1, "c", Some(true)),
        listed(2, 1, "d", Some(false)),
        {"quote":[p(json!(["q"]))],"collapsed":false,"author":[]},
        styled(1, "low"),
        styled(2, "mid"),
        styled(3, "high"),
        media(
            json!([
                item(0, json!(["image",1,10,20]), 10, 20, true),
                item(1, json!(["video",2,30,40]), 30, 40, false)
            ]),
            "mosaic",
            json!(["kept"])
        ),
        single(0, json!(["image",1,10,20]), 10, 20, json!(["one"])),
        media(
            json!([item(1, json!(["video",2,30,40]), 30, 40, true)]),
            "mosaic",
            json!(["two"])
        ),
        single(3, json!(["audio",3]), 0, 0, json!(["three"])),
        single(4, json!(["document",4]), 0, 0, json!(["four"])),
        table(
            json!([0, 0, 0, 0]),
            json!([
                row(json!([cell(json!([]), 0, 0, false, 1, 1), cell(json!(["x"]), 2, 2, true, 3, 2)]), false),
                row(json!([cell(json!(["y"]), 1, 1, false, 1, 1)]), false)
            ]),
            true,
            false
        ),
        table(json!([]), json!([]), false, true),
        p(json!([
            "zero",
            "negative",
            "mail",
            "mark",
            {"t":"","a":["bold"]},
            {"t":"pq","a":["bold"]},
            {"t":"\u{FFFC}","button":button(json!(["lbl"]), json!(["profile",4]), json!(1), true)}
        ])),
        p(json!([])),
        {"code":["code"],"lang":" raw "},
        {"pull":["t"],"author":["who"]},
        p(json!([{"t":"z^2","formula":"z^2"}])),
        {"details":[p(json!(["in"]))],"title":["ti","tle"],"expanded":true},
        {"buttons":[button(json!(["go"]), json!(["disabled"]), json!(null), false)],"align":2},
        {"quote":[],"collapsed":true,"author":["auth"]}
    ]);
    check([(json!({"op":"reverse","page":page,"media":files}), expected)]);
}

#[test]
fn inline_entity_equality_ignores_emoji_files_but_not_kind_payload_or_animation() {
    let run = |entity: Value| {
        let mut value = json!({"t":"x"});
        for (key, field) in entity.as_object().unwrap() {
            value[key] = field.clone();
        }
        json!([p(json!([value]))])
    };
    let pill =
        |label: &str| json!({"button":button(json!([label]), json!(["text"]), json!(null), false)});
    let pair = |left: Value, right: Value| json!([run(left), run(right)]);
    check([(
        json!({"op":"equal","pairs":[
            pair(json!({"url":"a"}), json!({"date":1})),
            pair(json!({"url":"a"}), json!({"url":"a"})),
            pair(json!({"url":"a"}), json!({"url":"b"})),
            pair(json!({"mention":5}), json!({"mention":5})),
            pair(json!({"mention":5}), json!({"mention":6})),
            pair(json!({"date":1}), json!({"date":1})),
            pair(json!({"date":1}), json!({"date":2})),
            pair(json!({"emoji":[1,true,false]}), json!({"emoji":[1,true,true]})),
            pair(json!({"emoji":[1,true,false]}), json!({"emoji":[1,false,false]})),
            pair(json!({"emoji":[1,true,false]}), json!({"emoji":[2,true,false]})),
            pair(pill("a"), pill("a")),
            pair(pill("a"), pill("b")),
            pair(pill("a"), json!({}))
        ]}),
        json!([
            false, true, false, true, false, true, false, true, false, false, true, false, false
        ]),
    )]);
}
