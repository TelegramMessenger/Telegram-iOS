use serde_json::{json, Value};

const SECRET_MESSAGE: &str = "\
18c118ed84030000000000004d000000f40100006809030000000000006fb043c427a94c7263bc65b12a5eb6\
eeebbbdde452ba9f317a830bb5e0fcf8e5d952784ad5763a95f8def013d8545fa468c0a5c909866e4bbc5bb9\
4ca16de9708307c6d628bcf2378d7c082c7c024334bfeb6f6c6b92323c67f891bc1f0efe270000007e491fc2";
const FILE_CIPHERTEXT: &str = "1b2b335441740672f426d41b3fe426ed31b4b7e061f513a22ce2d790fba2dbd7";

fn run(input: Value) -> Vec<Value> {
    super::require_linked_backend();
    let mut results = crate::common::batch("linked-secret_in_chat", &[input]);
    results.pop().unwrap().as_array().unwrap().clone()
}

fn pattern(count: usize) -> String {
    (0..count)
        .map(|index| format!("{:02x}", (index * 7 + 1) % 256))
        .collect()
}
fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn hex(data: &[u8]) -> String {
    data.iter().map(|x| format!("{x:02x}")).collect()
}

fn keys() -> Value {
    let key: String = (0..256).map(|index| format!("{index:02x}")).collect();
    json!([[777, key, null, 0]])
}
fn sequence() -> Value {
    json!({"role": 0, "kind": "sequence", "layer": 144, "local": 144, "remote": 144,
        "in": 0, "out": 0, "top": null, "keys": keys()})
}
fn dump(parts: &[&str]) -> Value {
    json!({"do": "dump", "parts": parts})
}

#[test]
fn replayed_secret_messages_are_decrypted_and_stored_in_the_same_transaction() {
    let results = run(json!({"chat": sequence(), "steps": [
        {"do": "replay", "messages": [SECRET_MESSAGE]},
        dump(&["state", "encrypted", "incoming", "messages"]),
    ]}));
    assert_eq!(results[0], json!(true));
    assert_eq!(results[1]["encrypted"], json!([]));
    assert_eq!(results[1]["incoming"], json!([]));
    assert_eq!(results[1]["state"]["top"], json!(0));
    assert_eq!(
        results[1]["messages"],
        json!([{"id": [2, 0], "guid": 900, "date": 500, "flags": 4, "text": "hello", "from": 4000}])
    );
}

#[test]
fn a_replayed_outbox_read_starts_the_timer_of_messages_up_to_its_timestamp() {
    let results = run(json!({"chat": sequence(), "steps": [
        {"do": "seed", "messages": [
            {"id": 1, "guid": 31, "date": 100, "timeout": 10},
            {"id": 2, "guid": 32, "date": 150, "timeout": 20},
            {"id": 3, "guid": 33, "date": 151, "timeout": 30},
        ]},
        {"do": "replay", "read": [[150, 2_000_000_000]]},
        dump(&["messages"]),
    ]}));
    assert_eq!(results[0], json!(true));
    let message = |id: i32, guid: i64, date: i32, timeout: i32, begin: Value| {
        json!({"id": [1, id], "guid": guid, "date": date, "flags": 0, "text": "mine", "from": null,
            "attrs": [["autoremove", timeout, begin]]})
    };
    assert_eq!(
        results[1]["messages"],
        json!([
            message(1, 31, 100, 10, json!(2_000_000_000)),
            message(2, 32, 150, 20, json!(2_000_000_000)),
            message(3, 33, 151, 30, json!(null))
        ])
    );
}

#[test]
fn a_secret_file_is_fetched_from_its_encrypted_location_and_cut_to_the_decrypted_size() {
    let results = run(json!({"steps": [{
        "do": "fetch",
        "resource": [1, 2, 32, 20, 2],
        "key": "03*32",
        "iv": "04*32",
        "reply": hex(&[words(&[0x096a18d5, 0x40bc6f52, 0]), vec![32], (0..32)
            .map(|index| u8::from_str_radix(&FILE_CIPHERTEXT[index * 2..index * 2 + 2], 16).unwrap())
            .collect(), vec![0; 3]].concat()),
    }]}));
    let request = [
        words(&[0xbe5335be, 0, 0xf5235d55]),
        1i64.to_le_bytes().to_vec(),
        2i64.to_le_bytes().to_vec(),
        0i64.to_le_bytes().to_vec(),
        words(&[4096]),
    ]
    .concat();
    assert_eq!(
        results[0],
        json!({"events": [["reset"], ["data", 0, pattern(20), false], ["size", 20]],
            "requests": [hex(&request)], "completed": true})
    );
}

#[test]
fn reporting_layer_support_depends_on_the_chat_being_established() {
    let negotiate = |chat: Value| run(json!({"negotiate": true, "chat": chat}))[0].clone();
    let basic = negotiate(json!({"role": 0, "kind": "basic"}));
    assert_eq!(basic["outgoing"], json!([[0, 1, "report", 8, 144]]));
    assert_eq!(
        basic["state"],
        json!({"role": 0, "kind": "basic", "keys": []})
    );
    let terminated = negotiate(json!({"role": 0, "kind": "terminated"}));
    assert_eq!(terminated["outgoing"], json!([]));
    assert_eq!(
        terminated["state"],
        json!({"role": 0, "kind": "terminated", "keys": []})
    );
}
