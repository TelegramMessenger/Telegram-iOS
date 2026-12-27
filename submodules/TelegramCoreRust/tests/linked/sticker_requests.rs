use serde_json::{json, Value};

const SEARCH: &str = "messages.searchStickers";
const GET: &str = "messages.getStickers";
const CUSTOM: &str = "messages.searchCustomEmoji";
const DOCUMENTS: &str = "messages.getCustomEmojiDocuments";
const SETS: &str = "messages.searchStickerSets";
const EMOJI_SETS: &str = "messages.searchEmojiStickerSets";
const WEBP: &str = "image/webp";
const VIDEO: &str = "video/webm";
const LOCAL: &str = "application/x-local-sticker";
const STICKER_CACHE: i8 = 5;
const EMOJI_CACHE: i8 = 26;
const REMOTE: i32 = 2;
const INSTALLED: i32 = 1;
type Bytes = Vec<u8>;

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = crate::common::batch("linked-sticker_requests", &inputs);
    for ((actual, expected), input) in actual.into_iter().zip(expected).zip(inputs) {
        assert_eq!(actual, expected, "{}", input["actions"]);
    }
}

fn case(replies: Value, actions: Value, trace: Value, rpc: Value) -> (Value, Value) {
    (
        json!({"replies":replies,"actions":actions}),
        json!({"trace":trace,"rpc":rpc}),
    )
}

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(items: Vec<Bytes>) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn search(query: &str, emoji: bool, icon: &str, offset: u32, hash: i64) -> Bytes {
    [
        words(&[0x29b1c66a, emoji as u32]),
        text(query),
        text(icon),
        vector(vec![text("en")]),
        words(&[offset, 128]),
        long(hash),
    ]
    .concat()
}
fn document(id: i64, mime: &str, emoji: bool, premium: bool) -> Bytes {
    let mut data = [
        words(&[0x8fd4c4d8, if premium { 2 } else { 0 }]),
        long(id),
        long(id + 1000),
        vec![2, 3, 7, 0],
        words(&[7200]),
        text(mime),
        long(150),
    ]
    .concat();
    if premium {
        data.extend(vector(vec![[
            words(&[0xde33b094, 0]),
            text("f"),
            words(&[128, 128, 6144]),
        ]
        .concat()]));
    }
    data.extend(words(&[2]));
    let attribute = [
        words(&[if emoji { 0xfd149899 } else { 0x6319d612 }, 0]),
        text("🙂"),
        words(&[0xffb62b95]),
    ]
    .concat();
    data.extend(vector(vec![attribute]));
    data
}
fn sticker(id: i64) -> Bytes {
    document(id, WEBP, false, false)
}
fn emoji(id: i64) -> Bytes {
    document(id, WEBP, true, false)
}
fn video(id: i64) -> Bytes {
    document(id, VIDEO, false, false)
}
fn premium(id: i64) -> Bytes {
    document(id, WEBP, false, true)
}
fn empty(id: i64) -> Bytes {
    [words(&[0x36f8c871]), long(id)].concat()
}
fn found(files: Vec<Bytes>, hash: i64, next: Option<u32>) -> Bytes {
    [
        words(&[0x82c9e290, next.is_some() as u32]),
        words(next.as_slice()),
        long(hash),
        vector(files),
    ]
    .concat()
}
fn unchanged(next: Option<u32>) -> Bytes {
    [
        words(&[0x6010c534, next.is_some() as u32]),
        words(next.as_slice()),
    ]
    .concat()
}
fn query(op: &str, emoji: bool, q: Option<&str>, icons: &[&str], scope: i32) -> Value {
    json!({"op":op,"emoji":emoji,"query":q,"icons":icons,"language":"en","scope":scope})
}
fn state(emoji: bool) -> Value {
    json!({"op":"state","emoji":emoji})
}
fn more(emoji: bool) -> Value {
    json!({"op":"more","emoji":emoji})
}
fn cache(collection: i8, key: &str) -> Value {
    json!({"op":"cache","collection":collection,"key":key,"timestamp":false})
}
fn file(id: i64, mime: &str) -> Value {
    json!([id, mime, false])
}
fn local(id: i64, key: &str) -> Value {
    json!({"id":id,"dc":2,"hash":5,"size":15,"mime":LOCAL,"keys":[key]})
}
fn install(namespace: i32, id: i64, items: Vec<Value>) -> Value {
    json!({"op":"install","namespace":namespace,"id":id,"items":items,"title":"Installed","name":"installed","hash":0,"access":0})
}

#[test]
fn sticker_pages_follow_not_modified_offsets_and_cache_the_unfiltered_first_page() {
    let initial = found(
        vec![sticker(11), video(12), premium(13), sticker(11), empty(99)],
        74,
        Some(15),
    );
    let last = found(vec![sticker(12), sticker(14), sticker(14)], 91, None);
    let start = query("start", false, Some("hearts"), &["❤"], REMOTE);
    let actions = json!([
        start,
        state(false),
        more(false),
        state(false),
        more(false),
        state(false),
        more(false),
        cache(STICKER_CACHE, "hearts")
    ]);
    let first = json!([[file(12, VIDEO), file(11, WEBP)], true, [[], []]]);
    let trace = json!([
        first,
        first,
        [
            [file(12, VIDEO), file(11, WEBP), file(14, WEBP)],
            false,
            [[], [], []]
        ],
        [
            74,
            [
                file(11, WEBP),
                file(12, VIDEO),
                [13, WEBP, true],
                file(11, WEBP)
            ]
        ]
    ]);
    let payloads = [0, 15, 22].map(|offset| search("hearts", false, "❤️", offset, 0));
    check([case(
        json!({(SEARCH):[initial,unchanged(Some(22)),last]}),
        actions,
        trace,
        json!({(SEARCH):payloads}),
    )]);
}

#[test]
fn warm_stickers_survive_errors_and_expired_entries_are_ignored_but_not_overwritten_by_zero_hash() {
    let start = query("start", false, Some("moon"), &[], REMOTE);
    let actions = json!([start,state(false),start,state(false),
        {"op":"retime","collection":STICKER_CACHE,"key":"moon","timestamp":0,"hash":123},
        start,state(false),{"op":"cache","collection":STICKER_CACHE,"key":"moon","timestamp":true}]);
    let warm = json!([[file(21, WEBP)], false, [[]]]);
    let replies = json!({(SEARCH):[found(vec![sticker(21)],123,None),"STICKER_SEARCH_FIXTURE",found(vec![sticker(22)],0,None)]});
    let trace = json!([
        warm,
        warm,
        [[file(22, WEBP)], false, [[]]],
        [123, [file(21, WEBP)], 0]
    ]);
    let requests = [0, 123, 0].map(|hash| search("moon", false, "", 0, hash));
    check([case(replies, actions, trace, json!({(SEARCH):requests}))]);
}

#[test]
fn installed_emoji_wins_over_remote_duplicates_and_page_failure_preserves_loaded_results() {
    let pack = install(8, 100, vec![local(31, "❤️"), local(32, "🧊")]);
    let start = query("start", true, Some("heart"), &["❤"], INSTALLED | REMOTE);
    let actions = json!([
        pack,
        start,
        state(true),
        more(true),
        state(true),
        more(true),
        state(true),
        more(true),
        start,
        state(true),
        cache(EMOJI_CACHE, "heart")
    ]);
    let replies = json!({(SEARCH):[found(vec![emoji(31),emoji(33),emoji(33)],0,Some(5)),
        found(vec![emoji(33),emoji(34)],50,Some(8)),"EMOJI_PAGE_FIXTURE",unchanged(None)]});
    let initial = json!([file(31, LOCAL), file(33, WEBP)]);
    let loaded = json!([file(31, LOCAL), file(33, WEBP), file(34, WEBP)]);
    let trace = json!([
        [initial, true],
        [loaded, true],
        [loaded, false],
        [initial, false],
        [0, [file(31, WEBP), file(33, WEBP), file(33, WEBP)]]
    ]);
    let requests = [0, 5, 8, 0].map(|offset| search("heart", true, "❤️", offset, 0));
    check([case(replies, actions, trace, json!({(SEARCH):requests}))]);
}

#[test]
fn legacy_stickers_sort_cache_keys_but_preserve_emoticon_order_in_requests() {
    let response = [
        words(&[0x30a6ec7e]),
        long(787),
        vector(vec![sticker(41), video(42), empty(49)]),
    ]
    .concat();
    let replies = json!({(GET):[response,words(&[0xf1749a22]),"LEGACY_STICKER_FIXTURE"]});
    let actions = json!([
        query("start", false, None, &["b", "a"], REMOTE),
        state(false),
        more(false),
        query("legacy", false, Some(""), &["a", "b"], REMOTE),
        query("legacy", false, None, &["b", "a"], REMOTE),
        cache(STICKER_CACHE, "ab")
    ]);
    let trace = json!([
        [[file(42, VIDEO), file(41, WEBP)], false, [[], []]],
        [42, 41, 42, 41],
        [42, 41, 42, 41],
        [787, [file(41, WEBP), file(42, VIDEO)]]
    ]);
    let requests = [("ba", 0), ("ab", 787), ("ba", 787)]
        .map(|(s, hash)| [words(&[0xd5a5d3a1]), text(s), long(hash)].concat());
    check([case(replies, actions, trace, json!({(GET):requests}))]);
}

#[test]
fn legacy_emoji_fetches_only_missing_documents_and_caches_original_multiplicity() {
    let ids = [
        words(&[0x7a1e11d1]),
        long(808),
        vector(vec![long(52), long(51), long(52)]),
    ]
    .concat();
    let replies = json!({(CUSTOM):[ids,words(&[0x481eadfa]),"LEGACY_EMOJI_FIXTURE"],(DOCUMENTS):[vector(vec![emoji(52),empty(53)])]});
    let mut media = local(51, "");
    media["op"] = json!("media");
    let actions = json!([
        media,
        query("start", true, None, &["❤"], REMOTE),
        state(true),
        more(true),
        query("legacy", true, Some(""), &["❤️"], REMOTE),
        query("legacy", true, None, &["❤"], REMOTE),
        query("legacy", true, None, &[], REMOTE),
        cache(EMOJI_CACHE, "❤️")
    ]);
    let trace = json!([
        [[file(52, WEBP), file(51, LOCAL)], false],
        [52, 51],
        [52, 51],
        [],
        [808, [file(52, WEBP), file(51, LOCAL), file(52, WEBP)]]
    ]);
    let requests =
        [0, 808, 808].map(|hash| [words(&[0x2c11c0d7]), text("❤️"), long(hash)].concat());
    let fetch = [words(&[0xd9ab0f54]), vector(vec![long(52)])].concat();
    check([case(
        replies,
        actions,
        trace,
        json!({(CUSTOM):requests,(DOCUMENTS):[fetch]}),
    )]);
}

#[test]
fn explicit_legacy_searches_keep_separate_hashes_and_cached_files_for_the_same_query() {
    let stickers = query("legacy", false, Some("animal"), &["🐱"], REMOTE);
    let emojis = query("legacy", true, Some("animal"), &["🐱"], REMOTE);
    let actions = json!([
        stickers,
        emojis,
        stickers,
        emojis,
        cache(STICKER_CACHE, "animal"),
        cache(EMOJI_CACHE, "animal")
    ]);
    let replies = json!({(SEARCH):[found(vec![sticker(81),video(82),empty(80)],40,None),
        found(vec![emoji(83),emoji(83),empty(84)],41,None),unchanged(None),"EXPLICIT_EMOJI_FIXTURE"]});
    let trace = json!([
        [82, 81],
        [83],
        [82, 81, 82, 81],
        [83],
        [40, [file(81, WEBP), file(82, VIDEO)]],
        [41, [file(83, WEBP), file(83, WEBP)]]
    ]);
    let requests = [(false, 0), (true, 0), (false, 40), (true, 41)]
        .map(|(emoji, hash)| search("animal", emoji, "🐱", 0, hash));
    check([case(replies, actions, trace, json!({(SEARCH):requests}))]);
}

fn pack(id: i64, title: &str) -> Bytes {
    [
        words(&[0x2dd14edc, 0]),
        long(id),
        long(id + 1000),
        text(title),
        text(&format!("fixture_{id}")),
        words(&[4, 1]),
    ]
    .concat()
}

#[test]
fn remote_set_search_parses_cover_variants_keywords_and_installed_emoji_membership() {
    let single = [words(&[0x6410a5d2]), pack(61, "Single"), sticker(611)].concat();
    let multi = [
        words(&[0x3407e51b]),
        pack(62, "Multiple"),
        vector(vec![empty(620), sticker(621), sticker(622)]),
    ]
    .concat();
    let none = [words(&[0x77b15d1c]), pack(63, "Empty")].concat();
    let icon = [words(&[0x12b299d4]), text("🙂"), vector(vec![long(641)])].concat();
    let keys = [
        words(&[0xfcfeb29c]),
        long(641),
        vector(vec![text("smile"), text("happy")]),
    ]
    .concat();
    let full = [
        words(&[0x40d13c0e]),
        pack(64, "Full"),
        vector(vec![icon]),
        vector(vec![keys]),
        vector(vec![sticker(641), sticker(642)]),
    ]
    .concat();
    let reply = [
        words(&[0x8af09dd2]),
        long(9),
        vector(vec![single, multi, none, full]),
    ]
    .concat();
    let current = words(&[0x0d54b65d]);
    let replies = json!({(SETS):[reply,current,"SET_FIXTURE"],(EMOJI_SETS):[reply,current,"EMOJI_SET_FIXTURE"]});
    let sets = |emoji: bool, q: &str, terminal: bool| json!({"op":"sets","query":q,"emoji":emoji,"terminal":terminal});
    let actions = json!([
        install(8, 62, vec![]),
        install(0, 61, vec![]),
        sets(false, "party", false),
        sets(true, "party", false),
        sets(false, "current", true),
        sets(true, "current", true),
        sets(false, "error", false),
        sets(true, "error", false)
    ]);
    let infos = |ns: i32, installed: bool| {
        json!([
            [ns, 61, "Single", 611, false],
            [ns, 62, "Multiple", 621, installed],
            [ns, 63, "Empty", null, false],
            [ns, 64, "Full", 641, false]
        ])
    };
    let entries = json!([
        [1000, 61, 611, []],
        [1001, 62, 621, []],
        [1001, 62, 622, []],
        [1003, 64, 641, ["🙂", "smile", "happy"]],
        [1003, 64, 642, []]
    ]);
    let trace = json!([
        [infos(0, false), entries],
        [infos(8, true), entries],
        true,
        true,
        [[], []],
        [[], []]
    ]);
    let requests = |method: u32| {
        ["party", "current", "error"].map(|q| [words(&[method, 0]), text(q), long(0)].concat())
    };
    check([case(
        replies,
        actions,
        trace,
        json!({(SETS):requests(0x35705b8a),(EMOJI_SETS):requests(0x92b4494c)}),
    )]);
}

fn ordered(id: i64, key: &str, collection: i32) -> Value {
    let mut spec = local(id, key);
    spec["op"] = json!("ordered");
    spec["key"] = json!(key);
    spec["collection"] = json!(collection);
    spec
}

#[test]
fn premium_search_interleaves_saved_recent_installed_and_remote_stickers() {
    let mut saved = ordered(71, "saved", 7);
    saved["strings"] = json!(["smile"]);
    let mut recent = ordered(72, "recent", 0);
    recent["mime"] = json!(VIDEO);
    recent["text"] = json!("smile");
    let pack = install(0, 109, vec![local(73, "smile"), local(74, "frown")]);
    let start = |scope| query("start", false, Some("smile"), &["smile"], scope);
    let actions = json!([{"op":"premium","id":1000},saved,recent,ordered(79,"greeting",10),pack,
        start(0),state(false),start(INSTALLED),state(false),{"op":"greeting"},start(INSTALLED|REMOTE),state(false),cache(STICKER_CACHE,"smile")]);
    let reply = found(
        vec![
            sticker(75),
            premium(76),
            video(77),
            premium(78),
            sticker(71),
        ],
        24,
        None,
    );
    let installed = json!([
        [file(71, LOCAL), file(72, VIDEO), file(73, LOCAL)],
        false,
        [["smile"], ["smile"], ["smile"]]
    ]);
    let all = json!([
        [
            file(71, LOCAL),
            file(72, VIDEO),
            [76, WEBP, true],
            file(73, LOCAL),
            file(77, VIDEO),
            [78, WEBP, true],
            file(75, WEBP)
        ],
        false,
        [["smile"], ["smile"], [], ["smile"], [], [], []]
    ]);
    let cached = json!([
        24,
        [
            file(75, WEBP),
            [76, WEBP, true],
            file(77, VIDEO),
            [78, WEBP, true],
            file(71, WEBP)
        ]
    ]);
    check([case(
        json!({(SEARCH):[reply]}),
        actions,
        json!([[[], false, []], installed, 79, all, cached]),
        json!({(SEARCH):[search("smile",false,"smile",0,0)]}),
    )]);
}
