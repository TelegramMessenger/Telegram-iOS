use crate::common::batch;
use serde_json::{json, Value};

fn int(value: i32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Vec<u8> {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn tl(id: u32, parts: &[Vec<u8>]) -> Vec<u8> {
    let mut out = id.to_le_bytes().to_vec();
    for part in parts {
        out.extend_from_slice(part);
    }
    out
}

fn list(items: &[Vec<u8>]) -> Vec<u8> {
    let mut parts = vec![int(items.len() as i32)];
    parts.extend_from_slice(items);
    tl(0x1cb5c415, &parts)
}

fn longs(values: &[i64]) -> Vec<u8> {
    list(&values.iter().map(|value| long(*value)).collect::<Vec<_>>())
}

fn hex(bytes: Vec<u8>) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn user(id: i64, name: &str) -> Vec<u8> {
    tl(0xb1b8cc83, &[int(3), int(0), long(id), long(9), text(name)])
}

fn channel(id: i64, title: &str, flags: i32) -> Vec<u8> {
    tl(
        0x7ad15240,
        &[
            int(1 << 13 | flags),
            int(0),
            long(id),
            long(7),
            text(title),
            tl(0x37c1011c, &[]),
            int(100),
        ],
    )
}

fn document(id: i64, attributes: &[Vec<u8>]) -> Vec<u8> {
    tl(
        0x8fd4c4d8,
        &[
            int(0),
            long(id),
            long(3),
            text("r"),
            int(900),
            text("image/webp"),
            long(64),
            int(2),
            list(attributes),
        ],
    )
}

struct Pack {
    id: i64,
    title: &'static str,
    flags: i32,
    count: i32,
    emoticons: Vec<(&'static str, Vec<i64>)>,
    keywords: Vec<(i64, Vec<&'static str>)>,
    documents: Vec<i64>,
}

fn pack(id: i64, title: &'static str, flags: i32) -> Pack {
    Pack {
        id,
        title,
        flags,
        count: 0,
        emoticons: Vec::new(),
        keywords: Vec::new(),
        documents: Vec::new(),
    }
}

fn new_set(value: Pack) -> Vec<u8> {
    let set = tl(
        0x2dd14edc,
        &[
            int(value.flags),
            long(value.id),
            long(5),
            text(value.title),
            text("short"),
            int(value.count),
            int(17),
        ],
    );
    let emoticons = value
        .emoticons
        .iter()
        .map(|(emoticon, ids)| tl(0x12b299d4, &[text(emoticon), longs(ids)]))
        .collect::<Vec<_>>();
    let keywords = value
        .keywords
        .iter()
        .map(|(id, words)| {
            let words = words.iter().map(|word| text(word)).collect::<Vec<_>>();
            tl(0xfcfeb29c, &[long(*id), list(&words)])
        })
        .collect::<Vec<_>>();
    let documents = value
        .documents
        .iter()
        .map(|id| document(*id, &[]))
        .collect::<Vec<_>>();
    tl(
        0x688a30aa,
        &[tl(
            0x6e153f16,
            &[set, list(&emoticons), list(&keywords), list(&documents)],
        )],
    )
}

const MASKS: i32 = 1 << 3;
const EMOJI: i32 = 1 << 7;

fn reorder(flags: i32, order: &[i64]) -> Vec<u8> {
    tl(0x0bb2d201, &[int(flags), longs(order)])
}

fn to_top(flags: i32, id: i64) -> Vec<u8> {
    tl(0x86fccf85, &[int(flags), long(id)])
}

fn push(items: &[Vec<u8>]) -> Value {
    let wire = tl(
        0x74ae4240,
        &[list(items), list(&[]), list(&[]), int(2000), int(0)],
    );
    json!({"op":"push","wire":[hex(wire)]})
}

fn packs() -> Value {
    json!({"op":"observe","queries":[
        {"kind":"packs","namespace":0},
        {"kind":"packs","namespace":1},
        {"kind":"packs","namespace":8},
    ]})
}

fn queued() -> Value {
    json!({"op":"observe","queries":[
        {"kind":"operations","peer":"u:0","tag":8},
        {"kind":"operations","peer":"u:0","tag":9},
        {"kind":"operations","peer":"u:0","tag":22},
    ]})
}

fn run(setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    let mut all_steps = setup;
    all_steps.extend(steps);
    let mut results = batch("linked-sync_replay_finalize", &[json!({"steps":all_steps})]);
    let all = results.remove(0).as_array().unwrap().clone();
    all[skip..].to_vec()
}

fn started() -> Vec<Value> {
    vec![json!({"op":"state","value":[10,0,1000,0]})]
}

#[test]
fn installed_sticker_packs_follow_additions_and_reorders() {
    let results = run(
        started(),
        vec![
            push(&[
                new_set(Pack {
                    count: 3,
                    emoticons: vec![("a", vec![101, 102]), ("b", vec![101])],
                    keywords: vec![(101, vec!["k1", "k2"]), (103, vec!["k3"])],
                    documents: vec![101, 102, 103],
                    ..pack(11, "Alpha", 0)
                }),
                new_set(pack(12, "Beta", 0)),
                new_set(pack(21, "Mask one", MASKS)),
                new_set(pack(22, "Mask two", MASKS)),
                new_set(pack(31, "Emoji one", EMOJI)),
                new_set(pack(32, "Emoji two", EMOJI)),
            ]),
            packs(),
            push(&[new_set(Pack {
                documents: vec![104],
                ..pack(11, "Renamed", 0)
            })]),
            packs(),
            push(&[
                reorder(0, &[12, 11]),
                reorder(1, &[21, 22]),
                reorder(2, &[31, 32]),
            ]),
            packs(),
            push(&[to_top(0, 11), to_top(1, 22), to_top(2, 32), to_top(0, 999)]),
            packs(),
            queued(),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([
                [
                    "12 Beta count=0 []",
                    "11 Alpha count=3 [101:0:a+b+k1+k2 102:1:a 103:2:k3]"
                ],
                ["22 Mask two count=0 []", "21 Mask one count=0 []"],
                ["32 Emoji two count=0 []", "31 Emoji one count=0 []"]
            ]),
            json!({}),
            json!([
                [
                    "11 Alpha count=3 [101:0:a+b+k1+k2 102:1:a 103:2:k3]",
                    "12 Beta count=0 []"
                ],
                ["22 Mask two count=0 []", "21 Mask one count=0 []"],
                ["32 Emoji two count=0 []", "31 Emoji one count=0 []"]
            ]),
            json!({}),
            json!([
                [
                    "12 Beta count=0 []",
                    "11 Alpha count=3 [101:0:a+b+k1+k2 102:1:a 103:2:k3]"
                ],
                ["21 Mask one count=0 []", "22 Mask two count=0 []"],
                ["31 Emoji one count=0 []", "32 Emoji two count=0 []"]
            ]),
            json!({}),
            json!([
                [
                    "11 Alpha count=3 [101:0:a+b+k1+k2 102:1:a 103:2:k3]",
                    "12 Beta count=0 []"
                ],
                ["22 Mask two count=0 []", "21 Mask one count=0 []"],
                ["32 Emoji two count=0 []", "31 Emoji one count=0 []"]
            ]),
            json!([0, 0, 0]),
        ]
    );
}

#[test]
fn sticker_orders_that_disagree_queue_a_sync_instead_of_later_additions() {
    let results = run(
        started(),
        vec![
            push(&[
                reorder(0, &[999]),
                new_set(pack(13, "Skipped", 0)),
                new_set(pack(23, "Kept mask", MASKS)),
            ]),
            packs(),
            queued(),
            push(&[
                reorder(1, &[999]),
                new_set(pack(24, "Skipped mask", MASKS)),
                new_set(pack(14, "Kept", 0)),
            ]),
            packs(),
            queued(),
            push(&[
                reorder(2, &[999]),
                new_set(pack(33, "Skipped emoji", EMOJI)),
                new_set(pack(15, "Kept too", 0)),
            ]),
            packs(),
            queued(),
            push(&[new_set(pack(16, "Dropped", 0)), tl(0x31c24808, &[int(0)])]),
            packs(),
            queued(),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([[], ["23 Kept mask count=0 []"], []]),
            json!([1, 0, 0]),
            json!({}),
            json!([["14 Kept count=0 []"], ["23 Kept mask count=0 []"], []]),
            json!([1, 1, 0]),
            json!({}),
            json!([
                ["15 Kept too count=0 []", "14 Kept count=0 []"],
                ["23 Kept mask count=0 []"],
                []
            ]),
            json!([1, 1, 1]),
            json!({}),
            json!([
                ["15 Kept too count=0 []", "14 Kept count=0 []"],
                ["23 Kept mask count=0 []"],
                []
            ]),
            json!([2, 2, 2]),
        ]
    );
}

fn sticker(id: i64) -> Vec<u8> {
    let set = tl(0x9de7a269, &[long(61), long(5)]);
    let attribute = tl(0x6319d612, &[int(0), text("x"), set]);
    tl(0x52d8ccd9, &[int(1), document(id, &[attribute])])
}

fn sent(id: i32, peer: Vec<u8>, date: i32, media: Option<Vec<u8>>) -> Vec<u8> {
    let mut parts = vec![
        int(1 << 1 | 1 << 8 | (media.is_some() as i32) << 9),
        int(0),
        int(id),
        tl(0x59511722, &[long(1001)]),
        peer,
        int(date),
        text("out"),
    ];
    parts.extend(media);
    tl(0xf901a47e, &parts)
}

#[test]
fn sent_stickers_move_to_the_front_of_recents_oldest_first() {
    let direct = || tl(0x59511722, &[long(1001)]);
    let message = |id: i32, date: i32, file: i64, pts: i32| {
        tl(
            0x1f2b0afd,
            &[
                sent(id, direct(), date, Some(sticker(file))),
                int(pts),
                int(1),
            ],
        )
    };
    let broadcast = tl(
        0x62ba04d9,
        &[
            sent(7, tl(0xa2a5371e, &[long(403)]), 1700, None),
            int(2),
            int(1),
        ],
    );
    let setup = vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":[hex(user(1001, "Ann"))],"chats":[hex(channel(403, "Posts", 1 << 5))]}),
        json!({"op":"include","peers":["u:1001","c:403"]}),
        json!({"op":"channelState","peer":"c:403","pts":1}),
    ];
    let recent = json!({"op":"observe","queries":[
        {"kind":"items","collection":0},
        {"kind":"cached","peer":"c:403"},
    ]});
    let results = run(
        setup,
        vec![
            push(&[
                message(1, 1600, 501, 11),
                message(2, 1500, 502, 12),
                broadcast,
            ]),
            recent.clone(),
            push(&[message(3, 1800, 502, 13)]),
            recent,
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({
                "typing": [
                    "c:403 global u:1001 none",
                    "c:403 thread(1) u:1001 none",
                    "u:1001 global u:1001 none"
                ]
            }),
            json!([
                ["05000000f501000000000000", "05000000f601000000000000"],
                null
            ]),
            json!({"typing": ["u:1001 global u:1001 none"]}),
            json!([
                ["05000000f601000000000000", "05000000f501000000000000"],
                null
            ]),
        ]
    );
}
