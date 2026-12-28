use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;

const EPHEMERAL: i32 = 8;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn hex(value: &[u8]) -> String {
    value.iter().map(|x| format!("{x:02x}")).collect()
}

fn peer_user(id: i64) -> Bytes {
    [words(&[0x59511722]), long(id)].concat()
}

fn user(id: i64, name: &str) -> Bytes {
    [words(&[0xb1b8cc83, 3, 0]), long(id), long(9), text(name)].concat()
}

fn outgoing(id: u32, peer: i64, date: u32, body: &str) -> Bytes {
    [
        words(&[0xf901a47e, 2 | 1 << 8, 0, id]),
        peer_user(1000),
        peer_user(peer),
        words(&[date]),
        text(body),
    ]
    .concat()
}

fn updates(items: &[Bytes], users: &[Bytes]) -> String {
    hex(&[
        words(&[0x74ae4240]),
        vector(items),
        vector(users),
        vector(&[]),
        words(&[1200, 0]),
    ]
    .concat())
}

fn edit(message: Bytes, pts: u32) -> Bytes {
    [words(&[0xe40370a3]), message, words(&[pts, 1])].concat()
}

fn reactions_update(peer: i64, id: u32) -> Bytes {
    [
        words(&[0x1e297bfa, 0]),
        peer_user(peer),
        words(&[id, 0x0a339f0b, 0]),
        vector(&[]),
    ]
    .concat()
}

fn run(steps: Vec<Value>) -> Value {
    super::require_linked_backend();
    batch("linked-restmore_replay", &[json!({ "steps": steps })])
        .pop()
        .unwrap()
}

#[test]
fn a_reaction_notification_is_made_only_for_someone_elses_new_reaction_on_my_private_message() {
    let like = |count: u32, mine: Value| json!(["👍", count, mine]);
    let heart = json!(["❤", 1, null]);
    let case = |peer: &str, id: i64, incoming: bool, previous: Value, updated: Value| json!({"op":"reaction","peer":peer,"id":id,"incoming":incoming,"previous":previous,"updated":updated});
    let one = json!([like(1, json!(null))]);
    let output = run(vec![
        json!({"op":"users","ids":[10, 12]}),
        case("user", 10, false, json!(null), one.clone()),
        case("user", 12, true, json!(null), one.clone()),
        case("group", 13, false, json!(null), one.clone()),
        case("user", 10, false, one.clone(), json!(null)),
        case("user", 10, false, one.clone(), one.clone()),
        case("user", 10, false, json!([]), json!([like(1, json!(0))])),
        case(
            "user",
            10,
            false,
            json!([like(3, json!(null))]),
            one.clone(),
        ),
        case(
            "user",
            10,
            false,
            json!([like(1, json!(0))]),
            json!([like(2, json!(0))]),
        ),
        case(
            "user",
            10,
            false,
            json!([like(1, json!(0))]),
            json!([like(1, json!(0)), heart]),
        ),
        case(
            "user",
            10,
            false,
            json!([like(1, json!(0))]),
            json!([like(1, json!(0)), ["🔥", 1, 1]]),
        ),
        case("user", 11, false, json!(null), one.clone()),
    ]);
    assert_eq!(
        output,
        json!([
            [10, "👍", 5, true],
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            [10, "❤", 5, true],
            null,
            null,
        ])
    );
}

#[test]
fn an_ephemeral_replacement_is_attached_only_to_an_existing_anchor_in_the_same_chat() {
    let case = |anchor: u32, peer: i64, namespace: &str, ephemeral: bool, partial: bool| json!({"op":"replacement","anchor":anchor,"messagePeer":peer,"messageNamespace":namespace,"ephemeral":ephemeral,"partial":partial});
    let output = run(vec![
        case(2, 10, "ephemeral", true, false),
        case(1, 10, "ephemeral", true, true),
        case(1, 11, "ephemeral", true, false),
        case(1, 10, "cloud", true, false),
        case(1, 10, "ephemeral", false, false),
        case(1, 10, "ephemeral", true, false),
    ]);
    let untouched = json!([false, [[10, 0, 1]]]);
    assert_eq!(
        output,
        json!([
            untouched,
            untouched,
            untouched,
            untouched,
            untouched,
            [true, [[10, 0, 1], [10, EPHEMERAL, 20]]],
        ])
    );
}

#[test]
fn counters_of_a_message_changed_both_with_and_without_pts_in_one_batch_become_unconfirmed() {
    let seeded = |peer: i64, id: u32| {
        vec![
            json!({"op":"peers","users":[hex(&user(peer, "Ann"))],"chats":[]}),
            json!({"op":"include","peers":[format!("u:{peer}")]}),
            json!({"op":"messages","wire":[hex(&outgoing(id, peer, 1100, "out"))]}),
            json!({"op":"seedCounter","id":peer}),
        ]
    };
    let mut steps = vec![
        json!({"op":"state","value":[10, 0, 1000, 0]}),
        json!({"op":"peers","users":[hex(&user(1000, "Me"))],"chats":[]}),
    ];
    steps.extend(seeded(1001, 5));
    steps.extend(seeded(1002, 6));
    steps.push(json!({"op":"push","wire":[updates(&[reactions_update(1002, 6)], &[])]}));
    steps.push(json!({"op":"counters","id":1002}));
    steps.push(json!({"op":"push","wire":[updates(
        &[edit(outgoing(5, 1001, 1100, "edited"), 11), reactions_update(1001, 5)],
        &[],
    )]}));
    steps.push(json!({"op":"counters","id":1001}));
    let output = run(steps);
    let results = &output.as_array().unwrap()[output.as_array().unwrap().len() - 4..];
    assert_eq!(results[1], json!([[2, 2, true, [[1, 3]]]]));
    assert_eq!(results[3], json!([[2, 2, false, [[1, 5]]]]));
}

#[test]
fn a_sent_wallet_transfer_carries_its_transaction_to_the_replay_events() {
    let transaction = [
        words(&[0x952dc143, 1 | 2]),
        text("tx"),
        long(500),
        long(7),
        words(&[900, 0x62cc1bc, 0]),
        text("addr"),
    ]
    .concat();
    let update = [words(&[0xb1434d4a, 2]), text("hash"), transaction].concat();
    let output = run(vec![
        json!({"op":"state","value":[10, 0, 1000, 0]}),
        json!({"op":"push","wire":[updates(&[update], &[])]}),
    ]);
    assert_eq!(
        output[1]["walletTransfers"],
        json!([concat!(
            "sentTransaction(WalletSentTransfer(gasless: false, msgHash: \"hash\"), ",
            "Optional(WalletTransaction(incoming: true, gasless: true, failed: false, keyChange: false, ",
            "id: \"tx\", amount: 500, fee: 7, date: 900, ",
            "peer: WalletTransactionPeer.address(\"addr\", domain: nil), comment: nil, ",
            "commentEncrypted: false, suspectedSpam: false, txHash: nil, nft: nil, ",
            "onchainGiftAction: nil, stakingAction: nil)))"
        )])
    );
}
