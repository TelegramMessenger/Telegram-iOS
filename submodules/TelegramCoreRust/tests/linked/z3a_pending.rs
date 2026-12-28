use serde_json::{json, Value};

const TEXT: &str = "messages.sendMessage";
const ALBUM: &str = "messages.sendMultiMedia";
const MEDIA: &str = "messages.sendMedia";
const UPLOADED: &str = "messages.uploadMedia";
const FORWARD: &str = "messages.forwardMessages";
const PART: &str = "upload.saveFilePart";
const CREATE: &str = "messages.createForumTopic";

const ME: i64 = 401;
const OTHER: i64 = 402;

type Bytes = Vec<u8>;

fn words(values: &[u32]) -> Bytes {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn string(text: &str) -> Bytes {
    assert!(text.len() < 254);
    let mut result = vec![text.len() as u8];
    result.extend_from_slice(text.as_bytes());
    result.resize(result.len().next_multiple_of(4), 0);
    result
}

fn vector(records: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, records.len() as u32]), records.concat()].concat()
}

fn user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn text_request(text: &str, random: i64) -> Bytes {
    [
        words(&[0xfef48f62, 1 << 7]),
        user(ME),
        string(text),
        long(random),
    ]
    .concat()
}

fn topic_request(text: &str, random: i64) -> Bytes {
    [
        words(&[0xfef48f62, 1 | 1 << 7]),
        user(ME),
        words(&[0x75c1ad70, 1, 700, 700]),
        string(text),
        long(random),
    ]
    .concat()
}

fn forward_request(ids: &[u32], randoms: &[i64]) -> Bytes {
    [
        words(&[0x13704a7c, 0]),
        user(OTHER),
        vector(&ids.iter().map(|id| words(&[*id])).collect::<Vec<_>>()),
        vector(&randoms.iter().map(|id| long(*id)).collect::<Vec<_>>()),
        user(ME),
    ]
    .concat()
}

fn topic_created() -> Bytes {
    let service = [
        words(&[0x7a800e0a, 0x100, 700, 0x59511722]),
        long(1000),
        words(&[0xa2a5371e]),
        long(2003),
        words(&[7200, 0x0d999256, 0]),
        string("m1"),
        words(&[0]),
    ]
    .concat();
    let update = [words(&[0x62ba04d9]), service, words(&[1, 1])].concat();
    [
        words(&[0x74ae4240]),
        vector(&[update]),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ]
    .concat()
}

fn id(message: u32) -> Value {
    json!([ME, 1, message])
}

fn source(message: u32) -> Value {
    json!([OTHER, 0, message])
}

fn message(id_value: Value, random: i64, text: &str) -> Value {
    json!({ "id": id_value, "random": random, "text": text })
}

fn text(number: u32) -> Value {
    message(id(number), 900 + i64::from(number), &format!("m{number}"))
}

fn with(mut row: Value, key: &str, value: Value) -> Value {
    row[key] = value;
    row
}

fn op(name: &str) -> Value {
    json!({ "op": name })
}

fn named(name: &str, value: &str) -> Value {
    json!({ "op": name, "name": value })
}

fn store(rows: Vec<Value>) -> Value {
    json!({ "op": "store", "rows": rows })
}

fn pending(ids: Vec<Value>) -> Value {
    json!({ "op": "pending", "ids": ids })
}

fn rows(ids: Vec<Value>) -> Value {
    json!({ "op": "rows", "ids": ids })
}

fn failed(id_value: Value) -> Value {
    json!({ "op": "waitFailed", "id": id_value })
}

fn count(method: &str) -> Value {
    json!({ "op": "requestCount", "method": method })
}

fn requests(method: &str, count: u32) -> Value {
    json!({ "op": "requests", "method": method, "count": count })
}

fn journal(name: &str, count: u32) -> Value {
    json!({ "op": "journal", "name": name, "count": count })
}

fn status(name: &str, message: Value, hooks: Value) -> Value {
    json!({ "op": "watch", "event": "status", "name": name, "message": message, "on": hooks })
}

fn failures(name: &str) -> Value {
    json!({ "op": "watch", "event": "failures", "name": name, "peer": ME })
}

fn topics(hooks: Value) -> Value {
    json!({ "op": "watch", "event": "topic", "name": "topic", "peer": ME, "on": hooks })
}

fn hook(index: u32, actions: Vec<Value>) -> Value {
    json!({ "index": index, "actions": actions })
}

fn state(message: u32, flags: u32, thread: Value, reply: Value, error: Value) -> Value {
    json!({ "id": message, "flags": flags, "thread": thread, "reply": reply, "error": error })
}

fn untouched(message: u32) -> Value {
    state(message, 0, Value::Null, Value::Null, Value::Null)
}

fn broken(message: u32, error: &str) -> Value {
    state(message, 2, Value::Null, Value::Null, json!(error))
}

fn input(replies: Value, actions: Vec<Value>) -> Value {
    json!({ "users": [ME, OTHER], "replies": replies, "actions": actions })
}

fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<Value>, Vec<Value>) = cases.into_iter().unzip();
    assert_eq!(
        crate::common::batch("linked-z3a_pending", &inputs),
        expected
    );
}

#[test]
fn a_request_depends_only_on_earlier_messages_of_the_same_chat_and_namespace() {
    check(vec![(
        json!({ "kind": "dependencyTags" }),
        json!([true, false, false, false, false, false]),
    )]);
}

#[test]
fn a_message_removed_before_it_is_read_is_never_sent() {
    check(vec![(
        input(
            json!({}),
            vec![
                op("manager"),
                store(vec![text(1)]),
                named("block", "read"),
                pending(vec![id(1)]),
                pending(vec![]),
                op("barrier"),
                named("unblock", "read"),
                rows(vec![id(1)]),
                op("barrier"),
                count(TEXT),
            ],
        ),
        json!([[untouched(1)], 0]),
    )]);
}

#[test]
fn an_album_waits_for_a_member_queued_behind_another_upload() {
    let photo = with(text(1), "photo", json!(501));
    let member = with(with(text(2), "photo", json!(502)), "group", json!(7));
    let caption = with(text(3), "group", json!(7));
    check(vec![(
        input(
            json!({}),
            vec![
                op("manager"),
                store(vec![photo, member, caption]),
                status("caption", id(3), json!([])),
                status("member", id(2), json!([])),
                pending(vec![id(1), id(2), id(3)]),
                json!({ "op": "awaitRequest", "method": PART }),
                journal("caption", 3),
                journal("member", 2),
                op("barrier"),
                count(PART),
                count(ALBUM),
            ],
        ),
        json!([
            [[null, null, null], [false, 0, null], [true, 0, null]],
            [[null, null, null], [false, 0, null]],
            1,
            0
        ]),
    )]);
}

#[test]
fn a_forward_held_behind_a_typing_draft_is_sent_and_failed_when_the_draft_ends() {
    let original = message(source(5), 55, "source");
    let forwarded = with(text(1), "forward", source(5));
    check(vec![(
        input(
            json!({ FORWARD: ["PEER_FLOOD"] }),
            vec![
                json!({ "op": "draft", "peer": ME, "active": true }),
                op("manager"),
                store(vec![original, forwarded]),
                pending(vec![id(1)]),
                rows(vec![id(1)]),
                op("barrier"),
                count(FORWARD),
                json!({ "op": "draft", "peer": ME, "active": false }),
                failed(id(1)),
                rows(vec![id(1)]),
                requests(FORWARD, 1),
            ],
        ),
        json!([
            [untouched(1)],
            0,
            [broken(1, "PEER_FLOOD")],
            [forward_request(&[5], &[901])]
        ]),
    )]);
}

#[test]
fn status_reports_a_send_and_an_upload_until_the_server_answers() {
    let sent = words(&[0x9015e101, 0, 100, 11, 1, 200]);
    let saved = words(&[0x997275b5]);
    let photo = with(text(1), "photo", json!(503));
    check(vec![
        (
            input(
                json!({ TEXT: [sent] }),
                vec![
                    op("manager"),
                    store(vec![text(1)]),
                    status("text", id(1), json!([])),
                    pending(vec![id(1)]),
                    journal("text", 4),
                    rows(vec![id(1)]),
                    requests(TEXT, 1),
                ],
            ),
            json!([
                [
                    [null, null, null],
                    [false, 0, null],
                    [true, 0, null],
                    [true, 1, null]
                ],
                [untouched(1)],
                [text_request("m1", 901)]
            ]),
        ),
        (
            input(
                json!({ PART: [saved], UPLOADED: ["PEER_FLOOD"] }),
                vec![
                    op("manager"),
                    store(vec![photo]),
                    status("photo", id(1), json!([])),
                    pending(vec![id(1)]),
                    failed(id(1)),
                    rows(vec![id(1)]),
                    journal("photo", 4),
                    count(PART),
                    count(UPLOADED),
                    count(MEDIA),
                ],
            ),
            json!([
                [broken(1, "internal")],
                [
                    [null, null, null],
                    [false, 0, null],
                    [true, 0, null],
                    [true, 1, null]
                ],
                1,
                1,
                0
            ]),
        ),
    ]);
}

#[test]
fn an_upload_error_fails_the_message_as_internal() {
    check(vec![(
        input(
            json!({}),
            vec![
                op("manager"),
                failures("failures"),
                store(vec![with(text(1), "dice", json!(true))]),
                pending(vec![id(1)]),
                failed(id(1)),
                rows(vec![id(1)]),
                journal("failures", 1),
                count(MEDIA),
            ],
        ),
        json!([[broken(1, "internal")], ["internal"], 0]),
    )]);
}

#[test]
fn an_album_member_deleted_just_before_the_send_fails_the_rest() {
    let first = with(text(1), "group", json!(7));
    let second = with(text(2), "group", json!(7));
    check(vec![(
        input(
            json!({}),
            vec![
                op("manager"),
                store(vec![first, second]),
                status(
                    "second",
                    id(2),
                    json!([hook(3, vec![json!({ "op": "delete", "ids": [id(1)] })])]),
                ),
                pending(vec![id(1), id(2)]),
                failed(id(2)),
                rows(vec![id(1), id(2)]),
                count(ALBUM),
            ],
        ),
        json!([[null, broken(2, "internal")], 0]),
    )]);
}

#[test]
fn a_forward_batch_with_a_removed_member_is_not_retried_for_a_stale_file_reference() {
    check(vec![(
        input(
            json!({}),
            vec![
                op("manager"),
                failures("failures"),
                store(vec![
                    message(source(5), 55, "a"),
                    message(source(6), 66, "b"),
                    with(text(1), "forward", source(5)),
                    with(text(2), "forward", source(6)),
                ]),
                json!({
                    "op": "onRequest",
                    "method": FORWARD,
                    "error": "FILEREF_INVALID",
                    "actions": [pending(vec![id(1)])]
                }),
                pending(vec![id(1), id(2)]),
                failed(id(1)),
                failed(id(2)),
                rows(vec![id(1), id(2)]),
                journal("failures", 1),
                requests(FORWARD, 1),
            ],
        ),
        json!([
            [broken(1, "FILEREF_INVALID"), broken(2, "FILEREF_INVALID")],
            ["FILEREF_INVALID"],
            [forward_request(&[5, 6], &[901, 902])]
        ]),
    )]);
}

#[test]
fn a_message_removed_between_the_topic_move_and_its_reread_is_not_sent() {
    check(vec![(
        input(
            json!({ CREATE: [topic_created()] }),
            vec![
                op("manager"),
                store(vec![with(text(1), "thread", json!("new"))]),
                topics(json!([
                    hook(
                        1,
                        vec![json!({ "op": "onPostbox", "actions": [named("block", "move")] })]
                    ),
                    hook(2, vec![named("signal", "moved")])
                ])),
                pending(vec![id(1)]),
                named("wait", "moved"),
                pending(vec![]),
                op("barrier"),
                named("unblock", "move"),
                rows(vec![id(1)]),
                op("barrier"),
                journal("topic", 2),
                count(TEXT),
            ],
        ),
        json!([
            [state(1, 0, json!(700), json!(700), Value::Null)],
            [["willMove", true, 700], ["didMove", true, 700]],
            0
        ]),
    )]);
}

#[test]
fn a_message_queued_while_a_topic_is_created_sends_the_moved_one_before_its_reread() {
    let moved = |flags: u32, error: Value| state(1, flags, json!(700), json!(700), error);
    check(vec![(
        input(
            json!({ CREATE: [topic_created()], TEXT: ["PEER_FLOOD", "PEER_FLOOD"] }),
            vec![
                op("manager"),
                store(vec![with(text(1), "thread", json!("new")), text(2)]),
                status(
                    "first",
                    id(1),
                    json!([hook(3, vec![named("block", "send")])]),
                ),
                topics(json!([hook(
                    1,
                    vec![json!({ "op": "onPostbox", "actions": [pending(vec![id(1), id(2)])] })]
                )])),
                pending(vec![id(1)]),
                named("wait", "entered:send"),
                op("barrier"),
                named("unblock", "send"),
                failed(id(1)),
                failed(id(2)),
                rows(vec![id(1), id(2)]),
                journal("topic", 2),
                requests(TEXT, 2),
            ],
        ),
        json!([
            [moved(2, json!("PEER_FLOOD")), broken(2, "PEER_FLOOD")],
            [["willMove", true, 700], ["didMove", true, 700]],
            [text_request("m2", 902), topic_request("m1", 901)]
        ]),
    )]);
}

#[test]
fn a_released_manager_ignores_the_work_that_finishes_later() {
    let secret = json!([{ "secret": 5 }, 1, 1]);
    check(vec![
        (
            input(
                json!({}),
                vec![
                    op("manager"),
                    pending(vec![secret]),
                    op("barrier"),
                    named("block", "delivery"),
                    pending(vec![]),
                    op("release"),
                    named("unblock", "delivery"),
                    op("settle"),
                ],
            ),
            json!(["released"]),
        ),
        (
            input(
                json!({ CREATE: [topic_created()] }),
                vec![
                    op("manager"),
                    store(vec![with(text(1), "thread", json!("new"))]),
                    topics(json!([hook(1, vec![named("block", "move")])])),
                    pending(vec![id(1)]),
                    named("wait", "entered:move"),
                    op("release"),
                    named("unblock", "move"),
                    op("settle"),
                    rows(vec![id(1)]),
                    count(TEXT),
                ],
            ),
            json!([
                "released",
                [state(1, 0, json!(700), json!(700), Value::Null)],
                0
            ]),
        ),
        (
            input(
                json!({}),
                vec![
                    op("manager"),
                    store(vec![with(text(1), "dice", json!(true))]),
                    status(
                        "dice",
                        id(1),
                        json!([hook(3, vec![named("block", "upload")])]),
                    ),
                    pending(vec![id(1)]),
                    named("wait", "entered:upload"),
                    op("release"),
                    named("unblock", "upload"),
                    op("settle"),
                    rows(vec![id(1)]),
                ],
            ),
            json!(["released", [untouched(1)]]),
        ),
        (
            input(
                json!({}),
                vec![
                    op("manager"),
                    store(vec![with(text(1), "postponed", json!(true))]),
                    pending(vec![id(1)]),
                    json!({ "op": "paidAction", "id": id(1) }),
                    op("release"),
                    json!({ "op": "commitPaid", "id": id(1) }),
                    op("settle"),
                    rows(vec![id(1)]),
                    count(TEXT),
                ],
            ),
            json!(["released", [untouched(1)], 0]),
        ),
    ]);
}
