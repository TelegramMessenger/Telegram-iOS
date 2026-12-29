use serde_json::{json, Value};

type Bytes = Vec<u8>;
const BY_ID: &str = "stories.getStoriesByID";
const PINNED: &str = "stories.getPinnedStories";
const REACT: &str = "stories.sendReaction";
const READ: &str = "stories.getAllReadPeerStories";
const PIN_TOP: &str = "stories.togglePinnedToTop";
const SEEN: &str = "stories.incrementStoryViews";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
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

fn input_user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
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

fn thumbs_up() -> Bytes {
    [words(&[0x1b2286b8]), text("👍")].concat()
}

fn full_story(id: u32) -> Bytes {
    let reaction = [words(&[0xa3d1cb80, 0]), thumbs_up(), words(&[1])].concat();
    [
        words(&[0x53a1f8f1, 32812, id, 7000, 2_100_000_000]),
        photo(900),
        vector(&[words(&[0x65427b82])]),
        words(&[0x1f68f201, 24, 3]),
        vector(&[reaction]),
        words(&[1]),
        thumbs_up(),
    ]
    .concat()
}

fn min_story(id: u32) -> Bytes {
    [
        words(&[0x53a1f8f1, 512, id, 7500, 2_100_000_000]),
        photo(900),
    ]
    .concat()
}

fn bare_story(id: u32) -> Bytes {
    [words(&[0x53a1f8f1, 0, id, 7600, 2_100_000_000]), photo(900)].concat()
}

fn stories(items: &[Bytes]) -> Bytes {
    [
        words(&[0x63c3dd0a, 0, items.len() as u32]),
        vector(items),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn updates(list: &[Bytes]) -> Bytes {
    [
        words(&[0x74ae4240]),
        vector(list),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ]
    .concat()
}

fn read_stories(user: i64, max: u32) -> Bytes {
    [words(&[0xf74e932b, 0x59511722]), long(user), words(&[max])].concat()
}

fn by_id_request(user: i64, id: u32) -> Bytes {
    [
        words(&[0x5774ca74]),
        input_user(user),
        vector(&[words(&[id])]),
    ]
    .concat()
}

fn react_request(user: i64, id: u32, emoji: &str) -> Bytes {
    [
        words(&[0x7fd736b2, 0]),
        input_user(user),
        words(&[id, 0x1b2286b8]),
        text(emoji),
    ]
    .concat()
}

fn run(name: &str, actions: Value) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-story_more_state", &[json!({"actions": actions})])
        .remove(0)
        .as_array()
        .unwrap_or_else(|| panic!("{name}"))
        .clone()
}

fn peers() -> Value {
    json!(["peers", [41]])
}

fn shown(timestamp: u32, is_public: bool, views: Value, reaction: Value) -> Value {
    json!({"timestamp": timestamp, "public": false, "views": views, "reaction": reaction, "privacy": if is_public { json!("everyone") } else { Value::Null }, "pinned": is_public})
}

fn server_views() -> Value {
    json!([3, 1, [["👍", 1, null]]])
}

#[test]
fn story_views_are_empty_only_when_every_field_is() {
    let output = run(
        "empty",
        json!([
            ["empty", [0, 0, 0, [], [], false]],
            ["empty", [1, 0, 0, [], [], false]],
            ["empty", [0, 1, 0, [], [], false]],
            ["empty", [0, 0, 1, [], [], false]],
            ["empty", [0, 0, 0, [41], [], false]],
            ["empty", [0, 0, 0, [], ["👍"], false]],
            ["empty", [0, 0, 0, [], [], true]],
            ["viewList", 41, 77, 5, 2],
        ]),
    );
    assert_eq!(
        output,
        vec![
            json!(true),
            json!(false),
            json!(false),
            json!(false),
            json!(false),
            json!(false),
            json!(false),
            json!([[[41, 77], [41, 77]], 5, 2]),
        ]
    );
}

#[test]
fn marking_seen_and_pinning_for_an_unknown_peer_send_nothing() {
    let output = run(
        "unknown",
        json!([
            ["seenPinned", 55, 5],
            ["pinTop", 55, [5, 6]],
            ["payloads", SEEN],
            ["payloads", PIN_TOP],
        ]),
    );
    assert_eq!(
        output,
        vec![json!("completed"), json!("generic"), json!([]), json!([])]
    );
}

#[test]
fn a_story_resolution_asks_again_after_a_transient_failure_but_not_after_a_refusal() {
    let output = run(
        "resolve",
        json!([
            peers(),
            ["tap", 41],
            [
                "enqueue",
                BY_ID,
                [[500, "INTERNAL"], stories(&[bare_story(5)])]
            ],
            ["resolve", 41, [5, 5, 0]],
            ["payloads", BY_ID],
            ["enqueue", BY_ID, [[400, "STORY_ID_INVALID"]]],
            ["resolve", 41, [6]],
            ["payloads", BY_ID],
            ["resolve", 41, [0, -1]],
            ["resolve", 55, [7]],
            ["payloads", BY_ID],
            ["logged"],
        ]),
    );
    let first = by_id_request(41, 5);
    let second = by_id_request(41, 6);
    assert_eq!(output[0], json!([5]));
    assert_eq!(output[1], json!([first, first]));
    assert_eq!(output[2], Value::Null);
    assert_eq!(output[3], json!([first, first, second]));
    assert_eq!(output[4], Value::Null);
    assert_eq!(output[5], Value::Null);
    assert_eq!(output[6], json!([first, first, second]));
    assert_eq!(
        output[7],
        json!([
            "1 stories of 41: 500 INTERNAL, failure 1; asked again in 0.2 s",
            "1 stories of 41: 400 STORY_ID_INVALID, a definite answer; not asked again"
        ])
    );
}

#[test]
fn the_newest_sent_story_request_wins_and_a_dropped_retry_is_listed_again() {
    let output = run(
        "order",
        json!([
            ["begin", "a", 41, [5]],
            ["begin", "b", 41, [5]],
            ["begin", "c", 41, [5]],
            ["snapshot", "s0", 41, 5],
            ["prepare", "a"],
            ["prepare", "b"],
            ["sent", "b"],
            ["sent", "a"],
            ["store", 41, 5, [1, 2, 3]],
            ["snapshot", "s1", 41, 5],
            ["advance", 41, 5, "s0", "s1", 4],
            ["take", "b"],
            ["isPending", 41, 5],
            ["sent", "c"],
            ["begin", "d", 41, [9]],
            ["finish", "d"],
            ["sent", "d"],
            ["isPending", 41, 9],
            ["take", "a"],
            ["take", "c"],
            ["isPending", 41, 5],
            ["finish", "a"],
            ["finish", "b"],
            ["finish", "c"],
            ["sent", "c"],
            ["isPending", 41, 5],
        ]),
    );
    assert_eq!(
        output,
        vec![
            json!([[5, 4]]),
            json!(true),
            json!(false),
            json!([[5, 4]]),
            json!([[5, null]]),
            json!(false),
            json!(false),
        ]
    );
}

#[test]
fn an_answer_is_refused_once_the_story_changed_or_was_invalidated() {
    let output = run(
        "refused",
        json!([
            ["begin", "a", 41, [5]],
            ["prepare", "a"],
            ["store", 41, 5, [9]],
            ["take", "a"],
            ["isPending", 41, 5],
            ["invalidate", 41, [5]],
            ["isPending", 41, 5],
            ["sent", "a"],
            ["isPending", 41, 5],
            ["finish", "a"],
        ]),
    );
    assert_eq!(
        output,
        vec![json!([]), json!(true), json!(false), json!(false),]
    );
}

#[test]
fn refreshing_read_stories_only_raises_the_seen_mark_and_skips_other_updates() {
    let reply = updates(&[
        words(&[0x7084a7be]),
        read_stories(41, 7),
        read_stories(41, 3),
    ]);
    let output = run(
        "read",
        json!([
            peers(),
            ["seenState", 41],
            ["route", READ, reply],
            ["seenRefresh"],
            ["seenState", 41],
            ["enqueue", READ, [[400, "FIXTURE_REFUSED"]]],
            ["seenRefresh"],
            ["seenState", 41],
            ["payloads", READ],
        ]),
    );
    let request = words(&[0x9b5ae7f9]);
    assert_eq!(
        output,
        vec![
            Value::Null,
            json!("completed"),
            json!(7),
            json!("completed"),
            json!(7),
            json!([request, request]),
        ]
    );
}

#[test]
fn a_min_update_and_a_reaction_reach_a_story_stored_only_by_its_id() {
    let output = run(
        "individual",
        json!([
            peers(),
            ["enqueue", BY_ID, [stories(&[full_story(5)])]],
            ["refresh", 41, [5]],
            ["story", 41, 5],
            ["enqueue", BY_ID, [stories(&[min_story(5)])]],
            ["refresh", 41, [5]],
            ["story", 41, 5],
            ["enqueue", REACT, [[400, "STORY_NOT_MODIFIED"]]],
            ["react", "r", 41, 5, "🔥", "wait"],
            ["story", 41, 5],
            ["payloads", REACT],
        ]),
    );
    assert_eq!(output[0], json!("completed"));
    assert_eq!(
        output[1],
        json!([shown(7000, true, server_views(), json!("👍")), []])
    );
    assert_eq!(output[2], json!("completed"));
    assert_eq!(
        output[3],
        json!([shown(7500, false, server_views(), json!("👍")), []])
    );
    assert_eq!(output[4], json!(true));
    assert_eq!(
        output[5],
        json!([shown(7500, false, server_views(), json!("🔥")), []])
    );
    assert_eq!(output[6], json!([react_request(41, 5, "🔥")]));
}

#[test]
fn a_reaction_on_a_story_known_only_from_a_list_replaces_the_listed_one() {
    let output = run(
        "listed",
        json!([
            peers(),
            ["route", PINNED, stories(&[full_story(5)])],
            ["route", "stories.getAlbums", words(&[0x564edaeb])],
            ["list", 41],
            ["cached", 41, 5],
            ["story", 41, 5],
            ["enqueue", REACT, [[400, "STORY_NOT_MODIFIED"]]],
            ["react", "r", 41, 5, "🔥", "wait"],
            ["cached", 41, 5],
            ["story", 41, 5],
            ["enqueue", REACT, [[400, "STORY_NOT_MODIFIED"]]],
            ["react", "s", 41, 6, "🔥", "wait"],
            ["story", 41, 6],
            ["payloads", REACT],
        ]),
    );
    assert_eq!(output[0], shown(7000, true, server_views(), json!("👍")));
    assert_eq!(output[1], json!([null, []]));
    assert_eq!(output[2], json!(true));
    assert_eq!(output[3], shown(7000, true, server_views(), json!("🔥")));
    assert_eq!(output[4], json!([null, []]));
    assert_eq!(output[5], json!(true));
    assert_eq!(output[6], json!([null, []]));
    assert_eq!(
        output[7],
        json!([react_request(41, 5, "🔥"), react_request(41, 6, "🔥")])
    );
}

#[test]
fn a_reaction_dropped_after_the_server_took_it_is_settled_once_updates_are_applied() {
    let output = run(
        "dropped",
        json!([
            peers(),
            ["enqueue", BY_ID, [stories(&[bare_story(5)])]],
            ["refresh", 41, [5]],
            ["enqueue", REACT, [updates(&[])]],
            ["gate", "help.test", words(&[0x997275b5])],
            ["react", "r", 41, 5, "🔥"],
            ["requested", "help.test", 1],
            ["dispose", "r"],
            ["pendingReaction", 41, 5],
            ["open", "help.test"],
            ["settled", 41, 5],
            ["story", 41, 5],
            ["enqueue", BY_ID, [stories(&[bare_story(5)])]],
            ["refresh", 41, [5]],
            ["story", 41, 5],
            ["payloads", "help.test"],
        ]),
    );
    assert_eq!(
        output,
        vec![
            json!("completed"),
            json!(true),
            json!(true),
            json!(true),
            json!([shown(7600, false, Value::Null, json!("🔥")), []]),
            json!("completed"),
            json!([shown(7600, false, Value::Null, Value::Null), []]),
            json!([words(&[0xc0e202f7])]),
        ]
    );
}
