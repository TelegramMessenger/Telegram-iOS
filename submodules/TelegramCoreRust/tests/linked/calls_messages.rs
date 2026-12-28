use serde_json::{json, Value};

const SEND: &str = "phone.sendGroupCallMessage";
const ENCRYPTED: &str = "phone.sendGroupCallEncryptedMessage";
const DELETE: &str = "phone.deleteGroupCallMessages";
const DELETE_ALL: &str = "phone.deleteGroupCallParticipantMessages";
const STARS: &str = "phone.getGroupCallStars";
const SELF: i64 = 1000;
const FUTURE: u32 = 2_000_000_000;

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

fn input_user(id: i64) -> Vec<u8> {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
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

fn plain(id: u32, from: i64, date: u32) -> Plain {
    Plain {
        call: 900,
        id,
        from,
        date,
        admin: false,
        stars: None,
        text: "hi",
    }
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

fn paid(id: u32, from: i64, date: u32, stars: i64) -> Vec<u8> {
    Plain {
        stars: Some(stars),
        ..plain(id, from, date)
    }
    .bytes()
}

fn opaque(from: i64, data: &[u8]) -> Vec<u8> {
    [words(&[0xc957a766]), call(900), peer(from), blob(data)].concat()
}

fn donor(flags: u32, from: Option<i64>, stars: i64) -> Vec<u8> {
    let mut bytes = words(&[0xee430c85, flags | if from.is_some() { 8 } else { 0 }]);
    if let Some(from) = from {
        bytes.extend(peer(from));
    }
    bytes.extend(long(stars));
    bytes
}

fn stars(total: i64, donors: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x9d1dbd26]),
        long(total),
        vector(donors),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn echo(id: u32, count: u32) -> Value {
    let template = updates(&[[words(&[0x4e90bfd6, id]), long(0)].concat()]);
    json!({"value":template,"at":20,"count":count})
}

fn message_request(flags: u32, text: &str, stars: Option<i64>, send_as: Option<i64>) -> Vec<u8> {
    let mut bytes = [
        words(&[0xb1d11410, flags]),
        call(900),
        long(0),
        words(&[0x751f3146]),
        blob(text.as_bytes()),
        vector(&[]),
    ]
    .concat();
    if let Some(stars) = stars {
        bytes.extend(long(stars));
    }
    if let Some(id) = send_as {
        bytes.extend(input_user(id));
    }
    bytes
}

fn masked(payloads: &Value, fixed: &[usize]) -> Value {
    let mut rows: Vec<Vec<u8>> = serde_json::from_value(payloads.clone()).unwrap();
    for (index, row) in rows.iter_mut().enumerate() {
        if !fixed.contains(&index) {
            row[28..36].fill(0);
        }
    }
    json!(rows)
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

fn settle(ms: u32) -> Value {
    json!({"op":"settle","ms":ms})
}

fn step(op: &str) -> Value {
    json!({ "op": op })
}

fn snapshot() -> Value {
    step("snapshot")
}

fn delete(local: bool, id: i64, spam: bool) -> Value {
    json!({"op":"delete","local":local,"id":id,"spam":spam})
}

fn delete_all(author: i64, spam: bool) -> Value {
    json!({"op":"deleteAll","author":author,"spam":spam})
}

fn scenario(replies: Value, echoed: Value, actions: Vec<Value>, methods: &[&str]) -> Value {
    json!({"users":[42,43,SELF],"replies":replies,"echo":echoed,"actions":actions,"methods":methods})
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-calls_messages", &[input]).remove(0)
}

fn row(
    space: &str,
    id: Value,
    stable: u32,
    author: Value,
    date: Value,
    lifetime: u32,
    paid: Value,
) -> Value {
    json!({"id":[space,id],"stableId":stable,"incoming":author != json!(SELF) && space == "remote",
        "author":author,"admin":false,"text":"hi","entities":[[0,2,"bold"]],"date":date,"lifetime":lifetime,"stars":paid})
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

fn keys(state: &Value, list: &str) -> Vec<Value> {
    state[list]
        .as_array()
        .unwrap()
        .iter()
        .map(|message| message["id"][1].clone())
        .collect()
}

fn donor_row(peer: Value, amount: i64, top: bool, my: bool, anonymous: bool) -> Value {
    json!([peer, amount, top, my, anonymous])
}

#[test]
fn pushed_messages_are_ordered_deduplicated_and_expire() {
    let admin = Plain {
        admin: true,
        ..plain(10, 43, FUTURE)
    };
    let foreign = Plain {
        call: 999,
        ..plain(12, 42, FUTURE)
    };
    let actions = vec![
        context(false, false, 100, false),
        snapshot(),
        pushed(&[
            plain(11, 42, FUTURE + 1).bytes(),
            admin.bytes(),
            foreign.bytes(),
            plain(11, 42, FUTURE + 1).bytes(),
            plain(9, 42, 100).bytes(),
        ]),
        expect("messages", 3),
        snapshot(),
        expect("messages", 2),
        snapshot(),
        pushed(&[
            plain(10, 43, FUTURE).bytes(),
            plain(13, SELF, FUTURE).bytes(),
        ]),
        expect("messages", 3),
        snapshot(),
    ];
    let result = run(scenario(
        json!({(STARS):["GROUPCALL_INVALID"]}),
        json!(null),
        actions,
        &[STARS],
    ));
    let early = row(
        "remote",
        json!(9),
        3,
        json!(42),
        json!(100),
        100,
        json!(null),
    );
    let mut first = row(
        "remote",
        json!(10),
        1,
        json!(43),
        json!(FUTURE),
        100,
        json!(null),
    );
    first["admin"] = json!(true);
    let second = row(
        "remote",
        json!(11),
        0,
        json!(42),
        json!(FUTURE + 1),
        100,
        json!(null),
    );
    let own = row(
        "remote",
        json!(13),
        4,
        json!(SELF),
        json!(FUTURE),
        100,
        json!(null),
    );
    let empty = json!({"messages":[],"pinned":[],"top":[],"total":0,"pending":0});
    let states = &result["snapshots"];
    assert_eq!(states[0], empty);
    assert_eq!(states[1]["messages"], json!([early, first, second]));
    assert_eq!(states[2]["messages"], json!([first, second]));
    assert_eq!(states[3]["messages"], json!([first, own, second]));
    assert_eq!(states[3]["pinned"], json!([]));
    assert_eq!(
        result["payloads"][STARS],
        json!([([words(&[0x6f636302]), call(900)].concat())])
    );
}

#[test]
fn sent_messages_appear_locally_then_adopt_the_server_identifier_and_can_be_deleted() {
    let actions = vec![
        context(false, false, 100, false),
        send(SELF, None, "one", None),
        requests(SEND, 1),
        settle(150),
        snapshot(),
        send(SELF, Some(8), "five", None),
        expect("remote", 1),
        snapshot(),
        send(42, Some(5), "two", None),
        requests(SEND, 3),
        send(SELF, Some(6), "three", Some(3)),
        requests(SEND, 4),
        send(77, Some(7), "four", None),
        expect("messages", 5),
        settle(150),
        snapshot(),
        json!({"op":"minimum","value":10}),
        delete(false, 77, true),
        delete(true, 5, false),
        delete(false, 99, false),
        expect("messages", 3),
        requests(DELETE, 3),
        snapshot(),
        delete_all(SELF, false),
        delete_all(77, true),
        expect("messages", 1),
        requests(DELETE_ALL, 1),
        settle(150),
        snapshot(),
    ];
    let result = run(scenario(
        json!({(STARS):["STARS_FAILED"]}),
        echo(77, 2),
        actions,
        &[SEND, DELETE, DELETE_ALL],
    ));
    let one = mine(
        "local",
        json!("r0"),
        0,
        json!(SELF),
        "one",
        100,
        json!(null),
    );
    let five = mine(
        "remote",
        json!(77),
        1,
        json!(SELF),
        "five",
        100,
        json!(null),
    );
    let two = mine("local", json!(5), 2, json!(42), "two", 100, json!(null));
    let three = mine("local", json!(6), 3, json!(SELF), "three", 100, json!(3));
    let four = mine("local", json!(7), 4, json!(null), "four", 100, json!(null));
    let states = &result["snapshots"];
    assert_eq!(states[0]["messages"], json!([one]));
    assert_eq!(states[1]["messages"], json!([one, five]));
    assert_eq!(states[2]["messages"], json!([one, five, two, three, four]));
    assert_eq!(states[2]["pinned"], json!([]));
    assert_eq!(states[3]["messages"], json!([one, three, four]));
    assert_eq!(states[4]["messages"], json!([four]));
    let explicit = |flags, text, id, stars, send_as| {
        let mut bytes = message_request(flags, text, stars, send_as);
        bytes[28..36].copy_from_slice(&long(id));
        bytes
    };
    assert_eq!(
        masked(&result["payloads"][SEND], &[1, 2, 3]),
        json!([
            message_request(0, "one", None, None),
            explicit(0, "five", 8, None, None),
            explicit(2, "two", 5, None, Some(42)),
            explicit(1, "three", 6, Some(3), None)
        ])
    );
    let deleted = |flags: u32, id: u32| {
        [
            words(&[0xf64f54f7, flags]),
            call(900),
            vector(&[words(&[id])]),
        ]
        .concat()
    };
    assert_eq!(
        result["payloads"][DELETE],
        json!([deleted(1, 77), deleted(0, 5), deleted(0, 99)])
    );
    assert_eq!(
        result["payloads"][DELETE_ALL],
        json!([([words(&[0x1dbfeca0, 0]), call(900), input_user(SELF)].concat())])
    );
}

#[test]
fn a_live_stream_pins_paid_messages_and_ranks_the_donors() {
    let donors = [
        donor(1, Some(42), 300),
        donor(0, Some(43), 200),
        donor(4, None, 100),
        donor(2, Some(SELF), 50),
    ];
    let actions = vec![
        context(false, false, 100, true),
        expect("top", 4),
        snapshot(),
        pushed(&[paid(1, 42, FUTURE, 100)]),
        expect("messages", 1),
        settle(100),
        snapshot(),
        pushed(&[
            paid(2, 43, FUTURE, 500),
            plain(3, 42, FUTURE).bytes(),
            paid(4, SELF, FUTURE, 10),
            paid(5, 77, FUTURE, 20),
            paid(6, 42, 100, 1),
        ]),
        expect("messages", 6),
        snapshot(),
        json!({"op":"minimum","value":100}),
        expect("pinned", 2),
        json!({"op":"minimum","value":100}),
        snapshot(),
    ];
    let result = run(scenario(
        json!({(STARS):[stars(650, &donors)]}),
        json!(null),
        actions,
        &[STARS],
    ));
    let states = &result["snapshots"];
    assert_eq!(
        states[0]["top"],
        json!([
            donor_row(json!(42), 300, true, false, false),
            donor_row(json!(43), 200, false, false, false),
            donor_row(json!(null), 100, false, false, true),
            donor_row(json!(SELF), 50, false, true, false),
        ])
    );
    assert_eq!(states[0]["total"], json!(650));
    assert_eq!(keys(&states[1], "pinned"), [json!(1)]);
    assert_eq!(states[1]["top"], states[0]["top"]);
    assert_eq!(states[1]["total"], json!(650));
    assert_eq!(
        states[2]["top"],
        json!([
            donor_row(json!(43), 700, true, false, false),
            donor_row(json!(42), 301, true, false, false),
            donor_row(json!(null), 100, false, false, true),
            donor_row(json!(SELF), 60, true, true, false),
        ])
    );
    assert_eq!(states[2]["total"], json!(1161));
    assert_eq!(
        keys(&states[2], "messages"),
        [json!(6), json!(1), json!(2), json!(3), json!(4), json!(5)]
    );
    assert_eq!(
        keys(&states[2], "pinned"),
        [json!(1), json!(2), json!(4), json!(5)]
    );
    assert_eq!(keys(&states[3], "pinned"), [json!(1), json!(2)]);
    assert_eq!(
        states[2]["messages"][3],
        row(
            "remote",
            json!(3),
            2,
            json!(42),
            json!(FUTURE),
            0,
            json!(null)
        )
    );
    assert_eq!(states[2]["messages"][2]["lifetime"], json!(900));
    assert_eq!(states[2]["messages"][1]["lifetime"], json!(300));
}

#[test]
fn donors_beyond_the_fourth_are_dropped_unless_they_are_the_account() {
    let donors = [
        donor(0, Some(43), 50),
        donor(0, Some(42), 50),
        donor(4, None, 50),
        donor(0, None, 50),
        donor(0, Some(44), 50),
    ];
    let actions = vec![
        context(false, false, 100, true),
        expect("top", 5),
        pushed(&[plain(1, 42, FUTURE).bytes()]),
        expect("messages", 1),
        settle(100),
        pushed(&[paid(2, 77, FUTURE, 1)]),
        expect("messages", 2),
        snapshot(),
        send(42, Some(5), "mine", Some(2)),
        expect("messages", 3),
        snapshot(),
    ];
    let mut input = scenario(
        json!({(STARS):[stars(250, &donors)]}),
        json!(null),
        actions,
        &[],
    );
    input["users"] = json!([42, 43, 77, SELF]);
    let result = run(input);
    let ranked = [
        donor_row(json!(42), 50, false, false, false),
        donor_row(json!(43), 50, false, false, false),
        donor_row(json!(44), 50, false, false, false),
        donor_row(json!(null), 50, false, false, false),
        donor_row(json!(null), 50, false, false, true),
    ];
    let first = &result["snapshots"][0];
    assert_eq!(first["top"], json!(ranked));
    assert_eq!(first["total"], json!(251));
    let second = &result["snapshots"][1];
    let mut with_mine = ranked.to_vec();
    with_mine.push(donor_row(json!(42), 2, false, true, false));
    assert_eq!(second["top"], json!(with_mine));
    assert_eq!(second["total"], json!(253));
}

#[test]
fn pending_stars_accumulate_until_cancelled_or_committed() {
    let actions = vec![
        context(false, false, 100, true),
        step("commit"),
        step("cancel"),
        json!({"op":"minimum","value":200}),
        send_stars(60, true),
        expect("messages", 1),
        snapshot(),
        send_stars(500, true),
        expect("pinned", 1),
        snapshot(),
        send_stars(40, true),
        settle(100),
        snapshot(),
        step("cancel"),
        expect("messages", 0),
        snapshot(),
        send_stars(300, true),
        expect("pinned", 1),
        step("commit"),
        expect("remote", 1),
        snapshot(),
        json!({"op":"stars","from":77,"admin":false,"amount":5,"delay":false}),
        send_stars(70, false),
        requests(SEND, 2),
        expect("remote", 2),
        snapshot(),
    ];
    let result = run(scenario(
        json!({(STARS):["STARS_FAILED"]}),
        echo(88, 2),
        actions,
        &[SEND],
    ));
    let states = &result["snapshots"];
    let pending = |lifetime: u32, amount: i64, stable: u32, id: &str| {
        let mut value = mine(
            "local",
            json!(id),
            stable,
            json!(SELF),
            "",
            lifetime,
            json!(amount),
        );
        value["admin"] = json!(true);
        value
    };
    assert_eq!(states[0]["messages"], json!([pending(120, 60, 0, "r0")]));
    assert_eq!(states[0]["pinned"], json!([]));
    assert_eq!(states[0]["pending"], json!(60));
    assert_eq!(states[1]["messages"], json!([pending(900, 560, 0, "r0")]));
    assert_eq!(states[1]["pinned"], json!([pending(900, 560, 1, "r0")]));
    assert_eq!(states[1]["pending"], json!(560));
    assert_eq!(states[2]["messages"], json!([pending(900, 600, 0, "r0")]));
    assert_eq!(states[2]["pinned"], json!([pending(900, 600, 1, "r0")]));
    assert_eq!(states[2]["pending"], json!(600));
    assert_eq!(
        states[3],
        json!({"messages":[],"pinned":[],"top":[],"total":0,"pending":0})
    );
    assert_eq!(states[4]["messages"][0]["id"], json!(["remote", 88]));
    assert_eq!(states[4]["pinned"][0]["id"], json!(["remote", 88]));
    assert_eq!(states[4]["pending"], json!(0));
    assert_eq!(states[4]["total"], json!(300));
    assert_eq!(
        states[4]["top"],
        json!([donor_row(json!(SELF), 300, true, true, false)])
    );
    assert_eq!(states[5]["total"], json!(370));
    assert_eq!(
        states[5]["top"],
        json!([donor_row(json!(SELF), 370, true, true, false)])
    );
    assert_eq!(states[5]["messages"][1]["stars"], json!(70));
    assert_eq!(states[5]["messages"][1]["lifetime"], json!(120));
    assert_eq!(keys(&states[5], "pinned"), [json!(88)]);
    assert_eq!(
        masked(&result["payloads"][SEND], &[]),
        json!([
            message_request(3, "", Some(300), Some(SELF)),
            message_request(3, "", Some(70), Some(SELF))
        ])
    );
}

#[test]
fn delayed_stars_are_committed_after_five_seconds_and_lowering_the_amount_unpins() {
    let actions = vec![
        context(false, false, 100, false),
        send_stars(3, true),
        expect("messages", 1),
        settle(2800),
        settle(2800),
        requests(SEND, 1),
        snapshot(),
    ];
    let result = run(scenario(
        json!({(STARS):["STARS_FAILED"],(SEND):["SEND_FAILED"]}),
        json!(null),
        actions,
        &[SEND],
    ));
    assert_eq!(result["snapshots"][0]["pending"], json!(3));
    assert_eq!(
        masked(&result["payloads"][SEND], &[]),
        json!([message_request(1, "", Some(3), None)])
    );
}
