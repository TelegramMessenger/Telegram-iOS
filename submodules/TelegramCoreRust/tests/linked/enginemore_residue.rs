use serde_json::{json, Value};

type Bytes = Vec<u8>;

const DAY: i64 = 86400;
const NEVER: i64 = 2147483647;
const USER: i64 = 55;
const HASH: i64 = 1055;
const CACHED_HASH: i64 = 222893;
const LIST: &str = "payments.getStarGiftCollections";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn int(n: i32) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut out = vec![s.len() as u8];
    out.extend_from_slice(s.as_bytes());
    out.resize(out.len().next_multiple_of(4), 0);
    out
}
fn collection(id: i32, title: &str, hash: i64) -> Bytes {
    [
        words(&[0x9d6b13b0, 0]),
        int(id),
        text(title),
        int(0),
        long(hash),
    ]
    .concat()
}
fn listing() -> Bytes {
    [
        words(&[0x8a2932f3, 0x1cb5c415, 2]),
        collection(1, "one", 11),
        collection(2, "two", 22),
    ]
    .concat()
}
fn input_peer() -> Bytes {
    [words(&[0xdde8a54c]), long(USER), long(HASH)].concat()
}
fn yes() -> Bytes {
    words(&[0x997275b5])
}
fn held(bytes: Bytes) -> Value {
    json!({"held":bytes})
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    let results = crate::common::batch("linked-enginemore_residue", inputs);
    assert_eq!(results.len(), inputs.len());
    results
}

#[test]
fn a_rich_quote_is_dropped_when_a_node_inside_the_selection_has_no_text() {
    let quote =
        |nodes: Value, end: u32| json!({"op":"quote","nodes":nodes,"start":[0,0],"end":[end,2]});
    let results = run(&[
        quote(json!(["ab", "cd"]), 1),
        quote(json!(["ab", "", "cd"]), 2),
    ]);
    assert_eq!(results, vec![json!("ab\ncd"), Value::Null]);
}

#[test]
fn a_stories_timeout_of_forever_keeps_old_stories_while_other_media_expire() {
    let results = run(&[json!({"op":"evict","privateChats":DAY,"stories":NEVER,"age":400 * DAY})]);
    assert_eq!(results, vec![json!([["story"], ["story"]])]);
}

#[test]
fn blocking_requests_that_outlive_their_context_complete_and_update_the_cache() {
    let case = |subject: &str, method: &str| {
        let mut replies = serde_json::Map::new();
        replies.insert(method.to_string(), json!([held(yes())]));
        json!({"op":"released","subject":subject,"replies":replies})
    };
    let results = run(&[
        case("block", "contacts.block"),
        case("unblock", "contacts.unblock"),
    ]);
    let listed = [words(&[0x9a868f80, 0]), int(0), int(200)].concat();
    let blocked = [words(&[0x74cf44fe, 0]), input_peer()].concat();
    let unblocked = [words(&[0xb550d328, 0]), input_peer()].concat();
    assert_eq!(
        results,
        vec![
            json!({"outcome":"completed","cached":true,
                "requests":{"contacts.block":[blocked],"contacts.getBlocked":[listed.clone()]}}),
            json!({"outcome":"completed","cached":false,
                "requests":{"contacts.unblock":[unblocked],"contacts.getBlocked":[listed]}}),
        ]
    );
}

#[test]
fn gift_collection_changes_that_outlive_their_context_report_success_but_leave_the_cache() {
    let case = |subject: &str, method: &str, reply: Bytes| {
        let mut replies = serde_json::Map::new();
        replies.insert(LIST.to_string(), json!([listing()]));
        replies.insert(method.to_string(), json!([held(reply)]));
        json!({"op":"released","subject":subject,"replies":replies})
    };
    let results = run(&[
        case(
            "create",
            "payments.createStarGiftCollection",
            collection(3, "made", 33),
        ),
        case(
            "rename",
            "payments.updateStarGiftCollection",
            collection(1, "new", 33),
        ),
        case("reorder", "payments.reorderStarGiftCollections", yes()),
        case("delete", "payments.deleteStarGiftCollection", yes()),
    ]);
    let first = [words(&[0x981b91dd]), input_peer(), long(0)].concat();
    let second = [words(&[0x981b91dd]), input_peer(), long(CACHED_HASH)].concat();
    let lists = json!([first, second]);
    let cached = json!([[1, "one"], [2, "two"]]);
    let expected = |outcome: &str, method: &str, request: Bytes| {
        let mut requests = serde_json::Map::new();
        requests.insert(LIST.to_string(), lists.clone());
        requests.insert(method.to_string(), json!([request]));
        json!({"before":cached,"outcome":outcome,"after":cached,"requests":requests})
    };
    assert_eq!(
        results,
        vec![
            expected(
                "made completed",
                "payments.createStarGiftCollection",
                [
                    words(&[0x1f4a0e87]),
                    input_peer(),
                    text("made"),
                    words(&[0x1cb5c415, 0]),
                ]
                .concat(),
            ),
            expected(
                "new completed",
                "payments.updateStarGiftCollection",
                [words(&[0x4fddbee7, 1]), input_peer(), int(1), text("new"),].concat(),
            ),
            expected(
                "true completed",
                "payments.reorderStarGiftCollections",
                [
                    words(&[0xc32af4cc]),
                    input_peer(),
                    words(&[0x1cb5c415, 2]),
                    int(2),
                    int(1),
                ]
                .concat(),
            ),
            expected(
                "true completed",
                "payments.deleteStarGiftCollection",
                [words(&[0xad5648e8]), input_peer(), int(1)].concat(),
            ),
        ]
    );
}
