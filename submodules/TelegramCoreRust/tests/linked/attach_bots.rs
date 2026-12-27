use serde_json::{json, Value};

const LIST: &str = "messages.getAttachMenuBots";
const LOOKUP: &str = "messages.getAttachMenuBot";
const TOGGLE: &str = "messages.toggleBotInAttachMenu";
const APP: &str = "messages.getBotApp";
const INLINE: &str = "messages.getInlineBotResults";
const ANSWER: &str = "answered(nextMillis: nil)";
const VECTOR: u32 = 0x1cb5c415;
const YES: u32 = 0x997275b5;
const NO: u32 = 0xbc799737;
const BIG: i64 = 9_007_199_254_740_993;
type Bytes = Vec<u8>;

fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    assert_eq!(
        crate::common::batch("linked-attach_bots", &inputs),
        expected
    );
}

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut data = if s.len() < 254 {
        vec![s.len() as u8]
    } else {
        words(&[254 | ((s.len() as u32) << 8)])
    };
    data.extend_from_slice(s.as_bytes());
    while data.len() % 4 != 0 {
        data.push(0);
    }
    data
}
fn vector(rows: &[Bytes]) -> Bytes {
    [words(&[VECTOR, rows.len() as u32]), rows.concat()].concat()
}
fn user(id: i64) -> Bytes {
    [words(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}
fn wire_user(id: i64, name: &str) -> Bytes {
    [
        words(&[0xb1b8cc83, 0x4003, 0]),
        long(id),
        long(id + 1000),
        text(name),
        words(&[0]),
    ]
    .concat()
}
fn doc(id: i64) -> Bytes {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(-52),
        vec![2, 8, 9, 0],
        words(&[7200]),
        text("image/webp"),
        long(1024),
        words(&[2, VECTOR, 1, 0x15590068]),
        text("fixture.webp"),
    ]
    .concat()
}
fn icon(name: &str, document: Bytes, colors: &[Bytes]) -> Bytes {
    let mut data = [
        words(&[0xb2a7386b, u32::from(!colors.is_empty())]),
        text(name),
        document,
    ]
    .concat();
    if !colors.is_empty() {
        data.extend(vector(colors));
    }
    data
}
fn default_icon(id: i64) -> Bytes {
    icon("default_static", doc(id), &[])
}
fn bot(id: i64, name: &str, flags: u32, icons: &[Bytes]) -> Bytes {
    let mut data = [words(&[0xd90d8dfe, flags]), long(id), text(name)].concat();
    if flags & 8 != 0 {
        data.extend(words(&[
            VECTOR, 5, 0x7d6be90e, 0xc32bfa1a, 0xf146d31f, 0x0509113f, 0x7bfbdefc,
        ]));
    }
    data.extend(vector(icons));
    data
}
fn list(hash: i64, bots: &[Bytes], users: &[Bytes]) -> Bytes {
    [
        words(&[0x3c4301c0]),
        long(hash),
        vector(bots),
        vector(users),
    ]
    .concat()
}
fn fetch(hash: i64) -> Bytes {
    [words(&[0x16fcc2cb]), long(hash)].concat()
}
fn toggle(flags: u32, enabled: u32) -> Bytes {
    [words(&[0x69f59d69, flags]), user(11), words(&[enabled])].concat()
}
fn users() -> Value {
    json!({"op":"users","ids":[11,12]})
}
fn cache() -> Value {
    json!({"op":"cache","key":0})
}
fn refresh() -> Value {
    json!({"op":"refresh","force":false})
}

#[test]
fn refresh_maps_icons_and_flags_and_retains_hash_through_refusal_and_server_error() {
    let accent = [words(&[0x4576f3f0]), text("accent"), words(&[0x112233])].concat();
    let mut icons = vec![icon("default_static", doc(100), &[accent])];
    for (id, name) in [
        "ios_static",
        "ios_animated",
        "ios_side_menu_static",
        "macos_animated",
        "macos_side_menu_static",
        "placeholder_static",
    ]
    .into_iter()
    .enumerate()
    {
        icons.push(icon(name, doc(101 + id as i64), &[]));
    }
    let invalid = [
        icon("unknown", doc(200), &[]),
        icon(
            "ios_static",
            [words(&[0x36f8c871]), long(201)].concat(),
            &[],
        ),
    ];
    icons.extend_from_slice(&invalid);
    let bots = [
        bot(11, "Tools", 63, &icons),
        bot(12, "Hidden", 8, &invalid),
        bot(13, "Missing user", 0, &[default_icon(100)]),
    ];
    let initial = list(
        -BIG,
        &bots,
        &[wire_user(11, "Tool Bot"), wire_user(12, "Hidden Bot")],
    );
    let show = json!({"op":"list"});
    let input = json!({"replies":{(LIST):[initial,words(&[0xf1d88a5c]),"BOT_INVALID",{"code":500,"error":"INTERNAL_SERVER_ERROR"},list(99,&[],&[])]},
        "actions":[show,refresh(),show,cache(),{"op":"names","ids":[11,12,13]},refresh(),refresh(),refresh(),show,cache(),{"op":"refresh","force":true},{"op":"updates"},cache()]});
    let files: Vec<_> = (0..7).map(|n| json!([n, 100 + n, -52, [8, 9]])).collect();
    let visible = json!([[11, "Tools", 31, 63, files]]);
    let saved = json!([-BIG, [[11, "Tools", 31, 63], [13, "Missing user", 0, 0]]]);
    check(vec![(
        input,
        json!({"trace":[[],ANSWER,visible,saved,["Tool Bot","Hidden Bot",null],ANSWER,"refused","failed",visible,saved,ANSWER,[],[99,[]]],
        "requests":{(LIST):[fetch(0),fetch(-BIG),fetch(-BIG),fetch(-BIG),fetch(0)]}}),
    )]);
}

#[test]
fn lookup_preserves_cached_bot_and_writes_auxiliary_users_even_when_target_is_missing() {
    let header = [
        words(&[0x93bf667f]),
        bot(11, "Live", 63, &[default_icon(111)]),
    ]
    .concat();
    let full = [
        header.clone(),
        vector(&[wire_user(12, "Auxiliary"), wire_user(11, "Updated")]),
    ]
    .concat();
    let missing = [header, vector(&[wire_user(12, "Other")])].concat();
    let local = json!({"op":"lookup","bot":11,"cached":true});
    let live = json!({"op":"lookup","bot":11,"cached":false});
    let names = json!({"op":"names","ids":[11,12]});
    let input = json!({"replies":{(LOOKUP):[full,missing,"BOT_INVALID"]},
        "actions":[users(),{"op":"seed","hash":63,"rows":[[11,"Cached",7,17]]},local,live,names,live,
        {"op":"lookup","bot":12,"cached":true},{"op":"lookup","bot":99,"cached":true},names,local,cache()]});
    let cached = json!([11, "Cached", 7, 17, []]);
    let requests = [11, 11, 12].map(|id| [words(&[0x77216192]), user(id)].concat());
    check(vec![(
        input,
        json!({"trace":[cached,[11,"Live",31,31,[[0,111,-52,[8,9]]]],["Updated","Auxiliary"],"generic","generic","completed",
        ["Updated","Other"],cached,[63,[[11,"Cached",7,17]]]],"requests":{(LOOKUP):requests}}),
    )]);
}

#[test]
fn accepting_disclaimer_publishes_only_the_target_flag_change_without_resetting_hash() {
    let accept = json!({"op":"accept","bot":11});
    let input = json!({"replies":{(LIST):[words(&[0xf1d88a5c])]},"actions":[users(),accept,cache(),
        {"op":"seed","hash":745,"rows":[[11,"Primary",20,25],[12,"Secondary",8,16]]},{"op":"accept","bot":99},
        {"op":"updates"},{"op":"watch","key":0,"count":2},accept,{"op":"changes"},{"op":"updates"},refresh(),cache()]});
    let second = json!([12, "Secondary", 8, 16]);
    let before = json!([745, [[11, "Primary", 20, 25], second]]);
    let after = json!([745, [[11, "Primary", 20, 9], second]]);
    check(vec![(
        input,
        json!({"trace":[true,null,true,[[11,"Primary",20,25,[]],[12,"Secondary",8,16,[]]],true,[before,after],
        [[11,"Primary",20,9,[]],[12,"Secondary",8,16,[]]],ANSWER,after],"requests":{(LIST):[fetch(745)]}}),
    )]);
}

#[test]
fn adding_only_refreshes_on_true_and_forwards_write_permission() {
    let allow = json!({"op":"add","bot":11,"write":true});
    let input = json!({"replies":{(TOGGLE):[words(&[YES]),words(&[NO]),"BOT_INVALID"],(LIST):[list(100,&[bot(11,"Added",8,&[default_icon(72)])],&[])]},
        "actions":[{"op":"users","ids":[11]},{"op":"seed","hash":17,"rows":[]},allow,{"op":"list"},{"op":"add","bot":11,"write":false},allow,
        {"op":"add","bot":99,"write":true},cache()]});
    check(vec![(
        input,
        json!({"trace":[true,[[11,"Added",31,4,[[0,72,-52,[8,9]]]]],"generic","generic","completed",[100,[[11,"Added",31,4]]]],
        "requests":{(TOGGLE):[toggle(1,YES),toggle(0,YES),toggle(1,YES)],(LIST):[fetch(0)]}}),
    )]);
}

#[test]
fn removal_filters_server_reinsertion_after_true_false_or_error() {
    let refreshed = list(
        76,
        &[
            bot(11, "Returned", 0, &[default_icon(77)]),
            bot(12, "Refreshed", 0, &[default_icon(77)]),
        ],
        &[],
    );
    let cases=[(json!(words(&[YES])),true),(json!(words(&[NO])),false),(json!("BOT_INVALID"),false)].into_iter().map(|(reply,success)|{
        let input=json!({"replies":{(TOGGLE):[reply],(LIST):[refreshed]},"actions":[users(),
            {"op":"seed","hash":75,"rows":[[11,"Remove",0,0],[12,"Keep",0,0]]},{"op":"watch","key":0,"count":4},
            {"op":"remove","bot":11},{"op":"changes"},{"op":"updates"},{"op":"remove","bot":99},cache()]});
        let history=json!([[75,[[11,"Remove",0,0],[12,"Keep",0,0]]],[75,[[12,"Keep",0,0]]],
            [76,[[11,"Returned",0,0],[12,"Refreshed",0,0]]],[76,[[12,"Refreshed",0,0]]]]);
        (input,json!({"trace":[[success],history,[[12,"Refreshed",0,0,[[0,77,-52,[8,9]]]]],[],[76,[[12,"Refreshed",0,0]]]],
            "requests":{(TOGGLE):[toggle(0,NO)],(LIST):[fetch(0)]}}))
    }).collect();
    check(cases);
}

#[test]
fn app_references_preserve_large_ids_photos_documents_and_not_modified_completion() {
    let access = -4_294_967_310i64;
    let hash = -9_007_199_254_740_991i64;
    let app = |flags, inner| {
        [
            words(&[0xeb50adf5, flags, 0x95fcd1d6, inner]),
            long(BIG),
            long(access),
            text("tracker"),
            text("Tracker 📌"),
            text("Track items"),
        ]
        .concat()
    };
    let photo = [
        words(&[0xfb197a65, 1]),
        long(500),
        long(-25),
        vec![2, 4, 5, 0],
        words(&[7200, VECTOR, 1, 0x75c78e60]),
        text("m"),
        words(&[64, 32, 123, 2]),
    ]
    .concat();
    let full = [app(7, 1), photo, doc(600), long(hash)].concat();
    let simple = [app(0, 0), words(&[0x2331b22d]), long(500), long(hash)].concat();
    let by_id = json!({"op":"app","id":BIG,"hash":access,"roundTrip":true});
    let by_name = json!({"op":"app","bot":11,"name":"tracker"});
    let input = json!({"replies":{(APP):[full,simple,words(&[0xeb50adf5,0,0x5da674b7]),"BOT_APP_INVALID"]},
        "actions":[{"op":"users","ids":[11]},by_id,by_name,by_id,by_name,{"op":"app","bot":99,"name":"tracker"}]});
    let id = [
        words(&[0x34fdc5c3, 0xa920bd7a]),
        long(BIG),
        long(access),
        long(0),
    ]
    .concat();
    let name = [
        words(&[0x34fdc5c3, 0x908c0407]),
        user(11),
        text("tracker"),
        long(0),
    ]
    .concat();
    check(vec![(
        input,
        json!({"trace":[[BIG,access,"tracker","Tracker 📌","Track items",hash,7,500,64,600],
        [BIG,access,"tracker","Tracker 📌","Track items",hash,0,null,null,null],"completed","generic","generic"],"requests":{(APP):[id,name,id,name]}}),
    )]);
}

fn article(id: &str, body: &str) -> Bytes {
    [
        words(&[0x11965f3a, 0]),
        text(id),
        text("article"),
        words(&[0x8c7f65e2, 0]),
        text(body),
    ]
    .concat()
}
fn page(
    id: i64,
    flags: u32,
    offset: Option<&str>,
    actions: Bytes,
    results: &[Bytes],
    timeout: u32,
) -> Bytes {
    [
        words(&[0xe021f2f6, flags]),
        long(id),
        offset.map(text).unwrap_or_default(),
        actions,
        vector(results),
        words(&[timeout, VECTOR, 0]),
    ]
    .concat()
}
fn request(query: &str, offset: &str) -> Bytes {
    [
        words(&[0x514e999d, 0]),
        user(11),
        words(&[0xdde8a54c]),
        long(12),
        long(1012),
        text(query),
        text(offset),
    ]
    .concat()
}
fn pages(query: &str, bot: i64, limit: usize) -> Value {
    json!({"op":"pages","bot":bot,"peer":12,"query":query,"offset":"","limit":limit})
}

#[test]
fn large_partial_pages_keep_original_rows_and_stop_on_duplicate_only_reply() {
    let first: Vec<_> = (0..11)
        .map(|n| article(&format!("item-{n}"), &format!("original-{n}")))
        .collect();
    let dup = article("item-0", "duplicate");
    let added = article("item-11", "added");
    let input = json!({"actions":[users(),pages("pages",11,20)],"replies":{(INLINE):[
        page(60,3,Some("page-2"),vec![],&first,5),page(61,2,Some("page-3"),vec![],&[dup.clone(),added.clone(),added],0),
        page(62,2,Some("unused"),vec![],&[dup],0)]}});
    let original: Vec<_> = (0..11)
        .map(|n| json!([format!("item-{n}"), 60, "article", format!("original-{n}")]))
        .collect();
    let mut merged = original.clone();
    merged.push(json!(["item-11", 61, "article", "added"]));
    let results = json!([
        [
            false,
            [11, 12, "pages", 60, "page-2", 0, 5, null, null, null, original]
        ],
        [
            false,
            [11, 12, "pages", 61, "page-3", 0, 5, null, null, null, merged]
        ],
        [
            false,
            [11, 12, "pages", 62, "unused", 0, 5, null, null, null, merged]
        ]
    ]);
    check(vec![(
        input,
        json!({"trace":[results],"requests":{(INLINE):[request("pages",""),request("pages","page-2"),request("pages","page-3")]}}),
    )]);
}

#[test]
fn exactly_ten_results_wait_for_the_following_page_before_emitting() {
    let rows: Vec<_> = (0..10)
        .map(|i| article(&i.to_string(), "original"))
        .collect();
    let input = json!({"actions":[users(),pages("ten",11,11)],"replies":{(INLINE):[
        page(21,2,Some("cursor"),vec![],&rows,9),
        page(22,1,None,vec![],&[article("9","replaced"),article("10","last")],0)]}});
    let mut merged: Vec<_> = (0..10)
        .map(|i| json!([i.to_string(), 21, "article", "original"]))
        .collect();
    merged.push(json!(["10", 22, "article", "last"]));
    let result = json!([
        false,
        [11, 12, "ten", 22, null, 1, 9, null, null, null, merged]
    ]);
    check(vec![(
        input,
        json!({"trace":[[result]],"requests":{(INLINE):[request("ten",""),request("ten","cursor")]}}),
    )]);
}

#[test]
fn small_partial_pages_wait_for_limit_and_missing_bot_never_sends() {
    let one = article("one", "First");
    let input = json!({"actions":[users(),pages("small",11,2),pages("failed",11,60),pages("missing",99,60)],
        "replies":{(INLINE):[page(70,2,Some("next"),vec![],std::slice::from_ref(&one),0),
            page(71,2,Some("unused"),vec![],&[one,article("two","Second")],0),"BOT_INVALID"]}});
    let result = json!([
        false,
        [
            11,
            12,
            "small",
            71,
            "unused",
            1,
            0,
            null,
            null,
            null,
            [
                ["one", 70, "article", "First"],
                ["two", 71, "article", "Second"]
            ]
        ]
    ]);
    check(vec![(
        input,
        json!({"trace":[[result],[null],[null]],"requests":{(INLINE):[request("small",""),request("small","next"),request("failed","")]}}),
    )]);
}

fn cache_keys(fields: &[&str]) -> Vec<String> {
    if fields.is_empty() {
        return vec![String::new()];
    }
    let mut keys = vec![];
    for i in 0..fields.len() {
        let mut remaining = fields.to_vec();
        let first = remaining.remove(i);
        for rest in cache_keys(&remaining) {
            keys.push(if rest.is_empty() {
                first.to_owned()
            } else {
                format!("{first},{rest}")
            });
        }
    }
    keys
}

#[test]
fn cached_inline_results_retain_switch_action_web_view_and_query_identity() {
    let keys: Vec<_> = cache_keys(&[
        r#""version":"3""#,
        r#""botId":{"iv":11}"#,
        r#""peerId":{"iv":12}"#,
        r#""query":"show""#,
    ])
    .into_iter()
    .map(|k| format!("{{{k}}}"))
    .collect();
    let actions = [
        words(&[0x3c20629f]),
        text("Continue"),
        text("start-token"),
        words(&[0xb57295d5]),
        text("Open"),
        text("https://example.test/app"),
    ]
    .concat();
    let show = json!({"op":"inline","bot":11,"peer":12,"query":"show","offset":""});
    let reply = page(
        BIG,
        15,
        Some("next"),
        actions,
        &[article("first", "Café")],
        120,
    );
    let input = json!({"actions":[users(),show,{"op":"inlineCache","keys":keys,"replicate":true},show],"replies":{(INLINE):[reply,"UNEXPECTED_INLINE_CACHE_MISS"]}});
    let stored = json!([
        11,
        12,
        "show",
        BIG,
        "next",
        0,
        120,
        null,
        ["Continue", "start-token"],
        ["Open", "https://example.test/app"],
        [["first", BIG, "article", "Café"]]
    ]);
    check(vec![(
        input,
        json!({"trace":[[false,stored],stored,[false,stored]],"requests":{(INLINE):[request("show","")]}}),
    )]);
}

#[test]
fn geo_requests_bypass_cache_use_empty_input_peer_and_map_missing_location() {
    let near = json!({"op":"inline","bot":11,"peer":12,"query":"nearby","offset":"","location":[33.25,-70.5]});
    let input = json!({"actions":[{"op":"peers","rows":[{"id":11,"hash":1011,"name":"Geo Bot","flags":8},{"id":12,"name":"Local Peer"}]},
        near,near,{"op":"inline","bot":11,"peer":12,"query":"no-location","offset":""}],
        "replies":{(INLINE):[page(80,0,None,vec![],&[],120),page(81,0,None,vec![],&[],120),"BOT_INLINE_GEO_REQUIRED"]}});
    let geo = [
        words(&[0x48222faf, 0]),
        33.25f64.to_le_bytes().to_vec(),
        (-70.5f64).to_le_bytes().to_vec(),
    ]
    .concat();
    let located = [
        words(&[0x514e999d, 1]),
        user(11),
        words(&[0x7f3b18ea]),
        geo,
        text("nearby"),
        text(""),
    ]
    .concat();
    let missing = [
        words(&[0x514e999d, 0]),
        user(11),
        words(&[0x7f3b18ea]),
        text("no-location"),
        text(""),
    ]
    .concat();
    let result = |id| {
        json!([
            false,
            [
                11,
                12,
                "nearby",
                id,
                null,
                1,
                120,
                [33.25, -70.5],
                null,
                null,
                []
            ]
        ])
    };
    check(vec![(
        input,
        json!({"trace":[result(80),result(81),"locationRequired"],"requests":{(INLINE):[located,located,missing]}}),
    )]);
}
