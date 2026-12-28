use serde_json::{json, Value};

type Bytes = Vec<u8>;
const GET: &str = "messages.getSavedReactionTags";
const UPDATE: &str = "messages.updateSavedReactionTag";
const DOCUMENTS: &str = "messages.getCustomEmojiDocuments";
const VECTOR: u32 = 0x1cb5c415;
const SELF: i64 = 1000;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(records: &[Bytes]) -> Bytes {
    let mut data = words(&[VECTOR, records.len() as u32]);
    data.extend(records.iter().flatten().copied());
    data
}
fn emoji(value: &str) -> Bytes {
    [words(&[0x1b2286b8]), text(value)].concat()
}
fn custom(id: i64) -> Bytes {
    [words(&[0x8935fc73]), long(id)].concat()
}
fn tag(reaction: Bytes, title: Option<&str>, count: u32) -> Bytes {
    let mut data = words(&[0xcb6ff828, title.is_some() as u32]);
    data.extend(reaction);
    if let Some(title) = title {
        data.extend(text(title));
    }
    data.extend(words(&[count]));
    data
}
fn tags(records: &[Bytes], hash: i64) -> Bytes {
    [words(&[0x3259950a]), vector(records), long(hash)].concat()
}
fn get(hash: i64) -> Bytes {
    [words(&[0x3637e05b, 0]), long(hash)].concat()
}
fn update(reaction: Bytes, title: Option<&str>) -> Bytes {
    let mut data = words(&[0x60297dec, title.is_some() as u32]);
    data.extend(reaction);
    if let Some(title) = title {
        data.extend(text(title));
    }
    data
}
fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-statemore_tags", &[input]).remove(0)
}

#[test]
fn synchronization_stores_known_reactions_and_sends_the_stored_hash() {
    let answer = tags(
        &[
            tag(emoji("👍"), Some("Good"), 3),
            tag(words(&[0x79f5d419]), Some("Empty"), 9),
            tag(custom(777), None, 2),
            tag(words(&[0x523da4eb]), None, 4),
        ],
        99,
    );
    let out = run(json!({
        "replies": {
            GET: [answer, words(&[0x889b59ef]), "TAGS_UNAVAILABLE"],
            DOCUMENTS: [vector(&[[words(&[0x36f8c871]), long(777)].concat()])]
        },
        "steps": [
            {"op":"key"},
            {"op":"tags"},
            {"op":"start"},
            {"op":"waitHash","hash":99},
            {"op":"tags"},
            {"op":"equality"},
            {"op":"start"},
            {"op":"waitRpc","method":GET,"count":2},
            {"op":"settle"},
            {"op":"tags"},
            {"op":"start"},
            {"op":"waitRpc","method":GET,"count":3},
            {"op":"settle"},
            {"op":"tags"},
            {"op":"count","method":GET}
        ],
        "methods": [GET, DOCUMENTS]
    }));
    let stored = json!([
        99,
        [["e:👍", "Good", 3], ["c:777", null, 2], ["stars", null, 4]]
    ]);
    assert_eq!(
        out["trace"],
        json!([
            [35, 0, 8],
            null,
            true,
            stored,
            [true, false, false, false, false, false],
            true,
            stored,
            true,
            stored,
            3
        ])
    );
    assert_eq!(out["rpc"][GET], json!([get(0), get(99), get(99)]));
    assert_eq!(
        out["rpc"][DOCUMENTS],
        json!(vec![[words(&[0xd9ab0f54]), vector(&[long(777)])].concat()])
    );
}

#[test]
fn synchronization_waits_only_for_the_accounts_own_pending_reactions() {
    let out = run(json!({
        "replies": {GET: [tags(&[], 5)]},
        "steps": [
            {"op":"pendingAction","peer":SELF,"present":true},
            {"op":"pendingAction","peer":22,"present":true},
            {"op":"start"},
            {"op":"settle"},
            {"op":"count","method":GET},
            {"op":"tags"},
            {"op":"pendingAction","peer":SELF,"present":false},
            {"op":"waitHash","hash":5},
            {"op":"tags"},
            {"op":"settle"},
            {"op":"count","method":GET}
        ],
        "methods": [GET]
    }));
    assert_eq!(out["trace"], json!([0, null, true, [5, []], 1]));
    assert_eq!(out["rpc"][GET], json!([get(0)]));
}

#[test]
fn retitling_updates_the_cache_before_the_request_and_clears_its_hash() {
    let out = run(json!({
        "replies": {
            GET: [tags(&[tag(emoji("👍"), Some("Good"), 3), tag(emoji("🔥"), None, 1)], 42)],
            UPDATE: [words(&[0x997275b5]), "TAG_INVALID", words(&[0x997275b5])]
        },
        "steps": [
            {"op":"title","reaction":"stars","title":"Paid"},
            {"op":"tags"},
            {"op":"start"},
            {"op":"waitHash","hash":42},
            {"op":"stop"},
            {"op":"title","reaction":"e:👍","title":"Great"},
            {"op":"tags"},
            {"op":"title","reaction":"c:5","title":null},
            {"op":"tags"}
        ],
        "methods": [UPDATE, GET]
    }));
    assert_eq!(
        out["trace"],
        json!([
            true,
            [0, [["stars", "Paid", 0]]],
            true,
            true,
            [0, [["e:👍", "Great", 3], ["e:🔥", null, 1]]],
            true,
            [
                0,
                [["e:👍", "Great", 3], ["e:🔥", null, 1], ["c:5", null, 0]]
            ]
        ])
    );
    assert_eq!(
        out["rpc"][UPDATE],
        json!([
            update(words(&[0x523da4eb]), Some("Paid")),
            update(emoji("👍"), Some("Great")),
            update(custom(5), None)
        ])
    );
    assert_eq!(out["rpc"][GET], json!([get(0)]));
}
