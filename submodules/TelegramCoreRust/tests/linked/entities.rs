use crate::common::batch;
use serde_json::{json, Value};

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let results = batch("linked-entities", &inputs);
    for ((input, expected), actual) in inputs.iter().zip(expected).zip(results) {
        assert_eq!(actual, expected, "input {input}");
    }
}

fn entity(start: i32, end: i32, tag: i32) -> Value {
    json!({"start":start,"end":end,"_rawValue":tag})
}

fn kinds(start: i32, end: i32) -> Vec<Value> {
    let mut entities: Vec<_> = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 12, 13, 15, 16, 17, 20]
        .map(|tag| entity(start, end, tag))
        .into();
    for mut payload in [
        json!({"_rawValue":9,"language":"rust"}),
        json!({"_rawValue":10,"url":"https://t.me"}),
        json!({"_rawValue":11,"peerId":71}),
        json!({"_rawValue":14,"cl":true}),
        json!({"_rawValue":14,"cl":false}),
        json!({"_rawValue":18,"f":9007199254740993_i64}),
        json!({"_rawValue":18,"s":{"r":1,"n":"set"},"f":91}),
        json!({"_rawValue":19,"date":-8}),
        json!({"_rawValue":19,"date":123,"format":1}),
        json!({"_rawValue":i32::MAX,"type":-44}),
    ] {
        payload["start"] = json!(start);
        payload["end"] = json!(end);
        entities.push(payload);
    }
    entities
}

#[test]
fn codable_and_postbox_preserve_tags_ranges_and_payloads() {
    check(kinds(2, 9).into_iter().map(|e| {
        (
            json!({"op":"postbox","entity":e,"keys":["start","end","_rawValue"]}),
            json!({"entity":e,"fields":[2,9,e["_rawValue"]],"decoded":e}),
        )
    }));
}

#[test]
fn codable_clamps_ranges_and_distinguishes_defaults_from_invalid_payloads() {
    check(
        [
            (json!({}), entity(0, 0, 0)),
            (json!({"start":8,"end":2,"_rawValue":99}), entity(8, 8, 0)),
            (
                json!({"start":2147483648_i64,"end":7,"_rawValue":"6"}),
                entity(0, 7, 0),
            ),
            (json!({"_rawValue":9,"language":false}), entity(0, 0, 9)),
            (
                json!({"start":4,"end":"5","_rawValue":14}),
                json!({"start":4,"end":4,"_rawValue":14,"cl":false}),
            ),
            (
                json!({"start":-3,"end":1,"_rawValue":10}),
                json!({"start":-3,"end":1,"_rawValue":10,"url":""}),
            ),
            (
                json!({"_rawValue":11}),
                json!({"start":0,"end":0,"_rawValue":11,"peerId":0}),
            ),
            (
                json!({"_rawValue":i32::MAX}),
                json!({"start":0,"end":0,"_rawValue":i32::MAX,"type":0}),
            ),
            (json!({"_rawValue":14,"cl":1}), json!(null)),
            (json!({"_rawValue":18}), json!(null)),
            (json!({"_rawValue":18,"f":"91"}), json!(null)),
            (json!({"_rawValue":19}), json!(null)),
            (json!({"_rawValue":19,"format":"1","date":123}), json!(null)),
            (json!({"_rawValue":19,"date":2147483648_i64}), json!(null)),
        ]
        .map(|(entity, expected)| (json!({"op":"json","entity":entity}), expected)),
    );
}

#[test]
fn postbox_defaults_missing_payloads_and_unknown_tags() {
    check([
        (18, json!({"start":0,"end":0,"_rawValue":18,"f":0})),
        (19, json!({"start":0,"end":0,"_rawValue":19,"date":0})),
        (-1, entity(0, 0, 0)),
    ].map(|(tag, e)| (
        json!({"op":"postbox","fields":{"_rawValue":tag},"keys":["_rawValue","start","end"]}),
        json!({"entity":e,"fields":[e["_rawValue"],0,0],"decoded":e}),
    )));
}

#[test]
fn wire_ranges_clamp_each_operand_before_bounding_the_end() {
    check(
        [
            (2, 3, [2, 5]),
            (i32::MAX - 2, 2, [i32::MAX - 2, i32::MAX]),
            (i32::MAX - 2, 3, [i32::MAX - 2, i32::MAX]),
            (i32::MAX, i32::MAX, [i32::MAX, i32::MAX]),
            (i32::MIN, i32::MAX, [0, i32::MAX]),
            (i32::MIN, i32::MIN, [0, 0]),
            (3, i32::MIN, [3, 3]),
            (3, 0, [3, 3]),
        ]
        .map(|(offset, length, range)| {
            (
                json!({"op":"wireRange","offset":offset,"length":length}),
                json!(range),
            )
        }),
    );
}

#[test]
fn postbox_recovers_inverted_bounds_and_preserves_negative_stored_starts() {
    let cases = [
        (json!({"start":i32::MAX,"end":i32::MIN}), i32::MAX, i32::MAX),
        (json!({"start":-2,"end":i32::MIN}), -2, -2),
        (json!({"start":i32::MIN,"end":-2}), i32::MIN, -2),
        (json!({"start":7}), 7, 7),
        (json!({"end":-1}), 0, 0),
    ];
    check(cases.map(|(mut fields, start, end)| {
        fields["_rawValue"] = json!(6);
        let stored = entity(start, end, 6);
        (
            json!({"op":"postbox","fields":fields,"keys":["start","end","_rawValue"]}),
            json!({"entity":stored,"fields":[start,end,6],"decoded":stored}),
        )
    }));
}

#[test]
fn both_codecs_prefer_relative_then_short_formats_and_drop_unknown_bits() {
    check(
        [
            (0, 0),
            (63, 1),
            (62, 42),
            (20, 20),
            (98, 34),
            (16, 16),
            (64, 0),
            (-1, 1),
        ]
        .into_iter()
        .flat_map(|(bits, canonical)| {
            let fields = json!({"start":2,"end":5,"_rawValue":19,"format":bits,"date":123});
            let e = json!({"start":2,"end":5,"_rawValue":19,"format":canonical,"date":123});
            [
                (json!({"op":"json","entity":fields}), e.clone()),
                (
                    json!({"op":"postbox","fields":fields,"keys":["format","date"]}),
                    json!({"entity":e,"fields":[canonical,123],"decoded":e}),
                ),
            ]
        }),
    );
}

#[test]
fn clipping_rebases_in_input_order_and_ignores_empty_and_touching_ranges() {
    let entities = json!([
        entity(8,15,7),entity(0,4,6),{"start":1,"end":20,"_rawValue":10,"url":"link"},
        entity(2,7,8),entity(10,12,1),entity(5,5,6),entity(4,10,15),entity(8,15,7)
    ]);
    check([
        (
            json!({"op":"clip","entities":entities,"at":4,"length":6,"quote":false}),
            json!([entity(4,6,7),{"start":0,"end":6,"_rawValue":10,"url":"link"},entity(0,3,8),entity(0,6,15),entity(4,6,7)]),
        ),
        (
            json!({"op":"clip","entities":entities,"at":6,"length":0,"quote":false}),
            json!([]),
        ),
        (
            json!({"op":"clip","entities":entities,"at":20,"length":1,"quote":false}),
            json!([]),
        ),
    ]);
}

#[test]
fn quoting_filters_every_kind_while_preserving_custom_emoji_payloads() {
    check([
        (
            json!({"op":"clip","entities":kinds(2,6),"at":3,"length":2,"quote":true}),
            json!([entity(0,2,6),entity(0,2,7),entity(0,2,13),entity(0,2,15),entity(0,2,17),
             {"start":0,"end":2,"_rawValue":18,"f":9007199254740993_i64},
             {"start":0,"end":2,"_rawValue":18,"s":{"r":1,"n":"set"},"f":91}]),
        ),
        (
            json!({"op":"clip","entities":kinds(2,6),"at":3,"length":2,"quote":false}),
            json!(kinds(0, 2)),
        ),
    ]);
}

#[test]
fn quote_limit_uses_numeric_configuration_only() {
    check(
        [
            (json!({}), 1024),
            (
                json!({"data":{"r":5,"v":[{"k":"quote_length_max"},{"r":1,"v":37.75}]}}),
                37,
            ),
            (
                json!({"data":{"r":5,"v":[{"k":"quote_length_max"},{"r":2,"v":"37"}]}}),
                1024,
            ),
        ]
        .map(|(config, expected)| (json!({"op":"quoteLimit","config":config}), json!(expected))),
    );
}

#[test]
fn trimming_removes_spaces_and_line_feeds_before_counting_utf16_units() {
    let entities = json!([entity(0,9,6),{"start":2,"end":4,"_rawValue":18,"f":80},entity(4,7,8)]);
    check([
        (
            json!({"op":"trim","text":" \n🚀abc \n","limit":3,"entities":entities}),
            json!({"text":"🚀a","entities":[entity(0,3,6),{"start":0,"end":2,"_rawValue":18,"f":80},entity(2,3,8)]}),
        ),
        (
            json!({"op":"trim","text":" \n🚀abc \n","limit":9,"entities":entities}),
            json!({"text":"🚀abc","entities":[entity(0,5,6),{"start":0,"end":2,"_rawValue":18,"f":80},entity(2,5,8)]}),
        ),
        (
            json!({"op":"trim","text":" \n \n","limit":2,"entities":entities}),
            json!({"text":"","entities":[]}),
        ),
        (
            json!({"op":"trim","text":"🚀x","limit":1,"entities":[entity(0,2,6)]}),
            json!({"text":"\u{fffd}","entities":[entity(0,1,6)]}),
        ),
        (
            json!({"op":"trim","text":"abc","limit":0,"entities":entities}),
            json!({"text":"","entities":[]}),
        ),
        (
            json!({"op":"trim","text":"","limit":5,"entities":[]}),
            json!({"text":"","entities":[]}),
        ),
        (
            json!({"op":"trim","text":" \tA\r\n ","limit":9,"entities":[entity(1,4,8)]}),
            json!({"text":"\tA\r","entities":[entity(0,3,8)]}),
        ),
        (
            json!({"op":"trim","text":"a b","limit":2,"entities":[entity(1,3,7)]}),
            json!({"text":"a ","entities":[entity(1,2,7)]}),
        ),
        (
            json!({"op":"trim","text":"e\u{301}x","limit":1,"entities":[entity(0,2,6)]}),
            json!({"text":"e","entities":[entity(0,1,6)]}),
        ),
    ]);
}

#[test]
fn stored_attributes_preserve_repeated_mentions_and_deduplicate_emoji_media() {
    let mention = json!({"start":0,"end":2,"_rawValue":11,"peerId":3});
    let emoji = json!({"start":2,"end":4,"_rawValue":18,"f":90});
    let entities =
        json!([mention,emoji,{"start":4,"end":5,"_rawValue":11,"peerId":7},emoji,mention]);
    check([
        (
            json!({"op":"attribute","entities":entities}),
            json!({"entities":entities,"peers":[3,7,3],"entityPeers":[[3],[],[7],[],[3]],"media":[[5,90]]}),
        ),
        (
            json!({"op":"attribute","entities":[]}),
            json!({"entities":[],"peers":[],"entityPeers":[],"media":[]}),
        ),
    ]);
}
