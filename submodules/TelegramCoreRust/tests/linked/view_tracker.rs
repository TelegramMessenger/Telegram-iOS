use crate::common::batch;
use serde_json::{json, Value};

const CLOUD: i32 = 0;
const LOCAL: i32 = 1;
const SCHEDULED: i32 = 3;
const QUICK: i32 = 5;
const QUICK_LOCAL: i32 = 6;
const WELCOME: i32 = 9;
const VIEWS: &str = "messages.getMessagesViews";
const REACTIONS: &str = "messages.getMessagesReactions";
const CONTACTS: &str = "users.getRequirementsToContact";
const STORIES: &str = "stories.getPeerMaxIDs";
const CONTENTS: &str = "messages.readMessageContents";
const EXTENDED: &str = "messages.getExtendedMedia";
const STANDARD: &str = "messages.getMessages";
const SCHEDULED_MESSAGES: &str = "messages.getScheduledMessages";
const QUICK_MESSAGES: &str = "messages.getQuickReplyMessages";

fn run(users: &[i64], actions: Vec<Value>, replies: Value, methods: &[&str]) -> Value {
    super::require_linked_backend();
    let inputs =
        [json!({"users": users, "actions": actions, "replies": replies, "methods": methods})];
    batch("linked-view_tracker", &inputs).pop().unwrap()
}

fn expected(trace: Value, requests: Value) -> Value {
    json!({"trace": trace, "requests": requests})
}

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn vector(entries: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, u32::try_from(entries.len()).unwrap()]);
    bytes.extend(entries.iter().flatten().copied());
    bytes
}

fn ids(numbers: &[u32]) -> Vec<u8> {
    vector(&numbers.iter().map(|id| words(&[*id])).collect::<Vec<_>>())
}

fn tl(text: &str) -> Vec<u8> {
    assert!(text.len() < 254);
    let mut bytes = vec![u8::try_from(text.len()).unwrap()];
    bytes.extend_from_slice(text.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn input(peer: i64) -> Vec<u8> {
    [words(&[0xdde8a54c]), long(peer), long(peer + 1000)].concat()
}

fn input_user(peer: i64) -> Vec<u8> {
    [words(&[0xf21158c6]), long(peer), long(peer + 1000)].concat()
}

fn message(peer: i64, namespace: i32, id: i32) -> Value {
    json!({"peer": peer, "namespace": namespace, "id": id})
}

fn cloud(id: i32) -> Value {
    message(41, CLOUD, id)
}

fn fixture(peer: i64, namespace: i32, id: i32, attributes: &[Value]) -> Value {
    json!({"message": message(peer, namespace, id), "author": peer, "timestamp": 100000 + id,
           "text": "original", "attributes": attributes, "flags": 4, "global": 0})
}

fn seed(rows: &[Value]) -> Value {
    json!({"op": "seed", "rows": rows})
}

fn row(id: &Value, fields: &[&str], when: Value) -> Value {
    json!({"op": "row", "message": id, "fields": fields, "when": when})
}

fn action(op: &str, ids: &[Value]) -> Value {
    json!({"op": op, "ids": ids})
}

fn wait_requests(id: &Value, counts: Value) -> Value {
    json!({"op": "waitRequests", "message": id, "counts": counts})
}

fn thread(count: i32, peers: &[i64], comments: Option<i64>, max: i32, read: i32) -> Value {
    json!({"count": count, "peers": peers, "comments": comments, "max": max, "read": read})
}

fn view_reply(views: u32, forwards: u32, replies: u32) -> Vec<u8> {
    let record = [
        words(&[0x455b853d, 7, views, forwards, 0x83d60fc2, 15, replies, 1]),
        vector(&[[words(&[0x59511722]), long(42)].concat()]),
        long(73),
        words(&[88, 49]),
    ]
    .concat();
    [
        words(&[0xb6c4f543]),
        vector(&[record]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn reaction_update(count: u32) -> Vec<u8> {
    let reaction = [
        words(&[0xa3d1cb80, 1, 0, 0x1b2286b8]),
        tl("👍"),
        words(&[count]),
    ]
    .concat();
    [
        words(&[0x1e297bfa, 0, 0x59511722]),
        long(41),
        words(&[7, 0x0a339f0b, 4]),
        vector(&[reaction]),
    ]
    .concat()
}

fn short_reactions(count: u32, date: u32) -> Vec<u8> {
    [words(&[0x78d4dec1]), reaction_update(count), words(&[date])].concat()
}

fn reaction_request() -> Vec<u8> {
    [words(&[0x8bba90e6]), input(41), ids(&[7])].concat()
}

fn reaction_state(count: i32, chosen: Option<i32>, unseen: bool, recent: &[Value]) -> Value {
    json!({"canView": true, "unseen": unseen, "counts": [{"value": {"builtin": "👍"}, "count": count, "chosen": chosen}], "recent": recent})
}

#[test]
fn view_counts_keep_the_high_water_mark_while_reply_info_and_forwards_update() {
    let id = cloud(7);
    let fresh = cloud(8);
    let comments = (2_i64 << 32) | 73;
    let mut previous = thread(2, &[], None, 13, 57);
    previous["kind"] = json!("thread");
    let reply = |wait| json!({"op": "replyInfo", "message": id, "wait": wait});
    let update = |id: &Value, client| json!({"op": "updateViews", "ids": [id], "client": client});
    let fields = &["views", "forwards", "thread"];
    let requests = [7, 7, 8].map(|id| {
        [
            words(&[0x5784d3e1]),
            input(41),
            ids(&[id]),
            words(&[0x997275b5]),
        ]
        .concat()
    });
    let actual = run(
        &[41, 42, 43, 1000],
        vec![
            seed(&[
                fixture(
                    41,
                    CLOUD,
                    7,
                    &[
                        json!({"kind": "views", "count": 90}),
                        json!({"kind": "forwards", "count": 8}),
                        previous,
                    ],
                ),
                fixture(41, CLOUD, 8, &[]),
            ]),
            reply(false),
            update(&id, 4),
            row(&id, fields, json!({"replies": 11})),
            reply(true),
            json!({"op": "advanceReply", "message": id, "read": message(comments, CLOUD, 64)}),
            reply(false),
            json!({"op": "replaceReply", "message": id, "comments": comments, "timestamp": 0, "max": message(comments, CLOUD, 96)}),
            reply(false),
            update(&id, 4),
            update(&id, 3),
            update(&id, 5),
            row(&id, fields, json!({"views": 130})),
            update(&fresh, 5),
            row(&fresh, fields, json!({"replies": 7})),
        ],
        json!({(VIEWS): [view_reply(60, 3, 11), view_reply(130, 4, 12), view_reply(5, 0, 7)]}),
        &[VIEWS],
    );
    assert_eq!(
        actual,
        expected(
            json!([
                true, null, null, {"views": [90], "forwards": [3], "thread": [thread(11, &[42], Some(comments), 88, 57)]},
                {"comments": comments, "read": message(comments, CLOUD, 57), "max": message(comments, CLOUD, 88)},
                null, {"comments": comments, "read": message(comments, CLOUD, 64), "max": message(comments, CLOUD, 88)},
                null, {"comments": comments, "read": null, "max": message(comments, CLOUD, 96)}, null, null, null,
                {"views": [130], "forwards": [4], "thread": [thread(12, &[42], Some(comments), 88, 57)]},
                null, {"views": [], "forwards": [], "thread": [thread(7, &[42], Some(comments), 88, 49)]},
            ]),
            json!({(VIEWS): requests})
        )
    );
}

#[test]
fn reaction_updates_handle_three_envelopes_without_rewriting_identical_rows() {
    let id = cloud(7);
    let refresh = |peer| json!({"op": "refreshReactions", "peer": peer, "ids": [id]});
    let mut actions = vec![seed(&[fixture(
        41,
        CLOUD,
        7,
        &[json!({"kind": "views", "count": 30})],
    )])];
    let observed = row(&id, &["version", "reactions", "views"], Value::Null);
    for _ in 0..5 {
        actions.extend([refresh(41), observed.clone()]);
    }
    actions.push(refresh(999));
    let update = vector(&[reaction_update(4)]);
    let peers = [vector(&[]), vector(&[])].concat();
    let combined = [
        words(&[0x725b04c3]),
        update.clone(),
        peers.clone(),
        words(&[20, 3, 4]),
    ]
    .concat();
    let regular = [words(&[0x74ae4240]), update, peers, words(&[21, 5])].concat();
    let actual = run(
        &[41],
        actions,
        json!({(REACTIONS): [short_reactions(2, 19), combined, regular, words(&[0xe317af7e]), "OTHER"]}),
        &[REACTIONS],
    );
    let first = actual["trace"][2]["version"].as_u64().unwrap();
    let changed = actual["trace"][4]["version"].as_u64().unwrap();
    assert_ne!(first, changed);
    let mut trace = vec![json!(true)];
    for (count, version) in [
        (2, first),
        (4, changed),
        (4, changed),
        (4, changed),
        (4, changed),
    ] {
        trace.extend([json!(true), json!({"version": version, "views": [30], "reactions": [reaction_state(count, Some(0), false, &[])]})]);
    }
    trace.push(json!(true));
    assert_eq!(
        actual,
        expected(
            json!(trace),
            json!({(REACTIONS): vec![reaction_request(); 5]})
        )
    );
}

#[test]
fn forced_reaction_refresh_bypasses_the_rate_limit_but_keeps_local_rows_off_the_wire() {
    let id = cloud(7);
    let update = |force| json!({"op": "updateReactions", "ids": [id, message(41, LOCAL, 8)], "force": force});
    let actual = run(
        &[41],
        vec![
            seed(&[fixture(41, CLOUD, 7, &[])]),
            update(false),
            row(&id, &["reactions"], json!({"reactions": 2})),
            update(false),
            update(true),
            row(&id, &["reactions"], json!({"reactions": 3})),
        ],
        json!({(REACTIONS): [short_reactions(2, 23), short_reactions(3, 23)]}),
        &[REACTIONS],
    );
    assert_eq!(
        actual,
        expected(
            json!([
                true, null, {"reactions": [reaction_state(2, Some(0), false, &[])]},
                null, null, {"reactions": [reaction_state(3, Some(0), false, &[])]},
            ]),
            json!({(REACTIONS): vec![reaction_request(); 2]})
        )
    );
}

#[test]
fn contact_and_story_refreshes_deduplicate_peers_and_ignore_surplus_rows() {
    let requested = [41, 41, 999, 42, 43];
    let requirements = [
        words(&[0x050a9839]),
        words(&[0xe581e4e9]),
        [words(&[0xb4f67e93]), long(17)].concat(),
        words(&[0xe581e4e9]),
    ];
    let story_results = [
        words(&[0x711d692d, 3, 31]),
        words(&[0x711d692d, 0]),
        words(&[0x711d692d, 2, 45]),
        words(&[0x711d692d, 0]),
    ];
    let actual = run(
        &[41, 42, 43],
        vec![
            json!({"op": "seedFlags", "peers": [41, 43], "flags": 10}),
            json!({"op": "seedStories", "peer": 42, "max": 12, "live": true}),
            json!({"op": "refreshContacts", "peers": requested}),
            json!({"op": "refreshStories", "peers": requested}),
            json!({"op": "contacts", "peers": [41, 42, 43, 999], "waitPeer": 42}),
            json!({"op": "stories", "peers": [41, 42, 43, 999], "waitPeer": 43}),
        ],
        json!({(CONTACTS): [vector(&requirements)], (STORIES): [vector(&story_results)]}),
        &[CONTACTS, STORIES],
    );
    let contacts = [words(&[0xd89a83a3]), vector(&[41, 42, 43].map(input_user))].concat();
    let stories = [words(&[0x78499170]), vector(&[41, 42, 43].map(input))].concat();
    assert_eq!(
        actual,
        expected(
            json!([
                true, true, null, null,
                [{"flags": 2, "paid": null}, {"flags": 8, "paid": null}, {"flags": 2, "paid": {"value": 17, "nanos": 0}}, null],
                [{"total": 1, "unseen": 1, "close": false, "live": true}, null, {"total": 1, "unseen": 1, "close": false, "live": false}, null],
            ]),
            json!({(CONTACTS): [contacts], (STORIES): [stories]})
        )
    );
}

#[test]
fn marking_seen_clears_reaction_and_poll_markers_and_only_queues_existing_messages() {
    let id = cloud(7);
    let mut unread = fixture(
        41,
        CLOUD,
        7,
        &[json!({
            "kind": "reactions", "canView": true, "isTags": false, "reactions": [{"builtin": "👍", "count": 1}],
            "recent": [{"builtin": "👍", "peer": 42, "large": true, "unseen": true, "my": false, "timestamp": 20}],
        })],
    );
    unread["media"] = json!([{"kind": "poll", "namespace": 15, "id": 50, "public": true, "multiple": false,
                             "text": "Vote", "total": 3, "unseen": true, "canView": false, "closed": true, "hash": 0}]);
    let targets = [id.clone(), cloud(8), cloud(9)];
    let mark = action("markSeen", &targets);
    let actual = run(
        &[41, 42],
        vec![
            seed(&[unread, fixture(41, CLOUD, 8, &[])]),
            row(&id, &["reactions", "poll"], Value::Null),
            mark.clone(),
            mark,
            row(&id, &["reactions", "poll"], json!({"unseen": false})),
            action("pending", &targets),
        ],
        json!({}),
        &[],
    );
    assert_eq!(
        actual,
        expected(
            json!([
                true, {"reactions": [reaction_state(1, None, true, &[json!({"peer": 42, "unseen": true})])], "poll": {"total": 3, "unseen": true}},
                null, null, {"reactions": [reaction_state(1, None, false, &[json!({"peer": 42, "unseen": false})])], "poll": {"total": 3, "unseen": false}},
                [true, true, false],
            ]),
            json!({})
        )
    );
}

#[test]
fn unsupported_media_requests_follow_namespaces_and_replace_the_stored_row() {
    let id = cloud(7);
    let mut original = fixture(41, CLOUD, 7, &[]);
    original["media"] = json!([{"kind": "unsupported"}]);
    let record = [
        words(&[0xf901a47e, 0, 0, 7, 0x59511722]),
        long(41),
        words(&[100007]),
        tl("replacement"),
    ]
    .concat();
    let record_vectors = [vector(&[]), vector(&[]), vector(&[])].concat();
    let standard_response = [
        words(&[0x1d73e7ea]),
        vector(&[record]),
        record_vectors.clone(),
    ]
    .concat();
    let scheduled_response = [words(&[0x5f206716, 0, 0]), vector(&[]), record_vectors].concat();
    let mut actions = vec![
        seed(&[original]),
        row(&id, &["text", "mediaCount"], Value::Null),
    ];
    for (target, thread) in [
        (message(41, SCHEDULED, 8), None),
        (message(41, QUICK, 9), Some(19)),
        (id.clone(), None),
    ] {
        let update =
            json!({"op": "unsupported", "targets": [{"message": target, "thread": thread}]});
        actions.extend([update.clone(), update]);
    }
    let counts = json!({(STANDARD): 1, (SCHEDULED_MESSAGES): 1, (QUICK_MESSAGES): 1});
    actions.extend([
        row(&id, &["text", "mediaCount"], json!({"text": "replacement"})),
        wait_requests(&id, counts.clone()),
    ]);
    let actual = run(
        &[41],
        actions,
        json!({(STANDARD): [standard_response], (SCHEDULED_MESSAGES): [scheduled_response],
        (QUICK_MESSAGES): [words(&[0x74535f21, 0])]}),
        &[STANDARD, SCHEDULED_MESSAGES, QUICK_MESSAGES],
    );
    let standard = [words(&[0x63c66506]), vector(&[words(&[0xa676a322, 7])])].concat();
    let scheduled = [words(&[0xbdbb0464]), input(41), ids(&[8])].concat();
    let quick = [words(&[0x94a495c3, 1, 19]), ids(&[9]), long(0)].concat();
    assert_eq!(
        actual,
        expected(
            json!([
                true, {"text": "original", "mediaCount": 1}, null, null, null, null, null, null,
                {"text": "replacement", "mediaCount": 0}, counts,
            ]),
            json!({(STANDARD): [standard], (SCHEDULED_MESSAGES): [scheduled], (QUICK_MESSAGES): [quick]})
        )
    );
}

#[test]
fn live_location_and_extended_media_have_independent_duplicate_suppression() {
    let id = cloud(7);
    let live = action("live", std::slice::from_ref(&id));
    let extended = action("extended", std::slice::from_ref(&id));
    let counts = json!({(CONTENTS): 1, (EXTENDED): 1});
    let actual = run(
        &[41],
        vec![
            live.clone(),
            extended.clone(),
            live,
            extended,
            wait_requests(&id, counts.clone()),
        ],
        json!({(CONTENTS): [words(&[0x84d19185, 8, 1])], (EXTENDED): ["MESSAGE_ID_INVALID"]}),
        &[CONTENTS, EXTENDED],
    );
    let live_request = [words(&[0x36a73f77]), ids(&[7])].concat();
    let extended_request = [words(&[0x84f80814]), input(41), ids(&[7])].concat();
    assert_eq!(
        actual,
        expected(
            json!([null, null, null, null, counts]),
            json!({(CONTENTS): [live_request], (EXTENDED): [extended_request]})
        )
    );
}

#[test]
fn namespace_views_separate_scheduled_welcome_and_shortcut_messages() {
    let peer = 1000;
    let mut quick = fixture(peer, QUICK, 4, &[]);
    quick["thread"] = json!(17);
    let fields = ["earlierHole", "laterHole", "loading"];
    let actual = run(
        &[41, 42, 43, peer],
        vec![
            seed(&[
                fixture(peer, CLOUD, 1, &[]),
                fixture(peer, SCHEDULED, 2, &[]),
                fixture(peer, WELCOME, 3, &[]),
                quick,
                fixture(
                    peer,
                    QUICK_LOCAL,
                    5,
                    &[json!({"kind": "shortcut", "text": "first"})],
                ),
                fixture(
                    peer,
                    QUICK_LOCAL,
                    6,
                    &[json!({"kind": "shortcut", "text": "other"})],
                ),
            ]),
            json!({"op": "scheduledView", "peer": peer}),
            json!({"op": "welcomeView", "peer": peer}),
            json!({"op": "quickView", "shortcutId": 17}),
            json!({"op": "pendingQuickView", "shortcut": "first", "flags": fields}),
            json!({"op": "pendingQuickView", "shortcut": "missing", "flags": fields}),
        ],
        json!({}),
        &[],
    );
    assert_eq!(
        actual,
        expected(
            json!([
                true, {"ids": [message(peer, SCHEDULED, 2)]}, {"ids": [message(peer, WELCOME, 3)]}, {"ids": [message(peer, QUICK, 4)]},
                {"ids": [message(peer, QUICK_LOCAL, 5)], "earlierHole": false, "laterHole": false, "loading": false},
                {"ids": [], "earlierHole": false, "laterHole": false, "loading": false},
            ]),
            json!({})
        )
    );
}

#[test]
fn history_anchors_respect_ignored_ids_and_the_peer_view_resolves_the_stored_user() {
    let ids = [7, 8, 9].map(cloud);
    let anchor = |value| {
        json!({"op": "anchorView", "peer": 41, "count": 20, "trackHoles": false,
                               "clipHoles": false, "flags": ["loading"], "anchor": value})
    };
    let anchored = json!({"ids": ids, "loading": false});
    let actual = run(
        &[41],
        vec![
            seed(&[7, 8, 9].map(|id| fixture(41, CLOUD, id, &[]))),
            json!({"op": "closeHistory", "peer": 41, "namespace": CLOUD, "lo": 1, "hi": i32::MAX - 1}),
            json!({"op": "peerView", "peer": 41}),
            json!({"op": "interestView", "peer": 41, "count": 20, "trackHoles": false}),
            json!({"op": "idView", "peer": 41, "count": 20, "trackHoles": false, "ignoreRelated": true, "ignore": [ids[0]], "message": ids[1]}),
            anchor(json!("lower")),
            anchor(json!("upper")),
            anchor(json!({"message": ids[1], "timestamp": 100008})),
            json!({"op": "unseen", "peer": 41}),
        ],
        json!({}),
        &[],
    );
    assert_eq!(
        actual,
        expected(
            json!([
                true, true, {"peer": 41, "firstName": "Fixture 41"}, {"ids": ids}, {"ids": [ids[1], ids[2]]},
                anchored, anchored, anchored, {"mentions": 0, "reactions": 0, "votes": 0},
            ]),
            json!({})
        )
    );
}

#[test]
fn call_groups_split_at_video_and_missed_boundaries() {
    let records = [(1, true, false), (2, true, false), (3, false, false), (4, false, true)].map(|(id, missed, video)| {
        let mut row = fixture(41, CLOUD, id, &[]);
        row["global"] = json!(if missed { 3 } else { 1 });
        row["media"] = json!([{"kind": "call", "id": id, "reason": if missed { Some(0) } else { None },
                               "duration": if missed { None } else { Some(30) }, "video": video}]);
        row
    });
    let mut actual = run(
        &[41],
        vec![
            json!({"op": "callSeed", "tags": 3, "rows": records}),
            json!({"op": "calls", "missed": false, "count": 20}),
            json!({"op": "calls", "missed": true, "count": 20}),
        ],
        json!({}),
        &[],
    );
    let groups = |trace: &Value| {
        let mut groups: Vec<Vec<i64>> = trace
            .as_array()
            .unwrap()
            .iter()
            .map(|entry| {
                let mut messages: Vec<_> = entry["messages"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .map(|id| id.as_i64().unwrap())
                    .collect();
                assert_eq!(entry["last"].as_i64(), messages.last().copied());
                messages.sort_unstable();
                messages
            })
            .collect();
        groups.sort();
        groups
    };
    let all = groups(&actual["trace"][1]);
    let missed = groups(&actual["trace"][2]);
    actual["trace"][1] = json!(all);
    actual["trace"][2] = json!(missed);
    assert_eq!(
        actual,
        expected(json!([true, [[1, 2], [3], [4]], [[1, 2]]]), json!({}))
    );
}

#[test]
fn hidden_filters_remain_hidden_until_the_last_owner_disposes() {
    let actual = run(
        &[],
        vec![
            json!({"op": "hidden"}),
            json!({"op": "addHidden", "owner": "left", "filters": [3, 5]}),
            json!({"op": "addHidden", "owner": "right", "filters": [5, 7]}),
            json!({"op": "hidden"}),
            json!({"op": "disposeHidden", "owner": "left"}),
            json!({"op": "hidden", "absent": [3]}),
            json!({"op": "disposeHidden", "owner": "right"}),
            json!({"op": "hidden", "absent": [5, 7]}),
        ],
        json!({}),
        &[],
    );
    assert_eq!(
        actual,
        expected(
            json!([[], null, null, [3, 5, 7], null, [5, 7], null, []]),
            json!({})
        )
    );
}
