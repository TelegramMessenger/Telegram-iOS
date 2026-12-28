use crate::common::batch;
use serde_json::{json, Value};

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let results = batch("linked-input_content", &inputs);
    for ((input, expected), actual) in inputs.iter().zip(expected).zip(results) {
        assert_eq!(actual, expected, "input {input}");
    }
}

fn p(runs: Value) -> Value {
    json!({"p":runs})
}

fn code(runs: Value, language: Value) -> Value {
    json!({"code":runs,"lang":language})
}

fn pull(runs: Value, author: Value) -> Value {
    json!({"pull":runs,"author":author})
}

fn quote(blocks: Value, collapsed: bool, author: Value) -> Value {
    json!({"quote":blocks,"collapsed":collapsed,"author":author})
}

fn details(blocks: Value, title: Value, expanded: bool) -> Value {
    json!({"details":blocks,"title":title,"expanded":expanded})
}

fn item(kind: u32, media: Value, width: u32, height: u32, spoiler: bool) -> Value {
    json!({"kind":kind,"media":media,"size":[width,height],"spoiler":spoiler})
}

fn media(items: Value, align: u32, mode: &str, caption: Value) -> Value {
    json!({"media":items,"width":null,"align":align,"mode":mode,"caption":caption})
}

fn cell(runs: Value, h: u32, v: u32, header: bool, col: u32, row: u32) -> Value {
    json!({"runs":runs,"bg":null,"h":h,"v":v,"header":header,"col":col,"row":row})
}

fn row(cells: Value, header: bool) -> Value {
    json!({"height":null,"cells":cells,"header":header})
}

fn table(columns: Value, rows: Value, compact: bool, bordered: bool) -> Value {
    json!({"table":{"columns":columns,"rows":rows,"compact":compact,"bordered":bordered}})
}

fn button(label: Value, action: Value, color: Value, link: bool) -> Value {
    json!({"label":label,"action":action,"color":color,"link":link})
}

fn buttons(values: Value, align: u32) -> Value {
    json!({"buttons":values,"align":align})
}

fn emoji(text: &str, id: i64, file: bool) -> Value {
    json!({"t":text,"emoji":[id,true,file]})
}

#[test]
fn every_block_and_entity_survives_draft_storage_and_only_emoji_files_are_dropped() {
    let styled =
        json!({"t":"s","a":["bold","italic","monospace","strikethrough","underline","spoiler"]});
    let entities = |file: bool| {
        json!([
            styled.clone(),
            {"t":"m","mention":77},
            {"t":"u","url":"https://telegram.org"},
            {"t":"d","date":1234},
            {"t":"x","formula":"a^2"},
            emoji("e", 5, file),
            {"t":"\u{FFFC}","button":button(json!([emoji("l", 6, file)]), json!(["profile",9]), json!(2), true)}
        ])
    };
    let blocks = |file: bool| {
        let mut list = p(json!(["item"]));
        list["list"] = json!([2, 1, true]);
        let mut bullet = p(json!(["plain"]));
        bullet["list"] = json!([0, 0]);
        let mut heading = p(json!(["title"]));
        heading["style"] = json!(3);
        let mut second = p(json!(["sub"]));
        second["style"] = json!(2);
        let mut first = p(json!(["top"]));
        first["style"] = json!(1);
        let mut wide = media(
            json!([
                item(0, json!(["image", 11, 40, 30]), 40, 30, true),
                item(1, json!(["video", 12, 64, 48]), 64, 48, false),
                item(3, json!(["audio", 13]), 0, 0, false),
                item(4, json!(["document", 14]), 0, 0, false),
                item(2, json!(["map", 1.5, -2.5]), 0, 0, false)
            ]),
            2,
            "slideshow",
            json!(["caption"]),
        );
        wide["width"] = json!(120.5);
        let mut colored = cell(json!(["c"]), 3, 2, false, 2, 3);
        colored["bg"] = json!([0.25, 0.5, 0.75, 1]);
        let mut tall = row(json!([colored, cell(json!([]), 0, 1, true, 1, 1)]), false);
        tall["height"] = json!(44.5);
        json!([
            p(entities(file)),
            list,
            bullet,
            heading,
            second,
            first,
            code(json!(["let x"]), json!("swift")),
            code(json!([]), json!(null)),
            pull(json!(["said"]), json!(["who"])),
            quote(
                json!([quote(json!([p(json!(["deep"]))]), true, json!([]))]),
                false,
                json!(["me"])
            ),
            details(json!([p(json!(["body"]))]), json!(["summary"]), false),
            wide,
            table(
                json!([1.5, 2]),
                json!([
                    tall,
                    row(json!([cell(json!(["h"]), 1, 0, true, 1, 1)]), true)
                ]),
                true,
                false
            ),
            buttons(
                json!([
                    button(
                        json!(["go"]),
                        json!(["url", "https://x"]),
                        json!(null),
                        false
                    ),
                    button(json!([]), json!(["text"]), json!(0), false),
                    button(json!(["off"]), json!(["disabled"]), json!(1), true)
                ]),
                3
            )
        ])
    };
    check([(
        json!({"op":"store","blocks":blocks(true)}),
        json!({"equal":true,"blocks":blocks(false),"version":1}),
    )]);
}

fn raw(value: u32) -> Value {
    json!({ "raw": value })
}

fn double(value: f64) -> Value {
    json!({ "$double": value })
}

fn attributes() -> Value {
    json!({"bold":false,"italic":false,"monospace":false,"strikethrough":false,"underline":false,"spoiler":false})
}

fn stored_run(text: &str) -> Value {
    json!({"text":text,"attributes":attributes()})
}

fn stored_paragraph(text: &str, extra: Value) -> Value {
    let mut paragraph = json!({"style":{"kind":0},"runs":[stored_run(text)]});
    for (key, value) in extra.as_object().unwrap() {
        paragraph[key] = value.clone();
    }
    json!({"kind":0,"paragraph":paragraph})
}

fn legacy(blocks: Value, expected: Value) -> (Value, Value) {
    (
        json!({"op":"legacy","tree":{"blocks":blocks}}),
        json!({"blocks":expected,"version":1}),
    )
}

#[test]
fn unknown_discriminators_drop_only_their_block_and_missing_fields_take_legacy_defaults() {
    let mut bad_entity = stored_run("z");
    bad_entity["attributes"]["entity"] = json!({"kind":9});
    let cell_with = |key: &str| {
        let mut cell = json!({"runs":[]});
        cell[key] = raw(9);
        json!({"kind":4,"table":{"rows":[{"cells":[cell]}]}})
    };
    let single = |kind: u32, media: Value, media_type: u32| {
        json!({"kind":3,"media":{"alignment":raw(0),"caption":[],"media":{"$media":media},"mediaType":media_type,
            "kind":raw(kind),"naturalSize":{"width":double(3.0),"height":double(4.0)}}})
    };
    let mut bad_alignment = single(0, json!(["image", 1, 3, 4]), 0);
    bad_alignment["media"]["alignment"] = raw(9);
    let mut bad_mode = single(0, json!(["image", 1, 3, 4]), 0);
    bad_mode["media"]["displayMode"] = json!({"raw":"grid"});
    let bad_item = json!({"kind":3,"media":{"alignment":raw(1),"caption":[],"items":[{"media":{"$media":["image",1,3,4]},
        "mediaType":9,"kind":raw(0),"naturalSize":{"width":double(1.0),"height":double(1.0)}}]}});
    let kept = p(json!(["kept"]));
    let legacy_media = |kind: u32, media_value: Value| {
        let mut value = media(
            json!([item(kind, media_value, 3, 4, false)]),
            0,
            "mosaic",
            json!([]),
        );
        value["width"] = json!(null);
        value
    };
    check([
        legacy(
            json!([
                {"kind":2},
                {"kind":99},
                {"kind":0,"paragraph":{"style":{"kind":0},"runs":[bad_entity]}},
                {"kind":0,"paragraph":{"style":{"kind":0},"list":{"marker":raw(7),"level":0},"runs":[]}},
                single(9, json!(["image",1,3,4]), 0),
                single(0, json!(["image",1,3,4]), 7),
                bad_alignment,
                bad_mode,
                bad_item,
                cell_with("horizontalAlignment"),
                cell_with("verticalAlignment"),
                stored_paragraph("kept", json!({}))
            ]),
            json!([kept]),
        ),
        legacy(
            json!([
                {"kind":0,"paragraph":{"style":{"kind":1},"runs":[stored_run("was quote")]}},
                single(0, json!(["image",1,3,4]), 0),
                single(1, json!(["video",2,3,4]), 1),
                single(2, json!(["map",4.5,5.5]), 2),
                {"kind":4,"table":{"rows":[{"isHeader":true,"cells":[{}]},{}]}},
                {"kind":4,"table":{}},
                {"kind":5,"pullQuote":{"runs":[stored_run("q")]}},
                {"kind":6,"blockQuote":{"content":{"blocks":[]},"collapsed":true}},
                {"kind":7,"details":{"content":{"schemaVersion":1,"blocks":[]}}},
                {"kind":8,"buttonRow":{}},
                {"kind":8,"buttonRow":{"alignment":9,"buttons":[{"action":{"$action":["url","u"]}},
                    {"action":{"$action":["text"]},"color":9}]}}
            ]),
            json!([
                p(json!(["was quote"])),
                legacy_media(0, json!(["image", 1, 3, 4])),
                legacy_media(1, json!(["video", 2, 3, 4])),
                legacy_media(2, json!(["map", 4.5, 5.5])),
                table(
                    json!([]),
                    json!([
                        row(json!([cell(json!([]), 1, 0, true, 1, 1)]), true),
                        row(json!([]), false)
                    ]),
                    false,
                    true
                ),
                table(json!([]), json!([]), false, true),
                pull(json!(["q"]), json!([])),
                quote(json!([]), true, json!([])),
                details(json!([]), json!([]), true),
                buttons(json!([]), 0),
                buttons(
                    json!([
                        button(json!([]), json!(["url", "u"]), json!(null), false),
                        button(json!([]), json!(["text"]), json!(null), false)
                    ]),
                    0
                )
            ]),
        ),
    ]);
}

#[allow(clippy::too_many_arguments)]
fn query(
    blocks: Value,
    plain: &str,
    length: u32,
    empty: bool,
    blank: bool,
    entities: bool,
    strict: bool,
) -> (Value, Value) {
    (
        json!({"op":"query","blocks":blocks}),
        json!({"plain":plain,"length":length,"empty":empty,"blank":blank,"entities":entities,"strict":strict,
            "media":[],"unresolved":[]}),
    )
}

#[test]
fn emptiness_and_entity_expressibility_follow_block_content_rather_than_flat_text() {
    let one_table = table(json!([]), json!([]), false, true);
    let formula = json!([{"t":"x","formula":"x"}]);
    let pill =
        json!([{"t":"\u{FFFC}","button":button(json!([]), json!(["text"]), json!(null), false)}]);
    let mut heading = p(json!(["h"]));
    heading["style"] = json!(1);
    let mut listed = p(json!(["l"]));
    listed["list"] = json!([1, 0]);
    check([
        query(json!([]), "", 0, true, true, true, true),
        query(json!([p(json!([]))]), "", 0, true, true, true, true),
        query(json!([p(json!(["  "]))]), "  ", 2, false, true, true, true),
        query(
            json!([p(json!([])), p(json!([]))]),
            "\n",
            1,
            false,
            true,
            true,
            true,
        ),
        query(
            json!([code(json!([]), json!(null))]),
            "",
            0,
            true,
            true,
            true,
            true,
        ),
        query(
            json!([code(json!([" \n"]), json!(null))]),
            " \n",
            2,
            false,
            true,
            true,
            true,
        ),
        query(
            json!([pull(json!([]), json!([]))]),
            "",
            0,
            true,
            true,
            false,
            false,
        ),
        query(
            json!([pull(json!(["  "]), json!([]))]),
            "  ",
            2,
            false,
            true,
            false,
            false,
        ),
        query(json!([one_table]), "", 0, false, false, false, false),
        query(
            json!([quote(json!([p(json!(["q"]))]), true, json!([]))]),
            " ",
            1,
            false,
            false,
            true,
            false,
        ),
        query(
            json!([quote(json!([p(json!(["q"]))]), false, json!([]))]),
            "q",
            1,
            false,
            false,
            true,
            false,
        ),
        query(
            json!([quote(json!([p(json!(["q"]))]), false, json!(["a"]))]),
            "q",
            1,
            false,
            false,
            false,
            false,
        ),
        query(
            json!([quote(
                json!([code(json!(["c"]), json!(null))]),
                false,
                json!([])
            )]),
            "c",
            1,
            false,
            false,
            false,
            false,
        ),
        query(
            json!([quote(json!([heading.clone()]), false, json!([]))]),
            "h",
            1,
            false,
            false,
            false,
            false,
        ),
        query(
            json!([quote(json!([listed.clone()]), false, json!([]))]),
            "l",
            1,
            false,
            false,
            false,
            false,
        ),
        query(
            json!([details(json!([]), json!([]), true)]),
            "",
            0,
            false,
            false,
            false,
            false,
        ),
        query(
            json!([buttons(json!([]), 0)]),
            "",
            0,
            false,
            false,
            false,
            false,
        ),
        query(
            json!([p(formula.clone())]),
            "x",
            1,
            false,
            false,
            false,
            false,
        ),
        query(
            json!([p(pill.clone())]),
            "\u{FFFC}",
            1,
            false,
            false,
            false,
            false,
        ),
        query(
            json!([code(formula, json!(null))]),
            "x",
            1,
            false,
            false,
            false,
            false,
        ),
        query(
            json!([code(pill, json!(null))]),
            "\u{FFFC}",
            1,
            false,
            false,
            false,
            false,
        ),
        query(json!([heading]), "h", 1, false, false, false, false),
        query(json!([listed]), "l", 1, false, false, false, false),
    ]);
}

#[test]
fn media_walk_is_document_ordered_and_emoji_files_resolve_in_every_run_slot() {
    let one = |id: u32| {
        media(
            json!([item(0, json!(["image", id]), 0, 0, false)]),
            1,
            "mosaic",
            json!([]),
        )
    };
    let blocks = |file: &dyn Fn(i64) -> bool| {
        let run = |id: i64| json!([emoji("e", id, file(id))]);
        let mut captioned = media(
            json!([
                item(0, json!(["image", 51]), 0, 0, false),
                item(1, json!(["video", 52]), 0, 0, false)
            ]),
            1,
            "mosaic",
            run(3),
        );
        captioned["width"] = json!(null);
        json!([
            p(
                json!([emoji("e", 1, file(1)), {"t":"\u{FFFC}","button":button(run(14), json!(["text"]), json!(null), false)},
                "n", {"t":"m","mention":3}])
            ),
            code(run(2), json!(null)),
            captioned,
            table(
                json!([0]),
                json!([row(json!([cell(run(4), 1, 0, false, 1, 1)]), false)]),
                false,
                true
            ),
            pull(run(5), run(6)),
            quote(json!([p(run(7)), one(53)]), false, run(8)),
            details(json!([p(run(9)), one(54)]), run(10), true),
            buttons(
                json!([button(run(11), json!(["text"]), json!(null), false)]),
                0
            ),
            p(json!([emoji("e", 12, true)]))
        ])
    };
    let none = |_: i64| false;
    let some = |id: i64| id != 2 && id != 14;
    let all: Vec<i64> = (1..=11).chain([14]).collect();
    let images = json!([["image", 51], ["video", 52], ["image", 53], ["image", 54]]);
    let files: Vec<i64> = all
        .iter()
        .copied()
        .filter(|id| some(*id))
        .chain([12])
        .collect();
    check([
        (
            json!({"op":"query","blocks":blocks(&none)}),
            json!({"plain":"e\u{FFFC}nm\ne\ne\ne\ne","length":12,"empty":false,"blank":false,"entities":false,
                "strict":false,"media":images,"unresolved":all}),
        ),
        (
            json!({"op":"resolve","blocks":blocks(&none),"files":files}),
            json!({"blocks":blocks(&some),"unresolved":[2,14]}),
        ),
        (
            json!({"op":"resolve","blocks":blocks(&none),"files":[]}),
            json!({"blocks":blocks(&none),"unresolved":all}),
        ),
    ]);
}

fn at(block: i64, offset: i64) -> Value {
    json!([[[block, 0]], offset])
}

#[test]
fn flat_positions_skip_off_axis_blocks_clamp_and_report_the_entity_under_the_caret() {
    let blocks = json!([
        p(json!(["a",{"t":"b","url":"u"}])),
        media(
            json!([item(0, json!(["image", 1]), 0, 0, false)]),
            1,
            "mosaic",
            json!([])
        ),
        code(json!(["c",{"t":"d","mention":5}]), json!(null)),
        quote(json!([p(json!(["hidden"]))]), true, json!([])),
        table(json!([]), json!([]), false, true),
        quote(json!([p(json!(["e"])), p(json!(["f"]))]), false, json!([])),
        pull(json!([{"t":"g","date":9},"😀"]), json!([]))
    ]);
    let url = json!({"t":"","url":"u"});
    let mention = json!({"t":"","mention":5});
    check([
        (
            json!({"op":"flat","blocks":blocks,"offsets":[-4,1,2,3,5,6,7,8,11,12,13,15,100],
                "positions":[[[],9],[[1],5],[[0],99],[[0],-1],[[2],1],[[5],2],[[5,0],2],[[99],0],[[-1],1],[[4],0],[[3],9]]}),
            json!({"positions":[at(0,0),at(0,1),at(0,2),at(2,0),at(2,2),at(3,0),at(3,1),at(5,0),at(5,3),at(6,0),at(6,1),at(6,3),at(6,3)],
                "offsets":[0,2,2,0,4,10,8,12,1,7,7],
                "entities":[null,url,url,null,mention,null,null,null,null,{"t":"","date":9},null,null,null],
                "ranges":[[0,0,1],[1,2,0],[2,2,0],[3,2,0],[5,2,0],[6,2,0],[7,2,0],[8,2,0],[11,2,0],[12,2,0],[13,2,0],[15,0,1],[15,0,1]]}),
        ),
        (
            json!({"op":"flat","blocks":[],"offsets":[3],"positions":[[[2],4]]}),
            json!({"positions":[at(0,0)],"offsets":[0],"entities":[null],"ranges":[[0,0,1]]}),
        ),
    ]);
}

#[test]
fn flat_replacement_splices_runs_preserves_structure_and_refuses_quote_boundaries() {
    let heading = |runs: Value| {
        let mut value = p(runs);
        value["style"] = json!(1);
        value
    };
    let image = media(
        json!([item(0, json!(["image", 1]), 0, 0, false)]),
        1,
        "mosaic",
        json!([]),
    );
    let listed = |runs: Value| {
        let mut value = p(runs);
        value["list"] = json!([0, 0]);
        value
    };
    let base = vec![
        heading(json!(["hello"])),
        image.clone(),
        listed(json!(["world"])),
        code(json!(["x\ny"]), json!("sw")),
        pull(json!(["pq"]), json!(["me"])),
        quote(json!([p(json!(["in"]))]), false, json!(["by"])),
        quote(json!([]), true, json!([])),
    ];
    let with = |range: std::ops::Range<usize>, replacement: Vec<Value>| {
        let mut blocks = base.clone();
        blocks.splice(range, replacement);
        json!(blocks)
    };
    let edit =
        |location: i64, length: i64, runs: Value| json!({"range":[location,length],"runs":runs});
    let done = |caret: u32, blocks: Value| json!({"caret":caret,"blocks":blocks});
    check([
        (
            json!({"op":"replace","blocks":base,"edits":[
                edit(2,1,json!(["X\nY"])),
                edit(3,5,json!(["-"])),
                edit(13,1,json!(["_"])),
                edit(16,1,json!(["Z"])),
                edit(20,1,json!(["N!"])),
                edit(22,1,json!(["no"])),
                edit(17,3,json!(["no"])),
                edit(20,3,json!(["no"])),
                edit(-3,-1,json!(["\n"])),
                edit(99,0,json!(["no"])),
                edit(6,0,json!([]))
            ]}),
            json!([
                done(
                    5,
                    with(
                        0..1,
                        vec![heading(json!(["he", "X"])), heading(json!(["Y", "lo"]))]
                    )
                ),
                done(
                    4,
                    with(
                        0..3,
                        vec![heading(json!(["hel", "-", "rld"])), image.clone()]
                    )
                ),
                done(
                    14,
                    with(3..4, vec![code(json!(["x", "_", "y"]), json!("sw"))])
                ),
                done(17, with(4..5, vec![pull(json!(["Z", "q"]), json!(["me"]))])),
                done(
                    22,
                    with(
                        5..6,
                        vec![quote(json!([p(json!(["i", "N!"]))]), false, json!(["by"]))]
                    )
                ),
                done(22, json!("same")),
                done(17, json!("same")),
                done(20, json!("same")),
                done(
                    1,
                    with(0..1, vec![heading(json!([])), heading(json!(["hello"]))])
                ),
                done(23, json!("same")),
                done(6, json!("same"))
            ]),
        ),
        (
            json!({"op":"replace","blocks":[],"edits":[edit(0,0,json!(["a"]))]}),
            json!([done(0, json!("same"))]),
        ),
        (
            json!({"op":"replace","blocks":[image],"edits":[edit(0,1,json!(["a"]))]}),
            json!([done(0, json!("same"))]),
        ),
        (
            json!({"op":"language","values":["  swift \n","", " \n ", null, "objective c "]}),
            json!(["swift", null, null, null, "objective c"]),
        ),
    ]);
}
