use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const CHAT: &str = "account.getChatThemes";
const CLOUD: &str = "account.getThemes";
const WALLPAPERS: &str = "account.getWallPapers";
const GIFTS: &str = "account.getUniqueGiftChatThemes";
const SET: &str = "messages.setChatTheme";
const WALL: &str = "messages.setChatWallPaper";
const ANSWER: &str = "answered(nextMillis: nil)";
const USER: i64 = 0;
const GROUP: i64 = 1;
const CHANNEL: i64 = 2;
const SECRET: i64 = 3;

fn murmur(value: &str) -> u32 {
    let data = value.as_bytes();
    let mix = |word: u32| {
        word.wrapping_mul(0xcc9e2d51)
            .rotate_left(15)
            .wrapping_mul(0x1b873593)
    };
    let mut hash = (-137723950i32) as u32;
    let mut chunks = data.chunks_exact(4);
    for chunk in &mut chunks {
        hash ^= mix(u32::from_le_bytes(chunk.try_into().unwrap()));
        hash = hash
            .rotate_left(13)
            .wrapping_mul(5)
            .wrapping_add(0xe6546b64);
    }
    let tail = chunks.remainder();
    if !tail.is_empty() {
        let mut word = [0u8; 4];
        word[..tail.len()].copy_from_slice(tail);
        hash ^= mix(u32::from_le_bytes(word));
    }
    hash ^= data.len() as u32;
    hash ^= hash >> 16;
    hash = hash.wrapping_mul(0x85ebca6b);
    hash ^= hash >> 13;
    hash = hash.wrapping_mul(0xc2b2ae35);
    hash ^ (hash >> 16)
}
fn run(replies: Value, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs = [json!({"replies":replies,"steps":steps})];
    let mut outputs = crate::common::batch("linked-resources_themes", &inputs);
    outputs.remove(0).as_array().unwrap().clone()
}
fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut data = vec![u8::try_from(s.len()).unwrap()];
    data.extend_from_slice(s.as_bytes());
    while data.len() % 4 != 0 {
        data.push(0);
    }
    data
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}
fn hex(data: &[u8]) -> String {
    data.iter().map(|byte| format!("{byte:02x}")).collect()
}
fn updates() -> Bytes {
    words(&[0x74ae4240, VECTOR, 0, VECTOR, 0, VECTOR, 0, 7200, 0])
}
fn style(accent: u32) -> Bytes {
    words(&[0xfa58b6d4, 0, 0xc3a12462, accent])
}
fn emoji(value: &str) -> Bytes {
    [words(&[0xc3dffc04]), text(value)].concat()
}
fn unique(id: i64, slug: &str, owner: Option<(u32, i64)>, accents: &[u32]) -> Bytes {
    let flags = 512 | if owner.is_some() { 1024 } else { 0 };
    let mut data = [
        words(&[0x3458f9c8, 0xc6f3afb3, flags]),
        long(id),
        long(21),
        text("Gift"),
        text(slug),
        words(&[9, VECTOR, 0, 4, 16]),
    ]
    .concat();
    if let Some((constructor, peer)) = owner {
        data.extend(words(&[constructor]));
        data.extend(long(peer));
    }
    data.extend(vector(
        &accents.iter().map(|x| style(*x)).collect::<Vec<_>>(),
    ));
    data
}
fn generic(id: i64, valid: bool) -> Bytes {
    let document = if valid {
        [
            words(&[0x8fd4c4d8, 0]),
            long(id + 1),
            long(id + 2),
            text(""),
            words(&[7]),
            text("image/webp"),
            long(10),
            words(&[2]),
            vector(&[]),
        ]
        .concat()
    } else {
        [words(&[0x36f8c871]), long(id + 1)].concat()
    };
    [
        words(&[0x3458f9c8, 0x313a9547, 0]),
        long(id),
        document,
        long(50),
        long(40),
        vector(&[style(5)]),
    ]
    .concat()
}
fn theme(id: i64, slug: &str) -> Bytes {
    [
        words(&[0xa00e67d6, 0]),
        long(id),
        long(id + 2000),
        text(slug),
        text(slug),
    ]
    .concat()
}
fn chat_list(hash: i64, items: &[Bytes]) -> Bytes {
    [words(&[0x9a3d8c6d]), long(hash), vector(items)].concat()
}
fn unchanged() -> Bytes {
    words(&[0xf41eb622])
}
fn color_wallpaper(color: u32) -> Bytes {
    [
        words(&[0xe0804116]),
        long(3),
        words(&[4, 0x372efcd0, 1, color]),
    ]
    .concat()
}
fn wallpaper_list(hash: i64, items: &[Bytes]) -> Bytes {
    [words(&[0xcdc3858c]), long(hash), vector(items)].concat()
}
fn peer(kind: i64, id: i64) -> Value {
    json!([kind, id])
}
fn input_peer(kind: i64, id: i64) -> Bytes {
    match kind {
        USER => [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat(),
        GROUP => [words(&[0x35a95cb9]), long(id)].concat(),
        _ => [words(&[0x27bcbbfc]), long(id), long(id + 1000)].concat(),
    }
}
fn done() -> Value {
    json!(["completed"])
}

#[test]
fn chat_themes_compare_gifts_by_slug_and_keep_generic_gifts_unmoved() {
    let moon = emoji("🌙");
    let none = emoji("");
    let first = unique(91, "gift-9", Some((0x59511722, 51)), &[1]);
    let renumbered = unique(92, "gift-9", None, &[1]);
    let restyled = unique(91, "gift-9", None, &[2]);
    let other = unique(91, "gift-8", None, &[1]);
    let plain = generic(7, true);
    let plain_again = generic(7, true);
    let plain_other = generic(8, true);
    let broken = generic(9, false);
    let all = [
        &moon,
        &none,
        &first,
        &renumbered,
        &restyled,
        &other,
        &plain,
        &plain_again,
        &plain_other,
    ];
    let output = run(
        json!({}),
        vec![
            json!({"op":"parse","themes":[moon, none, first, plain, broken]}),
            json!({"op":"equal","themes":all}),
            json!({"op":"move","theme":plain,"peer":[CHANNEL,5]}),
            json!({"op":"move","theme":moon,"peer":[CHANNEL,5]}),
            json!({"op":"move","theme":first,"peer":[CHANNEL,5]}),
            json!({"op":"move","theme":first,"peer":null}),
            json!({"op":"stored","theme":moon}),
        ],
    );
    let gift_moved = json!(["gift", "gift-9", [CHANNEL, 5], [1], false]);
    let gift_cleared = json!(["gift", "gift-9", null, [1], false]);
    let stored = [
        vec![4],
        b"type".to_vec(),
        vec![0],
        words(&[0]),
        vec![8],
        b"emoticon".to_vec(),
        vec![4],
        words(&[4]),
        "🌙".as_bytes().to_vec(),
    ]
    .concat();
    let expected = vec![
        json!([
            ["emoji", "🌙", false],
            ["emoji", "", true],
            ["gift", "gift-9", [USER, 51], [1], false],
            ["generic", 7, [5], false],
            null
        ]),
        json!([
            [1, 0, 0, 0, 0, 0, 0, 0, 0],
            [0, 1, 0, 0, 0, 0, 0, 0, 0],
            [0, 0, 1, 1, 0, 0, 0, 0, 0],
            [0, 0, 1, 1, 0, 0, 0, 0, 0],
            [0, 0, 0, 0, 1, 0, 0, 0, 0],
            [0, 0, 0, 0, 0, 1, 0, 0, 0],
            [0, 0, 0, 0, 0, 0, 1, 1, 0],
            [0, 0, 0, 0, 0, 0, 1, 1, 0],
            [0, 0, 0, 0, 0, 0, 0, 0, 1]
        ]),
        json!([["generic", 7, [5], false], true]),
        json!([["emoji", "🌙", false], true]),
        json!([gift_moved, true]),
        json!([gift_cleared, true]),
        json!([hex(&stored), ["emoji", "🌙", false], true]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn stored_theme_lists_are_equal_only_with_the_same_hash_and_themes() {
    let one = theme(1, "one");
    let two = theme(2, "two");
    let output = run(
        json!({}),
        vec![json!({"op":"listsEqual","lists":[
            [7, [one, two]], [7, [one, two]], [8, [one, two]], [7, [two, one]], [7, []]
        ]})],
    );
    assert_eq!(
        output,
        vec![json!([
            [1, 1, 0, 0, 0],
            [1, 1, 0, 0, 0],
            [0, 0, 1, 0, 0],
            [0, 0, 0, 1, 0],
            [0, 0, 0, 0, 1]
        ])]
    );
}

#[test]
fn a_gift_theme_leaves_its_previous_chat_of_any_kind() {
    let held = |constructor: u32, id: i64| unique(91, "gift-9", Some((constructor, id)), &[1]);
    let from_group = held(0x36c6019a, 62);
    let from_channel = held(0xa2a5371e, 63);
    let from_unknown = held(0x59511722, 64);
    let moon = emoji("🌙");
    let replies = json!({(SET):[updates(), updates(), updates(), updates(), updates()]});
    let set = |kind: i64, id: i64, theme: &Bytes| json!({"op":"setTheme","peer":[kind, id],"theme":theme});
    let read = |kind: i64, id: i64| json!({"op":"cached","peer":[kind, id]});
    let output = run(
        replies,
        vec![
            json!({"op":"peers","ids":[peer(USER,61),peer(GROUP,62),peer(CHANNEL,63),peer(USER,64),peer(GROUP,65),peer(CHANNEL,66),peer(SECRET,67),peer(USER,68)]}),
            json!({"op":"seed","peer":[GROUP,62],"theme":from_group}),
            json!({"op":"seed","peer":[CHANNEL,63],"theme":from_channel}),
            json!({"op":"seed","peer":[GROUP,65]}),
            json!({"op":"seed","peer":[CHANNEL,66]}),
            set(GROUP, 65, &from_channel),
            read(CHANNEL, 63),
            read(GROUP, 65),
            set(CHANNEL, 66, &from_group),
            read(GROUP, 62),
            read(CHANNEL, 66),
            set(USER, 61, &from_unknown),
            read(USER, 64),
            read(USER, 61),
            set(GROUP, 62, &moon),
            read(GROUP, 62),
            set(CHANNEL, 63, &moon),
            read(CHANNEL, 63),
            set(SECRET, 67, &moon),
            read(SECRET, 67),
            json!({"op":"requests","method":SET}),
        ],
    );
    let moved = |kind: i64, id: i64| json!(["gift", "gift-9", [kind, id], [1], false]);
    let moon_value = json!(["emoji", "🌙", false]);
    let request = |kind: i64, id: i64, theme: Bytes| {
        hex(&[words(&[0x081202c9]), input_peer(kind, id), theme].concat())
    };
    let gift = [words(&[0x87e5dfe4]), text("gift-9")].concat();
    let plain = [words(&[0xc93de95c]), text("🌙")].concat();
    let expected = vec![
        done(),
        json!(["channel", null, null]),
        json!(["group", moved(GROUP, 65)]),
        done(),
        json!(["group", null]),
        json!(["channel", moved(CHANNEL, 66), null]),
        done(),
        Value::Null,
        Value::Null,
        done(),
        json!(["group", moon_value.clone()]),
        done(),
        json!(["channel", moon_value, null]),
        done(),
        Value::Null,
        json!([
            request(GROUP, 65, gift.clone()),
            request(CHANNEL, 66, gift.clone()),
            request(USER, 61, gift),
            request(GROUP, 62, plain.clone()),
            request(CHANNEL, 63, plain)
        ]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn chat_wallpapers_change_only_user_and_channel_caches() {
    let replies = json!({(WALL):[updates(), updates(), "WALLPAPER_NOT_FOUND", updates()]});
    let read = |kind: i64, id: i64| json!({"op":"cached","peer":[kind, id]});
    let output = run(
        replies,
        vec![
            json!({"op":"peers","ids":[peer(CHANNEL,63),peer(GROUP,62),peer(SECRET,67)]}),
            json!({"op":"seed","peer":[CHANNEL,63]}),
            json!({"op":"seed","peer":[GROUP,62]}),
            json!({"op":"setWallpaper","peer":[CHANNEL,63],"color":0x112233,"both":false}),
            read(CHANNEL, 63),
            json!({"op":"setWallpaper","peer":[GROUP,62],"color":0x445566,"both":true}),
            read(GROUP, 62),
            json!({"op":"setWallpaper","peer":[SECRET,67],"color":0x445566,"both":true}),
            json!({"op":"revert","peer":[SECRET,67]}),
            json!({"op":"revert","peer":[GROUP,62]}),
            read(GROUP, 62),
            json!({"op":"message","peer":[CHANNEL,63],"id":5,"color":0x778899}),
            json!({"op":"existing","peer":[CHANNEL,63],"id":5,"both":true}),
            read(CHANNEL, 63),
            json!({"op":"existing","peer":[SECRET,67],"id":5,"both":true}),
            json!({"op":"requests","method":WALL}),
        ],
    );
    let channel = json!(["channel", null, ["color", 0x112233]]);
    let settings = |color: u32| words(&[0x372efcd0, 1, color]);
    let wallpaper = [words(&[0x967a462e]), long(0)].concat();
    let expected = vec![
        done(),
        channel.clone(),
        done(),
        json!(["group", null]),
        done(),
        json!(["failed"]),
        json!(["next", "completed"]),
        json!(["group", null]),
        done(),
        channel,
        done(),
        json!([
            hex(&[
                words(&[0x8ffacae1, 5]),
                input_peer(CHANNEL, 63),
                wallpaper.clone(),
                settings(0x112233)
            ]
            .concat()),
            hex(&[
                words(&[0x8ffacae1, 13]),
                input_peer(GROUP, 62),
                wallpaper,
                settings(0x445566)
            ]
            .concat()),
            hex(&[words(&[0x8ffacae1, 16]), input_peer(GROUP, 62)].concat()),
            hex(&[
                words(&[0x8ffacae1, 10]),
                input_peer(CHANNEL, 63),
                words(&[5])
            ]
            .concat())
        ]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn a_chat_theme_sync_with_nothing_stored_sends_hash_zero() {
    let replies = json!({(CHAT):[unchanged(), "CHAT_THEMES_REJECTED", chat_list(5, &[])]});
    let sync = json!({"op":"sync","hash":true});
    let read = json!({"op":"storedChatThemes"});
    let output = run(
        replies,
        vec![
            sync.clone(),
            read.clone(),
            sync.clone(),
            read.clone(),
            sync,
            read,
            json!({"op":"requests","method":CHAT}),
        ],
    );
    let request = hex(&[words(&[0xd638de89]), long(0)].concat());
    assert_eq!(output[0], json!(ANSWER));
    assert_eq!(output[1], Value::Null);
    assert_eq!(output[3], Value::Null);
    assert_eq!(output[4], json!(ANSWER));
    assert_eq!(output[5], Value::Null);
    assert_eq!(
        output[6],
        json!([request.clone(), request.clone(), request])
    );
}

#[test]
fn the_periodic_chat_theme_poll_stores_the_list_and_waits_before_repeating() {
    let replies = json!({(CHAT):[chat_list(33, &[theme(1, "one")])]});
    let output = run(replies, vec![json!({"op":"poll"})]);
    assert_eq!(output, vec![json!([[33, ["one"]], 0, false, 1])]);
}

#[test]
fn a_new_gift_theme_context_shows_the_cached_themes_while_loading() {
    let gift = unique(91, "gift-9", None, &[1]);
    let page = [
        words(&[0xbe098173, 0]),
        long(0),
        vector(&[emoji("🌙"), gift, generic(9, false)]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let output = run(
        json!({(GIFTS):[page]}),
        vec![
            json!({"op":"context"}),
            json!({"op":"page","loading":false,"count":2}),
            json!({"op":"cacheWritten"}),
            json!({"op":"context"}),
            json!({"op":"page","loading":true,"count":2}),
        ],
    );
    let themes = json!([["emoji", "🌙", false], ["gift", "gift-9", null, [1], false]]);
    assert_eq!(
        output,
        vec![
            json!([false, themes.clone()]),
            json!(true),
            json!(["loading", themes]),
        ]
    );
}

#[test]
fn the_engine_serves_chat_themes_cloud_themes_and_wallpapers() {
    let replies = json!({
        (CHAT):[chat_list(5, &[theme(1, "one")]), chat_list(6, &[theme(2, "two")]), unchanged()],
        (CLOUD):[chat_list(8, &[theme(3, "three")]), unchanged(), chat_list(9, &[theme(4, "four")])],
        (WALLPAPERS):[wallpaper_list(12, &[color_wallpaper(0x010203)]), words(&[0x1c199183]), wallpaper_list(13, &[])]
    });
    let output = run(
        replies,
        vec![
            json!({"op":"chatThemes","stored":5}),
            json!({"op":"chatThemes","force":true,"onlyCached":false,"stored":6}),
            json!({"op":"chatThemes","force":false,"onlyCached":true,"stored":6}),
            json!({"op":"chatThemes","force":false,"onlyCached":false,"stored":6}),
            json!({"op":"cloudThemes","take":3}),
            json!({"op":"cloudThemes","force":false,"take":2}),
            json!({"op":"cloudThemes","force":true,"take":2}),
            json!({"op":"wallpapers"}),
            json!({"op":"wallpapers","force":false}),
            json!({"op":"wallpapers","force":true}),
            json!({"op":"requests","method":CHAT}),
            json!({"op":"requests","method":CLOUD}),
            json!({"op":"requests","method":WALLPAPERS}),
        ],
    );
    let format = text(super::reference_platform());
    let chat = [0i64, 0, 6].map(|hash| hex(&[words(&[0xd638de89]), long(hash)].concat()));
    let cloud =
        [0i64, 8, 0].map(|hash| hex(&[words(&[0x7206e458]), format.clone(), long(hash)].concat()));
    let walls = [0i64, 12, 0].map(|hash| hex(&[words(&[0x07967d36]), long(hash)].concat()));
    let color = json!(["builtin", ["color", 0x010203]]);
    let expected = vec![
        json!([[], ["one"], "completed"]),
        json!([["two"], "completed"]),
        json!([["two"], "completed"]),
        json!([["two"], "completed"]),
        json!([[], ["three"], ["three"], "completed"]),
        json!([["three"], ["three"], "completed"]),
        json!([["four"], ["four"], "completed"]),
        json!([["builtin"], color.clone(), "completed"]),
        json!([color, "completed"]),
        json!([["builtin"], "completed"]),
        json!(chat),
        json!(cloud),
        json!(walls),
    ];
    assert_eq!(output, expected);
}

#[test]
fn engine_coding_helpers_report_sizes_equality_hashes_and_declared_types() {
    let output = run(
        json!({}),
        vec![
            json!({"op":"fileSize","bytes":[1,2,3,4,5]}),
            json!({"op":"mediaEqual","lists":[["a","b"],["a","b"],["b","a"],["a"],[]]}),
            json!({"op":"hash","strings":["", "a", "theme"]}),
            json!({"op":"declare","value":41}),
        ],
    );
    let allocated = output[0][1].as_i64().unwrap();
    assert!(allocated >= 5 && allocated % 512 == 0);
    assert_eq!(output[0][0], json!(5));
    assert_eq!(output[0][2], Value::Null);
    assert_eq!(
        output[1],
        json!([
            [1, 1, 0, 0, 0],
            [1, 1, 0, 0, 0],
            [0, 0, 1, 0, 0],
            [0, 0, 0, 1, 0],
            [0, 0, 0, 0, 1]
        ])
    );
    assert_eq!(
        output[2],
        json!(["", "a", "theme"].map(|x| murmur(x) as i32))
    );
    assert_eq!(output[3], json!([null, 41]));
}
