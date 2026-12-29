use crate::common::batch;
use serde_json::{json, Value};

const BY_ID: &str = "stories.getStoriesByID";
const POLL: &str = "stories.getPeerStories";
const GROUP_30: i64 = (1 << 32) + 30;
const CHANNEL_40: i64 = (2 << 32) + 40;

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

fn longs(numbers: &[i64]) -> Vec<u8> {
    vector(
        &numbers
            .iter()
            .map(|number| long(*number))
            .collect::<Vec<_>>(),
    )
}

fn ints(numbers: &[u32]) -> Vec<u8> {
    vector(
        &numbers
            .iter()
            .map(|number| words(&[*number]))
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

fn user_peer(id: i64) -> Vec<u8> {
    [words(&[0x59511722]), long(id)].concat()
}

fn input_user(id: i64) -> Vec<u8> {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn by_id(user: i64, ids: &[u32]) -> Vec<u8> {
    [words(&[0x5774ca74]), input_user(user), ints(ids)].concat()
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

fn live_stream() -> Vec<u8> {
    [words(&[0xca5cab89, 0, 0xd8aa840f]), long(5), long(6)].concat()
}

fn document(id: i64) -> Vec<u8> {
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

fn documents(main: i64, alternatives: &[i64]) -> Vec<u8> {
    [
        words(&[0x52d8ccd9, 1 | 32]),
        document(main),
        vector(
            &alternatives
                .iter()
                .map(|id| document(*id))
                .collect::<Vec<_>>(),
        ),
    ]
    .concat()
}

fn views(seen: u32, reacted: u32, forwarded: u32, viewers: &[i64]) -> Vec<u8> {
    [
        words(&[0x1f68f201, 1 | 2 | 4 | 16, seen, forwarded, reacted]),
        longs(viewers),
    ]
    .concat()
}

fn emoji(text: &str) -> Vec<u8> {
    [words(&[0x1b2286b8]), tl_string(text)].concat()
}

#[derive(Default)]
struct Story {
    id: u32,
    bits: u32,
    text: &'static str,
    forward: Option<Vec<u8>>,
    media: Option<Vec<u8>>,
    privacy: Option<Vec<Vec<u8>>>,
    views: Option<Vec<u8>>,
    reaction: Option<Vec<u8>>,
    albums: Option<Vec<u32>>,
    music: Option<Vec<u8>>,
}

impl Story {
    fn new(id: u32, text: &'static str) -> Self {
        Story {
            id,
            text,
            ..Story::default()
        }
    }

    fn bytes(&self) -> Vec<u8> {
        let optional = [
            (17, self.forward.is_some()),
            (2, self.privacy.is_some()),
            (3, self.views.is_some()),
            (15, self.reaction.is_some()),
            (19, self.albums.is_some()),
            (20, self.music.is_some()),
        ];
        let flags = optional
            .iter()
            .filter(|(_, present)| *present)
            .fold(self.bits | 1, |flags, (bit, _)| flags | 1 << bit);
        [
            words(&[0x53a1f8f1, flags, self.id, 100 + self.id]),
            self.forward.clone().unwrap_or_default(),
            words(&[2_100_000_000]),
            tl_string(self.text),
            self.media
                .clone()
                .unwrap_or_else(|| photo(i64::from(self.id))),
            self.privacy
                .as_ref()
                .map(|rules| vector(rules))
                .unwrap_or_default(),
            self.views.clone().unwrap_or_default(),
            self.reaction.clone().unwrap_or_default(),
            self.albums.as_deref().map(ints).unwrap_or_default(),
            self.music.clone().unwrap_or_default(),
        ]
        .concat()
    }
}

fn page(stories: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x63c3dd0a, 0, u32::try_from(stories.len()).unwrap()]),
        vector(stories),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn peer_stories(user: i64, stories: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0xcae68768, 0x9a35e999, 0]),
        user_peer(user),
        vector(stories),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn user(id: i64) -> Value {
    json!(["user", id])
}

fn peers() -> Value {
    json!(["peers", [user(7), user(8), ["group", 30], ["channel", 40]]])
}

fn parsed(id: u32, text: &str) -> Value {
    json!({
        "id": id, "text": text, "privacy": null, "forward": null, "folders": null, "music": null,
        "alternative": [], "views": null, "reaction": null, "my": false
    })
}

fn private(id: u32, base: u32, additional: &[i64]) -> Value {
    let mut row = parsed(id, "p");
    row["privacy"] = json!([base, additional]);
    row
}

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    batch("linked-story_parsing", &[json!({"actions": actions})])
        .remove(0)
        .as_array()
        .unwrap()
        .clone()
}

#[test]
fn fetched_rows_map_audiences_forwards_albums_and_drop_unusable_entries() {
    let rule = |kind: u32| words(&[kind]);
    let listed = |kind: u32, ids: &[i64]| [words(&[kind]), longs(ids)].concat();
    let audience = |id: u32, rules: Vec<Vec<u8>>| Story {
        privacy: Some(rules),
        ..Story::new(id, "p")
    };
    let rows = [
        Story {
            privacy: Some(vec![rule(0x6542_7b82), listed(0xe462_1141, &[8])]),
            ..Story::new(1, "p")
        },
        Story {
            forward: Some([words(&[0xb826_e150, 2]), tl_string("Ada")].concat()),
            ..audience(
                2,
                vec![rule(0xfffe_1bac), listed(0x6b13_4e8e, &[30, 40, 99])],
            )
        },
        Story {
            forward: Some([words(&[0xb826_e150, 1]), user_peer(8)].concat()),
            ..audience(3, vec![rule(0xf7e8_d89b), listed(0x41c8_7565, &[40])])
        },
        audience(4, vec![rule(0xece9_814b), rule(0x2146_1b5d)]),
        audience(5, vec![rule(0x8b73_e763), listed(0xb890_5fb2, &[7, 8])]),
        audience(6, vec![rule(0xf888_fa1a)]),
        Story {
            forward: Some(words(&[0xb826_e150, 0])),
            media: Some(documents(71, &[72, 73])),
            albums: Some(vec![3, 4]),
            music: Some(document(70)),
            ..Story::new(7, "album")
        },
        Story {
            bits: 1 << 16,
            forward: Some([words(&[0xb826_e150, 1 | 4 | 8]), user_peer(8), words(&[44])].concat()),
            views: Some(views(9, 3, 2, &[7, 8])),
            reaction: Some(emoji("a")),
            ..Story::new(8, "seen")
        },
    ];
    let mut replies: Vec<Vec<u8>> = rows.iter().map(Story::bytes).collect();
    replies.push(words(&[0xffad_c913, 0, 9, 109, 209]));
    replies.push(words(&[0x51e6_ee4f, 10]));
    replies.push(Story::new(12, "twice").bytes());
    replies.push(Story::new(12, "twice").bytes());
    replies.push(
        Story {
            media: Some(words(&[0x3ded_6320])),
            ..Story::new(13, "empty")
        }
        .bytes(),
    );
    let trace = run(vec![
        peers(),
        json!(["enqueue", BY_ID, [page(&replies)]]),
        json!([
            "fetch",
            user(7),
            [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 1, -4]
        ]),
        json!(["sent", BY_ID]),
    ]);
    let mut second = private(2, 1, &[GROUP_30, CHANNEL_40]);
    second["forward"] = json!(["unknown", "Ada", false]);
    let mut album = parsed(7, "album");
    album["folders"] = json!([3, 4]);
    album["music"] = json!(70);
    album["alternative"] = json!([72, 73]);
    let mut seen = parsed(8, "seen");
    seen["forward"] = json!(["known", 8, 44, true]);
    seen["views"] = json!([9, 3, 2, [7, 8]]);
    seen["reaction"] = json!("a");
    seen["my"] = json!(true);
    assert_eq!(
        trace[0],
        json!([
            private(1, 0, &[8]),
            second,
            private(3, 2, &[CHANNEL_40]),
            private(4, 0, &[]),
            private(5, 3, &[7, 8]),
            private(6, 3, &[]),
            album,
            seen
        ])
    );
    assert_eq!(
        trace[1],
        json!([by_id(7, &[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13])])
    );
}

#[test]
fn minimal_rows_keep_private_details_of_the_stored_story() {
    let minimal = |id: u32| {
        Story {
            bits: 1 << 9,
            forward: Some([words(&[0xb826_e150, 2]), tl_string("Wire")].concat()),
            views: Some(views(1, 1, 1, &[])),
            reaction: Some(emoji("w")),
            ..Story::new(id, "new")
        }
        .bytes()
    };
    let stored =
        json!({"id": 8, "text": "old", "seen": 5, "reaction": "a", "my": true, "forward": "Bob"});
    let trace = run(vec![
        peers(),
        json!(["store", user(7), [stored, {"id": 3, "placeholder": true}]]),
        json!([
            "enqueue",
            BY_ID,
            [page(&[minimal(8), minimal(2), minimal(3)])]
        ]),
        json!(["fetch", user(7), [8, 2, 3]]),
        json!(["enqueue", BY_ID, [{"code": 400, "text": "PEER_ID_INVALID"}]]),
        json!(["fetch", user(7), [8]]),
        json!(["fetch", user(7), [0, -1]]),
        json!(["sent", BY_ID]),
    ]);
    let mut kept = parsed(8, "new");
    kept["views"] = json!([5, 0, 0, []]);
    kept["reaction"] = json!("a");
    kept["my"] = json!(true);
    kept["forward"] = json!(["unknown", "Bob", false]);
    let wire = |id: u32| {
        let mut row = parsed(id, "new");
        row["views"] = json!([1, 1, 1, []]);
        row["reaction"] = json!("w");
        row["forward"] = json!(["unknown", "Wire", false]);
        row
    };
    assert_eq!(trace[0], json!([kept, wire(2), wire(3)]));
    assert_eq!(trace[1], json!([]));
    assert_eq!(trace[2], json!([]));
    assert_eq!(trace[3], json!([by_id(7, &[8, 2, 3]), by_id(7, &[8])]));
}

#[test]
fn story_resolution_needs_a_usable_peer_and_retries_only_transient_failures() {
    let reply = page(&[Story::new(1, "one").bytes()]);
    let trace = run(vec![
        peers(),
        json!(["resolve", user(99), [1], {}]),
        json!(["resolve", user(99), [1], {"reference": user(8)}]),
        json!(["resolve", user(99), [0, -2], {"reference": user(99)}]),
        json!(["sent", BY_ID]),
        json!(["enqueue", BY_ID, [{"code": 500, "text": "INTERNAL"}, reply]]),
        json!(["resolve", user(99), [1, 1], {"reference": user(99)}]),
        json!(["enqueue", BY_ID, [{"code": 400, "text": "PEER_ID_INVALID"}]]),
        json!(["resolve", user(7), [2], {}]),
        json!(["sent", BY_ID]),
    ]);
    assert_eq!(
        trace,
        [
            json!(null),
            json!(null),
            json!(null),
            json!([]),
            json!({"stories": [1], "count": 1}),
            json!(null),
            json!([by_id(99, &[1]), by_id(99, &[1]), by_id(7, &[2])]),
        ]
    );
}

#[test]
fn dropping_a_listed_story_also_drops_missing_and_placeholder_siblings() {
    let row = |id: u32, text: &str| json!({"id": id, "text": text});
    let listed = json!([
        row(1, "a"),
        row(2, "b"),
        row(3, "c"),
        {"id": 4, "placeholder": true},
        row(5, "e"),
        row(6, "f")
    ]);
    let trace = run(vec![
        peers(),
        json!(["seed", user(7), listed]),
        json!(["store", user(7), [
            row(1, "newer a"),
            {"id": 2, "missing": true},
            {"id": 5, "text": "newer e", "closeFriends": true},
            {"id": 6, "placeholder": true}
        ]]),
        json!(["drop", user(7), 9]),
        json!(["drop", user(7), 1]),
    ]);
    let entry = |id: u32, text: &str| json!([id, text, 2_100_000_000 + id, false]);
    assert_eq!(
        trace[0],
        json!([
            entry(1, "a"),
            entry(2, "b"),
            entry(3, "c"),
            entry(4, "placeholder"),
            entry(5, "e"),
            entry(6, "f")
        ])
    );
    assert_eq!(trace[1], json!([entry(3, "c"), entry(5, "newer e")]));
}

#[test]
fn a_live_story_lookup_polls_first_and_falls_back_to_the_stored_list() {
    let live = |id: u32| {
        Story {
            media: Some(live_stream()),
            ..Story::new(id, "live")
        }
        .bytes()
    };
    let still = Story::new(1, "photo").bytes();
    let trace = run(vec![
        peers(),
        json!(["enqueue", POLL, [
            peer_stories(7, std::slice::from_ref(&still)),
            peer_stories(7, &[still.clone(), live(2), live(3)]),
            {"code": 400, "text": "PEER_ID_INVALID"}
        ]]),
        json!(["live", user(7)]),
        json!(["live", user(7)]),
        json!(["live", user(7)]),
        json!(["sent", POLL]),
    ]);
    let request = [words(&[0x2c4a_da50]), input_user(7)].concat();
    assert_eq!(
        trace,
        [
            json!(null),
            json!(2),
            json!(2),
            json!([request, request, request]),
        ]
    );
}
