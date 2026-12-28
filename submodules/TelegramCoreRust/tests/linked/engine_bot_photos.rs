use serde_json::{json, Value};

type Bytes = Vec<u8>;
const PHOTOS: &str = "photos.getUserPhotos";
const SEARCH: &str = "messages.search";
const BOTS: &str = "bots.getBotRecommendations";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
fn user(id: i64, name: &str) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ])
}
fn photo(id: i64, date: u32) -> Bytes {
    join(&[
        words(&[0xfb197a65, 0]),
        long(id),
        long(id + 500),
        text("ref"),
        words(&[date]),
        vector(&[join(&[
            words(&[0x75c78e60]),
            text("x"),
            words(&[80, 60, 1234]),
        ])]),
        words(&[2]),
    ])
}
fn empty_photo(id: i64) -> Bytes {
    join(&[words(&[0x2331b22d]), long(id)])
}
fn chat_peer(id: i64) -> Bytes {
    join(&[words(&[0x36c6019a]), long(id)])
}
fn service(id: u32, date: u32, action: Bytes) -> Bytes {
    join(&[
        words(&[0x7a800e0a, 0, id]),
        chat_peer(20),
        words(&[date]),
        action,
    ])
}
fn changed_photo(value: Bytes) -> Bytes {
    join(&[words(&[0x7fcb13a8]), value])
}
fn plain_message(id: u32, date: u32) -> Bytes {
    join(&[
        words(&[0xf901a47e, 0, 0, id]),
        chat_peer(20),
        words(&[date]),
        text("hi"),
    ])
}
fn history(header: Bytes, messages: &[Bytes]) -> Bytes {
    join(&[
        header,
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}
fn reply(bytes: Bytes) -> Value {
    json!({"bytes": bytes})
}
fn failure(message: &str) -> Value {
    json!({"error": message})
}
fn u(id: i64) -> Value {
    json!([0, id])
}
fn g(id: i64) -> Value {
    json!([1, id])
}
fn run(replies: Value, actions: Vec<(Value, Value)>, requests: Value) {
    super::require_linked_backend();
    let methods: Vec<_> = requests.as_object().unwrap().keys().collect();
    let (steps, trace): (Vec<_>, Vec<_>) = actions.into_iter().unzip();
    let input = json!({"replies": replies, "actions": steps, "methods": methods});
    assert_eq!(
        crate::common::batch("linked-engine_bot_photos", &[input])[0],
        json!({"trace": trace, "requests": requests})
    );
}

fn entry(id: i64, date: u32, index: u32, total: u32, message: Value) -> Value {
    json!({
        "id": id,
        "date": date,
        "index": index,
        "total": total,
        "message": message,
        "reference": [id, id + 500, [114, 101, 102]],
        "sizes": [[80, 60, format!("telegram-cloud-photo-size-2-{id}-x")]]
    })
}
fn listed(entries: Vec<Value>) -> Value {
    json!([entries, "done"])
}

#[test]
fn user_photos() {
    let seed = json!(["seed", [
        {"id": u(11), "hash": 111},
        {"id": u(12)}
    ]]);
    let full = join(&[
        words(&[0x8dca6aa5]),
        vector(&[photo(1, 100), empty_photo(2), photo(3, 300)]),
        vector(&[]),
    ]);
    let slice = join(&[
        words(&[0x15051f54, 40]),
        vector(&[photo(4, 400)]),
        vector(&[]),
    ]);
    let request = join(&[
        words(&[0x91cd32a8, 0xf21158c6]),
        long(11),
        long(111),
        words(&[0]),
        long(0),
        words(&[100]),
    ]);
    let ask = || json!(["photos", u(11)]);
    run(
        json!({PHOTOS: [reply(full), reply(slice), failure("USER_ID_INVALID")]}),
        vec![
            (seed, json!(true)),
            (
                ask(),
                listed(vec![
                    entry(1, 100, 0, 3, json!(null)),
                    entry(3, 300, 2, 3, json!(null)),
                ]),
            ),
            (ask(), listed(vec![entry(4, 400, 0, 40, json!(null))])),
            (ask(), listed(vec![])),
            (json!(["photos", u(12)]), listed(vec![])),
            (json!(["photos", u(13)]), listed(vec![])),
        ],
        json!({PHOTOS: [request.clone(), request.clone(), request]}),
    );
}

#[test]
fn group_photo_history() {
    let seed = json!(["seed", [{"id": g(20), "name": "G"}]]);
    let messages = [
        service(10, 900, changed_photo(photo(7, 90))),
        service(9, 800, join(&[words(&[0xb5a1ce5a]), text("T")])),
        plain_message(8, 700),
        service(7, 600, words(&[0x95e3fbef])),
        join(&[words(&[0x90a6ca84, 0, 6])]),
        service(5, 500, changed_photo(empty_photo(1))),
        service(4, 400, changed_photo(photo(6, 80))),
    ];
    let single =
        |id: u32, date: u32, image: i64| [service(id, date, changed_photo(photo(image, 1)))];
    let full = history(words(&[0x1d73e7ea]), &messages);
    let slice = history(words(&[0x5f206716, 0, 90]), &single(3, 300, 5));
    let channel = history(words(&[0xc776ba4e, 0, 1, 90]), &single(2, 200, 4));
    let unchanged = words(&[0x74535f21, 5]);
    let request = join(&[
        words(&[0x29ee847a, 0, 0x35a95cb9]),
        long(20),
        text(""),
        words(&[0x3a20ecb8, 0, 0, 0, 0, 1000, 0, 0]),
        long(0),
    ]);
    let at = |id: u32| json!([g(20), 0, id]);
    let ask = || json!(["photos", g(20)]);
    run(
        json!({SEARCH: [
            reply(full),
            reply(slice),
            reply(channel),
            reply(unchanged),
            failure("CHAT_ID_INVALID")
        ]}),
        vec![
            (seed, json!(true)),
            (
                ask(),
                listed(vec![
                    entry(7, 900, 0, 6, at(10)),
                    entry(6, 400, 5, 6, at(4)),
                ]),
            ),
            (ask(), listed(vec![entry(5, 300, 0, 1, at(3))])),
            (ask(), listed(vec![entry(4, 200, 0, 1, at(2))])),
            (ask(), listed(vec![])),
            (ask(), listed(vec![])),
        ],
        json!({SEARCH: [
            request.clone(),
            request.clone(),
            request.clone(),
            request.clone(),
            request
        ]}),
    );
}

#[test]
fn recommended_bots_cache() {
    let seed = json!(["seed", [
        {"id": u(11), "hash": 111, "bot": true},
        {"id": u(12), "hash": 112},
        {"id": u(13), "bot": true}
    ]]);
    let slice = join(&[
        words(&[0x315a4974, 9]),
        vector(&[user(51, "A"), user(52, "B")]),
    ]);
    let none = join(&[words(&[0x62d706b8]), vector(&[])]);
    let full = join(&[words(&[0x62d706b8]), vector(&[user(53, "C")])]);
    let request = join(&[words(&[0xa1b70815, 0xf21158c6]), long(11), long(111)]);
    let ask = |id: i64, force: bool| (json!(["request", u(id), force]), json!(["done"]));
    let bots = |value: Value| (json!(["bots", u(11)]), value);
    let ids = |value: Value| (json!(["botIds", u(11)]), value);
    let pair = || bots(json!([[[u(51), "A"], [u(52), "B"]], 9]));
    run(
        json!({BOTS: [reply(slice), reply(none), reply(full)]}),
        vec![
            (seed, json!(true)),
            bots(json!(null)),
            ids(json!(null)),
            ask(12, false),
            ask(13, false),
            ask(14, false),
            ask(11, false),
            pair(),
            ids(json!([u(51), u(52)])),
            ask(11, false),
            pair(),
            ask(11, true),
            bots(json!(null)),
            ids(json!(null)),
            ask(11, false),
            bots(json!([[[u(53), "C"]], 1])),
            ids(json!([u(53)])),
        ],
        json!({BOTS: [request.clone(), request.clone(), request]}),
    );
}
