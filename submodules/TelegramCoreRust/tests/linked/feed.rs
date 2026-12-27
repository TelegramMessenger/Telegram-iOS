use serde_json::{json, Value};

type Bytes = Vec<u8>;
const USER: [i32; 2] = [0, 42];
const RPC: u32 = 0x33b8e5eb;
const MARKER: u32 = 0x6be7187b;

fn check(actions: Value, expected: Value) {
    super::require_linked_backend();
    let inputs = [json!({"method":"feed.getForYou","actions":actions})];
    assert_eq!(crate::common::batch("linked-feed", &inputs), vec![expected]);
}

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn text(s: &str) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn message(id: u32, date: u32, body: &str, album: Option<i64>) -> Bytes {
    let flags = if album.is_some() { 1 << 17 } else { 0 };
    let mut data = words(&[0xf901a47e, flags, 0, id, 0x59511722, 42, 0, date]);
    data.extend(text(body));
    if let Some(key) = album {
        data.extend(key.to_le_bytes());
    }
    data
}

fn post(id: u32, date: u32) -> Bytes {
    [
        words(&[0x7e73b3a5]),
        message(id, date, &format!("Fixture {id}"), None),
    ]
    .concat()
}

fn group(items: &[Bytes]) -> Bytes {
    [words(&[0x652f4c71]), vector(items)].concat()
}

fn page(items: &[Bytes], rec: Option<i64>, name: Option<&str>) -> Bytes {
    let users: Vec<_> = name
        .into_iter()
        .map(|s| [words(&[0xb1b8cc83, 3, 0, 42, 0, 1042, 0]), text(s)].concat())
        .collect();
    let mut data = [
        words(&[0xbea16ebd, u32::from(rec.is_some())]),
        vector(items),
        vector(&[]),
        vector(&users),
    ]
    .concat();
    if let Some(id) = rec {
        data.extend(id.to_le_bytes());
    }
    data
}

fn seed(id: u32) -> Value {
    json!([USER, 7200, id, [id], null, null])
}

fn entry(id: u32, date: u32, rec: i64, rank: u32) -> Value {
    json!([USER, date, id, [id], null, [[id, rec, rank]]])
}

fn idle(items: &Value) -> Value {
    json!([items, false, false, false, false, true, null])
}

#[test]
fn held_cold_feed_retries_rejected_pages_and_refreshes_after_duplicate_exhaustion() {
    let old = 9_007_199_254_740_993i64;
    let a = message(10, 7210, "First", Some(51));
    let b = message(11, 7220, "Second", Some(51));
    let marker = words(&[MARKER]);
    let initial = page(
        &[
            group(&[b.clone(), a.clone()]),
            marker.clone(),
            post(12, 7230),
        ],
        Some(old),
        Some("Feed Peer"),
    );
    let repeated = page(&[marker.clone(), post(12, 7230)], None, None);
    let refreshed = page(&[post(16, 7260), group(&[a, b]), marker], Some(567), None);
    let album = json!([USER, 7220, 11, [10, 11], 51, [[11, old, 1], [10, old, 1]]]);
    let single = entry(12, 7230, old, 2);
    let opened = json!([album, null, single]);
    let exhausted = json!([album, single, null]);
    let updated = json!([
        entry(16, 7260, 567, 1),
        [USER, 7220, 11, [10, 11], 51, [[10, 567, 2], [11, 567, 2]]],
        single,
        null
    ]);
    let more = words(&[RPC, 0, 40]);
    check(
        json!([
            [
                "enqueue",
                [
                    initial,
                    "FIXTURE_CONTINUATION_REJECTED",
                    repeated,
                    refreshed
                ]
            ],
            ["open", true],
            ["wait"],
            ["load"],
            ["requests"],
            ["release"],
            ["wait"],
            ["cache"],
            ["stored", USER, []],
            ["load"],
            ["wait"],
            ["cache"],
            ["load"],
            ["wait"],
            ["cache"],
            ["load"],
            ["refresh"],
            ["wait"],
            ["cache"],
            ["requests"]
        ]),
        json!([
            idle(&json!([])),
            [],
            idle(&opened),
            [opened, null],
            ["Feed Peer", []],
            [opened, false, false, false, true, true, null],
            [opened, null],
            [exhausted, false, false, true, false, false, null],
            [exhausted, null],
            idle(&updated),
            [updated, null],
            [words(&[RPC, 0, 100]), more, more, words(&[RPC, 2, 100])]
        ]),
    );
}

#[test]
fn search_skips_missing_messages_preserves_local_attributes_and_leaves_snapshot_alone() {
    let rec = 9_007_199_254_740_995i64;
    let missing = words(&[0x90a6ca84, 1, 99, 0x59511722, 42, 0]);
    let invalid = [words(&[0x7e73b3a5]), missing.clone()].concat();
    let album = group(&[
        message(51, 7262, "Original", Some(701)),
        missing,
        message(52, 7232, "Second", Some(701)),
    ]);
    let found = page(
        &[invalid, words(&[MARKER]), album, post(53, 7218)],
        Some(rec),
        Some("Search Peer"),
    );
    let empty = page(&[words(&[MARKER])], None, None);
    let snapshot = json!([seed(1), null, seed(2)]);
    let request = |q: &str, n: u32| [words(&[RPC, 1]), text(q), words(&[n])].concat();
    check(
        json!([
            ["users", [42]],
            ["seed", snapshot, null],
            ["open", true],
            ["wait"],
            ["row", USER, 51, 701, 7200, "Original", "Traduit", "fr"],
            ["enqueue", [found, empty, "FIXTURE_SEARCH_REJECTED"]],
            ["search", "orchids 🌱", 23],
            ["stored", USER, [51, 52, 99]],
            ["search", "", 1],
            ["search", "rejected", 5],
            ["published"],
            ["cache"],
            ["requests"]
        ]),
        json!([
            idle(&snapshot),
            [
                [USER, 7262, 51, [51, 52], 701, [[51, rec, 2], [52, rec, 2]]],
                entry(53, 7218, rec, 3)
            ],
            [
                "Search Peer",
                [
                    ["Original", 7262, 701, true, false, [["Traduit", "fr"]]],
                    ["Second", 7232, 701, false, true, []],
                    null
                ]
            ],
            [],
            null,
            idle(&snapshot),
            [snapshot, null],
            [
                request("orchids 🌱", 23),
                request("", 1),
                request("rejected", 5)
            ]
        ]),
    );
}

#[test]
fn moderation_filters_before_the_cache_cap_and_shown_time_is_published_on_reopen() {
    let album = json!([[2, 80], 7200, 2, [1, 2], 912, null]);
    let branch = json!([[2, 81], 7200, 3, [3], null, null]);
    let list = |mut prefix: Vec<Value>, end| {
        prefix.extend((10..=end).map(seed));
        Value::Array(prefix)
    };
    let original = list(vec![album.clone(), Value::Null, branch.clone()], 315);
    let disliked = list(vec![Value::Null, branch.clone()], 307);
    let hidden = list(vec![Value::Null], 308);
    let undo = list(vec![album.clone(), Value::Null], 307);
    let restored = list(vec![album, Value::Null, branch], 306);
    let shown = |items: &Value, time: f64| json!([items, false, false, false, false, true, time]);
    check(
        json!([
            ["seed", original, 100.25],
            ["open", true],
            ["drop", [2, 80], [1], true, false],
            ["wait"],
            ["shown", 7204.625],
            ["current"],
            ["published"],
            ["cache"],
            ["dislike", [2, 80], 99, false],
            ["hide", [2, 80], false],
            ["cache"],
            ["dislike", [2, 80], 2, true],
            ["cache"],
            ["hide", [2, 81], true],
            ["cache"],
            ["dislike", [2, 80], 2, false],
            ["cache"],
            ["hide", [2, 81], false],
            ["cache"],
            ["current"],
            ["open", true],
            ["wait"],
            ["requests"]
        ]),
        json!([
            false,
            shown(&original, 100.25),
            shown(&original, 7204.625),
            shown(&original, 100.25),
            [original, 7204.625],
            [original, 7204.625],
            [disliked, 7204.625],
            [hidden, 7204.625],
            [undo, 7204.625],
            [restored, 7204.625],
            shown(&original, 7204.625),
            shown(&restored, 7204.625),
            []
        ]),
    );
}

#[test]
fn replacing_refresh_answers_each_caller_once_and_keeps_posts_on_empty_or_failed_replies() {
    let snapshot = json!([seed(10), null, seed(11)]);
    let replacement = page(
        &[post(20, 7200), words(&[MARKER]), post(21, 7200)],
        Some(411),
        None,
    );
    let empty = page(&[words(&[MARKER])], None, None);
    let replaced = json!([entry(20, 7200, 411, 1), null, entry(21, 7200, 411, 2)]);
    let refresh = words(&[RPC, 2, 100]);
    check(
        json!([
            ["users", [42]],
            ["seed", snapshot, null],
            ["open", true],
            ["wait"],
            ["replace", "a"],
            ["replace", "b"],
            ["outcomes"],
            ["cancel"],
            ["cancel"],
            ["release"],
            ["release"],
            ["outcomes"],
            ["requests"],
            ["refresh"],
            ["current"],
            ["replace", "c"],
            ["requests"],
            ["cancel"],
            ["current"],
            ["outcomes"],
            ["load"],
            ["current"],
            ["enqueue", [replacement, empty, "REFRESH_REJECTED"]],
            ["watch"],
            ["replace", "d"],
            ["wait"],
            ["outcomes"],
            ["cache"],
            ["stop"],
            ["replace", "e"],
            ["wait"],
            ["replace", "f"],
            ["wait"],
            ["outcomes"],
            ["cache"],
            ["requests"]
        ]),
        json!([
            idle(&snapshot),
            ["a/kept"],
            ["a/kept", "b/kept"],
            [],
            [snapshot, false, true, false, false, true, null],
            [refresh],
            idle(&snapshot),
            ["a/kept", "b/kept", "c/kept"],
            [snapshot, true, false, false, false, false, null],
            idle(&replaced),
            [
                "a/kept",
                "b/kept",
                "c/kept",
                "state/true/false",
                "state/true/true",
                "d/replaced",
                "state/false/false"
            ],
            [replaced, null],
            idle(&replaced),
            idle(&replaced),
            [
                "a/kept",
                "b/kept",
                "c/kept",
                "state/true/false",
                "state/true/true",
                "d/replaced",
                "state/false/false",
                "e/kept",
                "f/kept"
            ],
            [replaced, null],
            [refresh, words(&[RPC, 0, 40]), refresh, refresh, refresh]
        ]),
    );
}

#[test]
fn dropping_unseen_tail_restarts_a_pending_page_only_when_requested_and_keeps_albums_whole() {
    let album = json!([USER, 7200, 12, [11, 12], 800, null]);
    let snapshot = json!([album, seed(19), null, seed(27)]);
    let truncated = json!([album, seed(19), null]);
    let received = json!([album, seed(19), null, entry(44, 7330, 591, 1)]);
    let last = json!([album]);
    let continuation = page(&[post(44, 7330)], Some(591), None);
    let more = words(&[RPC, 0, 40]);
    check(
        json!([
            ["users", [42]],
            ["seed", snapshot, null],
            ["open", false],
            ["wait"],
            ["drop", USER, [27], true, false],
            ["load"],
            ["drop", USER, [99], true, true],
            ["current"],
            ["enqueue", [continuation]],
            ["watch"],
            ["drop", USER, [12], true, true],
            ["current"],
            ["wait"],
            ["cache"],
            ["outcomes"],
            ["stop"],
            ["load"],
            ["drop", USER, [44], false, false],
            ["current"],
            ["cache"],
            ["drop", USER, [11], false, false],
            ["current"],
            ["cache"],
            ["requests"]
        ]),
        json!([
            idle(&snapshot),
            false,
            false,
            [snapshot, true, false, false, false, false, null],
            true,
            [truncated, true, false, false, false, false, null],
            idle(&received),
            [received, null],
            ["state/true/false", "state/true/false", "state/false/false"],
            true,
            idle(&received),
            [received, null],
            true,
            idle(&last),
            [last, null],
            [more, more, more]
        ]),
    );
}

#[test]
fn pull_consumes_refused_replacement_and_only_drops_posts_below_the_visible_boundary() {
    let snapshot = json!([seed(20), null, seed(30)]);
    let pull_page = |start: u32, rec: i64| {
        let mut posts: Vec<_> = (start..start + 40).map(|id| post(id, 7200)).collect();
        posts.push(post(20, 7200));
        page(&posts, Some(rec), None)
    };
    let posts = |start: u32, rec: i64| (0..40).map(move |i| entry(start + i, 7200, rec, i + 1));
    let first = Value::Array(
        posts(100, 440)
            .chain([entry(20, 7200, 440, 41), Value::Null, seed(30)])
            .collect(),
    );
    let second = Value::Array(
        posts(140, 550)
            .chain(posts(100, 440))
            .chain([entry(20, 7200, 550, 41), Value::Null, seed(30)])
            .collect(),
    );
    let kept = Value::Array(
        posts(140, 550)
            .chain([entry(20, 7200, 550, 41), Value::Null])
            .collect(),
    );
    let refresh = words(&[RPC, 2, 100]);
    check(
        json!([
            ["users", [42]],
            ["seed", snapshot, null],
            ["open", false],
            ["wait"],
            ["pull", USER, [20]],
            ["current"],
            ["enqueue", [pull_page(100, 440), pull_page(140, 550)]],
            ["refresh"],
            ["wait"],
            ["pull", USER, [30]],
            ["current"],
            ["pull", USER, [100]],
            ["current"],
            ["refresh"],
            ["wait"],
            ["pull", USER, [140]],
            ["current"],
            ["cache"],
            ["requests"]
        ]),
        json!([
            idle(&snapshot),
            idle(&snapshot),
            idle(&first),
            idle(&first),
            idle(&first),
            idle(&second),
            idle(&kept),
            [kept, null],
            [refresh, refresh]
        ]),
    );
}
