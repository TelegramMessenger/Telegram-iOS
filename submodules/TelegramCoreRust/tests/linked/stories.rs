use crate::common::batch;
use serde_json::{json, Value};

const CAN_SEND: &str = "stories.canSendStory";
const GET: &str = "stories.getStoriesByID";
const EDIT: &str = "stories.editStory";
const PIN: &str = "stories.togglePinned";
const PIN_TOP: &str = "stories.togglePinnedToTop";
const DELETE: &str = "stories.deleteStories";
const VIEWS: &str = "stories.getStoriesViews";
const READ_REFRESH: &str = "stories.getAllReadPeerStories";
const INCREMENT: &str = "stories.incrementStoryViews";
const HIDE: &str = "stories.togglePeerStoriesHidden";
const EXPORT: &str = "stories.exportStoryLink";
const REACT: &str = "stories.sendReaction";
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;
const SELF_PEER: u32 = 0x7da07ec9;

type Case = (&'static str, Value, Value);

fn check(cases: Vec<Case>) {
    super::require_linked_backend();
    let inputs: Vec<_> = cases.iter().map(|(_, input, _)| input.clone()).collect();
    for ((name, _, expected), observed) in cases.into_iter().zip(batch("linked-stories", &inputs)) {
        assert_eq!(observed, expected, "{name}");
    }
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|word| word.to_le_bytes()).collect()
}

fn wire_text(text: &str) -> Vec<u8> {
    assert!(text.len() < 254);
    let mut bytes = vec![u8::try_from(text.len()).unwrap()];
    bytes.extend_from_slice(text.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, u32::try_from(items.len()).unwrap()]);
    bytes.extend(items.iter().flatten().copied());
    bytes
}

fn id_vector(ids: &[u32]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, u32::try_from(ids.len()).unwrap()]);
    bytes.extend(words(ids));
    bytes
}

fn tagged_id(tag: u32, id: i64) -> Vec<u8> {
    let mut bytes = words(&[tag]);
    bytes.extend(id.to_le_bytes());
    bytes
}

fn user(tag: u32, id: i64) -> Vec<u8> {
    let mut bytes = tagged_id(tag, id);
    bytes.extend((id + 1000).to_le_bytes());
    bytes
}

fn request(tag: u32, ids: &[u32]) -> Vec<u8> {
    [words(&[tag]), user(0xdde8a54c, 7), id_vector(ids)].concat()
}

fn updates(records: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x74ae4240]),
        vector(records),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ]
    .concat()
}

fn page(items: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x63c3dd0a, 0, u32::try_from(items.len()).unwrap()]),
        vector(items),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn wire_views() -> Vec<u8> {
    let reaction = [
        words(&[0xa3d1cb80, 1, 2, 0x1b2286b8]),
        wire_text("❤"),
        words(&[5]),
    ]
    .concat();
    let recent = vector(&[8_i64.to_le_bytes().to_vec(), 9_i64.to_le_bytes().to_vec()]);
    [
        words(&[0x1f68f201, 31, 23, 6]),
        vector(&[reaction]),
        words(&[8]),
        recent,
    ]
    .concat()
}

fn wire_story(id: u32, minimal: bool) -> Vec<u8> {
    let media = [words(&[0x56e0d474, 0xb2a2f663, 0]), vec![0; 24]].concat();
    if minimal {
        return [
            words(&[0x53a1f8f1, 513, id, 8000, 2100000000]),
            wire_text("new"),
            media,
        ]
        .concat();
    }
    let except = [
        words(&[0xe4621141]),
        vector(&[9_i64.to_le_bytes().to_vec()]),
    ]
    .concat();
    [
        words(&[0x53a1f8f1, 0xf8c0f, id, 7000]),
        tagged_id(0x59511722, 8),
        words(&[0xb826e150, 10]),
        wire_text("Ada"),
        words(&[2100000000]),
        wire_text("Hi"),
        vector(&[words(&[0xbd610bc9, 0, 2])]),
        media,
        vector(&[except, words(&[0xfffe1bac])]),
        wire_views(),
        words(&[0x1b2286b8]),
        wire_text("❤"),
        id_vector(&[3, 6]),
    ]
    .concat()
}

fn account(users: &[i64], replies: Value, methods: &[&str], actions: Vec<Value>) -> Value {
    json!({"users": users, "replies": replies, "methods": methods, "actions": actions})
}

fn op(name: &str) -> Value {
    json!({"op": name})
}

fn fixture(id: u32) -> Value {
    json!({"id": id, "timestamp": 7100, "expiration": 2100000000, "text": "saved", "media": "unsupported",
           "flags": ["closeFriends", "forwardingDisabled", "my"], "folders": [3]})
}

fn seed(peer: Value, ids: &[u32]) -> Value {
    let items: Vec<_> = ids.iter().copied().map(fixture).collect();
    json!({"op": "seed", "peer": peer, "items": items})
}

fn inspect(peer: Value, ids: &[u32], fields: &[&str]) -> Value {
    json!({"op": "inspect", "peer": peer, "ids": ids, "fields": fields})
}

fn stored(fields: Value) -> Value {
    json!({"kind": "item", "fields": fields})
}

fn both(fields: Value) -> Value {
    json!([stored(fields.clone()), stored(fields)])
}

fn privacy(base: u32, peers: &[i64]) -> Value {
    json!({"base": base, "addPeers": peers})
}

fn views(
    seen: u32,
    reacted: u32,
    forward: u32,
    peers: &[i64],
    reactions: Value,
    has_list: bool,
) -> Value {
    json!({"seenCount": seen, "reactedCount": reacted, "forwardCount": forward,
           "seenPeerIds": peers, "reactions": reactions, "hasList": has_list})
}

#[test]
fn availability_maps_server_limits_and_skips_unsupported_targets() {
    let own = json!({"op": "availability", "target": "self"});
    let mut actions = vec![
        json!({"op": "availability", "target": "bot", "peer": 7, "language": null}),
        json!({"op": "availability", "target": "peer", "peer": 9}),
        json!({"op": "availability", "target": "peer", "peer": 7}),
    ];
    actions.extend(vec![own; 6]);
    let mut requests = vec![[words(&[0x30eb63f0]), user(0xdde8a54c, 7)].concat()];
    requests.extend(vec![words(&[0x30eb63f0, SELF_PEER]); 6]);
    check(vec![(
        "unsupported targets do not consume the next reply",
        account(
            &[7],
            json!({(CAN_SEND): [words(&[0xc387c04e, 14]), "STORY_SEND_FLOOD_WEEKLY_15",
                 "STORY_SEND_FLOOD_MONTHLY_12", "PREMIUM_ACCOUNT_REQUIRED", "STORIES_TOO_MUCH", "BOOSTS_REQUIRED_3", "INVALID"]}),
            &[CAN_SEND],
            actions,
        ),
        json!({"trace": [["unknownLimit"], ["unknownLimit"], ["available", 14], ["weeklyLimit"], ["monthlyLimit"],
                          ["premiumRequired"], ["expiringLimit"], ["channelBoostRequired"], ["unknownLimit"]], "requests": {(CAN_SEND): requests}}),
    )]);
}

#[test]
fn single_fetch_maps_metadata_and_only_stores_decodable_rows() {
    let fields = [
        "id",
        "timestamp",
        "expiration",
        "text",
        "entities",
        "edited",
        "forwardingDisabled",
        "my",
        "pinned",
        "author",
        "folders",
        "forward",
        "reaction",
        "privacy",
        "views",
    ];
    let fetch = |peer, id| json!({"op": "fetch", "peer": peer, "id": id, "fields": fields});
    let skipped = words(&[0xffadc913, 768, 12, 7000, 2100000000]);
    let reactions = json!([{"v": "❤", "c": 5, "cord": 2}]);
    let item = json!({
        "id": 11, "timestamp": 7000, "expiration": 2100000000, "text": "Hi", "entities": [{"start": 0, "end": 2, "_rawValue": 6}],
        "edited": true, "forwardingDisabled": true, "my": true, "pinned": false, "author": 8, "folders": [3, 6],
        "forward": {"discriminator": 1, "authorName": "Ada", "isModified": true}, "reaction": {"v": "❤"},
        "privacy": privacy(1, &[9]), "views": views(23, 8, 6, &[8], reactions.clone(), true)
    });
    let mut cached = item.clone();
    cached["views"] = views(23, 8, 6, &[8, 9], reactions, true);
    let requests = [11, 12, 13, 14].map(|id| request(0x5774ca74, &[id]));
    check(vec![(
        "resolved viewer metadata differs from the complete stored peer list",
        account(
            &[7, 8],
            json!({(GET): [page(&[wire_story(11, false)]), page(&[skipped]), page(&[words(&[0x51e6ee4f, 13])]), "INVALID"]}),
            &[GET],
            vec![
                fetch(99, 11),
                fetch(7, 11),
                fetch(7, 12),
                fetch(7, 13),
                fetch(7, 14),
                inspect(json!(7), &[11, 12, 13, 14], &fields),
            ],
        ),
        json!({"trace": [null, item, null, null, null, [
            [stored(cached), null], [{"kind": "placeholder", "id": 12, "timestamp": 7000, "expiration": 2100000000, "closeFriends": true, "live": true}, null],
            [null, null], [null, null]
        ]], "requests": {(GET): requests}}),
    )]);
}

#[test]
fn batch_fetch_preserves_requested_order_and_rejects_ambiguous_rows() {
    let rows = [
        wire_story(5, false),
        wire_story(6, false),
        wire_story(6, false),
        words(&[0x51e6ee4f, 7]),
        words(&[0xffadc913, 0, 8, 7000, 2100000000]),
        wire_story(9, false),
        wire_story(10, false),
    ];
    let fetch = |ids: &[i32]| json!({"op": "fetchMany", "user": 7, "hash": 1007, "ids": ids});
    check(vec![(
        "duplicates, expired placeholders, deleted and unsolicited rows do not leak into the result",
        account(&[7], json!({(GET): [page(&rows), "INVALID"]}), &[GET], vec![
            fetch(&[-1, 0]), fetch(&[9, 0, 9, 5, -1, 6, 7, 8, 11]), fetch(&[9]),
        ]),
        json!({"trace": [[], [9, 5], []], "requests": {(GET): [request(0x5774ca74, &[9, 5, 6, 7, 8, 11]), request(0x5774ca74, &[9])]}}),
    )]);
}

#[test]
fn refresh_merges_minimal_rows_and_tombstones_deleted_and_missing_stories() {
    let rows = [
        wire_story(11, true),
        wire_story(12, false),
        wire_story(12, false),
        words(&[0x51e6ee4f, 13]),
        words(&[0xffadc913, 0, 15, 7000, 2100000000]),
    ];
    let refresh =
        |ids: &[i32], skip| json!({"op": "refresh", "peer": 7, "ids": ids, "skipDeleted": skip});
    let fields = ["id", "timestamp", "text", "my"];
    let tombstone = json!({"kind": "tombstone"});
    let preserved = |id| both(json!({"id": id, "timestamp": 7100, "text": "saved", "my": true}));
    check(vec![(
        "refresh preserves existing duplicates and skips already-deleted ids",
        account(
            &[7],
            json!({(GET): [page(&rows), "INVALID"]}),
            &[GET],
            vec![
                seed(json!(7), &[11, 12, 13, 14, 15]),
                refresh(&[0, -1], false),
                refresh(&[11, 12, 13, 14, 15, 11, 0], false),
                refresh(&[13, 14], true),
                refresh(&[11], false),
                inspect(json!(7), &[11, 12, 13, 14, 15], &fields),
                json!({"op": "list", "peer": 7}),
            ],
        ),
        json!({"trace": [true, true, true, true, true, [
            both(json!({"id": 11, "timestamp": 8000, "text": "new", "my": true})), preserved(12),
            [tombstone, null], [tombstone, null], preserved(15)
        ], [11, 12, 15]], "requests": {(GET): [request(0x5774ca74, &[11, 12, 13, 14, 15]), request(0x5774ca74, &[11])]}}),
    )]);
}

#[test]
fn privacy_deduplicates_wire_users_and_commits_the_requested_choice_to_both_copies() {
    let edit =
        |base, peers: &[i64]| json!({"op": "privacy", "id": 11, "privacy": privacy(base, peers)});
    let snapshot = inspect(
        json!("self"),
        &[11],
        &[
            "privacy",
            "text",
            "closeFriends",
            "forwardingDisabled",
            "folders",
        ],
    );
    let copies = |choice: Value| {
        both(
            json!({"privacy": choice, "text": "saved", "closeFriends": true, "forwardingDisabled": true, "folders": [3]}),
        )
    };
    let allow = [words(&[0x131cc67f]), vector(&[user(0xf21158c6, 7)])].concat();
    let deny = [words(&[0x90110467]), vector(&[user(0xf21158c6, 7)])].concat();
    let only_self = [words(&[0x131cc67f]), vector(&[words(&[0xf7c1b13f])])].concat();
    let rules = [
        vec![deny.clone(), words(&[0x184b35ce])],
        vec![deny, words(&[0x0d09e07b])],
        vec![allow.clone(), words(&[0x2f453e49])],
        vec![allow],
        vec![only_self],
    ];
    let requests =
        rules.map(|items| [words(&[0x2c63a72b, 4, SELF_PEER, 11]), vector(&items)].concat());
    check(vec![(
        "missing peers and server errors preserve existing privacy while unchanged edits still write it",
        account(&[7], json!({(EDIT): ["INVALID", "STORY_NOT_MODIFIED", updates(&[]), updates(&[]), updates(&[])]}), &[EDIT], vec![
            seed(json!("self"), &[11]), edit(0, &[99]), edit(0, &[7]), snapshot.clone(),
            edit(1, &[7, 7]), snapshot.clone(), edit(2, &[7]), snapshot.clone(), edit(3, &[7]), edit(3, &[]), snapshot,
        ]),
        json!({"trace": [true, false, false, [copies(Value::Null)],
                          true, [copies(privacy(1, &[7, 7]))], true, [copies(privacy(2, &[7]))], true, true, [copies(privacy(3, &[]))]],
               "requests": {(EDIT): requests}}),
    )]);
}

#[test]
fn caption_edits_keep_rpc_flags_and_distinguish_unchanged_from_invalid() {
    let caption = |peer, exceptions: &[i64]| {
        json!({"op": "caption", "peer": peer, "id": 11, "includeAreas": true, "text": "Hi",
        "entities": [{"start": 0, "end": 2, "_rawValue": 6}], "privacy": privacy(0, exceptions)})
    };
    let wire = [
        words(&[0x2c63a72b, 14]),
        user(0xdde8a54c, 7),
        words(&[11]),
        vector(&[]),
        wire_text("Hi"),
        vector(&[words(&[0xbd610bc9, 0, 2])]),
        vector(&[words(&[0x184b35ce])]),
    ]
    .concat();
    let update = [
        words(&[0x75b3b798]),
        tagged_id(0x59511722, 7),
        wire_story(11, false),
    ]
    .concat();
    check(vec![(
        "unresolvable peers never produce a request",
        account(
            &[7],
            json!({(EDIT): [updates(&[update]), "STORY_NOT_MODIFIED", "INVALID"]}),
            &[EDIT],
            vec![
                caption(99, &[]),
                caption(7, &[99]),
                caption(7, &[]),
                caption(7, &[]),
                caption(7, &[]),
            ],
        ),
        json!({"trace": [{"completed": null}, {"completed": null}, {"completed": 11}, {"completed": 11}, {"completed": null}],
               "requests": {(EDIT): vec![wire; 3]}}),
    )]);
}

#[test]
fn pinning_sorts_keys_and_top_order_keeps_only_the_first_occurrence() {
    let items = json!([{"key": 12, "story": fixture(12)}, {"key": 11, "story": fixture(11)}]);
    let pin = |peer, pinned, items: Value| json!({"op": "pin", "peer": peer, "pinned": pinned, "items": items});
    let snapshot = inspect(
        json!(7),
        &[11, 12],
        &["id", "pinned", "closeFriends", "forwardingDisabled", "text"],
    );
    let copies = |pinned| {
        [11, 12].map(|id| both(json!({"id": id, "pinned": pinned, "closeFriends": true, "forwardingDisabled": true, "text": "saved"})))
    };
    let top = json!({"op": "pinTop", "peer": 7, "ids": [12, 11, 12]});
    let prefix = request(0x9a75a1ef, &[11, 12]);
    let pin_requests = [TRUE, TRUE, FALSE].map(|flag| [prefix.clone(), words(&[flag])].concat());
    let top_requests = vec![request(0x0b297e9b, &[12, 11]); 3];
    check(vec![(
        "invalid id mappings and unavailable peers do not alter either cache",
        account(
            &[7],
            json!({(PIN): ["INVALID", id_vector(&[11, 12]), id_vector(&[11, 12])], (PIN_TOP): ["INVALID", words(&[FALSE]), words(&[TRUE])]}),
            &[PIN, PIN_TOP],
            vec![
                seed(json!(7), &[11, 12]),
                pin(7, true, json!([])),
                pin(7, true, json!([{"key": 11, "story": fixture(12)}])),
                pin(99, true, items.clone()),
                pin(7, true, items.clone()),
                snapshot.clone(),
                pin(7, true, items.clone()),
                snapshot.clone(),
                pin(7, false, items),
                snapshot,
                top.clone(),
                top.clone(),
                top,
            ],
        ),
        json!({"trace": [true, true, false, false, false, copies(false), true, copies(true), true, copies(false), false, false, true],
               "requests": {(PIN): pin_requests, (PIN_TOP): top_requests}}),
    )]);
}

#[test]
fn deletion_keeps_unrelated_rows_and_writes_tombstones_only_after_acknowledgement() {
    let remove = |peer, ids: &[u32]| json!({"op": "delete", "peer": peer, "ids": ids});
    let snapshot = inspect(json!(7), &[11, 12, 13], &["id", "text"]);
    let tombstone = json!({"kind": "tombstone"});
    let untouched = |id| both(json!({"id": id, "text": "saved"}));
    check(vec![(
        "request deduplicates ids in first-occurrence order and failure preserves the list",
        account(
            &[7],
            json!({(DELETE): ["INVALID", id_vector(&[13, 11])]}),
            &[DELETE],
            vec![
                seed(json!(7), &[11, 12, 13]),
                remove(7, &[]),
                remove(99, &[11]),
                remove(7, &[13, 11, 13]),
                snapshot.clone(),
                remove(7, &[13, 11, 13]),
                snapshot,
                json!({"op": "list", "peer": 7}),
            ],
        ),
        json!({"trace": [true, true, false, false, [untouched(11), untouched(12), untouched(13)], true,
                          [[tombstone, null], untouched(12), [tombstone, null]], [12]],
               "requests": {(DELETE): vec![request(0xae59db5f, &[13, 11]); 2]}}),
    )]);
}

#[test]
fn story_view_counts_require_matching_cardinality_and_follow_request_order() {
    let response =
        |records: Vec<Vec<u8>>| [words(&[0xde9eed1d]), vector(&records), vector(&[])].concat();
    let fetch = |peer| json!({"op": "views", "peer": peer, "ids": [12, 11]});
    check(vec![(
        "partial rows are discarded before ids are associated with counts",
        account(
            &[7],
            json!({(VIEWS): ["INVALID", response(vec![wire_views()]), response(vec![wire_views(), words(&[0x1f68f201, 0, 4])])]}),
            &[VIEWS],
            vec![fetch(99), fetch(7), fetch(7), fetch(7)],
        ),
        json!({"trace": [{}, {}, {}, {
            "12": views(23, 8, 6, &[8, 9], json!([{"v": "❤", "c": 5, "cord": 2}]), true),
            "11": views(4, 0, 0, &[], json!([]), false)
        }], "requests": {(VIEWS): vec![request(0x28e16cc8, &[12, 11]); 3]}}),
    )]);
}

#[test]
fn read_boundaries_never_regress_and_pinned_views_are_independent() {
    let read_update = |id| [words(&[0xf74e932b]), tagged_id(0x59511722, 7), words(&[id])].concat();
    let boundary = json!({"op": "boundary", "peer": 7});
    let seen = |id, pinned| json!({"op": "seen", "peer": 7, "id": id, "pinned": pinned});
    let mut actions = Vec::new();
    for _ in 0..4 {
        actions.extend([op("seenRefresh"), boundary.clone()]);
    }
    for (id, pinned) in [(30, true), (30, true), (28, false), (22, false)] {
        actions.extend([seen(id, pinned), boundary.clone()]);
    }
    check(vec![(
        "remote and local lower ids leave the monotonic Postbox boundary intact",
        account(
            &[7],
            json!({(READ_REFRESH): [updates(&[read_update(20)]), updates(&[read_update(17)]), updates(&[read_update(23)]), "INVALID"],
                            (INCREMENT): ["INVALID", words(&[TRUE])]}),
            &[READ_REFRESH, INCREMENT],
            actions,
        ),
        json!({"trace": [true, 20, true, 20, true, 23, true, 23, true, 23, true, 23, true, 28, true, 28],
               "requests": {(READ_REFRESH): vec![words(&[0x9b5ae7f9]); 4], (INCREMENT): vec![request(0xb2028afb, &[30]); 2]}}),
    )]);
}

#[test]
fn hidden_flags_persist_on_rpc_error_and_link_export_recovers() {
    let hidden = |peer, hidden| json!({"op": "hide", "peer": peer, "hidden": hidden});
    let export = |peer| json!({"op": "link", "peer": peer, "id": 11});
    let state = json!({"op": "hidden", "peer": 7});
    let link = "https://t.me/fixture/s/11";
    let link_reply = [words(&[0x3fc9053b]), wire_text(link)].concat();
    let request_export = [words(&[0x7b8def20]), user(0xdde8a54c, 7), words(&[11])].concat();
    let requests_hidden = [TRUE, FALSE]
        .map(|flag| [words(&[0xbd0415c4]), user(0xdde8a54c, 7), words(&[flag])].concat());
    check(vec![(
        "failed hide keeps its local write while failed export returns nil",
        account(
            &[7],
            json!({(HIDE): ["INVALID", words(&[TRUE])], (EXPORT): ["INVALID", link_reply]}),
            &[HIDE, EXPORT],
            vec![
                state.clone(),
                hidden(99, true),
                hidden(7, true),
                state.clone(),
                hidden(7, false),
                state,
                export(99),
                export(7),
                export(7),
            ],
        ),
        json!({"trace": [null, true, true, true, true, false, null, null, link], "requests": {(HIDE): requests_hidden, (EXPORT): vec![request_export; 2]}}),
    )]);
}

#[test]
fn unchanged_reactions_commit_and_local_stars_update_each_persisted_copy() {
    let react = |value: Value| json!({"op": "reaction", "peer": 7, "id": 11, "reaction": value});
    let stars = |count: i64| json!({"op": "stars", "peer": 7, "id": 11, "count": count});
    let snapshot = inspect(json!(7), &[11], &["reaction", "views", "text"]);
    let observed =
        |reaction: Value| both(json!({"reaction": reaction, "views": null, "text": "saved"}));
    let starred = |count| {
        stored(
            json!({"reaction": {"star": 0}, "views": views(0, 1, 0, &[], json!([{"star": 0, "c": count, "cord": 0}]), false), "text": "saved"}),
        )
    };
    let prefix = [words(&[0x7fd736b2, 0]), user(0xdde8a54c, 7), words(&[11])].concat();
    let requests = [
        [prefix.clone(), words(&[0x1b2286b8]), wire_text("❤")].concat(),
        [prefix, words(&[0x79f5d419])].concat(),
    ];
    check(vec![(
        "unchanged reactions persist and direct stars leave the scripted transport untouched",
        account(
            &[7],
            json!({(REACT): ["STORY_NOT_MODIFIED", "STORY_NOT_MODIFIED"]}),
            &[REACT, GET],
            vec![
                seed(json!(7), &[11]),
                react(json!({"star": 0})),
                snapshot.clone(),
                react(json!({"v": "❤"})),
                snapshot.clone(),
                react(Value::Null),
                snapshot.clone(),
                stars(0),
                stars(-1),
                stars(i64::MAX),
                snapshot.clone(),
                stars(3),
                snapshot.clone(),
                stars(4),
                snapshot,
            ],
        ),
        json!({"trace": [true, true, [observed(Value::Null)], true, [observed(json!({"v": "❤"}))], true, [observed(Value::Null)],
                          true, true, true, [observed(Value::Null)], true, [[starred(6), starred(3)]], true, [[starred(11), starred(7)]]],
               "requests": {(REACT): requests, (GET): []}}),
    )]);
}

#[test]
fn availability_preserves_signed_counts_and_matches_case_sensitive_error_prefixes() {
    let replies = json!([
        words(&[0xc387c04e, 0]),
        words(&[0xc387c04e, u32::MAX]),
        "STORY_SEND_FLOOD_WEEKLY",
        "STORY_SEND_FLOOD_WEEKLY_",
        "STORY_SEND_FLOOD_MONTHLY_later",
        "story_send_flood_monthly_1",
        "PREMIUM_ACCOUNT_REQUIRED_EXTRA",
        "STORIES_TOO_MUCH_MORE",
        "BOOSTS_REQUIRED",
        "XBOOSTS_REQUIRED"
    ]);
    let actions = vec![json!({"op":"availability","target":"self"}); 10];
    let requests = vec![words(&[0x30eb63f0, SELF_PEER]); 10];
    check(vec![(
        "the suffix is opaque and only the weekly and monthly prefixes require a trailing underscore",
        account(&[], json!({(CAN_SEND):replies}), &[CAN_SEND], actions),
        json!({"trace":[["available",0],["available",-1],["unknownLimit"],["weeklyLimit"],
            ["monthlyLimit"],["unknownLimit"],["premiumRequired"],["expiringLimit"],
            ["channelBoostRequired"],["unknownLimit"]],"requests":{(CAN_SEND):requests}})
    )]);
}
