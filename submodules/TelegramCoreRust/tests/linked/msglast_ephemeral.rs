use serde_json::{json, Value};

const GROUP: i64 = (1 << 32) | 63;
const FETCH: &str = "ephemeral.getWelcomeMessages";
const SEND: &str = "ephemeral.sendMessage";
const PART: &str = "upload.saveFilePart";
const UPLOAD: &str = "messages.uploadMedia";
const VECTOR: u32 = 0x1cb5c415;
const PEER: [u32; 3] = [0x35a95cb9, 63, 0];
const BOT: [u32; 5] = [0xf21158c6, 42, 0, 1042, 0];
type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    let mut data = vec![u8::try_from(value.len()).unwrap()];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(rows: &[Bytes]) -> Bytes {
    [words(&[VECTOR, rows.len() as u32]), rows.concat()].concat()
}
fn record(id: u32, welcome: bool, has_peer: bool) -> Bytes {
    let mut flags = if welcome { 0x20 } else { 0x1 };
    if has_peer {
        flags |= 0x200;
    }
    let mut data = [words(&[0xfb9b5858, flags, id, 0x59511722]), long(1000)].concat();
    if has_peer {
        data.extend([words(&[0x36c6019a]), long(63)].concat());
    }
    data.extend([long(42), words(&[200]), text("Sent")].concat());
    data
}
fn new_message(row: Bytes) -> Bytes {
    [words(&[0x20bcbba1]), row].concat()
}
fn rename() -> Bytes {
    [
        words(&[0xa7848924]),
        long(41),
        text("New"),
        text("Name"),
        vector(&[]),
    ]
    .concat()
}
fn updates(rows: &[Bytes]) -> Bytes {
    [
        words(&[0x74ae4240]),
        vector(rows),
        vector(&[]),
        vector(&[]),
        words(&[100, 0]),
    ]
    .concat()
}
fn request(flags: u32, receiver: &[u32], rich: Option<i64>, random: i64) -> Bytes {
    let mut data = [
        words(&[0xf3d2c453, flags]),
        words(&PEER),
        words(receiver),
        text("Draft"),
    ]
    .concat();
    if let Some(photo) = rich {
        let block = [
            words(&[0x1759c560, 0]),
            long(photo),
            words(&[0x6f747657, 0x744694e0, 0, 0x744694e0, 0]),
        ]
        .concat();
        let input = [
            words(&[0x3bb3b94a]),
            long(photo),
            long(photo + 1),
            words(&[0x00_08_09_02]),
        ]
        .concat();
        data.extend([words(&[0xe4c449fc, 4]), vector(&[block]), vector(&[input])].concat());
    }
    data.extend(long(random));
    data
}
fn uploaded_photo(photo: i64) -> Bytes {
    [
        words(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(photo),
        long(photo + 1),
        words(&[0x00_08_09_02, 100]),
        vector(&[[words(&[0x75c78e60]), text("x"), words(&[10, 20, 4])].concat()]),
        words(&[2]),
    ]
    .concat()
}
fn row(local: i64, random: i64, state: i32, welcome: bool) -> Value {
    json!({
        "id": [GROUP, if welcome { 10 } else { 7 }, local],
        "marker": {"random": random, "bot": 42, "state": state, "welcome": welcome}
    })
}
fn paged(local: i64, random: i64, photo: i64, stored_locally: bool) -> Value {
    let mut value = row(local, random, 1, false);
    value["page"] = json!({"id": photo, "local": stored_locally});
    value
}
fn insert(rows: Vec<Value>) -> Value {
    json!({"op": "insert", "rows": rows})
}
fn read(namespace: i64, id: i64) -> Value {
    json!({"op": "read", "id": [GROUP, namespace, id]})
}
fn retry(namespace: i64, id: i64) -> Value {
    json!({"op": "retry", "id": [GROUP, namespace, id]})
}
fn run(actions: Vec<Value>, replies: Value, methods: &[&str]) -> Value {
    super::require_linked_backend();
    let input = json!({"group": GROUP, "actions": actions, "replies": replies, "methods": methods});
    crate::common::batch("linked-msglast_ephemeral", &[input]).remove(0)
}

#[test]
fn a_welcome_send_keeps_unrelated_updates_and_adopts_the_server_template() {
    let reply = updates(&[rename(), new_message(record(55, true, true))]);
    let out = run(
        vec![
            insert(vec![row(-1, 77, 1, true)]),
            retry(10, -1),
            read(10, -1),
            read(9, 55),
            json!({"op": "welcomeFlag"}),
        ],
        json!({(SEND): [reply]}),
        &[SEND],
    );
    let server = out["trace"][0].clone();
    assert_eq!(server, json!([GROUP, 9, 55]));
    assert_eq!(
        out["trace"],
        json!([server, null, ["Sent", null, false, false], true])
    );
    assert_eq!(
        out["rpc"],
        json!({(SEND): [request(0x180, &[0xb98886cf], None, 77)]})
    );
}

#[test]
fn a_draft_deleted_while_in_flight_is_still_stored_from_the_server_reply() {
    let reply = updates(&[new_message(record(56, false, true))]);
    let out = run(
        vec![
            insert(vec![row(-2, 78, 1, false)]),
            json!({"op": "retryDeleting", "id": [GROUP, 7, -2], "method": SEND, "reply": reply}),
            read(7, -2),
            read(7, 56),
        ],
        json!({}),
        &[SEND],
    );
    assert_eq!(
        out["trace"],
        json!([[GROUP, 7, 56], null, ["Sent", null, false, false]])
    );
    assert_eq!(
        out["rpc"],
        json!({(SEND): [request(0x100, &BOT, None, 78)]})
    );
}

#[test]
fn a_rich_page_with_cloud_media_is_sent_as_a_rich_message() {
    let out = run(
        vec![
            insert(vec![paged(-3, 79, 500, false)]),
            retry(7, -3),
            read(7, -3),
        ],
        json!({(SEND): ["DENIED"]}),
        &[SEND, UPLOAD, PART],
    );
    assert_eq!(
        out["trace"],
        json!([[GROUP, 7, -3], ["Draft", 1, false, false]])
    );
    assert_eq!(out["counts"], json!({(SEND): 1, (UPLOAD): 0, (PART): 0}));
    assert_eq!(
        out["rpc"][SEND],
        json!([request(0x110, &BOT, Some(500), 79)])
    );
}

#[test]
fn local_page_media_is_uploaded_before_the_rich_message_is_sent() {
    let out = run(
        vec![
            insert(vec![paged(-4, 80, 600, true)]),
            retry(7, -4),
            read(7, -4),
        ],
        json!({(PART): [words(&[0x997275b5])], (UPLOAD): [uploaded_photo(700)], (SEND): ["DENIED"]}),
        &[SEND, UPLOAD, PART],
    );
    assert_eq!(
        out["trace"],
        json!([[GROUP, 7, -4], ["Draft", 1, false, false]])
    );
    assert_eq!(out["counts"], json!({(SEND): 1, (UPLOAD): 1, (PART): 1}));
    assert_eq!(
        out["rpc"][SEND],
        json!([request(0x110, &BOT, Some(700), 80)])
    );
}

#[test]
fn a_refused_media_upload_fails_the_draft_without_sending() {
    let out = run(
        vec![
            insert(vec![paged(-5, 81, 800, true)]),
            retry(7, -5),
            read(7, -5),
        ],
        json!({(PART): [words(&[0x997275b5])], (UPLOAD): ["DENIED"]}),
        &[SEND, UPLOAD, PART],
    );
    assert_eq!(
        out["trace"],
        json!([[GROUP, 7, -5], ["Draft", 1, false, false]])
    );
    assert_eq!(out["counts"], json!({(SEND): 0, (UPLOAD): 1, (PART): 1}));
}

#[test]
fn the_launch_sweep_leaves_rows_without_a_send_marker_alone() {
    let out = run(
        vec![
            insert(vec![
                json!({"id": [GROUP, 7, -6], "page": {"id": 900, "local": false}}),
                row(-7, 82, 0, false),
            ]),
            json!({"op": "indexed", "peers": [GROUP]}),
            json!({"op": "sweep"}),
            read(7, -6),
            read(7, -7),
        ],
        json!({}),
        &[SEND],
    );
    assert_eq!(
        out["trace"],
        json!([
            true,
            ["Draft", null, false, false],
            ["Draft", 1, false, false]
        ])
    );
}

#[test]
fn refreshing_a_private_chat_keeps_its_cached_data_and_skips_peerless_templates() {
    let page = [
        words(&[0x104fc872]),
        long(101),
        vector(&[record(30, true, false)]),
    ]
    .concat();
    let out = run(
        vec![
            json!({"op": "refresh", "peer": 41}),
            json!({"op": "about", "peer": 41}),
        ],
        json!({(FETCH): [page]}),
        &[FETCH],
    );
    assert_eq!(out["trace"], json!([true, "Kept"]));
    let request = [
        words(&[0xdb9ac18d, 0xdde8a54c]),
        long(41),
        long(1041),
        long(0),
    ]
    .concat();
    assert_eq!(out["rpc"], json!({(FETCH): [request]}));
}
