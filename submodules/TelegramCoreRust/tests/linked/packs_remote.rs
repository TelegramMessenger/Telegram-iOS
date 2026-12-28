use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const SEARCH_SETS: &str = "messages.searchStickerSets";
const SEARCH_EMOJI_SETS: &str = "messages.searchEmojiStickerSets";
const SEARCH: &str = "messages.searchStickers";
const GET: &str = "messages.getStickers";
const CUSTOM: &str = "messages.searchCustomEmoji";
const DOCUMENTS: &str = "messages.getCustomEmojiDocuments";
const ARCHIVED: &str = "messages.getArchivedStickers";
const UNINSTALL: &str = "messages.uninstallStickerSet";
const ATTACHED: &str = "messages.getAttachedStickers";
const SET: &str = "messages.getStickerSet";
const PHOTOS: &str = "photos.getUserPhotos";
const RESOLVE: &str = "contacts.resolveUsername";
const INLINE: &str = "messages.getInlineBotResults";

fn run(replies: Value, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs = [json!({"replies":replies,"steps":steps})];
    let mut outputs = crate::common::batch("linked-packs_remote", &inputs);
    outputs.remove(0).as_array().unwrap().clone()
}
fn murmur(value: &str) -> i32 {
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
    (hash ^ (hash >> 16)) as i32
}
fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn raw(value: &[u8]) -> Bytes {
    let mut data = vec![u8::try_from(value.len()).unwrap()];
    data.extend_from_slice(value);
    while data.len() % 4 != 0 {
        data.push(0);
    }
    data
}
fn text(s: &str) -> Bytes {
    raw(s.as_bytes())
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}
fn document(id: i64, reference: &[u8]) -> Bytes {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 2),
        raw(reference),
        words(&[7]),
        text("image/webp"),
        long(10),
        words(&[2]),
        vector(&[]),
    ]
    .concat()
}
fn set(id: i64) -> Bytes {
    [
        words(&[0x2dd14edc, 0]),
        long(id),
        long(id + 1000),
        text(&format!("t{id}")),
        text(&format!("s{id}")),
        words(&[1, id as u32]),
    ]
    .concat()
}
fn full(id: i64, documents: &[i64]) -> Bytes {
    let documents: Vec<Bytes> = documents.iter().map(|d| document(*d, b"")).collect();
    [
        words(&[0x40d13c0e]),
        set(id),
        vector(&[]),
        vector(&[]),
        vector(&documents),
    ]
    .concat()
}
fn found_sets(sets: &[Bytes]) -> Bytes {
    [words(&[0x8af09dd2]), long(0), vector(sets)].concat()
}
fn pack(id: i64, title: &str, short: &str, items: &[i64]) -> Value {
    json!({"id":id,"title":title,"short":short,"items":items})
}
fn requests(method: &str) -> Value {
    json!({"op":"requests","method":method})
}

#[test]
fn set_searches_match_installed_titles_locally_and_mark_installed_remote_results() {
    let local = |query: &str, emoji: bool| json!({"op":"localSets","query":query,"emoji":emoji});
    let remote = |query: &str, emoji: bool| json!({"op":"remoteSets","query":query,"emoji":emoji});
    let output = run(
        json!({
            (SEARCH_SETS): [found_sets(&[full(5, &[71, 72]), full(6, &[])]), "SEARCH_DOWN"],
            (SEARCH_EMOJI_SETS): [found_sets(&[full(5, &[73]), full(6, &[74])]), "SEARCH_DOWN"],
        }),
        vec![
            json!({"op":"install","namespace":0,"packs":[
                pack(1, "Red Cats", "one", &[11, 12]),
                pack(2, "Dogs", "catalog", &[21]),
                pack(3, "Birds", "bird", &[31]),
            ]}),
            json!({"op":"install","namespace":8,"packs":[pack(5, "Cat Faces", "faces", &[51])]}),
            local("cAt", false),
            local("cat", true),
            local("zebra", true),
            remote("cat", false),
            remote("dog", false),
            remote("cat", true),
            remote("dog", true),
            requests(SEARCH_SETS),
            requests(SEARCH_EMOJI_SETS),
        ],
    );
    let search =
        |constructor: u32, query: &str| [words(&[constructor, 0]), text(query), long(0)].concat();
    let expected = vec![
        json!([
            [[0, 1, "Red Cats", 11, true], [0, 2, "Dogs", 21, true]],
            [[0, 1, 11], [0, 1, 12], [1, 2, 21]]
        ]),
        json!([[[8, 5, "Cat Faces", 51, true]], [[0, 5, 51]]]),
        json!([[], []]),
        json!([
            [[0, 5, "t5", 71, false], [0, 6, "t6", null, false]],
            [[1000, 5, 71], [1000, 5, 72]]
        ]),
        json!([[], []]),
        json!([
            [[8, 5, "t5", 73, true], [8, 6, "t6", 74, false]],
            [[1000, 5, 73], [1001, 6, 74]]
        ]),
        json!([[], []]),
        json!([search(0x35705b8a, "cat"), search(0x35705b8a, "dog")]),
        json!([search(0x92b4494c, "cat"), search(0x92b4494c, "dog")]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn sticker_and_emoji_searches_forward_their_arguments_to_the_server() {
    let heart = "\u{2764}";
    let found = [
        words(&[0x82c9e290, 0]),
        long(5),
        vector(&[document(81, b"")]),
    ]
    .concat();
    let emoji_list = [words(&[0x7a1e11d1]), long(0), vector(&[long(91)])].concat();
    let output = run(
        json!({
            (SEARCH): ["SEARCH_DOWN", found],
            (GET): ["SEARCH_DOWN", "SEARCH_DOWN"],
            (CUSTOM): [emoji_list],
            (DOCUMENTS): [vector(&[document(91, b"")])],
        }),
        vec![
            json!({"op":"stickers","query":"cat","emoticon":[heart],"language":"en"}),
            json!({"op":"stickers","query":null,"emoticon":["m"],"language":""}),
            json!({"op":"categoryStickers","identifiers":["a","b"]}),
            json!({"op":"emoji","query":"dog","emoticon":["d"],"language":"fr"}),
            json!({"op":"categoryEmoji","identifiers":["x","y"]}),
            json!({"op":"contexts","query":null,"emoticon":["a"]}),
            json!({"op":"contexts","query":"cat","emoticon":[]}),
            json!({"op":"greeting","id":33}),
            requests(SEARCH),
            requests(GET),
            requests(CUSTOM),
        ],
    );
    let search = |flags: u32, query: &str, emoticon: &str, language: &str| {
        [
            words(&[0x29b1c66a, flags]),
            text(query),
            text(emoticon),
            vector(&[text(language)]),
            words(&[0, 128]),
            long(0),
        ]
        .concat()
    };
    let get = |emoticon: &str| [words(&[0xd5a5d3a1]), text(emoticon), long(0)].concat();
    let nothing = json!([[[], false], [[], true]]);
    let custom = [words(&[0x2c11c0d7]), text("xy"), long(0)].concat();
    let expected = vec![
        nothing.clone(),
        nothing.clone(),
        nothing,
        json!([[[], false], [[81], true]]),
        json!([[[], false], [[91], true]]),
        json!([0, false, 0, false]),
        json!([0, false, 0, false]),
        json!(33),
        json!([
            search(0, "cat", "\u{2764}\u{FE0F}", "en"),
            search(1, "dog", "d", "fr")
        ]),
        json!([get("m"), get("ab")]),
        json!([custom]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn gif_search_and_archived_packs_pass_through_the_engine() {
    let bot = [
        words(&[0xb1b8cc83, 0x4003, 0]),
        long(11),
        long(1011),
        text("GIF Bot"),
        words(&[1]),
    ]
    .concat();
    let resolved = [
        words(&[0x7f077ad9, 0x59511722]),
        long(11),
        vector(&[]),
        vector(&[bot]),
    ]
    .concat();
    let message = [words(&[0x8c7f65e2, 0]), text("GIF")].concat();
    let item = [words(&[0x11965f3a, 0]), text("gif-1"), text("gif"), message].concat();
    let results = [
        words(&[0xe021f2f6, 3]),
        long(9),
        text("cursor/2"),
        vector(&[item]),
        words(&[0]),
        vector(&[]),
    ]
    .concat();
    let archived = [words(&[0x4fcba9c8, 1]), vector(&[full(7, &[75])])].concat();
    let output = run(
        json!({
            (RESOLVE): [resolved],
            (INLINE): [results],
            (ARCHIVED): [archived, "ARCHIVE_DOWN"],
            (UNINSTALL): [words(&[0x997275b5])],
        }),
        vec![
            json!({"op":"users","ids":[1000]}),
            json!({"op":"gifs","query":"dance","offset":"cursor/1"}),
            json!({"op":"archived","namespace":"emoji"}),
            json!({"op":"archived","namespace":"stickers"}),
            json!({"op":"removeArchived","id":7}),
            requests(RESOLVE),
            requests(INLINE),
            requests(ARCHIVED),
            requests(UNINSTALL),
        ],
    );
    let inline = [
        words(&[0x514e999d, 0, 0xf21158c6]),
        long(11),
        long(1011),
        words(&[0xdde8a54c]),
        long(1000),
        long(2000),
        text("dance"),
        text("cursor/1"),
    ]
    .concat();
    let listed = |flags: u32| [words(&[0x57f17692, flags]), long(0), words(&[200])].concat();
    let lookup = [words(&[0x725afbbc, 0]), text("gif")].concat();
    let removal = [words(&[0xf96e55de, 0x9de7a269]), long(7), long(1007)].concat();
    let expected = vec![
        json!([[["gif-1"], "cursor/2"]]),
        json!([[7, [75]]]),
        json!([]),
        json!(true),
        json!([lookup]),
        json!([inline]),
        json!([listed(2), listed(0)]),
        json!([removal]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn emoji_keywords_are_matched_by_prefix_or_exactly_and_sorted_by_length() {
    let install = |code: &str, items: Value| json!({"op":"keywordInstall","code":code,"language":"en","version":3,"timestamp":2_147_000_000,"items":items});
    let start = |query: &str, exact: bool| json!({"op":"keywordStart","code":"en-US","query":query,"exact":exact});
    let result = json!({"op":"keywordResult"});
    let operations =
        json!({"op":"keywordOperations","peer":i64::from(murmur("en-US").unsigned_abs())});
    let output = run(
        json!({}),
        vec![
            install(
                "en-US",
                json!([
                    ["category", ["4"]],
                    ["cat", ["1", "2"]],
                    ["cart", ["3"]],
                    ["happy car", ["5"]],
                    ["dog", ["6"]],
                    ["cars", ["7"]]
                ]),
            ),
            install("de-DE", json!([["cab", ["8"]]])),
            start("ca", false),
            result.clone(),
            start("Cat", true),
            result.clone(),
            start("zz", false),
            result.clone(),
            start("!!!", false),
            result.clone(),
            start("  \n ", false),
            result,
            operations,
        ],
    );
    let expected = vec![
        json!([
            ["cat", ["1", "2"]],
            ["cars", ["7"]],
            ["cart", ["3"]],
            ["category", ["4"]],
            ["happy car", ["5"]]
        ]),
        json!([["cat", ["1", "2"]]]),
        json!([]),
        json!([]),
        json!([]),
        json!([]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn missing_or_stale_emoji_keywords_queue_a_download_and_wait_for_it() {
    let install = |timestamp: i64, version: i64, id: i64, keyword: &str| json!({"op":"keywordInstall","code":"it","language":"it-remote","version":version,"timestamp":timestamp,"base":id,"items":[[keyword, ["e"]]]});
    let start = json!({"op":"keywordStart","code":"it","query":"ga","exact":false});
    let peek = json!({"op":"keywordPeek"});
    let result = json!({"op":"keywordResult"});
    let operations =
        json!({"op":"keywordOperations","peer":i64::from(murmur("it").unsigned_abs())});
    let missing = run(
        json!({}),
        vec![
            start.clone(),
            operations.clone(),
            peek.clone(),
            install(5, 1, 0, "gatto"),
            result.clone(),
        ],
    );
    assert_eq!(
        missing,
        vec![
            json!([["it", null, null]]),
            Value::Null,
            json!([["gatto", ["e"]]]),
        ]
    );
    let stale = run(
        json!({}),
        vec![
            install(5, 7, 0, "gallo"),
            start,
            operations,
            install(5, 7, 1, "gamba"),
            peek,
            install(6, 8, 2, "gara"),
            result,
        ],
    );
    assert_eq!(
        stale,
        vec![
            json!([["it", "it-remote", 7]]),
            Value::Null,
            json!([["gara", ["e"]]]),
        ]
    );
}

#[test]
fn attached_sticker_sets_are_requested_for_cloud_photos_and_files_only() {
    let covered = [words(&[0x6410a5d2]), set(1), document(61, b"")].concat();
    let multi = [words(&[0x3407e51b]), set(2), vector(&[document(62, b"")])].concat();
    let bare = [words(&[0x77b15d1c]), set(4)].concat();
    let answer = vector(&[covered, multi, full(3, &[63]), bare]);
    let output = run(
        json!({(ATTACHED): [answer.clone(), answer]}),
        vec![
            json!({"op":"attached","kind":"file","id":41}),
            json!({"op":"attached","kind":"photo","id":42}),
            json!({"op":"attached","kind":"file","id":43,"local":true}),
            json!({"op":"attached","kind":"photo","id":44,"local":true}),
            requests(ATTACHED),
        ],
    );
    let file = [
        words(&[0xcc5b67cc, 0x438865b, 0x1abfb575]),
        long(41),
        long(43),
        raw(&[1, 2]),
    ]
    .concat();
    let photo = [
        words(&[0xcc5b67cc, 0x4a992157, 0x3bb3b94a]),
        long(42),
        long(43),
        raw(&[1, 2]),
    ]
    .concat();
    let sets = json!([[1, 1001], [2, 1002], [3, 1003], [4, 1004]]);
    let expected = vec![
        sets.clone(),
        sets,
        json!([]),
        json!([]),
        json!([file, photo]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn a_rejected_attached_sets_request_retries_once_with_a_fresh_file_reference() {
    let sticker_set = [
        words(&[0x6e153f16]),
        set(9),
        vector(&[]),
        vector(&[]),
        vector(&[document(41, &[9, 9, 9])]),
    ]
    .concat();
    let answer = vector(&[[words(&[0x77b15d1c]), set(9)].concat()]);
    let photo = [
        words(&[0xfb197a65, 0]),
        long(42),
        long(43),
        raw(&[7, 7]),
        words(&[5]),
        vector(&[[words(&[0x75c78e60]), text("x"), words(&[10, 10, 10])].concat()]),
        words(&[2]),
    ]
    .concat();
    let photos = [words(&[0x8dca6aa5]), vector(&[photo]), vector(&[])].concat();
    let output = run(
        json!({
            (ATTACHED): [
                "FILE_REFERENCE_EXPIRED", answer.clone(),
                "FILE_REFERENCE_EXPIRED", "STILL_EXPIRED",
                "FILE_REFERENCE_EXPIRED", answer,
                "FILE_REFERENCE_EXPIRED",
                "FILE_REFERENCE_EXPIRED"
            ],
            (SET): [sticker_set.clone(), sticker_set],
            (PHOTOS): [photos],
        }),
        vec![
            json!({"op":"users","ids":[500]}),
            json!({"op":"attached","kind":"file","id":41,"pack":"fresh"}),
            json!({"op":"attached","kind":"file","id":41,"sticker":"fresh"}),
            json!({"op":"attached","kind":"photo","id":42,"avatarOf":500}),
            json!({"op":"attached","kind":"file","id":41}),
            json!({"op":"attached","kind":"photo","id":42}),
            requests(ATTACHED),
            requests(SET),
            requests(PHOTOS),
        ],
    );
    let file = |reference: &[u8]| {
        [
            words(&[0xcc5b67cc, 0x438865b, 0x1abfb575]),
            long(41),
            long(43),
            raw(reference),
        ]
        .concat()
    };
    let image = |reference: &[u8]| {
        [
            words(&[0xcc5b67cc, 0x4a992157, 0x3bb3b94a]),
            long(42),
            long(43),
            raw(reference),
        ]
        .concat()
    };
    let lookup = [words(&[0xc8a0ec74, 0x861cc8a0]), text("fresh"), words(&[0])].concat();
    let avatars = [
        words(&[0x91cd32a8, 0xf21158c6]),
        long(500),
        long(1500),
        words(&[0]),
        long(0),
        words(&[100]),
    ]
    .concat();
    let expected = vec![
        json!([[9, 1009]]),
        json!([]),
        json!([[9, 1009]]),
        json!([]),
        json!([]),
        json!([
            file(&[1, 2]),
            file(&[9, 9, 9]),
            file(&[1, 2]),
            file(&[9, 9, 9]),
            image(&[1, 2]),
            image(&[7, 7]),
            file(&[1, 2]),
            image(&[1, 2])
        ]),
        json!([lookup.clone(), lookup]),
        json!([avatars]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn a_failed_reference_refresh_leaves_the_attached_sets_request_unanswered() {
    let output = run(
        json!({
            (ATTACHED): ["FILE_REFERENCE_EXPIRED"],
            (SET): ["STICKERSET_INVALID"],
        }),
        vec![
            json!({"op":"attachedPending","kind":"file","id":41,"pack":"gone"}),
            requests(ATTACHED),
            requests(SET),
        ],
    );
    let attached = [
        words(&[0xcc5b67cc, 0x438865b, 0x1abfb575]),
        long(41),
        long(43),
        raw(&[1, 2]),
    ]
    .concat();
    let lookup = [words(&[0xc8a0ec74, 0x861cc8a0]), text("gone"), words(&[0])].concat();
    let expected = vec![json!(false), json!([attached]), json!([lookup])];
    assert_eq!(output, expected);
}
