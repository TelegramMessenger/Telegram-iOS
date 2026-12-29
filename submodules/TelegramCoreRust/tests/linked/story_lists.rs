use crate::common::batch;
use serde_json::{json, Value};

const PINNED: &str = "stories.getPinnedStories";
const ARCHIVE: &str = "stories.getStoriesArchive";
const ALBUM_STORIES: &str = "stories.getAlbumStories";
const ALBUMS: &str = "stories.getAlbums";
const CREATE: &str = "stories.createAlbum";
const UPDATE: &str = "stories.updateAlbum";
const REORDER: &str = "stories.reorderAlbums";
const DELETE: &str = "stories.deleteAlbum";
const SEARCH: &str = "stories.searchPosts";
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;
const PEER: u32 = 41;
const LIST: &str = "main";

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn long(number: i64) -> Vec<u8> {
    number.to_le_bytes().to_vec()
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, u32::try_from(records.len()).unwrap()]);
    bytes.extend(records.iter().flatten().copied());
    bytes
}

fn ids(values: &[u32]) -> Vec<u8> {
    vector(
        &values
            .iter()
            .map(|value| words(&[*value]))
            .collect::<Vec<_>>(),
    )
}

fn tl_string(text: &str) -> Vec<u8> {
    assert!(text.len() < 254);
    let mut bytes = vec![u8::try_from(text.len()).unwrap()];
    bytes.extend_from_slice(text.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn peer() -> Vec<u8> {
    [
        words(&[0xdde8a54c]),
        long(i64::from(PEER)),
        long(i64::from(PEER + 1000)),
    ]
    .concat()
}

fn photo(id: u32, date: u32, text: &str) -> Vec<u8> {
    let size = [
        words(&[0x75c78e60]),
        tl_string("x"),
        words(&[640, 480, 7000]),
    ]
    .concat();
    [
        words(&[0x53a1f8f1, 0x800a9, id, date, 2_100_000_000]),
        tl_string(text),
        words(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(i64::from(id)),
        long(412),
        words(&[0, date]),
        vector(&[size]),
        words(&[2, 0x1f68f201, 3, 7]),
        vector(&[long(i64::from(PEER))]),
        vector(&[]),
    ]
    .concat()
}

fn story_page(stories: &[Vec<u8>], total: u32, pins: Option<&[u32]>) -> Vec<u8> {
    [
        words(&[0x63c3dd0a, if pins.is_some() { 1 } else { 0 }, total]),
        vector(stories),
        pins.map(ids).unwrap_or_default(),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn album(id: u32, title: &str) -> Vec<u8> {
    [words(&[0x9325705a, 0, id]), tl_string(title)].concat()
}

fn albums(entries: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0xc3987a3a]), long(19), vector(entries)].concat()
}

fn found(stories: &[Vec<u8>], total: u32, next: &str) -> Vec<u8> {
    let entries: Vec<_> = stories
        .iter()
        .map(|story| {
            [
                words(&[0xe87acbc0, 0x59511722]),
                long(i64::from(PEER)),
                story.clone(),
            ]
            .concat()
        })
        .collect();
    [
        words(&[0xe2de7737, 1, total]),
        vector(&entries),
        tl_string(next),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn peer_request(method: u32, args: &[u32]) -> Vec<u8> {
    [words(&[method]), peer(), words(args)].concat()
}

fn folders_request() -> Vec<u8> {
    [peer_request(0x25b3eac7, &[]), long(0)].concat()
}

fn open(list: &str, archived: bool, folder: Option<u32>) -> Value {
    json!({"op": "open", "list": list, "peer": PEER, "archived": archived, "folder": folder})
}

fn observe(list: &str, when: Value) -> Value {
    json!({"op": "state", "list": list, "when": when})
}

fn ready() -> Value {
    observe(
        LIST,
        json!({"loading": false, "hasCache": true, "cached": false}),
    )
}

fn more(list: &str) -> Value {
    json!({"op": "more", "list": list})
}

fn loaded(snapshot: Value) -> Value {
    json!({"completed": true, "state": snapshot})
}

fn saved_item(id: u32, name: &str) -> Value {
    json!({"op": "remember", "list": LIST, "id": id, "saved": name})
}

fn cached_folder(id: u32) -> Value {
    json!({"op": "cachedFolder", "peer": PEER, "folder": id})
}

fn views(seen: u32, reacted: u32, forwarded: u32) -> Value {
    json!({"seen": seen, "reacted": reacted, "forwarded": forwarded, "peers": [PEER], "hasList": true})
}

fn view_update(id: u32, seen: u32, reacted: u32, forwarded: u32) -> Value {
    json!({"op": "views", "peer": PEER, "id": id, "value": {"seenCount": seen, "reactedCount": reacted,
           "forwardCount": forwarded, "seenPeerIds": [PEER], "reactions": [], "hasList": true}})
}

fn item(id: u32, date: u32, text: &str) -> Value {
    json!({"id": id, "peer": PEER, "text": text, "date": date, "folders": [],
           "reaction": null, "views": views(7, 0, 0)})
}

fn folder(id: u32, title: &str) -> Value {
    json!({"id": id, "title": title})
}

fn state(
    items: &[Value],
    pinned: &[u32],
    total: u32,
    folders: &[Value],
    cursor: Value,
    cached: bool,
) -> Value {
    json!({"items": items, "pinned": pinned, "total": total, "folders": folders, "cursor": cursor,
           "cached": cached, "hasCache": true, "cacheRead": true, "loading": false})
}

fn check(
    replies: Value,
    methods: &[&str],
    actions: Vec<Value>,
    trace: Vec<Value>,
    requests: Value,
) {
    super::require_linked_backend();
    let inputs =
        [json!({"users": [PEER], "replies": replies, "methods": methods, "actions": actions})];
    assert_eq!(
        batch("linked-story_lists", &inputs),
        vec![json!({"trace": trace, "requests": requests})]
    );
}

#[test]
fn pinned_pages_retry_the_same_offset_and_merge_live_changes_in_pin_order() {
    let mut full = vec![
        photo(9, 300, "first"),
        photo(8, 200, "second"),
        photo(7, 100, "third"),
    ];
    full.extend(vec![words(&[0x51e6ee4f, 6]); 97]);
    let last = [photo(9, 301, "edited"), photo(5, 400, "last")];
    let two = folder(2, "Two");
    let third = item(7, 100, "third");
    let second = item(8, 200, "second");
    let first = item(9, 300, "first");
    let final_item = item(5, 400, "last");
    let edited = item(9, 301, "edited");
    let head = state(
        &[third.clone(), second.clone(), first],
        &[7, 8],
        126,
        std::slice::from_ref(&two),
        json!(6),
        false,
    );
    let end = state(
        &[third.clone(), second, final_item.clone(), edited.clone()],
        &[7, 8],
        4,
        std::slice::from_ref(&two),
        Value::Null,
        false,
    );
    let mut updated = edited;
    updated["reaction"] = json!({"builtin": "👍"});
    updated["views"] = views(21, 2, 1);
    let live = state(
        &[updated, final_item, third],
        &[9],
        3,
        &[two],
        Value::Null,
        false,
    );
    let updates = json!({"op": "inject", "updates": [
        {"op": "added", "peer": PEER, "saved": "edited"},
        view_update(9, 21, 2, 1),
        {"op": "reaction", "peer": PEER, "id": 9, "builtin": "👍"},
        {"op": "deleted", "peer": PEER, "id": 8},
        {"op": "pins", "peer": PEER, "ids": [9]}
    ]});
    let pages = [0, 6, 6].map(|offset| peer_request(0x5821a5dc, &[offset, 100]));
    check(
        json!({(PINNED): [story_page(&full, 126, Some(&[7, 8])), "STORY_ID_INVALID", story_page(&last, 126, None)],
               (ALBUMS): [albums(&[album(2, "Two")]), "ALBUM_INVALID", words(&[0x564edaeb])]}),
        &[PINNED, ALBUMS],
        vec![
            open(LIST, false, None),
            ready(),
            more(LIST),
            more(LIST),
            more(LIST),
            saved_item(9, "edited"),
            updates,
            observe(LIST, json!({"pinned": [9]})),
        ],
        vec![
            Value::Null,
            head.clone(),
            loaded(head),
            loaded(end.clone()),
            loaded(end),
            Value::Null,
            Value::Null,
            live,
        ],
        json!({(PINNED): pages, (ALBUMS): vec![folders_request(); 3]}),
    );
}

#[test]
fn folder_mutations_validate_and_deduplicate_payloads_and_restore_the_saved_head() {
    let eight = item(8, 200, "eight");
    let mut member = eight.clone();
    member["folders"] = json!([3]);
    let two = folder(2, "Two");
    let three = folder(3, "Three");
    let renamed = folder(3, "New");
    let snapshot = |row: &Value, folders: &[Value]| {
        state(
            std::slice::from_ref(row),
            &[],
            1,
            folders,
            Value::Null,
            false,
        )
    };
    let create = json!({"op": "create", "list": LIST, "title": "3", "items": [8, 8]});
    let rename = |title| json!({"op": "rename", "list": LIST, "folder": 3, "title": title});
    let delete = json!({"op": "delete", "list": LIST, "folder": 2});
    let restored = state(
        std::slice::from_ref(&eight),
        &[],
        1,
        std::slice::from_ref(&renamed),
        json!(0),
        true,
    );
    let create_rpc = [peer_request(0xa36396e5, &[]), tl_string("3"), ids(&[8])].concat();
    let update_prefix = |flags| [words(&[0x5e5259b6, flags]), peer(), words(&[3])].concat();
    let edits = [
        [update_prefix(1), tl_string("Bad")].concat(),
        [update_prefix(1), tl_string("new")].concat(),
        [update_prefix(4), ids(&[8])].concat(),
        [update_prefix(2), ids(&[8])].concat(),
    ];
    let order_rpc = [peer_request(0x8535fbd9, &[]), ids(&[3, 2])].concat();
    let album_head = json!({"count": 1, "ids": [8]});
    check(
        json!({(PINNED): [story_page(&[photo(8, 200, "eight")], 1, None), "PEER_ID_INVALID"],
               (ALBUMS): [albums(&[album(2, "Two")]), "PEER_ID_INVALID"],
               (CREATE): [album(3, "Three")],
               (UPDATE): [album(4, "Wrong"), album(3, "New"), album(3, "New"), album(3, "New")],
               (REORDER): [words(&[TRUE])], (DELETE): [words(&[FALSE]), words(&[TRUE])]}),
        &[
            PINNED,
            ALBUMS,
            CREATE,
            UPDATE,
            REORDER,
            DELETE,
            ALBUM_STORIES,
        ],
        vec![
            open(LIST, false, None),
            ready(),
            create,
            cached_folder(3),
            rename("Bad"),
            observe(LIST, json!({})),
            rename("new"),
            json!({"op": "orderFolders", "list": LIST, "ids": [3, 3, 2]}),
            observe(LIST, json!({})),
            json!({"op": "orderItems", "list": LIST, "ids": [8]}),
            json!({"op": "membership", "list": LIST, "folder": 3, "items": [8], "ids": [8]}),
            cached_folder(3),
            json!({"op": "add", "list": LIST, "folder": 3, "items": [8, 8]}),
            observe(LIST, json!({"firstFolders": [3]})),
            cached_folder(3),
            json!({"op": "remove", "list": LIST, "folder": 3, "ids": [8, 8]}),
            observe(LIST, json!({"firstFolders": []})),
            delete.clone(),
            observe(LIST, json!({})),
            delete,
            open("reopened", false, None),
            more("reopened"),
        ],
        vec![
            Value::Null,
            snapshot(&eight, std::slice::from_ref(&two)),
            json!(3),
            album_head.clone(),
            json!(false),
            snapshot(&eight, &[two.clone(), three]),
            json!(true),
            json!(true),
            snapshot(&eight, &[renamed.clone(), two.clone()]),
            json!(false),
            json!(false),
            album_head,
            json!(true),
            snapshot(&member, &[renamed.clone(), two.clone()]),
            Value::Null,
            json!(true),
            snapshot(&eight, &[renamed.clone(), two.clone()]),
            json!(false),
            snapshot(&eight, &[renamed, two]),
            json!(true),
            Value::Null,
            loaded(restored),
        ],
        json!({(PINNED): vec![peer_request(0x5821a5dc, &[0, 100]); 2], (ALBUMS): vec![folders_request(); 2],
               (CREATE): [create_rpc], (UPDATE): edits, (REORDER): [order_rpc],
               (DELETE): vec![peer_request(0x8d3456d0, &[2]); 2], (ALBUM_STORIES): []}),
    );
}

#[test]
fn album_pagination_counts_filtered_records_and_reordering_replaces_the_cached_head() {
    let a = photo(8, 100, "eight");
    let b = photo(9, 200, "nine");
    let mut full = vec![a.clone()];
    full.extend(vec![words(&[0xffadc913, 0, 77, 300, 2_100_000_000]); 99]);
    let order = |ids: &[u32]| json!({"op": "orderItems", "list": LIST, "ids": ids});
    let eight = item(8, 100, "eight");
    let nine = item(9, 200, "nine");
    let head = state(
        std::slice::from_ref(&eight),
        &[],
        101,
        &[],
        json!(100),
        false,
    );
    let tail = state(
        &[eight.clone(), nine.clone()],
        &[],
        2,
        &[],
        Value::Null,
        false,
    );
    let reordered = state(&[nine, eight], &[], 2, &[], Value::Null, false);
    let cached_head = json!({"count": 101, "ids": [8]});
    let pages = [0, 100, 0].map(|offset| peer_request(0xac806d61, &[3, offset, 100]));
    let order_prefix = [words(&[0x5e5259b6, 8]), peer(), words(&[3])].concat();
    let edits = [
        [order_prefix.clone(), ids(&[9])].concat(),
        [order_prefix, ids(&[9, 8])].concat(),
    ];
    check(
        json!({(ALBUM_STORIES): [story_page(&full, 101, None), story_page(std::slice::from_ref(&b), 101, None),
                                story_page(&[b, a], 2, None)], (UPDATE): ["ALBUM_INVALID", album(3, "Three")]}),
        &[ALBUM_STORIES, UPDATE, ALBUMS, PINNED],
        vec![
            open(LIST, false, Some(3)),
            ready(),
            cached_folder(3),
            more(LIST),
            cached_folder(3),
            order(&[]),
            order(&[0]),
            order(&[9]),
            cached_folder(3),
            order(&[9, 8, 9]),
            observe(LIST, json!({"cached": false, "firstId": 9})),
            cached_folder(3),
        ],
        vec![
            Value::Null,
            head,
            cached_head.clone(),
            loaded(tail),
            cached_head.clone(),
            json!(true),
            json!(false),
            json!(false),
            cached_head,
            json!(true),
            reordered,
            json!({"count": 2, "ids": [9, 8]}),
        ],
        json!({(ALBUM_STORIES): pages, (UPDATE): edits, (ALBUMS): [], (PINNED): []}),
    );
}

#[test]
fn archive_stops_on_a_repeated_last_id_even_when_the_server_reports_more() {
    let deleted = vec![words(&[0x51e6ee4f, 5]); 99];
    let mut first = vec![photo(7, 200, "old")];
    let mut second = vec![photo(6, 300, "new")];
    first.extend(deleted.clone());
    second.extend(deleted);
    let old = item(7, 200, "old");
    let head = state(std::slice::from_ref(&old), &[], 200, &[], json!(5), false);
    let end = state(&[item(6, 300, "new"), old], &[], 2, &[], Value::Null, false);
    let pages = [0, 5].map(|offset| peer_request(0xb4352016, &[offset, 100]));
    check(
        json!({(ARCHIVE): [story_page(&first, 200, None), story_page(&second, 200, None)]}),
        &[ARCHIVE, PINNED, ALBUMS],
        vec![open(LIST, true, None), ready(), more(LIST), more(LIST)],
        vec![Value::Null, head, loaded(end.clone()), loaded(end)],
        json!({(ARCHIVE): pages, (PINNED): [], (ALBUMS): []}),
    );
}

#[test]
fn scoped_search_retries_and_closes_a_repeated_cursor_then_applies_live_updates() {
    let first = item(9, 300, "first");
    let head = state(
        std::slice::from_ref(&first),
        &[],
        23,
        &[],
        json!("abc"),
        false,
    );
    let end = state(
        &[item(9, 400, "replacement"), item(8, 200, "last")],
        &[],
        2,
        &[],
        Value::Null,
        false,
    );
    let mut updated = first;
    updated["reaction"] = json!({"builtin": "❤"});
    updated["views"] = views(42, 1, 0);
    let live = state(&[updated], &[], 1, &[], Value::Null, false);
    let updates = json!({"op": "inject", "updates": [
        {"op": "added", "peer": PEER, "saved": "first"},
        {"op": "reaction", "peer": PEER, "id": 9, "builtin": "❤"},
        view_update(9, 42, 1, 0),
        {"op": "deleted", "peer": PEER, "id": 8}
    ]});
    let prefix = [words(&[0xd1810907, 5]), tl_string("tag"), peer()].concat();
    let searches = ["", "abc", "abc"]
        .map(|offset| [prefix.clone(), tl_string(offset), words(&[100])].concat());
    check(
        json!({(SEARCH): [found(&[photo(9, 300, "first")], 23, "abc"), "SEARCH_QUERY_EMPTY",
                          found(&[photo(9, 400, "replacement"), photo(8, 200, "last")], 23, "abc")]}),
        &[SEARCH, PINNED, ALBUMS],
        vec![
            json!({"op": "open", "list": LIST, "peer": PEER, "query": "#tag"}),
            ready(),
            saved_item(9, "first"),
            more(LIST),
            more(LIST),
            more(LIST),
            updates,
            observe(LIST, json!({"total": 1})),
        ],
        vec![
            Value::Null,
            head.clone(),
            Value::Null,
            loaded(head),
            loaded(end.clone()),
            loaded(end),
            Value::Null,
            live,
        ],
        json!({(SEARCH): searches, (PINNED): [], (ALBUMS): []}),
    );
}
