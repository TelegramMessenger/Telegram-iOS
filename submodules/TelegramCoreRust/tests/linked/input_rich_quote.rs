use crate::common::batch;
use serde_json::{json, Value};

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let results = batch("linked-input_rich_quote", &inputs);
    for ((input, expected), actual) in inputs.iter().zip(expected).zip(results) {
        assert_eq!(actual, expected, "input {input}");
    }
}

fn emoji(id: u32, alt: &str) -> Value {
    json!(["emoji", id, alt])
}

fn name(text: &str, user: i64) -> Value {
    json!(["name", text, user])
}

fn wrapped(tags: &[&str], inner: Value) -> Value {
    tags.iter().rev().fold(inner, |child, tag| match *tag {
        "url" | "email" | "phone" | "anchor" => json!([tag, child, format!("{tag}-arg")]),
        "name" => json!([tag, child, 9]),
        "date" => json!([tag, child, 7]),
        _ => json!([tag, child]),
    })
}

#[test]
fn every_block_contributes_custom_emoji_and_referenced_users_in_reading_order() {
    let blocks = json!([
        ["title", ["concat", ["T", emoji(1, "a")]]],
        [
            "subtitle",
            wrapped(
                &["b", "i", "u", "s", "fixed", "sub", "sup", "marked"],
                emoji(2, "b")
            )
        ],
        [
            "authorDate",
            wrapped(&["url", "email", "phone", "anchor"], emoji(3, "c"))
        ],
        [
            "header",
            wrapped(
                &[
                    "autoEmail",
                    "autoPhone",
                    "autoUrl",
                    "card",
                    "ton",
                    "command",
                    "cashtag",
                    "hashtag",
                    "mention",
                    "spoiler"
                ],
                emoji(4, "d")
            )
        ],
        ["subheader", name("N", 101)],
        ["footer", ["date", name("inside", 102), 5]],
        ["kicker", ["button", name("lbl", 104), 103]],
        [
            "thinking",
            ["concat", [["empty"], ["image"], ["formula", "f"], "z"]]
        ],
        ["heading", name("bad", 0)],
        ["pre", name("neg", -5)],
        ["divider"],
        ["anchor"],
        ["banner"],
        ["unsupported"],
        ["formula", "q"],
        [
            "list",
            [
                ["unknown"],
                ["text", emoji(5, "e")],
                ["blocks", [["p", emoji(1, "a")]]]
            ]
        ],
        ["quote", [["p", "q1"]], name("cap", 105)],
        ["pull", "pt", "pc"],
        ["image", emoji(6, "f"), ""],
        ["video", "v1", "v2"],
        ["audio", "a1", "a2"],
        ["document", "d1", "d2"],
        ["embed", "w1", "w2"],
        ["map", "m1", "m2"],
        ["buttons", [["go", 106], ["plain", null]]],
        ["cover", ["p", "cover"]],
        ["post", [["p", "post"]], "p1", "p2"],
        ["collage", [["p", "col"]], "c1", "c2"],
        ["slideshow", [["p", "sl"]], "s1", "s2"],
        ["table", "tt", [["x", null, emoji(7, "g")]]],
        ["details", "dt", [["p", name("again", 101)]]],
        ["related", name("r", 107)]
    ]);
    let units = |texts: &[&str]| -> Vec<Value> {
        texts
            .iter()
            .flat_map(|text| [json!(["\n", null]), json!([text, null])])
            .collect()
    };
    let unit = |id: u32, alt: &str| vec![json!(["\n", null]), json!([alt, id])];
    let mut runs = vec![json!(["\n", null]), json!(["T", null]), json!(["a", 1])];
    runs.extend(unit(2, "b"));
    runs.extend(unit(3, "c"));
    runs.extend(unit(4, "d"));
    runs.extend(units(&["N", "inside", "lbl", "z", "bad", "neg"]));
    runs.extend(unit(5, "e"));
    runs.extend(unit(1, "a"));
    runs.extend(units(&["q1"]));
    runs.push(json!(["cap", null]));
    runs.extend(units(&["pt"]));
    runs.push(json!(["pc", null]));
    runs.extend(unit(6, "f"));
    runs.extend(units(&[
        "", "v1", "v2", "a1", "a2", "d1", "d2", "w1", "w2", "m1", "m2", "go", "plain", "cover",
        "post", "p1", "p2", "col", "c1", "c2", "sl", "s1", "s2", "tt", "x",
    ]));
    runs.extend(unit(7, "g"));
    runs.extend(units(&["dt", "again", "r"]));
    check([(
        json!({"op":"walk","blocks":blocks,"users":[101,102,103,105,107],"hidden":[105]}),
        json!({"emoji":[1,2,3,4,5,6,7],"runs":runs,"users":[101,102,103,104,105,106,107],
            "inputUsers":[[101,1010],[102,1020],[103,1030],[107,1070]]}),
    )]);
}

fn quotable_page() -> Value {
    json!([
        ["p", ["concat", ["Hello ", ["b", "bold world"]]]],
        ["p", ""],
        ["heading", ["concat", ["ab ", ["formula", "x^2"], " cd"]]],
        ["pre", "  code  "],
        ["formula", "E=mc"],
        ["quote", [["p", "inner"]], "cap"],
        ["pull", "pull", "pc"],
        [
            "list",
            [["text", "one"], ["blocks", [["p", "two"]]], ["unknown"]]
        ],
        ["table", "T", [["c00", null, "c02"], ["c10"]]],
        ["details", "D", [["p", "in d"]]],
        ["image", "ic", "icr"],
        ["collage", [["video", "vc", ""]], "cc", ""],
        ["unsupported"],
        ["p", "after"],
        ["title", "not quoted"],
        ["footer", "foot"],
        ["thinking", "think"],
        ["audio", "au", ""],
        ["map", "", "mc"],
        ["slideshow", [["p", "sl"]], "s1", ""],
        ["divider"]
    ])
}

fn node(path: &[u32], part: Value, text: &str, opaque: bool) -> Value {
    json!([path, part, text, opaque])
}

#[test]
fn quotable_nodes_follow_document_paths_and_mark_content_behind_opaque_blocks() {
    let nodes = vec![
        node(&[0], json!("text"), "Hello bold world", false),
        node(&[2], json!("text"), "ab x^2 cd", false),
        node(&[3], json!("text"), "  code  ", false),
        node(&[4], json!("text"), "E=mc", false),
        node(&[5, 0], json!("text"), "inner", false),
        node(&[5], json!("caption"), "cap", false),
        node(&[6], json!("text"), "pull", false),
        node(&[6], json!("caption"), "pc", false),
        node(&[7, 0], json!("text"), "one", false),
        node(&[7, 1, 0], json!("text"), "two", false),
        node(&[8], json!("title"), "T", true),
        node(&[8], json!([0, 0]), "c00", false),
        node(&[8], json!([0, 2]), "c02", false),
        node(&[8], json!([1, 0]), "c10", false),
        node(&[9], json!("title"), "D", false),
        node(&[9, 0], json!("text"), "in d", false),
        node(&[10], json!("caption"), "ic", false),
        node(&[10], json!("credit"), "icr", false),
        node(&[11, 0], json!("caption"), "vc", false),
        node(&[11], json!("caption"), "cc", false),
        node(&[13], json!("text"), "after", true),
        node(&[15], json!("text"), "foot", false),
        node(&[16], json!("text"), "think", false),
        node(&[17], json!("caption"), "au", false),
        node(&[18], json!("credit"), "mc", false),
        node(&[19, 0], json!("text"), "sl", false),
        node(&[19], json!("caption"), "s1", false),
    ];
    let flat = nodes
        .iter()
        .map(|value| value[2].as_str().unwrap())
        .collect::<Vec<_>>()
        .join("\n");
    let sources: Vec<bool> = (0..21)
        .map(|index| ![12, 14, 20].contains(&index))
        .collect();
    check([(
        json!({"op":"nodes","blocks":quotable_page()}),
        json!({"nodes":nodes,"sources":sources,"flat":flat}),
    )]);
}

fn quote(text: &str, offset: u32, entities: Value, rich: Value) -> Value {
    json!({"text":text,"offset":offset,"entities":entities,"rich":rich,"media":false})
}

#[test]
fn selections_become_trimmed_atom_safe_fragments_with_flat_offsets_and_limits() {
    let concat = |parts: Value| json!(["concat", parts]);
    let greeting = concat(json!(["Hello ", ["b", "bold world"]]));
    let heading = concat(json!(["ab ", ["formula", "x^2"], " cd"]));
    let bold = quote(
        "bold",
        6,
        json!([[0, 4, "bold"]]),
        json!([concat(json!([["b", "bold"]]))]),
    );
    let head = quote("Hello", 0, json!([]), json!([concat(json!(["Hello"]))]));
    let full = quote(
        "Hello bold world",
        0,
        json!([[6, 16, "bold"]]),
        json!([greeting.clone()]),
    );
    check([(
        json!({"op":"make","blocks":quotable_page(),"requests":[
            [[0,6],[0,10],1000],
            [[0,10],[0,6],1000],
            [[0,5],[0,17],1000],
            [[0,-5],[0,99],1000],
            [[2,0],[2,2],1000],
            [[2,0],[2,8],1000],
            [[1,4],[1,5],1000],
            [[0,11],[2,4],1000],
            [[0,16],[1,2],1000],
            [[0,6],[1,0],1000],
            [[9,0],[13,3],1000],
            [[-1,0],[0,3],1000],
            [[0,0],[-1,3],1000],
            [[0,0],[1,9],10],
            [[0,0],[1,9],6],
            [[0,0],[1,9],0],
            [[0,0],[1,9],17]
        ]}),
        json!([
            bold.clone(),
            bold,
            quote(
                "bold world",
                6,
                json!([[0, 10, "bold"]]),
                json!([concat(json!([["b", "bold world"]]))])
            ),
            full.clone(),
            null,
            quote("code", 29, json!([]), json!(["code"])),
            quote(
                "x^2",
                20,
                json!([]),
                json!([concat(json!([["formula", "x^2"]]))])
            ),
            quote(
                "world\nab x^2 cd\n  co",
                11,
                json!([[0, 5, "bold"]]),
                json!([concat(json!([["b", "world"]])), heading, "  co"])
            ),
            quote("ab", 17, json!([]), json!([concat(json!(["ab"]))])),
            quote(
                "bold world",
                6,
                json!([[0, 10, "bold"]]),
                json!([concat(json!([["b", "bold world"]]))])
            ),
            quote("two", 63, json!([]), json!(["two"])),
            null,
            null,
            quote(
                "Hello bold",
                0,
                json!([[6, 10, "bold"]]),
                json!([concat(json!(["Hello ", ["b", "bold"]]))])
            ),
            head,
            null,
            full
        ]),
    )]);
}

#[test]
fn fragments_keep_every_wrapper_snap_graphemes_flatten_buttons_and_stop_at_thirty_two() {
    let wrappers = [
        "b",
        "i",
        "u",
        "s",
        "fixed",
        "sub",
        "sup",
        "marked",
        "url",
        "email",
        "phone",
        "anchor",
        "autoEmail",
        "autoPhone",
        "autoUrl",
        "card",
        "ton",
        "command",
        "cashtag",
        "hashtag",
        "mention",
        "name",
        "spoiler",
    ];
    let parts: Vec<Value> = wrappers
        .iter()
        .map(|tag| wrapped(&[tag], json!("zz")))
        .collect();
    let text = "zz".repeat(wrappers.len());
    let all = json!([["p", ["concat", parts]]]);
    let entities = json!([
        [0, 2, "bold"],
        [2, 4, "italic"],
        [4, 6, "underline"],
        [6, 8, "strike"],
        [44, 46, "spoiler"]
    ]);
    let mut inner: Vec<Value> = parts.clone();
    inner[0] = wrapped(&["b"], json!("z"));
    inner[22] = wrapped(&["spoiler"], json!("z"));
    let cut_entities = json!([
        [0, 1, "bold"],
        [1, 3, "italic"],
        [3, 5, "underline"],
        [5, 7, "strike"],
        [43, 44, "spoiler"]
    ]);
    let flag = json!([["p", "x\u{1F1FA}\u{1F1F8}y"]]);
    let pill = json!([[
        "p",
        [
            "concat",
            [
                "go ",
                ["button", ["b", "now"], null],
                ["image"],
                ["button", "", null],
                " ok"
            ]
        ]
    ]]);
    let long: Vec<Value> = (0..34).map(|_| json!(["p", "a"])).collect();
    let padded = json!([["p", "  hi  "], ["p", "yo"]]);
    let whole = |text: &str, offset: u32, rich: Value| json!({"text":text,"offset":offset,"entities":[],"rich":rich,"media":true});
    let capped = vec!["a"; 32];
    check([
        (
            json!({"op":"make","blocks":all,"requests":[[[0,0],[0,46],1000],[[0,1],[0,45],1000]]}),
            json!([
                quote(&text, 0, entities, json!([["concat", parts]])),
                quote(&text[1..45], 1, cut_entities, json!([["concat", inner]]))
            ]),
        ),
        (
            json!({"op":"make","blocks":flag,"requests":[[[0,2],[0,3],100],[[0,0],[0,6],4]]}),
            json!([
                quote(
                    "\u{1F1FA}\u{1F1F8}",
                    1,
                    json!([]),
                    json!(["\u{1F1FA}\u{1F1F8}"])
                ),
                quote("x", 0, json!([]), json!(["x"]))
            ]),
        ),
        (
            json!({"op":"make","blocks":pill,"requests":[[[0,4],[0,5],100],[[0,0],[0,9],100]]}),
            json!([
                quote("now", 3, json!([]), json!([["concat", ["now"]]])),
                quote(
                    "go now ok",
                    0,
                    json!([]),
                    json!([["concat", ["go ", "now", " ok"]]])
                )
            ]),
        ),
        (
            json!({"op":"whole","blocks":padded,"lengths":[100,3]}),
            json!([
                whole("hi  \nyo", 2, json!(["hi  ", "yo"])),
                whole("hi", 2, json!(["hi"]))
            ]),
        ),
        (
            json!({"op":"whole","blocks":long,"lengths":[1000]}),
            json!([whole(&capped.join("\n"), 0, json!(capped))]),
        ),
        (
            json!({"op":"whole","blocks":[["divider"]],"lengths":[10]}),
            json!([null]),
        ),
    ]);
}

#[test]
fn quote_location_picks_the_nearest_occurrence_and_selection_ignores_display_order() {
    let blocks = json!([["p", "abcab"], ["p", "ab"]]);
    let at = |index: u32, lower: u32, upper: u32| json!([[[index], "text"], lower, upper]);
    check([
        (
            json!({"op":"ranges","blocks":blocks,"requests":[["ab",null],["ab",4],["ab",5],["ab",0],["zz",null],["",1],["b\nab",null]]}),
            json!([
                [at(0, 0, 2)],
                [at(0, 3, 5)],
                [at(1, 0, 2)],
                [at(0, 0, 2)],
                [],
                [],
                [at(0, 4, 5), at(1, 0, 2)]
            ]),
        ),
        (
            json!({"op":"selection","blocks":blocks,"requests":[
                [[1,1,2],[0,2,3],[0,0,1],[-1,0,9]],
                [[1,2,4],[1,0,1],[1,1,2]],
                [[-1,0,1]],
                []
            ]}),
            json!([[[0, 0], [1, 2]], [[1, 0], [1, 4]], null, null]),
        ),
    ]);
}

#[test]
fn server_side_matching_compares_formatting_atoms_runs_and_partial_pages() {
    let styled = |link: &str, lowered: &str, date: u32| {
        json!([
            "concat",
            [
                ["i", "a"],
                ["u", "b"],
                ["s", "c"],
                [lowered, "d"],
                ["sup", "e"],
                ["spoiler", "f"],
                ["formula", "m"],
                ["date", "g", date],
                ["button", "h", null],
                wrapped(&[link], json!("k")),
                ["image"],
                ["empty"]
            ]
        ])
    };
    let blocks = json!([
        ["p", ["concat", ["one ", ["b", "two"]]]],
        ["p", "three"],
        ["p", ["concat", [emoji(7, "x"), " four"]]],
        ["p", styled("url", "sub", 9)]
    ]);
    let request = |fragments: Value| json!({ "fragments": fragments });
    let many = vec!["a"; 33];
    let cases = vec![
        (request(json!(["two"])), false),
        (request(json!([["b", "two"]])), true),
        (request(json!(["ne "])), true),
        (request(json!([["b", "two"], "three"])), true),
        (request(json!([["b", "two"], "thre"])), true),
        (request(json!([["b", "two"], "three", emoji(7, "y")])), true),
        (
            request(json!([["b", "two"], "three", emoji(8, "x")])),
            false,
        ),
        (request(json!([["b", "two"], "thre", emoji(7, "x")])), false),
        (request(json!(["two", "three"])), false),
        (request(json!([])), false),
        (request(json!([""])), false),
        (request(json!(["a", "a", "a", "a", "a"])), false),
        (request(json!(many)), false),
        (request(json!([styled("marked", "sub", 9)])), true),
        (request(json!([styled("url", "sup", 9)])), false),
        (request(json!([styled("url", "sub", 8)])), false),
        (request(json!(["h"])), true),
        (request(json!(["four five"])), false),
    ];
    let partial = |fragments: Value, offset: Value| json!({"fragments":fragments,"partial":true,"offset":offset});
    let cut = vec![
        (partial(json!(["zzz"]), json!(null)), true),
        (partial(json!(["zzz"]), json!(100)), true),
        (partial(json!(["zzz"]), json!(12)), true),
        (partial(json!(["alpha"]), json!(0)), true),
        (partial(json!(["zzz"]), json!(0)), false),
        (partial(json!(["pha", "beta", "gamma"]), json!(2)), true),
        (partial(json!(["pha", "beta", "ga"]), json!(2)), true),
        (partial(json!(["pha", "beta", "zz"]), json!(2)), false),
        (partial(json!(["alp", "beta"]), json!(2)), false),
        (partial(json!(["pha", "bet"]), json!(2)), true),
        (partial(json!(["pha", "eta"]), json!(2)), false),
        (partial(json!(["eta", "gam", "x"]), json!(6)), true),
    ];
    let split =
        |values: Vec<(Value, bool)>| -> (Vec<Value>, Vec<bool>) { values.into_iter().unzip() };
    let (requests, results) = split(cases);
    let (cut_requests, cut_results) = split(cut);
    let middle = partial(json!(["pha", "bet", "gam"]), json!(2));
    check([
        (
            json!({"op":"match","blocks":blocks,"requests":requests}),
            json!(results),
        ),
        (
            json!({"op":"match","blocks":[["p","alpha"],["p","beta"],["p","gam"]],"requests":cut_requests}),
            json!(cut_results),
        ),
        (
            json!({"op":"match","blocks":[["p","alpha"],["p","beta"],["p","gamma"],["p","d"]],"requests":[middle]}),
            json!([false]),
        ),
    ]);
}

#[test]
fn flat_form_lists_only_quote_entities_in_start_order_and_joins_fragments() {
    let fragments = json!([
        [
            "concat",
            [
                ["b", ["i", "bi"]],
                ["u", "un"],
                ["s", "st"],
                ["spoiler", "sp"],
                emoji(5, "E"),
                ["formula", "ff"],
                ["date", "dd", 1],
                ["button", ["b", "bt"], null],
                wrapped(&["url", "b"], json!("ln")),
                ["image"],
                ["empty"]
            ]
        ],
        ["marked", "m2"],
        ["b", ""]
    ]);
    check([(
        json!({"op":"flatten","fragments":[fragments]}),
        json!([{"text":"biunstspEffddbtln\nm2\n","offset":null,"media":false,"rich":fragments,
            "entities":[[0,2,"italic"],[0,2,"bold"],[2,4,"underline"],[4,6,"strike"],[6,8,"spoiler"],[8,9,5],[15,17,"bold"]]}]),
    )]);
}
