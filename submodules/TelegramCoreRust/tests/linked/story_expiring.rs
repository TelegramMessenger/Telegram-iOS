use crate::common::batch;
use serde_json::{json, Value};

const POLL: &str = "stories.getPeerStories";
const REACT: &str = "stories.sendReaction";
const EXPIRES: u32 = 2_100_000_000;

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

fn user_peer(id: i64) -> Vec<u8> {
    [words(&[0x59511722]), long(id)].concat()
}

fn channel_peer(id: i64) -> Vec<u8> {
    [words(&[0xa2a5371e]), long(id)].concat()
}

fn group_peer(id: i64) -> Vec<u8> {
    [words(&[0x36c6019a]), long(id)].concat()
}

fn input_user(id: i64, hash: i64) -> Vec<u8> {
    [words(&[0xdde8a54c]), long(id), long(hash)].concat()
}

fn input_channel(id: i64) -> Vec<u8> {
    [words(&[0x27bcbbfc]), long(id), long(id + 2000)].concat()
}

fn input_group(id: i64) -> Vec<u8> {
    [words(&[0x35a95cb9]), long(id)].concat()
}

fn request(input: Vec<u8>) -> Vec<u8> {
    [words(&[0x2c4ada50]), input].concat()
}

fn photo(id: i64) -> Vec<u8> {
    let size = [
        words(&[0x75c78e60]),
        tl_string("x"),
        words(&[640, 480, 7000]),
    ]
    .concat();
    [
        words(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(id),
        long(412),
        words(&[0, 123]),
        vector(&[size]),
        words(&[2]),
    ]
    .concat()
}

fn live_stream(id: i64) -> Vec<u8> {
    [words(&[0xca5cab89, 0, 0xd8aa840f]), long(id), long(id + 1)].concat()
}

fn song(id: i64) -> Vec<u8> {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 1),
        words(&[0, 100]),
        tl_string("audio/mpeg"),
        long(5000),
        words(&[2]),
        vector(&[words(&[0x9852f9c6, 0, 30])]),
    ]
    .concat()
}

fn views(seen: u32, reacted: u32, forwarded: u32, viewers: &[i64]) -> Vec<u8> {
    [
        words(&[0x1f68f201, 1 | 2 | 4 | 16, seen, forwarded, reacted]),
        vector(&viewers.iter().map(|id| long(*id)).collect::<Vec<_>>()),
    ]
    .concat()
}

#[derive(Clone)]
struct Story {
    id: u32,
    bits: u32,
    text: &'static str,
    from: Option<Vec<u8>>,
    forward: Option<Vec<u8>>,
    media: Vec<u8>,
    views: Option<Vec<u8>>,
    reaction: Option<Vec<u8>>,
    albums: Option<Vec<u32>>,
    music: Option<Vec<u8>>,
}

impl Story {
    fn new(id: u32, text: &'static str) -> Self {
        Story {
            id,
            bits: 0,
            text,
            from: None,
            forward: None,
            media: photo(i64::from(id)),
            views: None,
            reaction: None,
            albums: None,
            music: None,
        }
    }

    fn bytes(&self) -> Vec<u8> {
        let optional = [
            (18, self.from.is_some()),
            (17, self.forward.is_some()),
            (3, self.views.is_some()),
            (15, self.reaction.is_some()),
            (19, self.albums.is_some()),
            (20, self.music.is_some()),
        ];
        let flags = optional
            .iter()
            .filter(|(_, present)| *present)
            .fold(self.bits | 1, |flags, (bit, _)| flags | 1 << bit);
        let albums = self
            .albums
            .as_ref()
            .map(|ids| vector(&ids.iter().map(|id| words(&[*id])).collect::<Vec<_>>()));
        [
            words(&[0x53a1f8f1, flags, self.id, 100 + self.id]),
            self.from.clone().unwrap_or_default(),
            self.forward.clone().unwrap_or_default(),
            words(&[EXPIRES]),
            tl_string(self.text),
            self.media.clone(),
            self.views.clone().unwrap_or_default(),
            self.reaction.clone().unwrap_or_default(),
            albums.unwrap_or_default(),
            self.music.clone().unwrap_or_default(),
        ]
        .concat()
    }
}

fn story(id: u32, text: &'static str) -> Vec<u8> {
    Story::new(id, text).bytes()
}

fn skipped(id: u32, flags: u32) -> Vec<u8> {
    words(&[0xffadc913, flags, id, 100 + id, EXPIRES])
}

fn deleted(id: u32) -> Vec<u8> {
    words(&[0x51e6ee4f, id])
}

fn response(peer: Vec<u8>, stories: &[Vec<u8>], read: Option<u32>) -> Vec<u8> {
    [
        words(&[0xcae68768, 0x9a35e999, u32::from(read.is_some())]),
        peer,
        read.map(|value| words(&[value])).unwrap_or_default(),
        vector(stories),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn user(id: i64) -> Value {
    json!({"id": ["user", id]})
}

fn run(actions: Vec<Value>) -> Vec<Value> {
    let inputs = [json!({"actions": actions, "observe": [POLL, REACT]})];
    let outputs = batch("linked-story_expiring", &inputs);
    outputs[0].as_array().unwrap().clone()
}

fn requests(polls: &[Vec<u8>]) -> Value {
    json!({(POLL): polls, (REACT): []})
}

fn row(id: u32, text: &str) -> Value {
    json!({"id": id, "expires": EXPIRES, "closeFriends": false, "live": false, "text": text,
        "date": 100 + id, "reaction": null, "views": null})
}

fn poll(name: &str, id: i64) -> Value {
    json!(["poll", name, ["user", id], {}])
}

fn finish(name: &str) -> Value {
    json!(["finish", name])
}

fn finished(name: &str) -> Value {
    json!(["finished", name, true])
}

#[test]
fn expiring_list_maps_stored_stories_and_follows_the_read_marker() {
    super::require_linked_backend();
    let full = Story {
        bits: 1 << 5 | 1 << 8,
        from: Some(user_peer(42)),
        forward: Some([words(&[0xb826e150, 1 | 4]), user_peer(42), words(&[3])].concat()),
        views: Some(views(7, 2, 1, &[42, 43])),
        reaction: Some([words(&[0x1b2286b8]), tl_string("\u{1f44d}")].concat()),
        albums: Some(vec![5, 6]),
        music: Some(song(900)),
        ..Story::new(8, "Full")
    };
    let live = Story {
        forward: Some([words(&[0xb826e150, 2 | 8]), tl_string("Anon")].concat()),
        media: live_stream(77),
        ..Story::new(10, "Live")
    };
    let orphan = Story {
        forward: Some([words(&[0xb826e150, 1 | 4]), user_peer(43), words(&[1])].concat()),
        ..Story::new(11, "Orphan")
    };
    let reply = response(
        user_peer(41),
        &[
            full.bytes(),
            skipped(9, 1 << 8),
            live.bytes(),
            orphan.bytes(),
        ],
        Some(8),
    );
    let trace = run(vec![
        json!(["peers", [user(41), user(42)]]),
        json!(["hold", POLL, "first", reply]),
        json!(["expiring", "list", ["user", 41]]),
        json!(["state", "list", {"loading": true}]),
        json!(["release", "first"]),
        json!(["state", "list", {"count": 4}]),
        json!(["read", ["user", 41], 7]),
        json!(["state", "list", {"maxReadId": 7}]),
        json!(["stored", ["user", 41]]),
        json!(["equality", [
            {"ids": [1], "cached": false, "maxReadId": 0, "loading": false},
            {"ids": [1], "cached": true, "maxReadId": 0, "loading": false},
            {"ids": [2], "cached": false, "maxReadId": 0, "loading": false},
            {"ids": [1], "cached": false, "maxReadId": 1, "loading": false},
            {"ids": [1], "cached": false, "maxReadId": 0, "loading": true},
            {"ids": [1], "cached": false, "maxReadId": 0, "loading": false}
        ]]),
    ]);
    let full_item = json!({"id": 8, "date": 108, "closeFriends": true, "text": "Full",
        "expires": EXPIRES, "reaction": "\u{1f44d}", "views": [7, 2, 1, [42], true],
        "forward": ["known", 42, 3, false], "author": 42, "music": 900, "folders": [5, 6]});
    let placeholder = json!({"id": 9, "date": 109, "closeFriends": false, "placeholder": true,
        "expires": EXPIRES});
    let live_item = json!({"id": 10, "date": 110, "closeFriends": false, "text": "Live",
        "expires": EXPIRES, "reaction": null, "views": null, "forward": ["unknown", "Anon", true],
        "author": null, "music": null, "folders": null, "liveMedia": true});
    let orphan_item = json!({"id": 11, "date": 111, "closeFriends": false, "text": "Orphan",
        "expires": EXPIRES, "reaction": null, "views": null, "forward": null, "author": null,
        "music": null, "folders": null});
    let items = json!([full_item, placeholder, live_item, orphan_item]);
    assert_eq!(
        trace[0],
        json!({"items": [], "maxReadId": 0, "loading": true, "cached": false,
            "unseen": [false, 0, false], "live": false})
    );
    assert_eq!(
        trace[1],
        json!({"items": items, "maxReadId": 8, "loading": false, "cached": false,
            "unseen": [true, 3, false], "live": true})
    );
    assert_eq!(
        trace[2],
        json!({"items": items, "maxReadId": 7, "loading": false, "cached": false,
            "unseen": [true, 4, true], "live": true})
    );
    assert_eq!(
        trace[3],
        json!({"maxReadId": 7, "items": [
            {"id": 8, "expires": EXPIRES, "closeFriends": true, "live": false, "text": "Full",
                "date": 108, "reaction": "\u{1f44d}", "views": [7, 2, 1, [42, 43], true]},
            {"id": 9, "expires": EXPIRES, "closeFriends": true, "live": false,
                "placeholder": [109, EXPIRES]},
            {"id": 10, "expires": EXPIRES, "closeFriends": false, "live": true, "text": "Live",
                "date": 110, "reaction": null, "views": null},
            row(11, "Orphan")
        ]})
    );
    assert_eq!(
        trace[4],
        json!([true, true, false, false, false, true, true])
    );
    assert_eq!(trace[5], requests(&[request(input_user(41, 1041))]));
}

#[test]
fn failed_expiring_poll_drops_cached_stories_and_unknown_peers_settle_empty() {
    super::require_linked_backend();
    let reply = response(user_peer(41), &[story(7, "Kept")], Some(5));
    let trace = run(vec![
        json!(["peers", [user(41)]]),
        json!(["enqueue", POLL, [reply, "PEER_ID_INVALID"]]),
        json!(["expiring", "first", ["user", 41]]),
        json!(["state", "first", {"count": 1}]),
        json!(["drop", "first"]),
        json!(["stored", ["user", 41]]),
        json!(["expiring", "second", ["user", 41]]),
        json!(["state", "second", {"count": 0, "loading": false}]),
        json!(["stored", ["user", 41]]),
        json!(["expiring", "unknown", ["user", 99]]),
        json!(["state", "unknown", {"loading": false}]),
    ]);
    assert_eq!(
        trace[0]["items"][0],
        json!({"id": 7, "date": 107, "closeFriends": false, "text": "Kept", "expires": EXPIRES,
            "reaction": null, "views": null, "forward": null, "author": null, "music": null,
            "folders": null})
    );
    assert_eq!(trace[1], json!({"maxReadId": 5, "items": [row(7, "Kept")]}));
    let empty = json!({"items": [], "maxReadId": 5, "loading": false, "cached": false,
        "unseen": [false, 0, false], "live": false});
    assert_eq!(trace[2], empty);
    assert_eq!(trace[3], json!({"maxReadId": 5, "items": []}));
    assert_eq!(
        trace[4],
        json!({"items": [], "maxReadId": 0, "loading": false, "cached": false,
            "unseen": [false, 0, false], "live": false})
    );
    assert_eq!(
        trace[5],
        requests(&[request(input_user(41, 1041)), request(input_user(41, 1041))])
    );
}

#[test]
fn peer_poll_merges_duplicates_placeholders_deletions_and_keeps_the_read_marker() {
    super::require_linked_backend();
    let empty_media = |id: u32, text| Story {
        media: words(&[0x3ded6320]),
        ..Story::new(id, text)
    };
    let wrong = response(user_peer(42), &[story(12, "Unrelated")], Some(98));
    let initial = response(
        user_peer(41),
        &[
            story(7, "Seven"),
            story(8, "Eight"),
            story(9, "Nine"),
            story(11, "Eleven"),
        ],
        Some(9),
    );
    let mixed = response(
        user_peer(41),
        &[
            story(7, "Changed"),
            deleted(7),
            skipped(8, 0),
            deleted(9),
            story(10, "Ten"),
            deleted(0),
            empty_media(11, "Blank").bytes(),
            empty_media(12, "Never").bytes(),
            skipped(13, 0),
        ],
        Some(5),
    );
    let trace = run(vec![
        json!(["peers", [{"id": ["user", 41], "storiesHidden": true, "contact": true}]]),
        json!(["enqueue", POLL, [wrong, initial, mixed, "PEER_ID_INVALID"]]),
        poll("wrong", 41),
        finish("wrong"),
        json!(["stored", ["user", 41]]),
        json!(["feeds"]),
        poll("initial", 41),
        finish("initial"),
        json!(["feeds"]),
        json!(["updates"]),
        poll("mixed", 41),
        finish("mixed"),
        json!(["stored", ["user", 41]]),
        json!(["updates", 1]),
        poll("denied", 41),
        finish("denied"),
        json!(["stored", ["user", 41]]),
        json!(["feeds"]),
    ]);
    let merged = json!({"maxReadId": 9, "items": [
        row(7, "Seven"),
        row(8, "Eight"),
        row(10, "Ten"),
        row(11, "Eleven"),
        {"id": 13, "expires": EXPIRES, "closeFriends": false, "live": false,
            "placeholder": [113, EXPIRES]}
    ]});
    let one = request(input_user(41, 1041));
    assert_eq!(
        trace,
        vec![
            finished("wrong"),
            json!({"maxReadId": null, "items": []}),
            json!([[], []]),
            finished("initial"),
            json!([[], [["user", 41]]]),
            json!([]),
            finished("mixed"),
            merged.clone(),
            json!([["deleted", 41, 9]]),
            finished("denied"),
            merged,
            json!([[], [["user", 41]]]),
            requests(&[one.clone(), one.clone(), one.clone(), one]),
        ]
    );
}

#[test]
fn polled_stories_join_the_subscription_feed_only_for_contacts_members_and_services() {
    super::require_linked_backend();
    let peers = json!([
        {"id": ["channel", 50], "storiesHidden": false, "member": true},
        {"id": ["channel", 51], "storiesHidden": true, "member": true},
        {"id": ["channel", 52], "storiesHidden": false, "member": false},
        {"id": ["channel", 53], "member": true},
        {"id": ["group", 60], "member": true},
        {"id": ["user", 41], "storiesHidden": false, "contact": true},
        {"id": ["user", 42], "storiesHidden": false},
        {"id": ["user", 43], "contact": true},
        {"id": ["user", 777000], "storiesHidden": false},
        {"id": ["user", 44], "storiesHidden": false, "contact": true}
    ]);
    let cases: Vec<(&str, i64, Vec<u8>, Vec<u8>)> = vec![
        ("channel", 50, channel_peer(50), input_channel(50)),
        ("channel", 51, channel_peer(51), input_channel(51)),
        ("channel", 50, channel_peer(50), input_channel(50)),
        ("channel", 51, channel_peer(51), input_channel(51)),
        ("channel", 52, channel_peer(52), input_channel(52)),
        ("channel", 53, channel_peer(53), input_channel(53)),
        ("group", 60, group_peer(60), input_group(60)),
        ("user", 41, user_peer(41), input_user(41, 1041)),
        ("user", 42, user_peer(42), input_user(42, 1042)),
        ("user", 43, user_peer(43), input_user(43, 1043)),
        (
            "user",
            777000,
            user_peer(777000),
            input_user(777000, 778000),
        ),
        ("user", 41, user_peer(41), input_user(41, 1041)),
    ];
    let mut actions = vec![
        json!(["peers", peers]),
        json!(["sent", POLL, 2]),
        json!(["clearFeeds"]),
    ];
    let mut sent = vec![request(input_channel(50)), request(input_channel(51))];
    for (index, (kind, id, peer, input)) in cases.into_iter().enumerate() {
        let name = format!("poll{index}");
        let reply = response(peer, &[story(1, "One")], None);
        actions.push(json!(["enqueue", POLL, [reply]]));
        actions.push(json!(["poll", name, [kind, id], {}]));
        actions.push(finish(&name));
        sent.push(request(input));
    }
    let nothing = response(user_peer(44), &[], None);
    actions.push(json!(["enqueue", POLL, [nothing]]));
    actions.push(poll("empty", 44));
    actions.push(finish("empty"));
    sent.push(request(input_user(44, 1044)));
    actions.push(json!(["feeds"]));
    actions.push(json!(["stored", ["user", 44]]));
    let trace = run(actions);
    let count = trace.len();
    assert_eq!(trace[0], json!(["sent", 2]));
    for index in 0..13 {
        assert_eq!(trace[index + 1][2], json!(true));
    }
    assert_eq!(
        trace[count - 3],
        json!([
            [["user", 41], ["user", 777000], ["channel", 50]],
            [["channel", 51]]
        ])
    );
    assert_eq!(trace[count - 2], json!({"maxReadId": 0, "items": []}));
    assert_eq!(trace[count - 1], requests(&sent));
}

#[test]
fn peer_poll_uses_the_reference_honors_cancellation_and_lets_later_answers_supersede() {
    super::require_linked_backend();
    let answer = |id: i64, number: u32, text| response(user_peer(id), &[story(number, text)], None);
    let trace = run(vec![
        json!(["peers", [user(41), user(42)]]),
        poll("unknown", 99),
        finish("unknown"),
        json!(["enqueue", POLL, [answer(99, 1, "Referenced")]]),
        json!(["poll", "referenced", ["user", 99], {"referenceHash": 5}]),
        finish("referenced"),
        json!(["stored", ["user", 99]]),
        json!(["hold", POLL, "cancelled", answer(41, 2, "Cancelled")]),
        poll("cancelled", 41),
        json!(["sent", POLL, 2]),
        json!(["cancel", "cancelled"]),
        json!(["release", "cancelled"]),
        json!(["settle"]),
        json!(["stored", ["user", 41]]),
        json!(["hold", POLL, "older", answer(41, 3, "Older")]),
        poll("older", 41),
        json!(["sent", POLL, 3]),
        json!(["enqueue", POLL, [answer(41, 4, "Newer")]]),
        poll("newer", 41),
        finish("newer"),
        json!(["release", "older"]),
        finish("older"),
        json!(["stored", ["user", 41]]),
        json!(["hold", POLL, "first", answer(42, 5, "First")]),
        poll("first", 42),
        json!(["sent", POLL, 5]),
        json!(["hold", POLL, "second", answer(42, 6, "Second")]),
        poll("second", 42),
        json!(["sent", POLL, 6]),
        json!(["release", "first"]),
        finish("first"),
        json!(["stored", ["user", 42]]),
        json!(["release", "second"]),
        finish("second"),
        json!(["stored", ["user", 42]]),
    ]);
    let stored = |id: u32, text: &str| json!({"maxReadId": 0, "items": [row(id, text)]});
    let forty_one = request(input_user(41, 1041));
    let forty_two = request(input_user(42, 1042));
    assert_eq!(
        trace,
        vec![
            finished("unknown"),
            finished("referenced"),
            stored(1, "Referenced"),
            json!(["sent", 2]),
            json!(["cancelled", "cancelled", false]),
            json!({"maxReadId": null, "items": []}),
            json!(["sent", 3]),
            finished("newer"),
            finished("older"),
            stored(4, "Newer"),
            json!(["sent", 5]),
            json!(["sent", 6]),
            finished("first"),
            stored(5, "First"),
            finished("second"),
            stored(6, "Second"),
            requests(&[
                request(input_user(99, 5)),
                forty_one.clone(),
                forty_one.clone(),
                forty_one,
                forty_two.clone(),
                forty_two,
            ]),
        ]
    );
}

#[test]
fn retried_polls_repeat_transient_errors_and_stop_on_definite_answers() {
    super::require_linked_backend();
    let reply = response(user_peer(41), &[story(7, "After retry")], None);
    let trace = run(vec![
        json!(["peers", [user(41)]]),
        json!(["enqueue", POLL, [{"code": 500, "text": "INTERNAL"}, reply, "PEER_ID_INVALID"]]),
        json!(["poll", "transient", ["user", 41], {"retry": true}]),
        finish("transient"),
        json!(["stored", ["user", 41]]),
        json!(["poll", "definite", ["user", 41], {"retry": true}]),
        finish("definite"),
        json!(["stored", ["user", 41]]),
    ]);
    let stored = json!({"maxReadId": 0, "items": [row(7, "After retry")]});
    let one = request(input_user(41, 1041));
    assert_eq!(
        trace,
        vec![
            finished("transient"),
            stored.clone(),
            finished("definite"),
            stored,
            requests(&[one.clone(), one.clone(), one]),
        ]
    );
}

#[test]
fn polled_stories_keep_a_pending_reaction_and_full_views_over_minimal_ones() {
    super::require_linked_backend();
    let seen = |id, text, count| Story {
        views: Some(views(count, 0, 0, &[])),
        ..Story::new(id, text)
    };
    let initial = response(
        channel_peer(50),
        &[seen(7, "Seven", 3).bytes(), seen(8, "Eight", 5).bytes()],
        None,
    );
    let minimal = Story {
        bits: 1 << 9,
        ..seen(8, "Eight minimal", 99)
    };
    let next = response(
        channel_peer(50),
        &[seen(7, "Seven again", 3).bytes(), minimal.bytes()],
        None,
    );
    let trace = run(vec![
        json!(["peers", [{"id": ["channel", 50], "member": true}]]),
        json!(["enqueue", POLL, [initial, next]]),
        json!(["poll", "initial", ["channel", 50], {}]),
        finish("initial"),
        json!(["react", ["channel", 50], 7, "\u{1f525}"]),
        json!(["sent", REACT, 1]),
        json!(["stored", ["channel", 50]]),
        json!(["updates", 1]),
        json!(["poll", "next", ["channel", 50], {}]),
        finish("next"),
        json!(["stored", ["channel", 50]]),
        json!(["updates"]),
    ]);
    let item = |id: u32, text: &str, reaction: Value, counts: [u32; 2]| {
        json!({"id": id, "expires": EXPIRES, "closeFriends": false, "live": false, "text": text,
            "date": 100 + id, "reaction": reaction, "views": [counts[0], counts[1], 0, [], true]})
    };
    let fire = json!("\u{1f525}");
    assert_eq!(trace[1], json!(["sent", 1]));
    assert_eq!(
        trace[2],
        json!({"maxReadId": 0, "items": [
            item(7, "Seven", fire.clone(), [3, 1]),
            item(8, "Eight", Value::Null, [5, 0])
        ]})
    );
    assert_eq!(trace[3], json!([["reaction", 50, 7, "\u{1f525}"]]));
    assert_eq!(
        trace[5],
        json!({"maxReadId": 0, "items": [
            item(7, "Seven again", fire, [3, 1]),
            item(8, "Eight minimal", Value::Null, [5, 0])
        ]})
    );
    assert_eq!(trace[6], json!([]));
    let sent = [
        words(&[0x7fd736b2, 0]),
        input_channel(50),
        words(&[7, 0x1b2286b8]),
        tl_string("\u{1f525}"),
    ]
    .concat();
    let one = request(input_channel(50));
    assert_eq!(
        trace[7],
        json!({(POLL): [one.clone(), one], (REACT): [sent]})
    );
}
