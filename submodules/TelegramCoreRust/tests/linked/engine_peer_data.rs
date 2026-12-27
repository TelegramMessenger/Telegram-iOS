use crate::common::batch;
use serde_json::{json, Value};

fn channel(id: i64) -> i64 {
    (2 << 32) | id
}

fn group(id: i64) -> i64 {
    (1 << 32) | id
}

fn secret(id: i64) -> i64 {
    (3 << 32) | id
}

fn user(id: i64, flags: u32) -> Value {
    json!({"kind":"user","id":id,"flags":flags})
}

fn peers(rows: Vec<Value>) -> Value {
    json!({"op":"peers","rows":rows})
}

fn cache(rows: Vec<Value>) -> Value {
    json!({"op":"cache","rows":rows})
}

fn query(ids: &[i64], items: &[&str]) -> Value {
    json!({"op":"query","ids":ids,"items":items})
}

#[test]
fn real_peer_views_resolve_secret_and_monoforum_links_and_preserve_missing_peers() {
    super::require_linked_backend();
    let (primary, forum, orphan) = (channel(81), channel(82), channel(83));
    let (secret, unresolved) = (secret(6), secret(7));
    let ids = [11, secret, forum, orphan, unresolved, 404];
    let items = [
        "peer",
        "main",
        "rendered",
        "presence",
        "contact",
        "autoTranslate",
    ];
    let inputs = [json!({"actions":[
        peers(vec![
            user(11, 0),
            json!({"kind":"channel","id":primary,"title":"Parent","hash":1081}),
            json!({"kind":"channel","id":forum,"title":"Replies","hash":1082,"flags":(1 << 13) | (1 << 12),"linked":primary}),
            json!({"kind":"channel","id":orphan,"title":"Orphan","hash":1083,"flags":(1 << 13),"linked":channel(84)}),
            json!({"kind":"secret","id":secret,"regular":11,"hash":12,"created":10}),
            json!({"kind":"secret","id":unresolved,"regular":12,"hash":14,"created":20}),
        ]),
        {"op":"presence","id":11,"until":9999,"activity":123},
        {"op":"contacts","ids":[11]},
        {"op":"notifications","id":11,"settings":{"until":2147483647,"sound":null,"previews":false}},
        query(&ids, &items),
        query(&[11, 404], &["notifications"]),
        peers(vec![
            user(12, 0),
            json!({"kind":"channel","id":channel(84),"title":"Restored parent","hash":1084}),
        ]),
        query(&[orphan, unresolved], &["main", "rendered", "presence"]),
    ]})];
    assert_eq!(
        batch("linked-engine_peer_data", &inputs),
        vec![json!([
            true,
            true,
            true,
            true,
            [
                [11, secret, forum, orphan, unresolved, null],
                [11, 11, forum, orphan, null, null],
                [
                    [11, [11], 11],
                    [secret, [11, secret], 11],
                    [forum, [primary, forum], primary],
                    null,
                    null,
                    null
                ],
                [
                    [123, ["present", 9999]],
                    [123, ["present", 9999]],
                    null,
                    null,
                    null,
                    null
                ],
                [true, false, false, false, false, false],
                [false, false, true, false, false, false]
            ],
            [[
                [2147483647, "none", "hide"],
                ["unmuted", "default", "default"]
            ]],
            true,
            [
                [orphan, 12],
                [
                    [orphan, [orphan, channel(84)], channel(84)],
                    [unresolved, [12, unresolved], 12]
                ],
                [null, null]
            ]
        ])]
    );
}

#[test]
fn channel_and_legacy_group_cache_items_preserve_known_empty_and_unknown_values() {
    super::require_linked_backend();
    let (current, no_discussion, unknown_discussion) = (channel(81), channel(82), channel(83));
    let (legacy, empty, unknown_group) = (group(61), group(66), group(67));
    let ids = [current, legacy, empty, unknown_group, 11, 404];
    let inputs = [json!({"actions":[
        peers(vec![
            user(11, 0),
            json!({"kind":"channel","id":current,"title":"Current","hash":1081,"price":{"value":21,"nanos":0}}),
            json!({"kind":"group","id":legacy,"title":"Legacy","count":600}),
        ]),
        cache(vec![
            json!({"kind":"channel","id":current,"about":"Channel about","count":83,"photo":27,"discussion":legacy,"price":{"value":99,"nanos":0}}),
            json!({"kind":"channel","id":no_discussion,"discussion":null}),
            json!({"kind":"channel","id":unknown_discussion}),
            json!({"kind":"group","id":legacy,"version":3,"participants":[
                {"role":"creator","id":17,"rank":"Owner"},
                {"role":"admin","id":18,"inviter":17,"date":90},
                {"role":"member","id":11,"inviter":18,"date":91,"rank":"Member"},
            ]}),
            json!({"kind":"group","id":empty,"version":2,"participants":[]}),
            json!({"kind":"group","id":unknown_group}),
            json!({"kind":"user","id":11,"about":"User about","price":{"value":19,"nanos":125000000}}),
        ]),
        query(&ids, &["count","about","photo","participants","paidStars","channelPrice"]),
        query(&[current,no_discussion,unknown_discussion,legacy,404], &["discussion"]),
        cache(vec![
            json!({"kind":"group","id":legacy,"version":4,"participants":[]}),
            json!({"kind":"group","id":empty}),
            json!({"kind":"channel","id":current}),
        ]),
        query(&[current,legacy,empty], &["count","participants","discussion","paidStars"]),
    ]})];
    assert_eq!(
        batch("linked-engine_peer_data", &inputs),
        vec![json!([
            true,true,
            [
                [83,3,0,null,null,null],
                [["known","Channel about"],["known",null],["known",null],["known",null],["known","User about"],["unknown"]],
                [["known",27],["known",null],["known",null],["known",null],["unknown"],["unknown"]],
                [["unknown"],["known",[["creator",17,"Owner"],["admin",18,17,90,null],["member",11,18,91,"Member"]]],["known",[]],["unknown"],["unknown"],["unknown"]],
                [{"value":21,"nanos":0},null,null,null,{"value":19,"nanos":125000000},null],
                [{"value":21,"nanos":0},null,null,null,null,null],
            ],
            [[["known",legacy],["known",null],["unknown"],["unknown"],["unknown"]]],
            true,
            [
                [null,0,null],
                [["unknown"],["known",[]],["unknown"]],
                [["unknown"],["unknown"],["unknown"]],
                [{"value":21,"nanos":0},null,null]
            ]
        ])]
    );
}

#[test]
fn cached_capabilities_vary_by_peer_kind_and_boost_threshold() {
    super::require_linked_backend();
    let (current, legacy) = (channel(81), group(61));
    let ids = [current, 11, legacy, 404];
    let inputs = [None, Some(3), Some(4), Some(5)].map(|applied| {
        json!({"actions":[
            peers(vec![
                user(11, 0),
                json!({"kind":"channel","id":current,"title":"Current","hash":1081,"flags":1 << 8}),
                json!({"kind":"group","id":legacy,"title":"Legacy","count":600,"flags":1 << 4}),
            ]),
            cache(vec![
                json!({"kind":"channel","id":current,"flags":1 << 8,"boostsNeeded":4,"boostsApplied":applied}),
                json!({"kind":"user","id":11,"flags":(1 << 8) | (1 << 9)}),
                json!({"kind":"group","id":legacy,"flags":1 << 1}),
            ]),
            query(&ids, &["canAvoidRestrictions","copyProtection","myCopyProtection","translationHidden"]),
            cache(vec![json!({"kind":"channel","id":current,"boostsApplied":applied})]),
            query(&[current], &["canAvoidRestrictions","copyProtection","translationHidden"]),
        ]})
    });
    let expected = [false, false, true, true].map(|unrestricted| {
        json!([
            true,
            true,
            [
                [unrestricted, true, true, true],
                [true, true, true, false],
                [false, true, false, false],
                [true, false, true, false]
            ],
            true,
            [[true], [true], [false]]
        ])
    });
    assert_eq!(batch("linked-engine_peer_data", &inputs), expected.to_vec());
}

#[test]
fn cached_user_profile_reads_keep_unknown_photos_and_independent_restrictions() {
    super::require_linked_backend();
    let channel = channel(81);
    let ids = [11, 12, 13, channel];
    let items = [
        "photo",
        "personalPhoto",
        "publicPhoto",
        "blocked",
        "storiesBlocked",
        "videoCalls",
        "voiceCalls",
        "voiceMessages",
        "commonGroups",
    ];
    let inputs = [json!({"actions":[
        peers(vec![user(11, 0), user(12, 0), user(13, 0), json!({"kind":"channel","id":channel,"title":"Channel","hash":1081})]),
        cache(vec![
            json!({"kind":"user","id":11,"flags":1 << 1,"blocked":true,"photo":31,"personalPhoto":null,"publicPhoto":32,
                "videoCalls":true,"callsPrivate":true,"voiceMessages":false,"commonGroups":16}),
            json!({"kind":"user","id":13,"photo":null}),
            json!({"kind":"channel","id":channel}),
        ]),
        query(&ids, &items),
        cache(vec![
            json!({"kind":"user","id":11,"blocked":true,"photo":null,"personalPhoto":33}),
            json!({"kind":"user","id":12,"flags":1 << 1}),
            json!({"kind":"user","id":13}),
        ]),
        query(&[11,12,13], &["photo","personalPhoto","publicPhoto","blocked","storiesBlocked","commonGroups"]),
    ]})];
    assert_eq!(
        batch("linked-engine_peer_data", &inputs),
        vec![json!([
            true,
            true,
            [
                [["known", 31], ["unknown"], ["known", null], ["known", null]],
                [["known", null], ["unknown"], ["unknown"], ["unknown"]],
                [["known", 32], ["unknown"], ["unknown"], ["unknown"]],
                [["known", true], ["unknown"], ["known", false], ["unknown"]],
                [["known", true], ["unknown"], ["known", false], ["unknown"]],
                [true, false, false, false],
                [false, true, true, true],
                [false, true, true, true],
                [16, null, 0, null]
            ],
            true,
            [
                [["known", null], ["unknown"], ["unknown"]],
                [["known", 33], ["unknown"], ["unknown"]],
                [["unknown"], ["unknown"], ["unknown"]],
                [["known", true], ["known", false], ["known", false]],
                [["known", false], ["known", true], ["known", false]],
                [0, 0, 0]
            ]
        ])]
    );
}

#[test]
fn premium_requirement_reacts_to_both_target_cache_and_account_updates() {
    super::require_linked_backend();
    let owner = 1000;
    let channel = channel(81);
    let ids = [owner, 11, 12, 13, 14, channel, 404];
    let query = query(&ids, &["premiumRequired"]);
    let inputs = [json!({"actions":[
        peers(vec![
            user(owner, 1 << 6), user(11, 1 << 6), user(12, 1 << 6),
            user(13, 1 << 6), user(14, 0), json!({"kind":"channel","id":channel,"title":"Channel","hash":1081}),
        ]),
        cache(vec![
            json!({"kind":"user","id":owner,"flags":1 << 3}),
            json!({"kind":"user","id":12,"flags":1 << 3}),
            json!({"kind":"user","id":13}),
            json!({"kind":"user","id":14,"flags":1 << 3}),
        ]),
        query,
        peers(vec![user(owner, 1 << 4)]),
        query,
        cache(vec![json!({"kind":"user","id":13,"flags":1 << 3}),json!({"kind":"user","id":11})]),
        peers(vec![user(owner, 0), user(14, 1 << 6)]),
        query,
    ]})];
    assert_eq!(
        batch("linked-engine_peer_data", &inputs),
        vec![json!([
            true,
            true,
            [[false, true, true, false, false, false, false]],
            true,
            [[false, false, false, false, false, false, false]],
            true,
            true,
            [[false, false, true, true, true, false, false]]
        ])]
    );
}

fn thread_query(peer: i64, thread: i64) -> Value {
    json!({"id":peer,"thread":thread})
}

#[test]
fn thread_queries_keep_both_key_parts_and_default_after_corruption_or_removal() {
    super::require_linked_backend();
    let (a, b) = (channel(81), channel(82));
    let long = 4_294_967_372_i64;
    let keys = [
        thread_query(a, 76),
        thread_query(b, 76),
        thread_query(a, long),
        thread_query(a, 77),
    ];
    let query = json!({"op":"queryThreads","rows":keys});
    let custom_settings = json!({"until":10200,"sound":807,"previews":false});
    let original = json!({"kind":"topic","id":a,"thread":76,"title":"Original","author":31,"created":32,
        "icon":9,"color":47,"owned":true,"closed":true,"hidden":true,"feeRemoved":true,
        "unread":4,"marked":true,"incoming":23,"known":70,"outgoing":40,"settings":custom_settings,
        "message":{"id":101,"timestamp":7200,"text":"First"}});
    let elsewhere = json!({"kind":"topic","id":b,"thread":76,"title":"Elsewhere","author":32,"created":33,
        "icon":9,"color":47,"owned":false,"closed":false,"hidden":false,"feeRemoved":false,
        "unread":4,"marked":false,"incoming":23,"known":70,"outgoing":40,
        "message":{"id":101,"timestamp":7200,"text":"Second"}});
    let long_thread = json!({"kind":"topic","id":a,"thread":long,"title":"Long key","author":33,"created":34,
        "icon":9,"color":47,"owned":false,"closed":false,"hidden":false,"feeRemoved":false,
        "unread":4,"marked":false,"incoming":23,"known":70,"outgoing":40,
        "message":{"id":102,"timestamp":7200,"text":"Long"}});
    let renamed = json!({"kind":"topic","id":a,"thread":76,"title":"Renamed","author":31,"created":32,
        "color":80,"owned":true,"closed":false,"hidden":true,"feeRemoved":true,
        "unread":0,"marked":true,"incoming":74,"known":70,"outgoing":40,"settings":custom_settings});
    let inputs = [json!({"actions":[
        {"op":"threads","rows":[original,elsewhere,long_thread,
            {"kind":"unrelated","id":a,"thread":77,"value":true,"unread":1,"marked":true,"until":9211,"outgoing":30,
                "message":{"id":103,"timestamp":7200,"text":"Unreadable data"}}
        ]},
        query,
        {"op":"threads","rows":[renamed,{"kind":"remove","id":a,"thread":long}]},
        query,
        {"op":"threads","rows":[{"kind":"remove","id":a,"thread":76}]},
        query,
    ]})];
    let defaults = json!(["unmuted", "default", "default"]);
    let muted = json!([10200, ["cloud", 807], "hide"]);
    let other = json!([
        b,
        76,
        [
            "Elsewhere",
            32,
            9,
            47,
            false,
            false,
            false,
            false,
            4,
            false,
            23,
            70,
            40,
            33
        ],
        defaults
    ]);
    let long_removed = json!([a, long, null, defaults]);
    let malformed = json!([a, 77, null, defaults]);
    assert_eq!(
        batch("linked-engine_peer_data", &inputs),
        vec![json!([
            true,
            [
                [
                    a,
                    76,
                    ["Original", 31, 9, 47, true, true, true, true, 4, true, 23, 70, 40, 32],
                    muted
                ],
                other,
                [
                    a,
                    long,
                    ["Long key", 33, 9, 47, false, false, false, false, 4, false, 23, 70, 40, 34],
                    defaults
                ],
                malformed
            ],
            true,
            [
                [
                    a,
                    76,
                    ["Renamed", 31, null, 80, true, false, true, true, 0, true, 74, 70, 40, 32],
                    muted
                ],
                other,
                long_removed,
                malformed
            ],
            true,
            [[a, 76, null, defaults], other, long_removed, malformed]
        ])]
    );
}

#[test]
fn story_stats_follow_exact_rows_inexact_markers_read_progress_and_removal() {
    super::require_linked_backend();
    let (exact, inexact, missing) = (31, 32, 33);
    let query = query(&[exact, inexact, missing], &["storyStats"]);
    let rows = [(5,false,true), (6,true,false), (7,false,false)].map(|(id, close, live)| {
        json!({"id":id,"close":close,"live":live,"timestamp":7200,"expires":2100000000})
    });
    let inputs = [json!({"actions":[
        {"op":"storyItems","id":exact,"rows":rows},
        {"op":"inexactStoryMax","id":inexact,"max":13,"live":true},
        {"op":"storyRead","id":exact,"max":5},
        {"op":"storyRead","id":inexact,"max":13},
        query,
        {"op":"storyRead","id":exact,"max":6},
        {"op":"inexactStoryMax","id":inexact,"max":14,"live":false},
        query,
        {"op":"storyItems","id":exact,"rows":[]},
        {"op":"inexactStoryMax","id":inexact,"max":null},
        query,
    ]})];
    assert_eq!(
        batch("linked-engine_peer_data", &inputs),
        vec![json!([
            true,
            true,
            true,
            true,
            [[
                [exact, [3, 2, true, true]],
                [inexact, [1, 0, false, true]],
                [missing, null]
            ]],
            true,
            true,
            [[
                [exact, [3, 1, false, true]],
                [inexact, [1, 1, false, false]],
                [missing, null]
            ]],
            true,
            true,
            [[[exact, null], [inexact, null], [missing, null]]]
        ])]
    );
}

#[test]
fn paid_reaction_privacy_reads_named_and_anonymous_values_and_recovers_to_default() {
    super::require_linked_backend();
    let peer = channel(89);
    let query = json!({"op":"queryPrivacy"});
    let inputs = [
        json!({"actions":[query,{"op":"privacy","kind":"peer","id":peer},query,
            {"op":"privacy","kind":"unrelated","value":true},query,{"op":"privacy","kind":"remove"},query]}),
        json!({"actions":[query,{"op":"privacy","kind":"anonymous"},query,
            {"op":"privacy","kind":"default"},query,{"op":"privacy","kind":"peer","id":peer},query,
            {"op":"privacy","kind":"remove"},query]}),
    ];
    assert_eq!(
        batch("linked-engine_peer_data", &inputs),
        vec![
            json!([
                ["default"],
                true,
                ["peer", peer],
                true,
                ["default"],
                true,
                ["default"]
            ]),
            json!([
                ["default"],
                true,
                ["anonymous"],
                true,
                ["default"],
                true,
                ["peer", peer],
                true,
                ["default"]
            ]),
        ]
    );
}
