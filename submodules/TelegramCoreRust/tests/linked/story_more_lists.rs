use serde_json::{json, Value};

type Bytes = Vec<u8>;
const PINNED: &str = "stories.getPinnedStories";
const ALBUMS: &str = "stories.getAlbums";
const CREATE: &str = "stories.createAlbum";
const UPDATE: &str = "stories.updateAlbum";
const DELETE: &str = "stories.deleteAlbum";
const REORDER: &str = "stories.reorderAlbums";
const PEER: &str = "stories.getPeerStories";
const SEARCH: &str = "stories.searchPosts";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn double(value: f64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn ints(values: &[u32]) -> Bytes {
    [words(&[0x1cb5c415, values.len() as u32]), words(values)].concat()
}

fn photo(id: i64) -> Bytes {
    let size = [words(&[0x75c78e60]), text("x"), words(&[640, 480, 5])].concat();
    [
        words(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(id),
        long(id + 1),
        words(&[0, 123]),
        vector(&[size]),
        words(&[2]),
    ]
    .concat()
}

fn story(id: u32, date: u32) -> Bytes {
    [
        words(&[0x53a1f8f1, 0, id, date, 2_100_000_000]),
        photo(900 + i64::from(id)),
    ]
    .concat()
}

fn foldered_story(id: u32, date: u32) -> Bytes {
    [
        words(&[0x53a1f8f1, 524288, id, date, 2_100_000_000]),
        photo(900 + i64::from(id)),
        ints(&[]),
    ]
    .concat()
}

fn decorated_story(id: u32, date: u32) -> Bytes {
    let entity = [words(&[0xc8cf05f8, 0, 1]), long(71)].concat();
    let coordinates = [
        words(&[0xcfc9e002, 0]),
        [1.0, 2.0, 3.0, 4.0, 5.0].map(double).concat(),
    ]
    .concat();
    let area = [
        words(&[0x14455871, 0]),
        coordinates,
        words(&[0x8935fc73]),
        long(72),
    ]
    .concat();
    [
        words(&[0x53a1f8f1, 2 | 16384, id, date, 2_100_000_000]),
        vector(&[entity]),
        photo(900 + i64::from(id)),
        vector(&[area]),
    ]
    .concat()
}

fn stories(items: &[Bytes], pinned: &[u32]) -> Bytes {
    [
        words(&[0x63c3dd0a, 1, items.len() as u32]),
        vector(items),
        ints(pinned),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn album(id: u32, title: &str) -> Bytes {
    [words(&[0x9325705a, 0, id]), text(title)].concat()
}

fn albums(items: &[Bytes]) -> Bytes {
    [words(&[0xc3987a3a]), long(1), vector(items)].concat()
}

fn found(items: &[Bytes], next: &str) -> Bytes {
    let records: Vec<Bytes> = items
        .iter()
        .map(|item| [words(&[0xe87acbc0, 0x59511722]), long(41), item.clone()].concat())
        .collect();
    [
        words(&[0xe2de7737, 1, items.len() as u32]),
        vector(&records),
        text(next),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn peer_stories(items: &[Bytes]) -> Bytes {
    [
        words(&[0xcae68768, 0x9a35e999, 0, 0x59511722]),
        long(41),
        vector(items),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn truth() -> Bytes {
    words(&[0x997275b5])
}

fn run(actions: Value) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-story_more_lists", &[json!({"actions": actions})])
        .remove(0)
        .as_array()
        .unwrap()
        .clone()
}

fn row(id: u32, peer: Value, folders: Value, date: u32) -> Value {
    json!([id, peer, folders, null, null, date])
}

fn listed(id: u32, date: u32) -> Value {
    row(id, Value::Null, Value::Null, date)
}

fn ids(state: &Value) -> Vec<u64> {
    state["items"]
        .as_array()
        .unwrap()
        .iter()
        .map(|item| item[0].as_u64().unwrap())
        .collect()
}

fn page() -> Bytes {
    stories(
        &[
            story(10, 100),
            story(9, 300),
            story(8, 200),
            story(9, 350),
            story(7, 400),
        ],
        &[8, 10],
    )
}

fn reopen_profile(refresh: Bytes) -> Vec<Value> {
    vec![
        json!(["users", [41]]),
        json!(["enqueue", PINNED, [page()]]),
        json!(["route", ALBUMS, albums(&[album(3, "Trips")])]),
        json!(["list", "server", 41, null]),
        json!(["loadMore", "server", "wait"]),
        json!(["wait", "server", "loading", false]),
        json!(["loadMore", "server"]),
        json!(["gate", PINNED, refresh]),
        json!(["list", "cache", 41, null]),
        json!(["wait", "cache", "total", 5]),
        json!(["sent", PINNED, 2]),
    ]
}

fn pinned_head_requests(count: usize) -> Value {
    let request = [
        words(&[0x5821a5dc, 0xdde8a54c]),
        long(41),
        long(1041),
        words(&[0, 100]),
    ]
    .concat();
    json!(vec![request; count])
}

fn reaction_update() -> Value {
    json!(["inject", [["reaction", 41, 8, "🔥"]]])
}

fn reacted_items() -> Value {
    json!([
        [8, null, null, "🔥", null, 200],
        listed(10, 100),
        listed(7, 400),
        listed(9, 350)
    ])
}

#[test]
fn update_reads_deliver_the_story_before_completion_on_either_side_of_subscription() {
    let early = json!(["read", true, false]);
    let ready = json!(["subscribed"]);
    let value = json!([8, true]);
    let done = json!(["done", true]);
    assert_eq!(
        run(json!([
            ["readDelivery", true, 8],
            ["readDelivery", false, 8]
        ])),
        vec![
            json!([early, ready, value, done]),
            json!([ready, early, value, done]),
        ]
    );
}

#[test]
fn a_cached_profile_list_shows_pins_in_their_order_then_newest_first() {
    let mut actions = reopen_profile(page());
    actions.extend([
        json!(["compare", "server", "cache"]),
        json!(["open", PINNED]),
        json!(["wait", "cache", "cached", false]),
        json!(["keep", "server", "before"]),
        reaction_update(),
        json!(["wait", "server", "items", reacted_items()]),
        json!(["wait", "cache", "items", reacted_items()]),
        json!(["compare", "server", "before"]),
        json!(["sent", PINNED, 0]),
    ]);
    let output = run(json!(actions));
    let [completed, server, cache, initial_requests, same_items, peer_equality, refreshed, reacted_server, reacted_cache, changed_items, _, final_requests] =
        output.as_slice()
    else {
        panic!("unexpected profile trace: {output:?}");
    };
    assert_eq!(*completed, json!(true));
    assert_eq!(ids(server), vec![8, 10, 7, 9]);
    assert_eq!(server["items"][3], listed(9, 350));
    assert_eq!(server["more"], json!(false));
    assert_eq!(server["pinned"], json!([8, 10]));
    assert_eq!(server["folders"], json!([[3, "Trips"]]));
    assert_eq!(ids(cache), vec![8, 10, 7, 9]);
    assert_eq!(cache["cached"], json!(true));
    assert_eq!(cache["folders"], json!([[3, "Trips"]]));
    assert_eq!(*initial_requests, pinned_head_requests(2));
    assert_eq!(*same_items, json!([true, true, true, true]));
    assert_eq!(*peer_equality, json!([false, false, true]));
    assert_eq!(refreshed["cached"], json!(false));
    assert_eq!(refreshed["loading"], json!(false));
    assert_eq!(refreshed["more"], json!(false));
    assert_eq!(reacted_server["items"], reacted_items());
    assert_eq!(reacted_cache["items"], reacted_items());
    assert_eq!(*changed_items, json!([false, true, true, true]));
    assert_eq!(*final_requests, pinned_head_requests(2));
}

#[test]
fn a_reaction_during_a_cached_profile_refresh_restarts_only_the_in_flight_request() {
    let mut actions = reopen_profile(stories(&[story(67, 900)], &[]));
    actions.extend([
        json!(["gate", PINNED, page(), "replacement"]),
        reaction_update(),
        json!(["wait", "server", "items", reacted_items()]),
        json!(["wait", "cache", "items", reacted_items()]),
        json!(["sent", PINNED, 3]),
        json!(["wait", "cache", "loading", true]),
        json!(["open", PINNED]),
        json!(["open", "replacement"]),
        json!(["wait", "cache", "cached", false]),
        json!(["wait", "server", "items", reacted_items()]),
        json!(["sent", PINNED, 0]),
    ]);
    let output = run(json!(actions));
    let [completed, server, cache, initial_requests, reacted_server, reacted_cache, restarted_requests, refreshing, refreshed, final_server, final_requests] =
        output.as_slice()
    else {
        panic!("unexpected profile refresh trace: {output:?}");
    };
    assert_eq!(*completed, json!(true));
    assert_eq!(cache["items"], server["items"]);
    assert_eq!(cache["cached"], json!(true));
    assert_eq!(*initial_requests, pinned_head_requests(2));
    assert_eq!(reacted_server["items"], reacted_items());
    assert_eq!(reacted_cache["items"], reacted_items());
    assert_eq!(*restarted_requests, pinned_head_requests(3));
    assert_eq!(refreshing["cached"], json!(true));
    assert_eq!(refreshing["loading"], json!(true));
    assert_eq!(refreshing["items"], reacted_items());
    assert_eq!(*refreshed, *server);
    assert_eq!(*final_server, *reacted_server);
    assert_eq!(*final_requests, pinned_head_requests(3));
}

#[test]
fn folders_cached_earlier_survive_a_failed_folder_request_and_duplicate_cache_rows_collapse() {
    let first = run(json!([
        ["users", [41]],
        [
            "route",
            PINNED,
            stories(&[story(9, 300), story(8, 200)], &[])
        ],
        ["route", ALBUMS, albums(&[album(3, "Trips")])],
        ["list", "server", 41, null],
        ["loadMore", "server", "wait"],
        ["cache", 41, null],
    ]));
    let bytes: Vec<u8> = serde_json::from_value(first[1].clone()).unwrap();
    let marker = b"\x05items\x08";
    let start = bytes
        .windows(marker.len())
        .position(|window| window == marker)
        .unwrap()
        + marker.len();
    let length =
        |offset: usize| u32::from_le_bytes(bytes[offset..offset + 4].try_into().unwrap()) as usize;
    let record = start + 4;
    let size = 8 + length(record + 4);
    let mut doubled = bytes[..start].to_vec();
    doubled[7..11].copy_from_slice(&words(&[(length(7) + size) as u32]));
    doubled.extend(words(&[length(start) as u32 + 1]));
    doubled.extend_from_slice(&bytes[record..record + size]);
    doubled.extend_from_slice(&bytes[record..]);
    let output = run(json!([
        ["users", [41]],
        ["putCache", 41, null, doubled],
        ["gate", PINNED, stories(&[story(9, 300)], &[])],
        ["enqueue", ALBUMS, [[500, "INTERNAL"]]],
        ["list", "cache", 41, null],
        ["wait", "cache", "total", 2],
        ["sent", PINNED, 1],
        ["open", PINNED],
        ["wait", "cache", "total", 1],
    ]));
    assert_eq!(ids(&output[0]), vec![9, 8]);
    assert_eq!(output[1].as_array().unwrap().len(), 1);
    assert_eq!(ids(&output[2]), vec![9]);
    assert_eq!(output[2]["folders"], json!([[3, "Trips"]]));
}

#[test]
fn a_repeated_load_more_asks_once_and_an_unknown_peer_asks_nothing() {
    let output = run(json!([
        ["users", [41]],
        ["gate", PINNED, stories(&[story(9, 300)], &[])],
        ["route", ALBUMS, albums(&[])],
        ["list", "server", 41, null],
        ["loadMore", "server"],
        ["sent", PINNED, 1],
        ["loadMore", "server"],
        ["open", PINNED],
        ["wait", "server", "total", 1],
        ["sent", PINNED, 1],
        ["list", "unknown", 55, null],
        ["loadMore", "unknown", "wait"],
        ["wait", "unknown", "loading", false],
        ["sent", PINNED, 1],
    ]));
    assert_eq!(output[0].as_array().unwrap().len(), 1);
    assert_eq!(ids(&output[1]), vec![9]);
    assert_eq!(output[2].as_array().unwrap().len(), 1);
    assert_eq!(output[3], json!(true));
    assert_eq!(ids(&output[4]), Vec::<u64>::new());
    assert_eq!(output[5].as_array().unwrap().len(), 1);
}

#[test]
fn folder_requests_report_refusals_and_replace_an_album_with_the_same_id() {
    let output = run(json!([
        ["users", [41]],
        ["route", PINNED, stories(&[story(9, 300)], &[])],
        [
            "route",
            ALBUMS,
            albums(&[album(3, "Trips"), album(4, "Food")])
        ],
        ["list", "server", 41, null],
        ["loadMore", "server", "wait"],
        ["addFolder", "server", "Ignored", [[0, false]]],
        ["addFolder", "server", "Ignored", [[5, true]]],
        ["enqueue", CREATE, [album(3, "Renamed by create")]],
        [
            "addFolder",
            "server",
            "Renamed by create",
            [[9, false], [9, false]]
        ],
        ["wait", "server", "total", 1],
        ["rename", "server", 0, "x"],
        ["enqueue", UPDATE, [[400, "ALBUM_ID_INVALID"]]],
        ["rename", "server", 4, "x"],
        ["enqueue", DELETE, [[400, "ALBUM_ID_INVALID"]]],
        ["removeFolder", "server", 4],
        ["enqueue", REORDER, [words(&[0xbc799737])]],
        ["reorder", "server", [4, 3]],
        ["enqueue", REORDER, [truth()]],
        ["reorder", "server", [4, 3]],
        ["wait", "server", "total", 1],
        ["list", "unknown", 55, null],
        ["rename", "unknown", 3, "x"],
        ["addFolder", "unknown", "x", []],
        ["sent", CREATE, 1],
    ]));
    assert_eq!(output[0], json!(true));
    assert_eq!(output[1], Value::Null);
    assert_eq!(output[2], Value::Null);
    assert_eq!(output[3], json!(3));
    assert_eq!(
        output[4]["folders"],
        json!([[3, "Renamed by create"], [4, "Food"]])
    );
    assert_eq!(
        output[5..9],
        [json!(false), json!(false), json!(false), json!(false)]
    );
    assert_eq!(output[9], json!(true));
    assert_eq!(
        output[10]["folders"],
        json!([[4, "Food"], [3, "Renamed by create"]])
    );
    assert_eq!(output[11], json!(false));
    assert_eq!(output[12], Value::Null);
    assert_eq!(output[13].as_array().unwrap().len(), 1);
}

#[test]
fn adding_to_a_folder_tags_the_listed_and_the_stored_story() {
    let output = run(json!([
        ["users", [41]],
        [
            "enqueue",
            PEER,
            [peer_stories(&[foldered_story(9, 300), story(8, 200)])]
        ],
        ["poll", 41],
        [
            "route",
            PINNED,
            stories(&[foldered_story(9, 300), story(8, 200)], &[])
        ],
        ["route", ALBUMS, albums(&[album(3, "Trips")])],
        ["list", "server", 41, null],
        ["loadMore", "server", "wait"],
        ["enqueue", UPDATE, [album(3, "Trips")]],
        ["updateStories", "server", 3, [9, 8], []],
        ["stored", 41],
        ["enqueue", UPDATE, [album(3, "Trips")]],
        ["updateStories", "server", 3, [], [9, 8]],
        ["stored", 41],
    ]));
    assert_eq!(output[0], json!(true));
    assert_eq!(output[1], json!(true));
    assert_eq!(output[2], json!(true));
    assert_eq!(output[3], json!([[8, null, null], [9, [3], [3]]]));
    assert_eq!(output[4], json!(true));
    assert_eq!(output[5], json!([[8, null, null], [9, [], []]]));
}

#[test]
fn a_list_collects_the_custom_emoji_files_its_stories_use() {
    let output = run(json!([
        ["users", [41]],
        ["media", 71],
        ["media", 72],
        ["route", PINNED, stories(&[decorated_story(9, 300)], &[])],
        ["route", ALBUMS, albums(&[])],
        ["list", "server", 41, null],
        ["loadMore", "server", "wait"],
        ["wait", "server", "total", 1],
        ["list", "cache", 41, null],
        ["wait", "cache", "total", 1],
        ["inject", [["read", 41, 9]]],
        ["inject", [["read", 41, 9], ["views", 41, 9, 6]]],
        ["wait", "server", "items", [[9, null, null, null, 6, 300]]],
    ]));
    assert_eq!(output[1]["files"], json!([71, 72]));
    assert_eq!(output[2]["files"], json!([71, 72]));
    assert_eq!(output[3]["items"], json!([[9, null, null, null, 6, 300]]));
}

#[test]
fn a_hashtag_search_applies_updates_that_arrive_while_its_page_loads() {
    let output = run(json!([
        ["users", [41]],
        ["gate", SEARCH, found(&[story(9, 300), story(8, 200)], "")],
        ["search", "tag", "hashtag", null],
        ["sent", SEARCH, 1],
        ["enqueue", SEARCH, [found(&[story(9, 300)], "")]],
        ["search", "live", "hashtag", null],
        ["wait", "live", "total", 1],
        ["inject", [["reaction", 41, 9, "🔥"]]],
        ["inject", [["deleted", 41, 1]]],
        ["wait", "live", "items", [[9, 41, null, "🔥", null, 300]]],
        ["open", SEARCH],
        ["wait", "tag", "total", 2],
        ["inject", [["deleted", 41, 2]]],
        ["inject", [["deleted", 41, 8]]],
        ["wait", "tag", "total", 1],
        ["loadMore", "tag"],
        ["loadMore", "tag", "wait"],
    ]));
    let request = [
        words(&[0xd1810907, 1]),
        text("tag"),
        text(""),
        words(&[100]),
    ]
    .concat();
    assert_eq!(output.len(), 6);
    assert_eq!(output[0], json!([request]));
    assert_eq!(output[1]["items"], json!([[9, 41, null, null, null, 300]]));
    assert_eq!(output[2]["items"], json!([[9, 41, null, "🔥", null, 300]]));
    assert_eq!(
        output[3]["items"],
        json!([
            [9, 41, null, "🔥", null, 300],
            [8, 41, null, null, null, 200]
        ])
    );
    assert_eq!(output[4]["items"], json!([[9, 41, null, "🔥", null, 300]]));
    assert_eq!(output[4]["more"], json!(false));
    assert_eq!(output[5], json!(true));
}

#[test]
fn a_media_area_search_sends_the_area_and_applies_later_updates() {
    let output = run(json!([
        ["users", [41]],
        ["route", SEARCH, found(&[story(9, 300)], "")],
        ["search", "area", "area", null],
        ["wait", "area", "total", 1],
        ["inject", [["views", 41, 9, 4]]],
        ["wait", "area", "items", [[9, 41, null, null, 4, 300]]],
        ["sent", SEARCH, 1],
    ]));
    let area = [
        words(&[0x14455871, 0, 0xcfc9e002, 0]),
        [1.0, 2.0, 3.0, 4.0, 5.0].map(double).concat(),
        words(&[0x8935fc73]),
        long(77),
    ]
    .concat();
    let request = [words(&[0xd1810907, 2]), area, text(""), words(&[100])].concat();
    assert_eq!(
        output[1]["items"],
        json!([[9, 41, null, null, 4, 300]]),
        "{output:?}"
    );
    assert_eq!(output[2], json!([request]));
}
