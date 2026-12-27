use crate::common::batch;
use serde_json::{json, Value};

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = batch("linked-polls", &inputs);
    for ((input, expected), result) in inputs.iter().zip(expected).zip(actual) {
        assert_eq!(result, expected, "linked-polls input {input}");
    }
}

fn poll(fields: Value, actions: Value) -> Value {
    json!({"op":"poll","fields":fields,"actions":actions})
}

fn quiz() -> Value {
    json!({
        "pollId":[15,9007199254740995_i64],"pb":1,"kn":{"_v":1,"m":1},
        "t":"Question","te":[{"start":0,"end":8,"_rawValue":6}],
        "os":[{"t":"First","i":[7,0,255],"ab":18},{"t":"Second","i":[0,7],"d":0,"ab":16}],
        "ca":[[7,0,255],[0,7]],
        "rs":{"v":[{"i":[7,0,255],"s":1,"c":0,"cr":1,"orv":[17]}],
              "t":6,"rv":[16,17],"sol":"Why","solent":[{"start":0,"end":3,"_rawValue":7}],
              "solmd":"unsupported","uns":true,"cvs":true},
        "ic":1,"dt":90,"dd":1234,"ph":i64::MIN,"oa":1,"rd":1,"sa":1,"hr":1,
        "cr":1,"am":"unsupported","sub":1,"cnt":["AE","JP"]
    })
}

fn quiz_metadata() -> Value {
    json!([15,9007199254740995_i64,1,["quiz",true],"Question",[{"start":0,"end":8,"_rawValue":6}],
           [["First",[],[7,0,255],false,null,18],["Second",[],[0,7],false,0,16]],
           [[7,0,255],[0,7]],true,90,1234,i64::MIN,true,true,true,true,true,true,true,["AE","JP"]])
}

#[test]
fn option_storage_preserves_bom_offsets_bytes_media_and_full_width_authors() {
    let entity = json!({"start":1,"end":5,"_rawValue":6});
    let author = 9007199254740993_i64;
    let option = |fields: Value| json!({"op":"option","fields":fields,"keys":["md","d","ab"]});
    check([
        (
            option(
                json!({"textUtf8":[239,187,191,72,105,103,104],"et":[entity],"i":[0,255,42],"md":"unsupported","d":0,"ab":author}),
            ),
            json!([
                ["\u{feff}High", [entity], [0, 255, 42], true, 0, author],
                true,
                [0, 255, 42],
                author,
                0,
                [false, false, false]
            ]),
        ),
        (
            option(json!({})),
            json!([
                ["", [], [], false, null, null],
                true,
                [],
                null,
                null,
                [true, true, true]
            ]),
        ),
        (
            option(json!({"t":"🪐","i":[0],"d":i32::MAX})),
            json!([
                ["🪐", [], [0], false, i32::MAX, null],
                true,
                [0],
                null,
                i32::MAX,
                [true, false, true]
            ]),
        ),
    ]);
}

#[test]
fn voter_flags_normalize_without_collapsing_missing_counts_or_duplicate_peers() {
    let voter = |fields: Value| json!({"op":"voter","fields":fields,"keys":["s","cr","c"]});
    check([
        (
            voter(json!({"s":-2,"i":[4,0],"cr":3,"orv":[12,13,12]})),
            json!([
                [[4, 0], true, null, true, [12, 13, 12]],
                [1, 1, null],
                true,
                [12, 13, 12]
            ]),
        ),
        (
            voter(json!({})),
            json!([[[], false, null, false, []], [0, 0, null], true, []]),
        ),
        (
            voter(json!({"c":0,"s":0,"cr":-1})),
            json!([[[], false, 0, true, []], [0, 1, 0], false, []]),
        ),
        (
            voter(json!({"c":i32::MAX,"s":i32::MIN})),
            json!([[[], true, i32::MAX, false, []], [1, 0, i32::MAX], false, []]),
        ),
    ]);
}

#[test]
fn results_storage_keeps_unknown_empty_and_explicit_false_distinct() {
    let results =
        |fields: Value| json!({"op":"results","fields":fields,"keys":["v","t","sol","uns"]});
    check([
        (
            results(json!({})),
            json!([
                [null, null, [], null, null, false],
                true,
                [true, true, true, true],
                null,
                null,
                null,
                false
            ]),
        ),
        (
            results(json!({"v":[],"t":0,"sol":"","uns":false,"cvs":true})),
            json!([
                [[], 0, [], ["", [], false], false, true],
                true,
                [false, false, false, false],
                0,
                "",
                false,
                true
            ]),
        ),
        (
            results(json!({"t":3,"rv":[8,8],"solmd":"unsupported","uns":true})),
            json!([
                [null, 3, [8, 8], null, true, false],
                true,
                [true, false, true, false],
                3,
                null,
                true,
                false
            ]),
        ),
    ]);
}

#[test]
fn kind_and_answer_multiplicity_are_independent_storage_fields() {
    check(
        [
            (json!({}), json!([["poll", false], [0, 0]])),
            (json!({"_v":0,"m":1}), json!([["poll", true], [0, 1]])),
            (json!({"_v":1,"m":0}), json!([["quiz", false], [1, 0]])),
            (json!({"_v":1,"m":1}), json!([["quiz", true], [1, 1]])),
            (json!({"_v":1,"m":-4}), json!([["quiz", true], [1, 1]])),
        ]
        .into_iter()
        .map(|(fields, expected)| {
            (
                json!({"op":"kind","fields":fields,"keys":["_v","m"]}),
                expected,
            )
        }),
    );
}

#[test]
fn quiz_persistence_retains_publishing_fields_and_peer_order_across_updates() {
    let original = quiz();
    let metadata = quiz_metadata();
    let mut input = poll(
        original.clone(),
        json!([
            {"op":"stored"},{"op":"roundtrip"},{"op":"metadata"},{"op":"results"},
            {"op":"compare","fields":original},{"op":"read"},{"op":"metadata"},{"op":"results"},
            {"op":"update","min":false,"results":{}},{"op":"metadata"},{"op":"results"}
        ]),
    );
    input["keys"] = json!(["pb", "ic", "dt", "dd", "oa", "rd", "sa", "hr", "cr", "sub"]);
    let voters = json!([[[7, 0, 255], true, 0, true, [17]]]);
    let solution = json!(["Why",[{"start":0,"end":3,"_rawValue":7}],true]);
    check([(
        input,
        json!([
            [
                [1, 1, 90, 1234, 1, 1, 1, 1, 1, 1],
                i64::MIN,
                [[7, 0, 255], [0, 7]],
                ["AE", "JP"]
            ],
            metadata,
            [
                [voters, 6, [16, 17], solution, true, true],
                [16, 17, 17, 18, 16]
            ],
            [true, true, true, true, true],
            metadata,
            [
                [voters, 6, [16, 17], solution, false, true],
                [16, 17, 17, 18, 16]
            ],
            metadata,
            [[null, null, [], null, null, false], [18, 16]]
        ]),
    )]);
}

#[test]
fn legacy_records_default_to_local_anonymous_polls_and_preserve_empty_answers() {
    check(
        [
            (json!({}), Value::Null),
            (json!({"pb":i32::MAX,"ca":[]}), json!([])),
            (json!({"pb":-1,"ca":[[],[0]]}), json!([[], [0]])),
        ]
        .into_iter()
        .map(|(fields, answers)| {
            (
                poll(
                    fields,
                    json!([{"op":"roundtrip"},{"op":"metadata"},{"op":"results"}]),
                ),
                json!([
                    [
                        14,
                        0,
                        0,
                        ["poll", false],
                        "",
                        [],
                        [],
                        answers,
                        false,
                        null,
                        null,
                        0,
                        false,
                        false,
                        false,
                        false,
                        false,
                        false,
                        false,
                        []
                    ],
                    [[null, null, [], null, null, false], []]
                ]),
            )
        }),
    );
}

#[test]
fn minimal_updates_match_opaque_bytes_and_retain_local_selection_and_correctness() {
    let current = json!({"rs":{
        "v":[{"i":[1,0],"s":1,"c":5},{"i":[1],"cr":1,"c":4}],
        "t":9,"rv":[10],"sol":"Keep","uns":true
    }});
    let incoming = json!({
        "v":[{"i":[1],"c":6,"orv":[13]},{"i":[1,0],"c":7,"cr":1},{"i":[3],"s":1}],
        "t":13,"rv":[12],"cvs":true
    });
    let observe = json!({"op":"results"});
    check([
        (
            poll(
                current.clone(),
                json!([
                    {"op":"update","min":true,"results":incoming},observe,{"op":"original"},observe
                ]),
            ),
            json!([
                [
                    [
                        [
                            [[1], false, 6, true, [13]],
                            [[1, 0], true, 7, true, []],
                            [[3], false, null, false, []]
                        ],
                        13,
                        [12],
                        ["Keep", [], false],
                        true,
                        true
                    ],
                    [12, 13]
                ],
                [
                    [
                        [[[1, 0], true, 5, false, []], [[1], false, 4, true, []]],
                        9,
                        [10],
                        ["Keep", [], false],
                        true,
                        false
                    ],
                    [10]
                ]
            ]),
        ),
        (
            poll(
                current,
                json!([{"op":"update","min":false,"results":incoming},observe]),
            ),
            json!([[
                [
                    [
                        [[1], false, 6, false, [13]],
                        [[1, 0], false, 7, true, []],
                        [[3], true, null, false, []]
                    ],
                    13,
                    [12],
                    null,
                    null,
                    true
                ],
                [12, 13]
            ]]),
        ),
        (
            poll(
                json!({"rs":{"v":[{"i":[7],"s":1},{"i":[7],"cr":1}]}}),
                json!([{"op":"update","min":true,"results":{"v":[{"i":[7],"c":1},{"i":[7],"c":2}]}},observe]),
            ),
            json!([[
                [
                    [[[7], true, 1, true, []], [[7], true, 2, true, []]],
                    null,
                    [],
                    null,
                    null,
                    false
                ],
                []
            ]]),
        ),
    ]);
}

#[test]
fn missing_empty_and_repopulated_voters_take_different_update_paths() {
    let current = json!({"v":[{"s":1,"i":[1],"c":4,"cr":1}],"t":4,"rv":[20],"uns":true,"cvs":true,"sol":"Old"});
    let vote = json!([[[1], true, 4, true, []]]);
    let observe = json!({"op":"results"});
    let update = |min: bool, results: Value| json!({"op":"update","min":min,"results":results});
    let missing = update(true, json!({"t":7}));
    let empty = update(true, json!({"v":[],"t":0,"uns":false,"sol":""}));
    let replace = update(false, json!({"t":7}));
    let populate = update(true, current.clone());
    let start = |actions| poll(json!({"rs":current}), actions);
    check([
        (
            start(json!([missing, observe])),
            json!([[[vote, 7, [], ["Old", [], false], true, false], []]]),
        ),
        (
            start(json!([empty, observe])),
            json!([[[[], 0, [], ["", [], false], false, false], []]]),
        ),
        (
            start(json!([replace, observe, populate, observe])),
            json!([
                [[null, 7, [], null, null, false], []],
                [[vote, 4, [20], ["Old", [], false], true, true], [20]]
            ]),
        ),
        (
            start(json!([empty, populate, observe])),
            json!([[
                [
                    [[[1], false, 4, true, []]],
                    4,
                    [20],
                    ["Old", [], false],
                    true,
                    true
                ],
                [20]
            ]]),
        ),
        (
            start(json!([{"op":"read"},observe,{"op":"original"},observe])),
            json!([
                [[vote, 4, [20], ["Old", [], false], false, true], [20]],
                [[vote, 4, [20], ["Old", [], false], true, true], [20]]
            ]),
        ),
        (
            poll(json!({}), json!([{"op":"read"},observe])),
            json!([[[null, null, [], null, false, false], []]]),
        ),
    ]);
}

fn compare(left: &Value, right: &Value, expected: &Value) -> (Value, Value) {
    (
        poll(left.clone(), json!([{"op":"compare","fields":right}])),
        json!([expected]),
    )
}

#[test]
fn equality_includes_each_poll_field_and_country_and_answer_order() {
    let original = quiz();
    let equal = json!([true, true, true, true, true]);
    let different = json!([false, false, false, true, true]);
    let mut cases = vec![compare(&original, &original, &equal)];
    for key in [
        "pollId", "pb", "kn", "t", "te", "ca", "ic", "dt", "dd", "ph", "oa", "rd", "sa", "hr",
        "cr", "am", "sub", "cnt",
    ] {
        let mut other = original.clone();
        other.as_object_mut().unwrap().remove(key).unwrap();
        cases.push(compare(&original, &other, &different));
    }
    for key in ["ca", "cnt"] {
        let mut other = original.clone();
        other[key].as_array_mut().unwrap().reverse();
        cases.push(compare(&original, &other, &different));
    }
    cases.push(compare(&json!({}), &json!({"ca":[]}), &different));
    cases.push(compare(&json!({}), &json!({"dt":0}), &different));
    cases.push(compare(&json!({}), &json!({"dd":0}), &different));
    check(cases);
}

#[test]
fn nested_option_and_solution_media_entities_and_voter_fields_participate_in_equality() {
    let mut original = quiz();
    original["os"][0]["md"] = json!("unsupported");
    original["os"][0]["et"] = json!([{"start":0,"end":5,"_rawValue":6}]);
    original["os"][0]["d"] = json!(0);
    let option_changed = json!([false, false, false, false, true]);
    let results_changed = json!([false, false, false, true, false]);
    let mut cases = vec![compare(
        &original,
        &original,
        &json!([true, true, true, true, true]),
    )];
    for key in ["t", "et", "i", "md", "d", "ab"] {
        let mut other = original.clone();
        other["os"][0].as_object_mut().unwrap().remove(key).unwrap();
        cases.push(compare(&original, &other, &option_changed));
        cases.push(compare(&other, &original, &option_changed));
    }
    let mut reversed = original.clone();
    reversed["os"].as_array_mut().unwrap().reverse();
    cases.push(compare(&original, &reversed, &option_changed));
    for key in ["v", "t", "rv", "sol", "solent", "solmd", "uns", "cvs"] {
        let mut other = original.clone();
        other["rs"].as_object_mut().unwrap().remove(key).unwrap();
        cases.push(compare(&original, &other, &results_changed));
        cases.push(compare(&other, &original, &results_changed));
    }
    for key in ["s", "i", "c", "cr", "orv"] {
        let mut other = original.clone();
        other["rs"]["v"][0]
            .as_object_mut()
            .unwrap()
            .remove(key)
            .unwrap();
        cases.push(compare(&original, &other, &results_changed));
    }
    for results in [
        json!({"v":[]}),
        json!({"t":0}),
        json!({"uns":false}),
        json!({"sol":""}),
    ] {
        cases.push(compare(
            &json!({}),
            &json!({"rs":results}),
            &results_changed,
        ));
    }
    check(cases);
}
