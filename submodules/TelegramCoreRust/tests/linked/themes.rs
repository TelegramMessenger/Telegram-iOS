use serde_json::{json, Value};

const CHAT: &str = "account.getChatThemes";
const CLOUD: &str = "account.getThemes";
const GET: &str = "account.getTheme";
const INSTALL: &str = "account.installTheme";
const SAVE: &str = "account.saveTheme";
const CREATE: &str = "account.createTheme";
const UPDATE: &str = "account.updateTheme";
const GIFTS: &str = "account.getUniqueGiftChatThemes";
const SET: &str = "messages.setChatTheme";
const WALL: &str = "messages.setChatWallPaper";
const ANSWER: &str = "answered(nextMillis: nil)";
const VECTOR: u32 = 0x1cb5c415;

fn check(replies: Value, actions: Value, trace: Value, requests: Value) {
    super::require_linked_backend();
    let inputs = [json!({"replies":replies,"actions":actions})];
    assert_eq!(
        crate::common::batch("linked-themes", &inputs),
        vec![json!({"trace":trace,"requests":requests})]
    );
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}
fn long(n: i64) -> Vec<u8> {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Vec<u8> {
    let mut data = vec![u8::try_from(s.len()).unwrap()];
    data.extend_from_slice(s.as_bytes());
    while data.len() % 4 != 0 {
        data.push(0);
    }
    data
}
fn format_name() -> Vec<u8> {
    text(super::reference_platform())
}
fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}
fn input_theme(id: i64) -> Vec<u8> {
    [words(&[0x3c5693e9]), long(id), long(id + 2000)].concat()
}
fn peer(id: i64) -> Vec<u8> {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn updates() -> Vec<u8> {
    words(&[0x74ae4240, VECTOR, 0, VECTOR, 0, VECTOR, 0, 7200, 0])
}
fn list(hash: i64, items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x9a3d8c6d]), long(hash), vector(items)].concat()
}
fn remote_style() -> Vec<u8> {
    words(&[
        0xfa58b6d4, 15, 0xb7b31ea8, 0x8000000a, 0x8000000b, VECTOR, 2, 0x223344, 0xfedcba98,
        0xe0804116, 0, 0, 4, 0x372efcd0, 1, 0x112233,
    ])
}
fn night() -> Value {
    json!({"base":2,"accent":0x8000000au32,"out":0x8000000bu32,"colors":[0x223344,0xfedcba98u32],"animate":true,"wallpaper":{"color":0x112233}})
}
fn theme(id: i64, slug: &str, title: &str, emoji: Option<&str>, styled: bool) -> Vec<u8> {
    let flags = 17 | if emoji.is_some() { 64 } else { 0 } | if styled { 8 } else { 0 };
    let mut data = [
        words(&[0xa00e67d6, flags]),
        long(id),
        long(id + 2000),
        text(slug),
        text(title),
    ]
    .concat();
    if styled {
        data.extend(vector(&[remote_style()]));
    }
    if let Some(emoji) = emoji {
        data.extend(text(emoji));
    }
    data.extend(words(&[7]));
    data
}

#[test]
fn chat_hash_changes_only_when_the_list_changes() {
    let moon = theme(11, "moon", "Moon", Some("🌙"), false);
    let sun = theme(12, "sun", "Sun", None, false);
    let replies = json!({(CHAT):[
        list(71,std::slice::from_ref(&moon)),list(72,std::slice::from_ref(&moon)),words(&[0xf41eb622]),"FROZEN_METHOD_INVALID",
        list(73,std::slice::from_ref(&sun)),"CHAT_THEMES_REJECTED",list(74,std::slice::from_ref(&sun)),list(75,&[sun,moon])
    ]});
    let cached = json!({"op":"chat","force":false,"cached":true});
    let poll = json!({"op":"chat","force":false,"cached":false});
    let read = json!({"op":"chatCache"});
    let sync = json!({"op":"syncChat","hash":true,"enabled":true});
    let actions = json!([cached,read,cached,poll,poll,poll,read,{"op":"chat","force":true,"cached":true},read,
        {"op":"syncChat","hash":true,"enabled":false},sync,{"op":"syncChat","hash":false,"enabled":true},read,sync,read]);
    let m = json!([11, "moon", "Moon", "🌙", null]);
    let s = json!([12, "sun", "Sun", null, null]);
    let requests =
        [0, 71, 71, 71, 0, 73, 0, 73].map(|hash| [words(&[0xd638de89]), long(hash)].concat());
    check(
        replies,
        actions,
        json!([
            [[], [m]],
            [71, [m]],
            [[m]],
            [[m]],
            [[m]],
            [[m]],
            [71, [m]],
            [[s]],
            [73, [s]],
            ANSWER,
            "refused",
            ANSWER,
            [73, [s]],
            ANSWER,
            [75, [s, m]]
        ]),
        json!({(CHAT):requests}),
    );
}

fn fetch(hash: i64) -> Vec<u8> {
    [words(&[0x7206e458]), format_name(), long(hash)].concat()
}

#[test]
fn save_refreshes_selected_theme_and_failed_delete_keeps_local_removal() {
    let first = theme(21, "first", "First", None, false);
    let changed = theme(21, "first", "First Updated", None, false);
    let second = theme(22, "second", "Second", None, false);
    let yes = words(&[0x997275b5]);
    let replies = json!({(CLOUD):[list(91,&[first,second.clone()]),words(&[0xf41eb622]),list(92,&[second,changed])],
        (INSTALL):[yes,"INSTALL_REJECTED"],(SAVE):[yes,"DELETE_REJECTED"]});
    let cloud = json!({"op":"cloud","shared":true,"force":false,"take":2});
    let read = json!({"op":"cloudCache"});
    let selected = json!({"op":"selected"});
    let actions = json!([cloud,read,cloud,{"op":"apply","id":21,"night":false},selected,{"op":"save","id":22},read,selected,
        {"op":"delete","id":21},read,{"op":"apply","id":22,"night":true},selected,{"op":"actual","id":22},{"op":"actual","id":21},{"op":"apply","night":false},selected]);
    let a = json!([21, "first", "First", null, null]);
    let b = json!([22, "second", "Second", null, null]);
    let c = json!([21, "first", "First Updated", null, null]);
    let installs = [(6, 21), (7, 22)]
        .map(|(flags, id)| [words(&[0xc727bb3b, flags]), input_theme(id), format_name()].concat());
    let saves = [(22, 0xbc799737), (21, 0x997275b5)]
        .map(|(id, unsave)| [words(&[0xf257106c]), input_theme(id), words(&[unsave])].concat());
    check(
        replies,
        actions,
        json!([
            [[], [a, b]],
            [91, [a, b]],
            [[a, b], [a, b]],
            true,
            a,
            true,
            [92, [b, c]],
            c,
            true,
            [92, [b]],
            true,
            b,
            b,
            a,
            true,
            null
        ]),
        json!({(CLOUD):[fetch(0),fetch(91),fetch(0)],(INSTALL):installs,(SAVE):saves}),
    );
}

#[test]
fn selected_refresh_handles_missing_selection_refusal_and_actualization_from_both_stores() {
    let items = list(
        101,
        &[
            theme(31, "bay", "Bay", None, false),
            theme(32, "hill", "Hill", None, false),
        ],
    );
    let replies =
        json!({(CLOUD):[items],(GET):["THEME_REJECTED",theme(31,"new_bay","Bay",Some("🌊"),true)]});
    let sync = json!({"op":"syncCloud"});
    let actual = json!({"op":"actual","id":31});
    let actions = json!([{"op":"cloud","shared":false,"force":true,"take":1},sync,{"op":"select","id":31},sync,{"op":"selected"},
        sync,{"op":"selected"},{"op":"cloudCache"},actual,{"op":"select","id":32},actual]);
    let old = json!([31, "bay", "Bay", null, null]);
    let hill = json!([32, "hill", "Hill", null, null]);
    let new = json!([31, "new_bay", "Bay", "🌊", [night()]]);
    let request = [words(&[0x3a5869ec]), format_name(), input_theme(31)].concat();
    check(
        replies,
        actions,
        json!([
            [[old, hill]],
            ANSWER,
            "refused",
            old,
            ANSWER,
            new,
            [101, [new, hill]],
            new,
            new
        ]),
        json!({(CLOUD):[fetch(0)],(GET):[request,request]}),
    );
}

#[test]
fn lookup_create_and_update_encode_styles_and_map_slug_failures() {
    let sand = theme(41, "sand", "Sand", Some("🏖"), true);
    let replies = json!({
        (GET):[sand,"THEME_FORMAT_INVALID","THEME_SLUG_INVALID","OTHER"],
        (CREATE):[sand,"THEME_SLUG_INVALID","THEME_SLUG_OCCUPIED","OTHER"],
        (UPDATE):[theme(41,"sand_v2","Sand II",None,false),"THEME_SLUG_INVALID","THEME_SLUG_OCCUPIED","OTHER"]
    });
    let style = json!({"base":3,"accent":0x800000ffu32,"out":0xffffff,"colors":[0xf0000001u32,2],"animate":true,"wallpaper":{"emoticon":"🌑"}});
    let actions = json!([
        {"op":"lookup","slug":"sand"},{"op":"lookup","slug":"format"},{"op":"lookup","slug":"slug"},{"op":"lookup","slug":"other"},
        {"op":"create","title":"Sand","styles":[style]},{"op":"cloudCache"},
        {"op":"create","title":"Bad"},{"op":"create","title":"Taken"},{"op":"create","title":"Other"},
        {"op":"select","id":41},{"op":"update","id":41,"styles":[style]},
        {"op":"update","id":41,"title":"Sand II","slug":"sand_v2","styles":[]},{"op":"cloudCache"},{"op":"selected"},
        {"op":"update","id":41,"slug":"bad"},{"op":"update","id":41,"slug":"taken"},{"op":"update","id":41,"slug":"other"},{"op":"selected"}
    ]);
    let looked = json!([41, "sand", "Sand", "🏖", [night()]]);
    let created = json!([41, "sand", "Sand", null, [style]]);
    let updated = json!([41, "sand_v2", "Sand II", null, []]);
    let gets = ["sand", "format", "slug", "other"].map(|slug| {
        [
            words(&[0x3a5869ec]),
            format_name(),
            words(&[0xf5890df1]),
            text(slug),
        ]
        .concat()
    });
    let wire_style = [
        words(&[
            0x8fde504f, 15, 0x6d5f77ee, 0x800000ff, 0xffffff, VECTOR, 2, 0xf0000001, 2, 0x967a462e,
            0, 0, 0x372efcd0, 128,
        ]),
        text("🌑"),
    ]
    .concat();
    let mut creates = vec![[
        words(&[0x652e4400, 8]),
        text(""),
        text("Sand"),
        vector(&[wire_style]),
    ]
    .concat()];
    creates.extend(
        ["Bad", "Taken", "Other"]
            .map(|title| [words(&[0x652e4400, 0]), text(""), text(title)].concat()),
    );
    let mut changes = vec![[
        words(&[0x2bf40ccc, 11]),
        format_name(),
        input_theme(41),
        text("sand_v2"),
        text("Sand II"),
        vector(&[]),
    ]
    .concat()];
    changes.extend(["bad", "taken", "other"].map(|slug| {
        [
            words(&[0x2bf40ccc, 1]),
            format_name(),
            input_theme(41),
            text(slug),
        ]
        .concat()
    }));
    check(
        replies,
        actions,
        json!([
            looked,
            "unsupported",
            "slugInvalid",
            "generic",
            created,
            [null, [created]],
            "slugInvalid",
            "slugOccupied",
            "generic",
            "completed",
            updated,
            [null, [updated]],
            updated,
            "slugInvalid",
            "slugOccupied",
            "generic",
            updated
        ]),
        json!({(GET):gets,(CREATE):creates,(UPDATE):changes}),
    );
}

fn page(themes: &[Vec<u8>], next: Option<&str>) -> Vec<u8> {
    let mut data = [
        words(&[0xbe098173, u32::from(next.is_some())]),
        long(0),
        vector(themes),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    if let Some(next) = next {
        data.extend(text(next));
    }
    data
}

#[test]
fn gift_pages_stop_at_end_and_moving_a_theme_clears_its_previous_owner() {
    let unique = [
        words(&[0x3458f9c8, 0xc6f3afb3, 1536]),
        long(91),
        long(21),
        text("Gift"),
        text("gift-9"),
        words(&[9, VECTOR, 0, 4, 16, 0x59511722]),
        long(51),
        vector(&[remote_style()]),
    ]
    .concat();
    let emoji = |s: &str| [words(&[0xc3dffc04]), text(s)].concat();
    let replies = json!({(GIFTS):[page(&[emoji("🌙"),unique],Some("page2")),page(&[emoji("✨")],None),words(&[0xe011e1c4]),"GIFT_THEME_REJECTED"],
        (SET):[updates(),"SET_THEME_REJECTED",updates()]});
    let ready = json!({"op":"page","waitForEmpty":false});
    let target = json!({"op":"user","peer":52});
    let source = json!({"op":"user","peer":51});
    let actions = json!([
        {"op":"users","ids":[51,52]},{"op":"context"},ready,{"op":"adapted","gift":"gift-9"},{"op":"postbox","gift":"gift-9"},
        {"op":"more"},ready,{"op":"more"},{"op":"giftCache","key":0},{"op":"reload"},{"op":"page","waitForEmpty":true},{"op":"context"},ready,
        {"op":"seed","peer":51,"gift":"gift-9"},{"op":"seed","peer":52},source,{"op":"setChat","peer":52,"gift":"gift-9"},source,target,
        {"op":"setChat","peer":52,"emoji":"🌙"},target,{"op":"setChat","peer":52},target
    ]);
    let gift = json!(["gift-9", 51, [night()]]);
    let moved = json!(["gift-9", 52, [night()]]);
    let pages = ["", "page2", "", ""]
        .map(|offset| [words(&[0xe42ce9c9]), text(offset), words(&[50]), long(0)].concat());
    let prefix = [words(&[0x081202c9]), peer(52)].concat();
    let set = vec![
        [prefix.clone(), words(&[0x87e5dfe4]), text("gift-9")].concat(),
        [prefix.clone(), words(&[0xc93de95c]), text("🌙")].concat(),
        [prefix, words(&[0x83268483])].concat(),
    ];
    check(
        replies,
        actions,
        json!([
            [true, ["🌙", gift]],
            gift,
            gift,
            [false, ["🌙", gift, "✨"]],
            true,
            [false, []],
            [false, []],
            [gift, null],
            true,
            [null, null],
            [moved, null],
            true,
            ["🌙", null],
            true,
            [null, null]
        ]),
        json!({(GIFTS):pages,(SET):set}),
    );
}

fn gradient(id: i64, colors: [u32; 2], rotation: i32) -> Value {
    json!({"id":id,"colors":colors,"settings":{"rotation":rotation,"blur":false,"motion":false,"colors":[],"intensity":null,"emoticon":null}})
}

fn wall(id: i64, flags: u32) -> Vec<u8> {
    [words(&[0x8ffacae1, flags]), peer(id)].concat()
}

#[test]
fn wallpaper_edits_are_optimistic_and_not_found_revert_clears_the_cache() {
    let replies = json!({(WALL):[updates(),"FLOOD_WAIT_17","WALLPAPER_REJECTED","WALLPAPER_NOT_FOUND","OTHER",updates()]});
    let gradient = gradient(11, [0x800000ff, 0xaabbcc], 90);
    let solid = json!({"color":0x112233});
    let read = json!({"op":"user","peer":61});
    let revert = json!({"op":"revert","peer":61});
    let actions = json!([{"op":"users","ids":[61]},{"op":"seed","peer":61},
        {"op":"wall","peer":61,"wall":gradient,"both":true,"apply":false},read,
        {"op":"wall","peer":61,"both":false,"apply":true},read,{"op":"wall","peer":61,"wall":solid,"both":false,"apply":true},read,
        revert,read,revert,revert,read]);
    let set = [
        wall(61, 13),
        words(&[0x967a462e]),
        long(11),
        words(&[0x372efcd0, 17, 0x800000ff, 0xaabbcc, 90]),
    ]
    .concat();
    let color = [
        wall(61, 5),
        words(&[0x967a462e]),
        long(0),
        words(&[0x372efcd0, 1, 0x112233]),
    ]
    .concat();
    check(
        replies,
        actions,
        json!([
            "updates",
            [null, gradient],
            "flood",
            [null, null],
            "generic",
            [null, solid],
            "next",
            [null, null],
            "generic",
            "completed",
            [null, null]
        ]),
        json!({(WALL):[set,wall(61,0),color,wall(61,16),wall(61,16),wall(61,16)]}),
    );
}

#[test]
fn existing_wallpaper_skips_missing_message_and_retains_rejected_settings() {
    let replies = json!({(WALL):[updates(),"SET_EXISTING_REJECTED"]});
    let initial = gradient(12, [1, 2], 45);
    let settings = json!({"blur":true,"motion":true,"colors":[3,4,5,6],"intensity":-8,"rotation":180,"emoticon":"🌅"});
    let read = json!({"op":"user","peer":71});
    let actions = json!([{"op":"users","ids":[71]},{"op":"seed","peer":71},{"op":"message","peer":71,"message":67,"timestamp":7000,"wall":initial,"both":false},
        {"op":"existing","peer":71,"message":68,"both":false},read,{"op":"existing","peer":71,"message":67,"both":false},read,
        {"op":"existing","peer":71,"message":67,"both":true,"settings":settings},read]);
    let original = [wall(71, 2), words(&[67])].concat();
    let overridden = [
        wall(71, 14),
        words(&[0x372efcd0, 255, 3, 4, 5, 6, 0xfffffff8, 180]),
        text("🌅"),
        words(&[67]),
    ]
    .concat();
    check(
        replies,
        actions,
        json!(["completed",[null,null],"completed",[null,initial],"generic",[null,{"id":12,"colors":[1,2],"settings":settings}]]),
        json!({(WALL):[original,overridden]}),
    );
}
