use crate::common::batch;
use serde_json::{json, Value};

const SEND: &str = "stories.sendReaction";
const BY_ID: &str = "stories.getStoriesByID";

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

fn tl_string(text: &str) -> Vec<u8> {
    assert!(text.len() < 254);
    let mut bytes = vec![u8::try_from(text.len()).unwrap()];
    bytes.extend_from_slice(text.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn emoji(text: &str) -> Vec<u8> {
    [words(&[0x1b22_86b8]), tl_string(text)].concat()
}

fn input_user(id: i64) -> Vec<u8> {
    [words(&[0xdde8_a54c]), long(id), long(id + 1000)].concat()
}

fn input_channel(id: i64) -> Vec<u8> {
    [words(&[0x27bc_bbfc]), long(id), long(id + 2000)].concat()
}

fn send(input: Vec<u8>, id: u32, reaction: &str) -> Vec<u8> {
    [
        words(&[0x7fd7_36b2, 0]),
        input,
        words(&[id]),
        emoji(reaction),
    ]
    .concat()
}

fn by_id(input: Vec<u8>, id: u32) -> Vec<u8> {
    [words(&[0x5774_ca74]), input, vector(&[words(&[id])])].concat()
}

fn photo(id: i64) -> Vec<u8> {
    let size = [
        words(&[0x75c7_8e60]),
        tl_string("x"),
        words(&[640, 480, 7000]),
    ]
    .concat();
    [
        words(&[0xe216_eb63, 1, 0xfb19_7a65, 0]),
        long(id),
        long(412),
        words(&[0, 123]),
        vector(&[size]),
        words(&[2]),
    ]
    .concat()
}

fn views(seen: u32, name: &str, count: u32, chosen: Option<u32>) -> Vec<u8> {
    let entry = [
        words(&[0xa3d1_cb80, u32::from(chosen.is_some())]),
        chosen.map(|order| words(&[order])).unwrap_or_default(),
        emoji(name),
        words(&[count]),
    ]
    .concat();
    [
        words(&[0x1f68_f201, 8 | 16, seen]),
        vector(&[entry]),
        words(&[count]),
    ]
    .concat()
}

fn story(id: u32, seen: Option<Vec<u8>>, reaction: Option<&str>) -> Vec<u8> {
    let flags = u32::from(seen.is_some()) << 3 | u32::from(reaction.is_some()) << 15;
    [
        words(&[0x53a1_f8f1, flags, id, 100, 2_100_000_000]),
        photo(i64::from(id)),
        seen.unwrap_or_default(),
        reaction.map(emoji).unwrap_or_default(),
    ]
    .concat()
}

fn skipped(id: u32) -> Vec<u8> {
    words(&[0xffad_c913, 0, id, 100, 2_100_000_000])
}

fn deleted(id: u32) -> Vec<u8> {
    words(&[0x51e6_ee4f, id])
}

fn page(stories: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x63c3_dd0a, 0, u32::try_from(stories.len()).unwrap()]),
        vector(stories),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn updates() -> Vec<u8> {
    [
        words(&[0x74ae_4240]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[100, 0]),
    ]
    .concat()
}

fn user(id: i64) -> Value {
    json!(["user", id])
}

fn channel(id: i64) -> Value {
    json!(["channel", id])
}

fn peers() -> Value {
    json!(["peers", [
        {"id": user(7)},
        {"id": user(9), "hashless": true},
        {"id": channel(50)}
    ]])
}

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    batch("linked-story_reactions", &[json!({"actions": actions})])
        .remove(0)
        .as_array()
        .unwrap()
        .clone()
}

#[test]
fn applied_updates_add_replace_skip_and_tombstone_stories() {
    let first = story(5, Some(views(4, "a", 2, None)), Some("a"));
    let trace = run(vec![
        peers(),
        json!(["apply", user(7), first, {}]),
        json!(["apply", user(7), skipped(5), {}]),
        json!(["apply", user(7), skipped(6), {}]),
        json!(["apply", user(7), deleted(5), {}]),
        json!(["apply", channel(50), story(8, None, None), {"addToActive": false}]),
    ]);
    let added = json!([5, "a", [4, 2, [["a", 2]]]]);
    assert_eq!(
        trace[0],
        json!({
            "listed": [added], "stored": added, "maxReadId": 0,
            "updates": [["added", added]], "updatesViews": true
        })
    );
    assert_eq!(
        trace[1],
        json!({"listed": [added], "stored": added, "maxReadId": 0, "updates": [], "updatesViews": false})
    );
    let placeholder = json!([6, "placeholder"]);
    assert_eq!(
        trace[2],
        json!({
            "listed": [added, placeholder], "stored": placeholder, "maxReadId": 0,
            "updates": [["added", placeholder]], "updatesViews": false
        })
    );
    assert_eq!(
        trace[3],
        json!({
            "listed": [placeholder], "stored": "missing", "maxReadId": 0,
            "updates": [["deleted", 5]], "updatesViews": true
        })
    );
    let quiet = json!([8, null, null]);
    assert_eq!(
        trace[4],
        json!({
            "listed": [], "stored": quiet, "maxReadId": null,
            "updates": [["added", quiet]], "updatesViews": true
        })
    );
}

#[test]
fn applied_updates_honour_view_overrides_and_reactions_still_in_flight() {
    let seed = json!({"id": 5, "views": [1, 1, [["a", 1]]], "reaction": "a"});
    let echo = story(5, Some(views(1, "b", 1, Some(0))), Some("b"));
    let trace = run(vec![
        peers(),
        json!(["apply", user(7), story(2, Some(views(4, "a", 2, None)), None), {"views": null}]),
        json!(["apply", user(7), story(3, None, Some("a")), {"views": [7, 1, [["c", 1]]]}]),
        json!(["seed", channel(50), seed, true]),
        json!(["apply", channel(50), story(5, Some(views(9, "a", 1, None)), None), {"pending": "b"}]),
        json!(["apply", channel(50), echo, {"pending": "b"}]),
    ]);
    let stripped = json!([2, null, null]);
    assert_eq!(trace[0]["stored"], stripped);
    assert_eq!(trace[0]["updates"], json!([["added", stripped]]));
    assert_eq!(trace[1]["stored"], json!([3, "a", [7, 1, [["c", 1]]]]));
    let merged = json!([5, "b", [1, 1, [["b", 1]]]]);
    assert_eq!(
        trace[2],
        json!({
            "listed": [merged], "stored": merged, "maxReadId": 0,
            "updates": [["added", merged]], "updatesViews": true, "needsRefresh": true
        })
    );
    assert_eq!(trace[3]["stored"], merged);
    assert_eq!(trace[3]["needsRefresh"], json!(false));
}

#[test]
fn local_reactions_rewrite_the_list_entry_the_story_and_the_cached_page() {
    let listed = story(5, Some(views(4, "a", 1, None)), Some("a"));
    let trace = run(vec![
        peers(),
        json!(["enqueue", "stories.getPinnedStories", [page(&[listed])]]),
        json!(["enqueue", "stories.getAlbums", [words(&[0x564e_daeb])]]),
        json!(["list", "first", channel(50)]),
        json!(["listState", "first", 1]),
        json!(["seed", channel(50), {"id": 5, "views": [4, 1, [["a", 1]]], "reaction": "a"}, true]),
        json!(["local", channel(50), 5, "d"]),
        json!(["local", channel(50), 5, "d"]),
        json!(["stored", channel(50), 5]),
        json!(["cachedListState", channel(50)]),
        json!(["ordering", user(7)]),
    ]);
    assert_eq!(trace[0], json!([[5, "a"]]));
    let changed = json!([5, "d", [4, 1, [["d", 1]]]]);
    assert_eq!(trace[1], changed);
    assert_eq!(trace[2], json!(null));
    assert_eq!(
        trace[3],
        json!({"listed": [changed], "stored": changed, "maxReadId": null})
    );
    assert_eq!(trace[4], json!([[5, "d"]]));
    assert_eq!(trace[5], json!([true, false]));
}

#[test]
fn a_rejected_reaction_on_an_unknown_story_reverts_to_the_callers_previous_choice() {
    let trace = run(vec![
        peers(),
        json!(["enqueue", SEND, ["REACTION_INVALID"]]),
        json!(["react", "one", channel(50), 5, "a", "z"]),
        json!(["finish", "one"]),
        json!(["sent", BY_ID, 1]),
        json!(["updates", 2]),
        json!(["pending", channel(50), 5]),
        json!(["sent", SEND, 1]),
    ]);
    assert_eq!(trace[0], json!(true));
    assert_eq!(trace[1], json!([by_id(input_channel(50), 5)]));
    assert_eq!(
        trace[2],
        json!([["reaction", 5, "a"], ["reaction", 5, "z"]])
    );
    assert_eq!(trace[3], json!([false, true]));
    assert_eq!(trace[4], json!([send(input_channel(50), 5, "a")]));
}

fn coalesced(extra: Vec<Value>) -> Vec<Value> {
    let server = story(5, None, Some("s"));
    let mut actions = vec![
        peers(),
        json!(["seed", user(7), {"id": 5, "reaction": "a"}, true]),
        json!([
            "hold",
            BY_ID,
            "refresh",
            page(std::slice::from_ref(&server))
        ]),
        json!(["enqueue", SEND, ["REACTION_INVALID", "REACTION_INVALID"]]),
        json!(["react", "b", user(7), 5, "b"]),
        json!(["finish", "b"]),
        json!(["sent", BY_ID, 1]),
        json!(["react", "c", user(7), 5, "c"]),
        json!(["finish", "c"]),
        json!(["pending", user(7), 5]),
        json!(["enqueue", BY_ID, [page(std::slice::from_ref(&server))]]),
    ];
    actions.extend(extra);
    let trace = run(actions);
    let request = by_id(input_user(7), 5);
    assert_eq!(trace[..3], [json!(true), json!([request]), json!(true)]);
    assert_eq!(trace[3], json!([false, true]));
    trace[4..].to_vec()
}

#[test]
fn a_second_rejection_during_a_refresh_repeats_it_once() {
    let trace = coalesced(vec![
        json!(["release", "refresh"]),
        json!(["sent", BY_ID, 2]),
        json!(["reconciled", user(7), 5]),
        json!(["pending", user(7), 5]),
        json!(["stored", user(7), 5]),
    ]);
    let request = by_id(input_user(7), 5);
    assert_eq!(trace[0], json!([request, request]));
    assert_eq!(trace[1], json!([false, false]));
    let settled = json!([5, "s", null]);
    assert_eq!(
        trace[2],
        json!({"listed": [settled], "stored": settled, "maxReadId": null})
    );
}

#[test]
fn a_repeat_refresh_waits_for_a_reaction_that_is_still_in_flight() {
    let trace = coalesced(vec![
        json!(["hold", SEND, "last", updates()]),
        json!(["react", "d", user(7), 5, "d"]),
        json!(["sent", SEND, 3]),
        json!(["release", "refresh"]),
        json!(["reconciled", user(7), 5]),
        json!(["sent", BY_ID, 1]),
        json!(["pending", user(7), 5]),
        json!(["stored", user(7), 5]),
        json!(["release", "last"]),
        json!(["finished", "d"]),
        json!(["cancel", "d"]),
        json!(["sent", BY_ID, 1]),
        json!(["pending", user(7), 5]),
        json!(["stored", user(7), 5]),
    ]);
    let request = by_id(input_user(7), 5);
    assert_eq!(
        trace[0],
        json!([
            send(input_user(7), 5, "b"),
            send(input_user(7), 5, "c"),
            send(input_user(7), 5, "d")
        ])
    );
    let inflight = json!([5, "d", null]);
    let stored = json!({"listed": [inflight], "stored": inflight, "maxReadId": null});
    assert_eq!(trace[1], json!([request]));
    assert_eq!(trace[2], json!([true, false]));
    assert_eq!(trace[3], stored);
    assert_eq!(trace[4], json!(false));
    assert_eq!(trace[5], json!([request]));
    assert_eq!(trace[6], json!([true, false]));
    assert_eq!(trace[7], stored);
}

#[test]
fn stars_count_twice_in_the_stored_copy_and_never_reach_the_server() {
    let trace = run(vec![
        peers(),
        json!(["seed", channel(50), {"id": 5, "views": [2, 1, [["a", 1]]], "reaction": "a"}, true]),
        json!(["stars", channel(50), 5, 3]),
        json!(["stored", channel(50), 5]),
        json!(["stars", channel(50), 5, 2]),
        json!(["stored", channel(50), 5]),
        json!(["updates", 4]),
        json!(["stars", channel(99), 5, 1]),
        json!(["stars", user(9), 5, 1]),
        json!(["stars", channel(50), 5, 0]),
        json!(["stars", channel(50), 0, 1]),
        json!(["updates"]),
        json!(["sent", SEND, 0]),
    ]);
    let copy = |count: u32| json!([5, "stars", [2, 1, [["a", 1], ["stars", count]]]]);
    assert_eq!(
        trace[0],
        json!({"listed": [copy(3)], "stored": copy(6), "maxReadId": null})
    );
    assert_eq!(
        trace[1],
        json!({"listed": [copy(5)], "stored": copy(7), "maxReadId": null})
    );
    let injected = |count: u32| json!(["added", copy(count)]);
    let starred = json!(["reaction", 5, "stars"]);
    assert_eq!(
        trace[2],
        json!([injected(6), starred, injected(7), starred])
    );
    assert_eq!(trace[3], json!([]));
    assert_eq!(trace[4], json!([]));
}
