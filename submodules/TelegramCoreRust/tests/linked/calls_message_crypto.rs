use serde_json::{json, Value};

const SEND: &str = "phone.sendGroupCallMessage";
const ENCRYPTED: &str = "phone.sendGroupCallEncryptedMessage";
const STARS: &str = "phone.getGroupCallStars";
const SELF: i64 = 1000;

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Vec<u8> {
    assert!(value.len() < 254);
    let mut bytes = vec![value.len() as u8];
    bytes.extend_from_slice(value);
    bytes.resize((bytes.len() + 3) & !3, 0);
    bytes
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, records.len() as u32]);
    records
        .iter()
        .for_each(|record| bytes.extend_from_slice(record));
    bytes
}

fn call(id: i64) -> Vec<u8> {
    [words(&[0xd8aa840f]), long(id), long(901)].concat()
}

fn peer(id: i64) -> Vec<u8> {
    [words(&[0x59511722]), long(id)].concat()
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

fn pushed(records: &[Vec<u8>]) -> Value {
    json!({"op":"updates","value":updates(records)})
}

struct Plain {
    call: i64,
    id: u32,
    from: i64,
    date: u32,
    admin: bool,
    stars: Option<i64>,
    text: &'static str,
}

impl Plain {
    fn bytes(&self) -> Vec<u8> {
        let flags = self.stars.is_some() as u32 | (self.admin as u32) << 1;
        let mut bytes = [
            words(&[0xd8326f0d]),
            call(self.call),
            words(&[0x1a8afc7e, flags, self.id]),
            peer(self.from),
            words(&[self.date, 0x751f3146]),
            blob(self.text.as_bytes()),
            vector(&[words(&[0xbd610bc9, 0, 2])]),
        ]
        .concat();
        if let Some(stars) = self.stars {
            bytes.extend(long(stars));
        }
        bytes
    }
}

fn opaque(from: i64, data: &[u8]) -> Vec<u8> {
    [words(&[0xc957a766]), call(900), peer(from), blob(data)].concat()
}

fn context(e2e: bool, ready: bool, lifetime: u32, live: bool) -> Value {
    json!({"op":"context","config":null,"e2e":e2e,"ready":ready,"lifetime":lifetime,"live":live})
}

fn send(from: i64, random: Option<i64>, text: &str, stars: Option<i64>) -> Value {
    json!({"op":"send","from":from,"admin":false,"random":random,"text":text,"entities":[],"stars":stars})
}

fn send_stars(amount: i64, delay: bool) -> Value {
    json!({"op":"stars","from":SELF,"admin":true,"amount":amount,"delay":delay})
}

fn expect(key: &str, value: i64) -> Value {
    let mut action = json!({"op":"await"});
    action[key] = json!(value);
    action
}

fn requests(method: &str, count: usize) -> Value {
    json!({"op":"requests","method":method,"count":count})
}

fn drain() -> Value {
    json!({"op":"drain"})
}

fn step(op: &str) -> Value {
    json!({ "op": op })
}

fn snapshot() -> Value {
    step("snapshot")
}

fn scenario(replies: Value, echoed: Value, actions: Vec<Value>, methods: &[&str]) -> Value {
    json!({"users":[42,43,SELF],"replies":replies,"echo":echoed,"actions":actions,"methods":methods})
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-calls_message_crypto", &[input]).remove(0)
}

fn mine(
    space: &str,
    id: Value,
    stable: u32,
    author: Value,
    text: &str,
    lifetime: u32,
    paid: Value,
) -> Value {
    json!({"id":[space,id],"stableId":stable,"incoming":false,"author":author,"admin":false,
        "text":text,"entities":[],"date":"now","lifetime":lifetime,"stars":paid})
}

fn crypto(plain: Value, encrypted: Value) -> Value {
    json!({"op":"crypto","plain":plain,"encrypted":encrypted})
}

fn incoming(text: &str, entities: Value, date: Value, stable: u32, id: i64) -> Value {
    json!({"id":["remote",id],"stableId":stable,"incoming":true,"author":42,"admin":false,
        "text":text,"entities":entities,"date":date,"lifetime":1000,"stars":null})
}

fn payload(random: &str, text: &str, entities: &str) -> String {
    format!(
        r#"{{"_":"groupCallMessage","message":{{"_":"textWithEntities",{entities}"text":"{text}"}},"random_id":{random}}}"#
    )
}

const WIRE_ENTITIES: [&str; 22] = [
    r#"{"_":"messageEntityUnknown","length":2,"offset":0}"#,
    r#"{"_":"messageEntityMention","length":2,"offset":1}"#,
    r#"{"_":"messageEntityHashtag","length":2,"offset":2}"#,
    r#"{"_":"messageEntityBotCommand","length":2,"offset":3}"#,
    r#"{"_":"messageEntityUrl","length":2,"offset":4}"#,
    r#"{"_":"messageEntityEmail","length":2,"offset":5}"#,
    r#"{"_":"messageEntityBold","length":2,"offset":6}"#,
    r#"{"_":"messageEntityItalic","length":2,"offset":7}"#,
    r#"{"_":"messageEntityCode","length":2,"offset":8}"#,
    r#"{"_":"messageEntityPre","language":"swift","length":2,"offset":9}"#,
    r#"{"_":"messageEntityTextUrl","length":2,"offset":10,"url":"t.me/x"}"#,
    r#"{"_":"messageEntityMentionName","length":2,"offset":11,"user_id":43}"#,
    r#"{"_":"messageEntityPhone","length":2,"offset":12}"#,
    r#"{"_":"messageEntityStrike","length":2,"offset":13}"#,
    r#"{"_":"messageEntityBlockquote","collapsed":true,"length":2,"offset":14}"#,
    r#"{"_":"messageEntityUnderline","length":2,"offset":15}"#,
    r#"{"_":"messageEntityBankCard","length":2,"offset":16}"#,
    r#"{"_":"messageEntityTonAddress","length":2,"offset":17}"#,
    r#"{"_":"messageEntitySpoiler","length":2,"offset":18}"#,
    r#"{"_":"messageEntityCustomEmoji","document_id":"9000000000","length":2,"offset":19}"#,
    r#"{"_":"messageEntityPre","length":1,"offset":20}"#,
    r#"{"_":"messageEntityBlockquote","length":1,"offset":21}"#,
];

fn entity_rows() -> Vec<Value> {
    let names = [
        "unknown", "mention", "hashtag", "command", "url", "email", "bold", "italic", "code",
    ];
    let mut rows: Vec<Value> = names
        .iter()
        .enumerate()
        .map(|(index, name)| json!([index, 2, name]))
        .collect();
    rows.extend([
        json!([9, 2, "pre", "swift"]),
        json!([10, 2, "textUrl", "t.me/x"]),
        json!([11, 2, "mentionName", 43]),
        json!([12, 2, "phone"]),
        json!([13, 2, "strike"]),
        json!([14, 2, "quote", true]),
        json!([15, 2, "underline"]),
        json!([16, 2, "bankCard"]),
        json!([17, 2, "ton"]),
        json!([18, 2, "spoiler"]),
        json!([19, 2, "emoji", 9_000_000_000i64]),
    ]);
    rows
}

#[test]
fn an_encrypted_message_is_serialized_with_every_supported_entity() {
    let mut entities = entity_rows();
    entities.extend([json!([20, 1, "date", 5]), json!([21, 1, "custom", 1])]);
    let actions = vec![
        context(true, true, 1000, false),
        crypto(json!({}), json!([1, 2, 3])),
        json!({"op":"send","from":SELF,"admin":true,"random":5,"text":"hi","entities":entities,"stars":null}),
        requests(ENCRYPTED, 1),
        send(SELF, Some(6), "no entities", None),
        requests(ENCRYPTED, 2),
        crypto(json!({}), json!(null)),
        send(SELF, Some(7), "dropped", None),
        expect("messages", 3),
        drain(),
        send_stars(10, true),
        expect("messages", 4),
        step("commit"),
        send_stars(20, false),
        expect("messages", 5),
        drain(),
        snapshot(),
    ];
    let result = run(scenario(
        json!({(STARS):["STARS_FAILED"],(ENCRYPTED):[words(&[0x997275b5]),words(&[0x997275b5])]}),
        json!(null),
        actions,
        &[ENCRYPTED, SEND],
    ));
    let list = format!(r#""entities":[{}],"#, WIRE_ENTITIES[..20].join(","));
    let log: Vec<Value> = [
        payload("5", "hi", &list),
        payload("6", "no entities", ""),
        payload("7", "dropped", ""),
    ]
    .iter()
    .map(|text| json!(["encrypt", text, 2, 0]))
    .collect();
    assert_eq!(result["crypto"], json!(log));
    let sent = [words(&[0xe5afa56d]), call(900), blob(&[1, 2, 3])].concat();
    assert_eq!(result["payloads"][ENCRYPTED], json!([sent, sent]));
    assert_eq!(result["payloads"][SEND], json!([]));
    assert_eq!(result["snapshots"][0]["pending"], json!(10));
}

#[test]
fn decrypted_messages_keep_the_readable_entities_and_skip_unreadable_payloads() {
    let mut list: Vec<String> = WIRE_ENTITIES
        .iter()
        .map(|value| value.to_string())
        .collect();
    list.extend(
        [
            r#"{"_":"messageEntityBold","length":"3","offset":"22"}"#,
            r#"{"_":"messageEntityItalic","length":"2","offset":"2147483646"}"#,
            r#"{"_":"messageEntityUnderline","length":"2147483647","offset":"-2147483648"}"#,
            r#"{"_":"messageEntityBold","length":"-2147483648","offset":"7"}"#,
            r#"{"length":2,"offset":0}"#,
            r#"{"_":"messageEntityBold","length":2}"#,
            r#"{"_":"messageEntityBold","offset":0}"#,
            r#"{"_":"messageEntityBold","length":"x","offset":0}"#,
            r#"{"_":"messageEntityTextUrl","length":2,"offset":0}"#,
            r#"{"_":"messageEntityMentionName","length":2,"offset":0}"#,
            r#"{"_":"messageEntityCustomEmoji","length":2,"offset":0}"#,
            r#"{"_":"messageEntityCashtag","length":2,"offset":0}"#,
        ]
        .map(str::to_string),
    );
    let full = payload(
        "501",
        "all",
        &format!(r#""entities":[{}],"#, list.join(",")),
    );
    let bare = payload(r#""502""#, "bare", r#""entities":7,"#);
    let plain = json!({
        "1":full,
        "2":"not json",
        "3":r#"{"_":"other"}"#,
        "4":r#"{"_":"groupCallMessage","message":{}}"#,
        "5":r#"{"_":"groupCallMessage","random_id":1}"#,
        "6":r#"{"_":"groupCallMessage","random_id":1,"message":{"_":"plain"}}"#,
        "7":r#"{"_":"groupCallMessage","random_id":1,"message":{"_":"textWithEntities"}}"#,
        "9":bare,
    });
    let records: Vec<Vec<u8>> = (1..=9u8).map(|byte| opaque(42, &[byte])).collect();
    let mut all = records.clone();
    all.push(opaque(SELF, &[1]));
    let actions = vec![
        context(true, true, 1000, false),
        crypto(plain, json!(null)),
        pushed(&all),
        expect("messages", 2),
        snapshot(),
        pushed(&[opaque(SELF, &[1])]),
        pushed(&[opaque(42, &[9])]),
        drain(),
        snapshot(),
    ];
    let result = run(scenario(
        json!({(STARS):["STARS_FAILED"]}),
        json!(null),
        actions,
        &[],
    ));
    let mut rows = entity_rows();
    rows.extend([
        json!([20, 1, "pre", null]),
        json!([21, 1, "quote", false]),
        json!([22, 3, "bold"]),
        json!([i32::MAX - 1, 1, "italic"]),
        json!([0, i32::MAX, "underline"]),
        json!([7, 0, "bold"]),
    ]);
    let expected = json!([
        incoming("all", json!(rows), json!("now"), 0, 501),
        incoming("bare", json!([]), json!("now"), 1, 502),
    ]);
    assert_eq!(result["snapshots"][0]["messages"], expected);
    assert_eq!(result["snapshots"][1]["messages"], expected);
    let mut log: Vec<Value> = (1..=9u8)
        .map(|byte| json!(["decrypt", [byte], 42]))
        .collect();
    log.push(json!(["decrypt", [9], 42]));
    assert_eq!(result["crypto"], json!(log));
}

#[test]
fn decrypted_messages_drop_entities_with_offsets_or_lengths_outside_int32() {
    let mixed = json!([
        {"_":"messageEntityBold","offset":0,"length":2},
        {"_":"messageEntityItalic","offset":2_147_483_648i64,"length":1},
        {"_":"messageEntityUnderline","offset":-2_147_483_649i64,"length":1},
        {"_":"messageEntityCode","offset":2,"length":2_147_483_648i64},
        {"_":"messageEntitySpoiler","offset":2,"length":-2_147_483_649i64},
        {"_":"messageEntityStrike","offset":i32::MIN,"length":2},
        {"_":"messageEntityUrl","offset":i32::MAX,"length":2},
        {"_":"messageEntityMention","offset":1,"length":i32::MAX},
        {"_":"messageEntityEmail","offset":3,"length":i32::MIN},
    ]);
    let overflowing = json!([
        {"_":"messageEntityBold","offset":2_147_483_648i64,"length":2},
        {"_":"messageEntityItalic","offset":0,"length":-2_147_483_649i64},
    ]);
    let actions = vec![
        context(true, true, 1000, false),
        crypto(
            json!({
                "1":payload("501", "mixed entities", &format!(r#""entities":{mixed},"#)),
                "2":payload("502", "only overflowing entities", &format!(r#""entities":{overflowing},"#)),
            }),
            json!(null),
        ),
        pushed(&[opaque(42, &[1]), opaque(42, &[2])]),
        expect("messages", 2),
        snapshot(),
    ];
    let result = run(scenario(
        json!({(STARS):["STARS_FAILED"]}),
        json!(null),
        actions,
        &[],
    ));
    let retained = json!([
        [0, 2, "bold"],
        [0, 2, "strike"],
        [i32::MAX, 0, "url"],
        [1, 2_147_483_646, "mention"],
        [3, 0, "email"],
    ]);
    assert_eq!(
        result["snapshots"][0]["messages"],
        json!([
            incoming("mixed entities", retained, json!("now"), 0, 501),
            incoming("only overflowing entities", json!([]), json!("now"), 1, 502),
        ]),
    );
}

#[test]
fn a_context_whose_key_state_is_not_ready_neither_reads_nor_writes_messages() {
    let actions = vec![
        context(true, false, 1000, false),
        pushed(&[opaque(42, &[1])]),
        drain(),
        send(SELF, Some(5), "quiet", None),
        expect("messages", 1),
        drain(),
        snapshot(),
    ];
    let result = run(scenario(
        json!({(STARS):["STARS_FAILED"]}),
        json!(null),
        actions,
        &[ENCRYPTED, SEND],
    ));
    assert_eq!(result["crypto"], json!([]));
    assert_eq!(result["payloads"][ENCRYPTED], json!([]));
    assert_eq!(result["payloads"][SEND], json!([]));
    assert_eq!(
        result["snapshots"][0]["messages"],
        json!([mine(
            "local",
            json!(5),
            1,
            json!(SELF),
            "quiet",
            1000,
            json!(null)
        )])
    );
}

#[test]
fn server_message_limits_are_ignored_in_favour_of_the_built_in_table() {
    let limits = json!({"stars_groupcall_message_limits":[
        {"stars":0,"pin_period":0,"text_length_max":5,"emoji_max":1,"color_bg":"010203"},
        {"stars":10,"pin_period":7,"text_length_max":6,"emoji_max":2,"color_bg":"zz"}
    ]})
    .to_string();
    let values = json!([-1, 0, 1, 49, 50, 100, 250, 500, 2000, 10000, 20000]);
    let actions = vec![
        json!({"op":"params","config":null,"values":values}),
        json!({"op":"params","config":limits,"values":values}),
        json!({"op":"params","config":"{}","values":[]}),
    ];
    let result = run(scenario(json!({}), json!(null), actions, &[]));
    let sets = json!([
        [0, null, 30, 0, null],
        [1, 60, 60, 1, 0x985FDC],
        [50, 120, 80, 2, 0x3E9CDF],
        [100, 300, 110, 3, 0x5AB03D],
        [250, 600, 150, 4, 0xE4A20A],
        [500, 900, 200, 7, 0xEE7E20],
        [2000, 1800, 280, 10, 0xE6514E],
        [10000, 3600, 400, 20, 0x7C8695]
    ]);
    let first = json!([60, 60, 1, 0x985FDC]);
    let mapping = json!([
        [30, 30, 0, null],
        [0, 30, 0, null],
        first,
        first,
        [120, 80, 2, 0x3E9CDF],
        [300, 110, 3, 0x5AB03D],
        [600, 150, 4, 0xE4A20A],
        [900, 200, 7, 0xEE7E20],
        [1800, 280, 10, 0xE6514E],
        [3600, 400, 20, 0x7C8695],
        [3600, 400, 20, 0x7C8695]
    ]);
    for index in 0..2 {
        let value = &result["snapshots"][index];
        assert_eq!(value["sets"], sets);
        assert_eq!(value["mapping"], mapping);
        assert_eq!(value["equal"], json!(true));
    }
    assert_eq!(result["snapshots"][2]["sets"], sets);
}

#[test]
fn messages_and_donors_are_equal_only_when_every_field_matches() {
    let base = json!([
        true,
        1,
        2,
        false,
        42,
        false,
        [[0, 1, "bold"]],
        10,
        20,
        30,
        "a"
    ]);
    let changes = [
        (0, json!(false)),
        (1, json!(9)),
        (2, json!(9)),
        (3, json!(true)),
        (4, json!(43)),
        (5, json!(true)),
        (6, json!([])),
        (7, json!(9)),
        (8, json!(9)),
        (9, json!(null)),
        (10, json!("b")),
    ];
    let mut messages = vec![base.clone(), base.clone()];
    for (field, value) in &changes {
        let mut row = base.clone();
        row[*field] = value.clone();
        messages.push(row);
    }
    let donor = json!([42, 5, false, false, false]);
    let mut donors = vec![donor.clone(), donor.clone()];
    for (field, value) in [
        (0, json!(43)),
        (1, json!(6)),
        (2, json!(true)),
        (3, json!(true)),
        (4, json!(true)),
    ] {
        let mut row = donor.clone();
        row[field] = value;
        donors.push(row);
    }
    let count = messages.len();
    let donor_count = donors.len();
    let result = run(scenario(
        json!({}),
        json!(null),
        vec![json!({"op":"compare","messages":messages,"donors":donors})],
        &[],
    ));
    let matrix = |size: usize| {
        (0..size)
            .map(|row| {
                (0..size)
                    .map(|column| row == column || (row < 2 && column < 2))
                    .collect::<Vec<_>>()
            })
            .collect::<Vec<_>>()
    };
    let value = &result["snapshots"][0];
    assert_eq!(value["messages"], json!(matrix(count)));
    assert_eq!(value["identical"], json!(true));
    assert_eq!(value["donors"], json!(matrix(donor_count)));
}

#[test]
fn a_live_message_with_stars_is_pinned_under_the_server_identifier_until_deleted() {
    let template = updates(&[[words(&[0x4e90bfd6, 70]), long(0)].concat()]);
    let actions = vec![
        context(false, false, 100, true),
        send(42, Some(5), "paid", Some(60)),
        expect("remote", 1),
        snapshot(),
        send(SELF, Some(6), "more", Some(100)),
        expect("messages", 2),
        json!({"op":"delete","local":false,"id":70,"spam":false}),
        json!({"op":"delete","local":true,"id":6,"spam":false}),
        expect("messages", 0),
        snapshot(),
        send(42, Some(7), "again", Some(1)),
        expect("messages", 1),
        json!({"op":"deleteAll","author":42,"spam":false}),
        expect("messages", 0),
        snapshot(),
    ];
    let result = run(scenario(
        json!({(STARS):["STARS_FAILED"]}),
        json!({"value":template,"at":20,"count":1}),
        actions,
        &[],
    ));
    let states = &result["snapshots"];
    let mut pinned = mine("remote", json!(70), 0, json!(42), "paid", 120, json!(60));
    assert_eq!(states[0]["messages"], json!([pinned.clone()]));
    assert_eq!(states[0]["pinned"], json!([pinned.take()]));
    assert_eq!(states[0]["top"], json!([[42, 60, true, true, false]]));
    for index in 1..3 {
        assert_eq!(states[index]["messages"], json!([]));
        assert_eq!(states[index]["pinned"], json!([]));
    }
    assert_eq!(states[2]["total"], json!(161));
}
