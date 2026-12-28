use serde_json::{json, Value};

fn w(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn run(mut input: Value) -> Vec<Value> {
    super::require_linked_backend();
    let mut actions = vec![json!(["reset"]), json!(["idle"])];
    actions.extend(input["actions"].as_array().unwrap().clone());
    input["actions"] = Value::Array(actions);
    input["replies"]["updates.getDifference"] = json!([ok(w(&[0x5d75a138, T, 10]))]);
    input["seed"] = json!([
        ["state", [100, 5, T, 10]],
        ["user", ALICE],
        ["user", BOB],
        ["megagroup", CHANNEL, {"pts": 50}]
    ]);
    crate::common::batch("linked-core_exec_outbox", &[input])[0]
        .as_array()
        .unwrap()
        .clone()
}
fn ok(bytes: Vec<u8>) -> Value {
    json!({ "ok": bytes })
}
fn refused() -> Value {
    json!({ "error": [400, "METHOD_INVALID"] })
}
fn failed() -> Value {
    json!({ "error": [500, "INTERNAL"] })
}
fn long(v: i64) -> [u32; 2] {
    [v as u32, (v >> 32) as u32]
}
fn text(s: &str) -> Vec<u8> {
    let mut r = vec![s.len() as u8];
    r.extend_from_slice(s.as_bytes());
    r.resize((r.len() + 3) & !3, 0);
    r
}
fn join(parts: &[Vec<u8>]) -> Vec<u8> {
    parts.concat()
}
fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    join(&[w(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
fn ints(ids: &[u32]) -> Vec<u8> {
    let items: Vec<_> = ids.iter().map(|id| w(&[*id])).collect();
    vector(&items)
}
const T: u32 = 1700000000;
const ALICE: [i64; 2] = [0, 500];
const BOB: [i64; 2] = [0, 501];
const CHANNEL: [i64; 2] = [2, 300];
const ZERO: [i64; 2] = [0, 0];

fn input_user(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    let [c, d] = long(1000 + id);
    w(&[0xdde8a54c, a, b, c, d])
}
fn input_channel_peer(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0x27bcbbfc, a, b, 1, 0])
}
fn affected(pts: u32, count: u32) -> Vec<u8> {
    w(&[0x84d19185, pts, count])
}
fn yes() -> Vec<u8> {
    w(&[0x997275b5])
}
fn hashed(method: u32) -> Vec<u8> {
    w(&[method, 0, 0])
}
fn requests(pairs: &[(&str, Vec<Vec<u8>>)]) -> Value {
    let mut result = serde_json::Map::new();
    for (method, payloads) in pairs {
        result.insert(method.to_string(), json!(payloads));
    }
    Value::Object(result)
}
fn started_by_the_account(kind: &str) -> bool {
    matches!(kind, "viewed" | "peerStories" | "remove" | "drafts")
}
fn one_refused_request(kind: &str, arguments: Value, log: [i64; 2], method: &str) -> Vec<Value> {
    let mut queue = vec![json!("queue"), json!(kind)];
    queue.extend(arguments.as_array().unwrap().clone());
    let mut replies = serde_json::Map::new();
    replies.insert(method.to_string(), json!([refused()]));
    let mut actions = vec![Value::Array(queue)];
    if !started_by_the_account(kind) {
        actions.push(json!(["log", kind, log]));
        actions.push(json!(["loop", kind]));
    }
    actions.push(json!(["wait", method, 1]));
    actions.push(json!(["waitLog", kind, log, 0]));
    actions.push(json!(["requests", [method]]));
    run(json!({"replies": replies, "actions": actions}))
}
fn assert_pull_refused(kind: &str, method: &str, payload: Vec<u8>) {
    let result = run(json!({
        "replies": {method: [refused(), refused()]},
        "actions": [
            ["queue", kind],
            ["log", kind, ZERO],
            ["loop", kind],
            ["wait", method, 1],
            ["waitLog", kind, ZERO, 0],
            ["requests", [method]]
        ]
    }));
    assert_eq!(
        Value::Array(result),
        json!([
            [0, 1],
            requests(&[(method, vec![payload.clone(), payload])])
        ])
    );
}
fn assert_refused(kind: &str, arguments: Value, log: [i64; 2], method: &str, payload: Vec<u8>) {
    let result = one_refused_request(kind, arguments, log, method);
    let sent = requests(&[(method, vec![payload])]);
    let expected = if started_by_the_account(kind) {
        json!([sent])
    } else {
        json!([[0], sent])
    };
    assert_eq!(Value::Array(result), expected);
}

#[test]
fn refused_pinned_chat_operations_are_removed() {
    assert_refused(
        "pinned",
        json!([]),
        ZERO,
        "messages.getPinnedDialogs",
        w(&[0xd6b94df2, 0]),
    );
    assert_refused(
        "pinnedSaved",
        json!([]),
        ZERO,
        "messages.getPinnedSavedDialogs",
        w(&[0xd63d94e0]),
    );
}

#[test]
fn refused_installed_pack_syncs_are_removed() {
    assert_refused(
        "stickers",
        json!([]),
        ZERO,
        "messages.getAllStickers",
        hashed(0xb8a0a1a8),
    );
    assert_refused(
        "masks",
        json!([]),
        ZERO,
        "messages.getMaskStickers",
        hashed(0x640f82b8),
    );
    assert_refused(
        "emoji",
        json!([]),
        ZERO,
        "messages.getEmojiStickers",
        hashed(0xfbfca18f),
    );
}

#[test]
fn refused_saved_media_syncs_are_removed() {
    assert_pull_refused(
        "savedStickers",
        "messages.getFavedStickers",
        hashed(0x04f1aaa9),
    );
    assert_pull_refused("savedGifs", "messages.getSavedGifs", hashed(0x5cf09635));
    assert_pull_refused(
        "recent",
        "messages.getRecentStickers",
        w(&[0x9da9403b, 0, 0, 0]),
    );
}

#[test]
fn refused_story_and_language_operations_are_removed() {
    assert_refused(
        "viewed",
        json!([ALICE, 7]),
        ALICE,
        "stories.readStories",
        join(&[w(&[0xa556dac8]), input_user(500), w(&[7])]),
    );
    assert_refused(
        "peerStories",
        json!([ALICE]),
        ALICE,
        "stories.getPeerStories",
        join(&[w(&[0x2c4ada50]), input_user(500)]),
    );
    assert_refused(
        "localization",
        json!([]),
        ZERO,
        "langpack.getDifference",
        join(&[w(&[0xcd984aa5]), text(""), text("en"), w(&[0])]),
    );
    assert_refused(
        "emojiKeywords",
        json!(["en"]),
        [1, 513998906],
        "messages.getEmojiKeywords",
        join(&[w(&[0x35a0e062]), text("en")]),
    );
}

#[test]
fn a_refused_folder_list_pull_is_removed() {
    assert_refused(
        "filters",
        json!([]),
        ZERO,
        "messages.getDialogFilters",
        w(&[0xefd48c89]),
    );
}

#[test]
fn queued_featured_packs_are_marked_seen_in_one_request() {
    let result = run(json!({
        "replies": {"messages.readFeaturedStickers": [ok(yes())]},
        "actions": [
            ["queue", "featured", [11]],
            ["queue", "featured", [11]],
            ["log", "featured", ZERO],
            ["loop", "featured"],
            ["waitLog", "featured", ZERO, 0],
            ["requests", ["messages.readFeaturedStickers"]]
        ]
    }));
    let request = join(&[w(&[0x5b118126, 0x1cb5c415, 1]), w(&[11, 0])]);
    assert_eq!(
        Value::Array(result),
        json!([
            [1],
            requests(&[("messages.readFeaturedStickers", vec![request])])
        ])
    );
}

#[test]
fn consumed_contents_of_a_chat_are_merged_and_the_answer_moves_pts() {
    let result = run(json!({
        "replies": {
            "messages.readMessageContents": [ok(affected(101, 1)), ok(affected(101, 0)), ok(affected(101, 0))],
            "channels.readMessageContents": [ok(yes())]
        },
        "actions": [
            ["queue", "consume", ALICE, [3]],
            ["queue", "consume", ALICE, [4]],
            ["queue", "consume", ALICE, [3]],
            ["loop", "consume"],
            ["wait", "messages.readMessageContents", 1],
            ["waitLog", "consume", ALICE, 0],
            ["waitState", 101],
            ["queue", "consume", CHANNEL, [8]],
            ["waitLog", "consume", CHANNEL, 0],
            ["requests", ["messages.readMessageContents", "channels.readMessageContents"]]
        ]
    }));
    let first = join(&[w(&[0x36a73f77]), ints(&[3])]);
    let rest = join(&[w(&[0x36a73f77]), ints(&[4, 3])]);
    let channel = join(&[w(&[0xeab5dc38, 0xf35aec28, 300, 0, 1, 0]), ints(&[8])]);
    assert_eq!(
        Value::Array(result),
        json!([requests(&[
            ("messages.readMessageContents", vec![first, rest]),
            ("channels.readMessageContents", vec![channel])
        ])])
    );
}

#[test]
fn a_transient_removal_is_sent_again_and_later_entries_of_the_chat_follow_in_order() {
    let result = run(json!({
        "replies": {"messages.deleteMessages": [failed(), ok(affected(100, 0)), ok(affected(100, 0))]},
        "actions": [
            ["queue", "remove", ALICE, [3]],
            ["queue", "remove", ALICE, [4]],
            ["wait", "messages.deleteMessages", 3],
            ["waitLog", "remove", ALICE, 0],
            ["requests", ["messages.deleteMessages"]]
        ]
    }));
    let first = join(&[w(&[0xe58e95d2, 1]), ints(&[3])]);
    let second = join(&[w(&[0xe58e95d2, 1]), ints(&[4])]);
    assert_eq!(
        Value::Array(result),
        json!([requests(&[(
            "messages.deleteMessages",
            vec![first.clone(), first, second]
        )])])
    );
}

#[test]
fn chats_moved_to_a_folder_are_sent_together() {
    let result = run(json!({
        "replies": {"folders.editPeerFolders": [refused()]},
        "actions": [
            ["queue", "grouped", ALICE, 1],
            ["queue", "grouped", CHANNEL, 1],
            ["log", "grouped", ZERO],
            ["loop", "grouped"],
            ["waitLog", "grouped", ZERO, 0],
            ["requests", ["folders.editPeerFolders"]]
        ]
    }));
    let request = join(&[
        w(&[0x6847d0ab]),
        vector(&[
            join(&[w(&[0xfbd2c296]), input_user(500), w(&[1])]),
            join(&[w(&[0xfbd2c296]), input_channel_peer(300), w(&[1])]),
        ]),
    ]);
    assert_eq!(
        Value::Array(result),
        json!([
            [0, 1],
            requests(&[("folders.editPeerFolders", vec![request])])
        ])
    );
}

#[test]
fn an_empty_draft_of_each_thread_is_saved_in_its_own_slot() {
    let result = run(json!({
        "replies": {"messages.saveDraft": [ok(yes()), refused()]},
        "actions": [
            ["queue", "drafts", ALICE, null],
            ["wait", "messages.saveDraft", 1],
            ["waitLog", "drafts", ALICE, 0],
            ["queue", "drafts", CHANNEL, 7],
            ["waitLog", "drafts", CHANNEL, 0],
            ["requests", ["messages.saveDraft"]]
        ]
    }));
    let user = join(&[w(&[0xad0fa15c, 0]), input_user(500), text("")]);
    let topic = join(&[w(&[0xad0fa15c, 1]), input_channel_peer(300), text("")]);
    assert_eq!(
        Value::Array(result),
        json!([requests(&[("messages.saveDraft", vec![user, topic])])])
    );
}

#[test]
fn a_newer_viewed_story_replaces_the_one_in_flight() {
    let result = run(json!({
        "replies": {"stories.readStories": [
            {"ok": vector(&[]), "gate": "old"},
            ok(vector(&[]))
        ]},
        "actions": [
            ["queue", "viewed", ALICE, 7],
            ["wait", "stories.readStories", 1],
            ["queue", "viewed", ALICE, 9],
            ["release", "old"],
            ["wait", "stories.readStories", 2],
            ["waitLog", "viewed", ALICE, 0],
            ["requests", ["stories.readStories"]]
        ]
    }));
    let old = join(&[w(&[0xa556dac8]), input_user(500), w(&[7])]);
    let new = join(&[w(&[0xa556dac8]), input_user(500), w(&[9])]);
    assert_eq!(
        Value::Array(result),
        json!([requests(&[("stories.readStories", vec![old, new])])])
    );
}

#[test]
fn app_log_events_of_the_context_go_in_one_batch_on_a_flush() {
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs();
    let (first, second) = ((now - 20) as f64, (now - 10) as f64);
    let result = run(json!({
        "replies": {"help.saveAppLog": [ok(yes())]},
        "actions": [
            ["loop", "appLog"],
            ["queue", "appLog", first, "outside"],
            ["queue", "appLogContext"],
            ["queue", "appLog", 1.5, "stale"],
            ["queue", "appLog", first, "first"],
            ["queue", "appLog", second, "second"],
            ["queue", "appLogSync"],
            ["waitLog", "appLog", ZERO, 0],
            ["requests", ["help.saveAppLog"]]
        ]
    }));
    let event = |time: f64, name: &str| {
        let bits = time.to_bits();
        join(&[
            w(&[0x1d1b1245, bits as u32, (bits >> 32) as u32]),
            text(name),
            w(&[0, 0, 0x99c1d49d]),
            vector(&[join(&[
                w(&[0xc0de1bd9]),
                text("k"),
                w(&[0xb71e767a]),
                text("v"),
            ])]),
        ])
    };
    let mut events = vec![event(first, "first"), event(second, "second")];
    if super::reference_platform() == "ios" {
        events.insert(0, event(first, "outside"));
    }
    let request = join(&[w(&[0x6f02f748]), vector(&events)]);
    assert_eq!(
        Value::Array(result),
        json!([requests(&[("help.saveAppLog", vec![request])])])
    );
}
