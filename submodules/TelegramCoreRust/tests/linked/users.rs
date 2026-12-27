use crate::common::batch;
use serde_json::{json, Value};

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = batch("linked-users", &inputs);
    for ((input, expected), observed) in inputs.iter().zip(expected).zip(actual) {
        assert_eq!(observed, expected, "linked-users input {input}");
    }
}

fn user(fields: Value, actions: Value) -> Value {
    json!({"fields": fields, "actions": actions})
}

fn profile() -> Value {
    json!({
        "i":420, "ah":-9_000_000_000_i64, "aht":1, "fn":"Renée", "ln":"森",
        "un":"legacy_name", "p":"+12025550134", "fl":17, "sth":true, "nclr":4,
        "bgem":43, "pclr":3, "pgem":59, "ssc":9, "vfid":67
    })
}

fn identity() -> Value {
    json!([
        420,
        ["genericPublic", -9_000_000_000_i64],
        "Renée",
        "森",
        "+12025550134",
        "legacy_name",
        null,
        null,
        17,
        67
    ])
}

#[test]
fn names_distinguish_absent_empty_and_whitespace_before_phone_fallback() {
    check(
        [
            (profile(), json!(["Renée 森", "Renée"])),
            (json!({"fn":"Renée","p":"123"}), json!(["Renée", "Renée"])),
            (json!({"ln":"森","p":"123"}), json!(["森", "森"])),
            (
                json!({"p":"+12025550134"}),
                json!(["+12025550134", "+12025550134"]),
            ),
            (json!({"p":""}), json!(["", ""])),
            (json!({"un":"alias"}), json!(["", ""])),
            (json!({"fn":"","ln":"森","p":"123"}), json!([" 森", ""])),
            (json!({"fn":"A","ln":""}), json!(["A ", "A"])),
            (json!({"fn":"","ln":""}), json!([" ", ""])),
            (json!({"ln":"","p":"123"}), json!(["", ""])),
            (json!({"fn":" A ","ln":"🪐"}), json!([" A  🪐", " A "])),
        ]
        .into_iter()
        .map(|(fields, expected)| (user(fields, json!([{"op":"display"}])), json!([expected]))),
    );
}

#[test]
fn index_uses_alias_order_including_inactive_duplicates_then_legacy_name() {
    let index = json!({"op":"index"});
    let aliases =
        json!([{"f":2,"un":"public_name"},{"f":1,"un":"reserved_name"},{"f":0,"un":"public_name"}]);
    check([
        (
            user(
                profile(),
                json!([
                    index,{"op":"names","last":"森"},{"op":"aliases","value":aliases},index,{"op":"accounts"},
                    {"op":"aliases","value":[]},index,{"op":"username","value":null},index
                ]),
            ),
            json!([
                [
                    "Renée",
                    "森",
                    ["legacy_name"],
                    "+12025550134",
                    false,
                    "Renée森",
                    "森Renée"
                ],
                [
                    "",
                    "森",
                    ["public_name", "reserved_name", "public_name"],
                    "+12025550134",
                    false,
                    "森",
                    "森"
                ],
                [
                    [["public_name", 2], ["reserved_name", 1], ["public_name", 0]],
                    null,
                    null
                ],
                ["", "森", ["legacy_name"], "+12025550134", false, "森", "森"],
                ["", "森", [], "+12025550134", false, "森", "森"]
            ]),
        ),
        (
            user(json!({}), json!([index])),
            json!([["", "", [], null, true, "", ""]]),
        ),
        (
            user(json!({"un":"","p":""}), json!([index])),
            json!([["", "", [], "", true, "", ""]]),
        ),
        (
            user(json!({"p":"123"}), json!([index])),
            json!([["", "", [], "123", false, "", ""]]),
        ),
        (
            user(json!({"un":"x"}), json!([index])),
            json!([["", "", ["x"], null, false, "", ""]]),
        ),
        (
            user(json!({"un":"x","uns":[{"f":0,"un":""}]}), json!([index])),
            json!([["", "", [""], null, false, "", ""]]),
        ),
    ]);
}

#[test]
fn user_bot_and_alias_flags_keep_distinct_bit_layouts_and_sidebar_alias() {
    check([
        (
            user(json!({}), json!([{"op":"userFlags"}])),
            json!([{
                "empty":0,"isVerified":1,"isSupport":2,"isScam":4,"isFake":8,"isPremium":16,
                "isCloseFriend":32,"requirePremium":64,"mutualContact":128,"requireStars":256
            }]),
        ),
        (
            user(json!({}), json!([{"op":"botFlags"}])),
            json!([{
                "empty":0,"hasAccessToChatHistory":1,"worksWithGroups":2,
                "requiresGeolocationForInlineRequests":8,"canBeAddedToAttachMenu":16,"canEdit":32,
                "isBusiness":64,"hasWebApp":128,"hasForum":256,"forumManagedByUser":512,
                "canManageBots":1024,"isGuestChat":2048,"isGuardBot":4096,"forumSidebar":8192,
                "displayForumAsSidebar":8192
            }]),
        ),
        (
            user(json!({}), json!([{"op":"aliasFlags"}])),
            json!([{"isEditable":1,"isActive":2}]),
        ),
    ]);
}

#[test]
fn identity_copies_link_and_unlink_communities_without_mutating_the_original() {
    let linked = 8_589_934_673_i64;
    let inspect = json!({"op":"identity"});
    let compare = json!({"op":"compare"});
    let hash = json!(["genericPublic", -9_000_000_000_i64]);
    check([
        (
            user(
                profile(),
                json!([
                    {"op":"names","first":"Lin","last":null},{"op":"phone","value":null},
                    {"op":"username","value":"lin_new"},{"op":"community","value":linked},
                    compare,inspect,{"op":"roundtrip"},inspect,{"op":"community","value":null},inspect,
                    {"op":"original"},compare,inspect
                ]),
            ),
            json!([
                [false, false, false],
                [420, hash, "Lin", null, null, "lin_new", linked, linked, 17, 67],
                [420, hash, "Lin", null, null, "lin_new", linked, linked, 17, 67],
                [420, hash, "Lin", null, null, "lin_new", null, null, 17, 67],
                [true, true, true],
                identity()
            ]),
        ),
        (
            user(
                profile(),
                json!([{"op":"community","value":linked},{"op":"community","value":null},compare,inspect]),
            ),
            json!([[false, true, true], identity()]),
        ),
    ]);
}

#[test]
fn legacy_access_hash_defaults_to_personal_and_zero_hash_discards_the_tag() {
    let linked = 8_589_934_673_i64;
    let stored = json!({"op":"stored","int":["aht","fl","nclr"],"long":["i","ah","lcid"],"nil":["bi","emjs","sth","nclr","lcid"]});
    let inspect = json!({"op":"identity"});
    check([
        (
            user(
                json!({"i":420,"ah":-9_000_000_001_i64,"un":"legacy_only","sth":false,"lcid":linked}),
                json!([inspect,stored,{"op":"index"},{"op":"accounts"},{"op":"profile"}]),
            ),
            json!([
                [
                    420,
                    ["personal", -9_000_000_001_i64],
                    null,
                    null,
                    null,
                    "legacy_only",
                    linked,
                    linked,
                    0,
                    null
                ],
                [
                    [0, 0, null],
                    [420, -9_000_000_001_i64, linked],
                    [true, true, false, true, false]
                ],
                ["", "", ["legacy_only"], null, false, "", ""],
                [[], null, null],
                [false, null, null, null, null, null]
            ]),
        ),
        (
            user(
                json!({"i":9,"ah":0,"aht":1}),
                json!([stored,{"op":"roundtrip"},inspect]),
            ),
            json!([
                [
                    [null, 0, null],
                    [9, null, null],
                    [true, true, true, true, true]
                ],
                [9, null, null, null, null, null, null, null, 0, null]
            ]),
        ),
        (
            user(json!({"ah":i64::MAX,"aht":-2}), json!([stored, inspect])),
            json!([
                [
                    [1, 0, null],
                    [0, i64::MAX, null],
                    [true, true, true, true, true]
                ],
                [
                    0,
                    ["genericPublic", i64::MAX],
                    null,
                    null,
                    null,
                    null,
                    null,
                    null,
                    0,
                    null
                ]
            ]),
        ),
    ]);
}

#[test]
fn postbox_preserves_nested_flags_aliases_bot_fields_and_status() {
    let mut fields = profile();
    fields["fl"] = json!(0x4000_0011);
    fields["bi"] = json!({"f":8193,"ip":"Search updates"});
    fields["uns"] = json!([{"f":3,"un":"active_name"},{"f":0x4000_0002,"un":"other"}]);
    fields["emjs"] = json!({"fileId":501,"expirationDate":876});
    let actions = json!([
        {"op":"stored","int":["aht","fl","nclr","pclr","ssc"],"long":["bgem","pgem","vfid"],"nil":["bi","emjs","clclr"]},
        {"op":"roundtrip"},{"op":"compare"},{"op":"accounts"},{"op":"profile"},{"op":"media"},{"op":"display"}
    ]);
    check([
        (
            user(fields, actions),
            json!([
                [[1,0x4000_0011,4,3,9],[43,59,67],[false,false,true]],
                [false,true,true],[[["active_name",3],["other",0x4000_0002]],8193,"Search updates"],
                [true,4,43,3,59,9],
                [{"content":{"discriminator":0,"fileId":501},"expirationDate":876},876,[[5,501],[5,43],[5,59]]],
                ["Renée 森","Renée"]
            ]),
        ),
        (
            user(
                json!({"fl":i32::MIN,"bi":{"f":-1},"nclr":91,"pclr":-7,"sth":false,"ssc":0}),
                json!([{"op":"roundtrip"},{"op":"accounts"},{"op":"profile"},{"op":"identity"}]),
            ),
            json!([
                [[], -1, null],
                [false, 91, null, -7, null, 0],
                [0, null, null, null, null, null, null, null, i32::MIN, null]
            ]),
        ),
    ]);
}

#[test]
fn profile_updates_clear_optional_values_and_keep_identity_and_subscriber_count() {
    let view = json!({"op":"profile"});
    let media = json!({"op":"media"});
    let changed = json!([null, 6, null, null, 502, 9]);
    check([
        (
            user(
                profile(),
                json!([
                    {"op":"status","value":{"fileId":501,"expirationDate":-4}},
                    {"op":"setFlags","value":288},{"op":"hidden","value":null},
                    {"op":"nameColor","value":6},{"op":"background","value":null},
                    {"op":"profileColor","value":null},{"op":"profileBackground","value":502},
                    view,media,{"op":"identity"},{"op":"roundtrip"},view,
                    {"op":"original"},view,media,{"op":"identity"}
                ]),
            ),
            json!([
                changed,[{"content":{"discriminator":0,"fileId":501},"expirationDate":-4},0,[[5,501],[5,502]]],
                [420,["genericPublic",-9_000_000_000_i64],"Renée","森","+12025550134","legacy_name",null,null,288,67],
                changed,[true,4,43,3,59,9],[null,null,[[5,43],[5,59]]],identity()
            ]),
        ),
        (
            user(
                profile(),
                json!([
                    {"op":"profileColor","value":0},{"op":"background","value":59},{"op":"hidden","value":false},
                    view,media,{"op":"profileBackground","value":null},{"op":"background","value":null},media
                ]),
            ),
            json!([
                [false, 4, 59, 0, 59, 9],
                [null, null, [[5, 59], [5, 59]]],
                [null, null, null]
            ]),
        ),
    ]);
}

#[test]
fn status_migrates_legacy_ids_prefers_tagged_content_and_orders_gift_media() {
    let id = 9_007_199_254_740_995_i64;
    let gift = json!({"discriminator":1,"id":19,"fileId":55,"patternFileId":67,"title":"Comet",
                      "slug":"comet-19","innerColor":-1,"outerColor":2,"patternColor":3,"textColor":4});
    let media = json!({"op":"media"});
    let status = |value: Value| user(json!({}), json!([{"op":"status","value":value},media]));
    check([
        (
            status(json!({"fileId":id,"expirationDate":17})),
            json!([[{"content":{"discriminator":0,"fileId":id},"expirationDate":17},17,[[5,id]]]]),
        ),
        (
            status(json!({"fileId":34,"content":{"discriminator":0,"fileId":45}})),
            json!([[{"content":{"discriminator":0,"fileId":45}},null,[[5,45]]]]),
        ),
        (
            status(json!({})),
            json!([[{"content":{"discriminator":0,"fileId":0}},null,[[5,0]]]]),
        ),
        (
            status(json!({"fileId":11,"expirationDate":0})),
            json!([[{"content":{"discriminator":0,"fileId":11},"expirationDate":0},0,[[5,11]]]]),
        ),
        (
            user(
                profile(),
                json!([
                    {"op":"status","value":{"content":gift,"expirationDate":i32::MAX}},
                    {"op":"roundtrip"},media,{"op":"status","value":null},media
                ]),
            ),
            json!([
                [{"content":gift,"expirationDate":i32::MAX},i32::MAX,[[5,55],[5,67],[5,43],[5,59]]],
                [null,null,[[5,43],[5,59]]]
            ]),
        ),
    ]);
}

#[test]
fn profile_representations_preserve_order_bytes_and_flags_across_postbox() {
    let small = json!({"w":40,"h":50,"id":21,"sizes":[42],"video":false,"personal":true,"type":0});
    let large = json!({"w":320,"h":400,"id":22,"sizes":[4,8,16],"bytes":[0,255,3],"video":true,"personal":false,"type":2});
    let photos = json!({"op":"photos"});
    let compare = json!({"op":"compare"});
    let expected = json!([
        [40, 50, 21, [42], null, false, true, 0],
        [320, 400, 22, [4, 8, 16], [0, 255, 3], true, false, 2]
    ]);
    check([
        (
            user(
                profile(),
                json!([
                    {"op":"photo","value":[small,large]},photos,compare,{"op":"roundtrip"},photos,
                    {"op":"identity"},{"op":"photo","value":[]},photos,compare,{"op":"original"},photos
                ]),
            ),
            json!([
                expected,
                [false, false, false],
                expected,
                identity(),
                [],
                [false, true, true],
                []
            ]),
        ),
        (
            user(
                profile(),
                json!([{"op":"photo","value":[large]},photos,{"op":"original"},photos]),
            ),
            json!([
                [[320, 400, 22, [4, 8, 16], [0, 255, 3], true, false, 2]],
                []
            ]),
        ),
    ]);
}

#[test]
fn avatar_equality_uses_dimensions_and_resource_but_ignores_thumbnail_metadata() {
    let photo = json!({"w":40,"h":50,"id":21,"sizes":[42],"bytes":[2],"video":false,"personal":true,"type":0});
    check(
        [
            ("w", json!(41), json!([[false, false, false]])),
            ("h", json!(51), json!([[false, false, false]])),
            ("id", json!(22), json!([[false, false, false]])),
            ("sizes", json!([4, 8]), json!([[false, true, true]])),
            ("bytes", json!([255]), json!([[false, true, true]])),
            ("video", json!(true), json!([[false, true, true]])),
            ("personal", json!(false), json!([[false, true, true]])),
            ("type", json!(1), json!([[false, true, true]])),
        ]
        .into_iter()
        .map(|(key, value, expected)| {
            let mut changed = photo.clone();
            changed[key] = value;
            (
                user(
                    profile(),
                    json!([
                        {"op":"photo","value":[photo]},{"op":"save"},
                        {"op":"photo","value":[changed]},{"op":"compare"}
                    ]),
                ),
                expected,
            )
        }),
    );
}

#[test]
fn user_equality_ignores_the_legacy_username_but_includes_aliases_and_profile_fields() {
    let mut full = profile();
    full["bi"] = json!({"f":8193,"ip":"Search"});
    full["uns"] = json!([{"f":2,"un":"one"},{"f":1,"un":"two"}]);
    full["emjs"] = json!({"fileId":501,"expirationDate":17});
    full["lcid"] = json!(8_589_934_673_i64);
    let compare = |other: Value| user(full.clone(), json!([{"op":"compare","value":other}]));
    let mut cases = vec![(compare(full.clone()), json!([[false, true, true]]))];
    for key in [
        "i", "ah", "aht", "fn", "ln", "p", "bi", "fl", "emjs", "uns", "sth", "nclr", "bgem",
        "pclr", "pgem", "ssc", "vfid", "lcid",
    ] {
        let mut other = full.clone();
        other.as_object_mut().unwrap().remove(key).unwrap();
        cases.push((compare(other), json!([[false, false, false]])));
    }
    let mut reordered = full.clone();
    reordered["uns"].as_array_mut().unwrap().reverse();
    cases.push((compare(reordered), json!([[false, false, false]])));
    cases.push((
        user(
            profile(),
            json!([{"op":"username","value":"replacement"},{"op":"compare"},{"op":"index"}]),
        ),
        json!([
            [false, true, true],
            [
                "Renée",
                "森",
                ["replacement"],
                "+12025550134",
                false,
                "Renée森",
                "森Renée"
            ]
        ]),
    ));
    check(cases);
}
