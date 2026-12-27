use serde_json::{json, Value};

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let results = crate::common::batch("linked-input_pages", &inputs);
    for ((input, expected), actual) in inputs.iter().zip(expected).zip(results) {
        assert_eq!(actual, expected, "input {input}");
    }
}

fn document(blocks: Value) -> Value {
    json!({"schemaVersion":1,"blocks":blocks})
}

fn conversion(blocks: Value, wire: Value, restored: Value) -> [(Value, Value); 2] {
    let content = document(blocks);
    let output = document(restored);
    [
        (json!({"op":"draft","content":content}), content.clone()),
        (
            json!({"op":"page","content":content}),
            json!({"blocks":wire,"restored":output,"storedBlocks":wire,"storedContent":output,"metadata":[true,false,"",null,0]}),
        ),
    ]
}

fn run(text: &str) -> Value {
    json!({"text":text,"attributes":{"bold":false,"italic":false,"monospace":false,
        "strikethrough":false,"underline":false,"spoiler":false}})
}

fn inline(text: &str, entity: Value) -> Value {
    let mut r = run(text);
    r["attributes"]["entity"] = entity;
    r
}

fn paragraph(style: i32, runs: Value) -> Value {
    json!({"kind":0,"paragraph":{"style":{"kind":style},"runs":runs}})
}

fn item(runs: Value, marker: i32, level: i32, checked: Option<bool>) -> Value {
    let mut p = paragraph(0, runs);
    p["paragraph"]["list"] = json!({"marker":{"raw":marker},"level":level});
    if let Some(flag) = checked {
        p["paragraph"]["list"]["checked"] = json!(flag);
    }
    p
}

#[test]
fn run_boundaries_wrapper_order_and_inline_payloads_survive_storage() {
    let mut styled = run("C");
    for flag in [
        "bold",
        "italic",
        "monospace",
        "strikethrough",
        "underline",
        "spoiler",
    ] {
        styled["attributes"][flag] = json!(true);
    }
    let runs = json!([
        run("A"),
        run("B"),
        styled,
        inline("D", json!({"kind":0,"peerId":42})),
        inline("E", json!({"kind":1,"url":"https://example.org"})),
        inline("F", json!({"kind":2,"date":101})),
        inline(
            "G",
            json!({"kind":3,"fileId":9007199254740993_i64,"enableAnimation":true})
        )
    ]);
    let blocks = json!([paragraph(0, runs)]);
    let wire = json!([[
        "paragraph",
        [
            "concat",
            [
                ["plain", "A"],
                ["plain", "B"],
                [
                    "spoiler",
                    [
                        "underline",
                        ["strike", ["fixed", ["italic", ["bold", ["plain", "C"]]]]]
                    ]
                ],
                ["mention", ["plain", "D"], 42],
                ["url", ["plain", "E"], "https://example.org", null],
                ["date", ["plain", "F"], 101, null],
                ["emoji", 9007199254740993_i64, "G"]
            ]
        ]
    ]]);
    check(conversion(blocks.clone(), wire, blocks));
}

#[test]
fn mentions_use_raw_user_ids_and_emoji_animation_is_recreated() {
    let large = inline("user", json!({"kind":0,"peerId":34359738410_i64}));
    let group = inline("group", json!({"kind":0,"peerId":4294967338_i64}));
    let invalid = inline("zero", json!({"kind":0,"peerId":0}));
    let mut emoji = inline("🚀", json!({"kind":3,"fileId":77,"enableAnimation":false}));
    let before = json!([paragraph(0, json!([large, group, invalid, emoji]))]);
    emoji["attributes"]["entity"]["enableAnimation"] = json!(true);
    let after = json!([paragraph(
        0,
        json!([large, run("group"), run("zero"), emoji])
    )]);
    check(conversion(
        before,
        json!([[
            "paragraph",
            [
                "concat",
                [
                    ["mention", ["plain", "user"], 4294967338_i64],
                    ["plain", "group"],
                    ["mention", ["plain", "zero"], 0],
                    ["emoji", 77, "🚀"]
                ]
            ]
        ]]),
        after,
    ));
}

#[test]
fn only_a_single_visible_nonempty_body_formula_becomes_a_block() {
    let mut formula = run("x");
    formula["attributes"]["formula"] = json!("x");
    let mut hidden = formula.clone();
    hidden["attributes"]["spoiler"] = json!(true);
    let mut empty = run("");
    empty["attributes"]["formula"] = json!("");
    let blocks = json!([
        paragraph(0, json!([formula])),
        paragraph(0, json!([hidden])),
        paragraph(3, json!([formula])),
        item(json!([formula]), 0, 0, None),
        paragraph(0, json!([])),
        paragraph(0, json!([empty])),
        paragraph(0, json!([formula, run("!")]))
    ]);
    let wire = json!([
        ["formula", "x"],
        ["paragraph", ["spoiler", ["formula", "x"]]],
        ["heading", ["formula", "x"], 2],
        ["list", false, [[["formula", "x"], null, null]]],
        ["paragraph", ["empty"]],
        ["paragraph", ["formula", ""]],
        ["paragraph", ["concat", [["formula", "x"], ["plain", "!"]]]]
    ]);
    check(conversion(blocks.clone(), wire, blocks));
}

#[test]
fn heading_conflicts_split_lists_and_only_page_conversion_flattens_levels() {
    let mut title = item(json!([run("title")]), 0, 2, None);
    title["paragraph"]["style"]["kind"] = json!(2);
    let end = paragraph(4, json!([run("end")]));
    let before = json!([
        item(json!([run("a")]), 0, 2, None),
        item(json!([run("b")]), 0, 1, None),
        title,
        item(json!([run("c")]), 1, 1, None),
        item(json!([run("d")]), 2, 0, Some(false)),
        item(json!([run("e")]), 2, 0, Some(true)),
        end
    ]);
    let after = json!([
        item(json!([run("a")]), 0, 0, None),
        item(json!([run("b")]), 0, 0, None),
        paragraph(2, json!([run("title")])),
        item(json!([run("c")]), 1, 0, None),
        item(json!([run("d")]), 2, 0, Some(false)),
        item(json!([run("e")]), 2, 0, Some(true)),
        end
    ]);
    check(conversion(
        before,
        json!([
            [
                "list",
                false,
                [[["plain", "a"], null, null], [["plain", "b"], null, null]]
            ],
            ["heading", ["plain", "title"], 1],
            ["list", true, [[["plain", "c"], null, null]]],
            [
                "list",
                false,
                [[["plain", "d"], null, false], [["plain", "e"], null, true]]
            ],
            ["heading", ["plain", "end"], 3]
        ]),
        after,
    ));
}

#[test]
fn imported_lists_apply_check_state_only_to_the_first_paragraph_and_clamp_headings() {
    check([false, true].map(|checked| {
        (
            json!({"import":[["heading","before",-1],["list",true,[
            ["unknown"],["blocks",[
                ["paragraph","a"],["list",false,[["text","b",null,null]]],
                ["paragraph","c"],["heading","end",8]
            ],"3",checked]
        ]],["divider"]]}),
            json!([
                paragraph(2, json!([run("before")])),
                item(json!([run("a")]), 2, 0, Some(checked)),
                item(json!([run("b")]), 0, 1, None),
                item(json!([run("c")]), 1, 0, None),
                paragraph(4, json!([run("end")]))
            ]),
        )
    }));
}

#[test]
fn details_preserve_quote_state_and_strip_ambient_author_styles_on_restore() {
    let mut cases = Vec::new();
    for (expanded, collapsed) in [(false, true), (true, false)] {
        let nest = |language: &str, blank: Value| {
            let child = document(json!([
                {"kind":5,"pullQuote":{"runs":[run("quote")],"author":[run("Ada")]}},
                {"kind":1,"code":{"runs":[run("code")],"language":language}},
                {"kind":1,"code":blank}
            ]));
            let quote = json!({"kind":6,"blockQuote":{"content":child,"collapsed":collapsed,"author":[run("Lin")]}});
            json!([{"kind":7,"details":{"content":document(json!([quote])),"title":[run("open")],"expanded":expanded}}])
        };
        let wire = json!([[
            "details",
            ["plain", "open"],
            [[
                "quote",
                [
                    [
                        "pull",
                        ["plain", "quote"],
                        ["italic", ["bold", ["plain", "Ada"]]]
                    ],
                    ["code", ["plain", "code"], "objective c"],
                    ["code", ["empty"], null]
                ],
                ["bold", ["plain", "Lin"]],
                collapsed
            ]],
            expanded
        ]]);
        cases.extend(conversion(
            nest("  objective c \n", json!({"runs":[],"language":"  "})),
            wire,
            nest("objective c", json!({"runs":[]})),
        ));
    }
    check(cases);
}

#[test]
fn table_alignment_spans_and_inferred_column_count_survive_page_storage() {
    let cell = |runs: Value, h: i32, v: i32, header: bool, cols: i32, rows: i32| {
        json!({
            "runs":runs,"horizontalAlignment":{"raw":h},"verticalAlignment":{"raw":v},
            "isHeader":header,"colspan":cols,"rowspan":rows
        })
    };
    let b = cell(json!([run("b")]), 1, 1, false, 1, 1);
    let c = cell(json!([run("c")]), 2, 2, false, 1, 1);
    let before = json!([{"kind":4,"table":{"columns":[{"width":45}],"compact":true,"bordered":false,"rows":[
        {"height":99,"cells":[cell(json!([run("a")]),3,0,true,2,3),b,c]},
        {"cells":[cell(json!([]),0,0,false,0,-1)]}
    ]}}]);
    let after = json!([{"kind":4,"table":{"columns":vec![json!({"width":0});4],"compact":true,"bordered":false,"rows":[
        {"cells":[cell(json!([run("a")]),0,0,true,2,3),b,c]},
        {"cells":[cell(json!([]),0,0,false,1,1)]}
    ]}}]);
    check(conversion(
        before,
        json!([[
            "table",
            ["empty"],
            false,
            false,
            true,
            [
                [
                    [["plain", "a"], true, 0, 0, 2, 3],
                    [["plain", "b"], false, 1, 1, 1, 1],
                    [["plain", "c"], false, 2, 2, 1, 1]
                ],
                [[["empty"], false, 0, 0, 0, -1]]
            ]
        ]]),
        after,
    ));
}

#[test]
fn persisted_drafts_skip_retired_and_malformed_blocks_and_fill_legacy_defaults() {
    let mut cases = Vec::new();
    for style in [1, 99] {
        let content = json!({"blocks":[paragraph(style,json!([run("a")])),{"kind":2},{"kind":42},
            {"kind":0,"paragraph":{"runs":[]}},{"kind":7,"details":{"content":{"blocks":[]}}},
            {"kind":4,"table":{"rows":[{"isHeader":true,"cells":[{}]}]}},paragraph(0,json!([run("z")]))]});
        let expected = document(json!([paragraph(0,json!([run("a")])),
            {"kind":7,"details":{"content":document(json!([])),"title":[],"expanded":true}},
            {"kind":4,"table":{"columns":[],"compact":false,"bordered":true,"rows":[{"cells":[
                {"runs":[],"horizontalAlignment":{"raw":1},"verticalAlignment":{"raw":0},"isHeader":true,"colspan":1,"rowspan":1}
            ]}]}},paragraph(0,json!([run("z")]))]));
        cases.push((json!({"op":"draft","content":content}), expected));
    }
    check(cases);
}

#[test]
fn empty_documents_and_empty_paragraphs_remain_distinct() {
    let empty = json!([]);
    let paragraph_block = json!([paragraph(0, json!([]))]);
    let empty_text = json!([paragraph(0, json!([run("")]))]);
    check(
        [
            conversion(empty.clone(), empty.clone(), empty),
            conversion(
                paragraph_block.clone(),
                json!([["paragraph", ["empty"]]]),
                paragraph_block,
            ),
            conversion(
                empty_text.clone(),
                json!([["paragraph", ["plain", ""]]]),
                empty_text,
            ),
        ]
        .into_iter()
        .flatten(),
    );
}
