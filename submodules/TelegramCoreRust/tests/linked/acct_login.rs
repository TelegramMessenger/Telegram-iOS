use serde_json::{json, Value};

fn run(steps: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = steps.into_iter().unzip();
    let observed = crate::common::batch("linked-acct_login", &[json!({"steps":inputs})]);
    let observed = observed[0].as_array().expect("step list").clone();
    for (index, (actual, wanted)) in observed.iter().zip(&expected).enumerate() {
        assert_eq!(actual, wanted, "step {index}: {}", inputs[index]);
    }
    assert_eq!(observed.len(), expected.len());
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}

fn word(value: u32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn string(value: &str) -> Vec<u8> {
    let mut bytes = vec![value.len() as u8];
    bytes.extend_from_slice(value.as_bytes());
    while bytes.len() % 4 != 0 {
        bytes.push(0);
    }
    bytes
}

fn short(update: Vec<u8>) -> Vec<u8> {
    [word(0x78d4dec1), update, word(0)].concat()
}

fn updates(name: &str, update: Vec<u8>) -> (Value, Value) {
    done(json!({"op":"updates","name":name,"bytes":short(update)}))
}

fn login_token() -> Vec<u8> {
    word(0x564fe691)
}

fn service(flags: u32, message: &str) -> Vec<u8> {
    [
        word(0xebe46819),
        word(flags),
        string("type"),
        string(message),
        word(0x3ded6320),
        word(0x1cb5c415),
        word(0),
    ]
    .concat()
}

fn sent_code(code: Vec<u8>) -> Vec<u8> {
    [word(0x504aa18f), code].concat()
}

fn sms_code() -> Vec<u8> {
    [
        word(0x5e002502),
        word(6),
        word(0xc000bba2),
        word(5),
        string("h1"),
        word(0x741cd3e3),
        word(60),
    ]
    .concat()
}

fn payment_required() -> Vec<u8> {
    [
        word(0xf8827ebf),
        string("product"),
        string("h2"),
        string("support@example"),
        string("subject"),
        word(3),
        string("USD"),
        long(100),
    ]
    .concat()
}

fn sign_up_required() -> Vec<u8> {
    let terms = [
        word(0x780a0310),
        word(2),
        word(0x7d748d04),
        string("tos-1"),
        string("Terms"),
        word(0x1cb5c415),
        word(0),
        word(16),
    ]
    .concat();
    [word(0x2390fe44), word(0x44747e9a), word(3), terms].concat()
}

fn authorization(phone: &str) -> Vec<u8> {
    let user = [
        word(0xb1b8cc83),
        word(19),
        word(0),
        long(4242),
        long(1),
        string("Fixture"),
        string(phone),
    ]
    .concat();
    [
        word(0x2390fe44),
        word(0x2ea2c0d4),
        word(4),
        string("tok"),
        user,
    ]
    .concat()
}

fn open(name: &str, id: i64, expected: Value) -> (Value, Value) {
    (json!({"op":"open","name":name,"id":id}), expected)
}

fn login(id: i64, testing: bool) -> Value {
    json!({"kind":"unauthorized","id":id,"path":format!("account-{id}"),"dc":1,"testing":testing,"keys":[],"timers":true,"state":"none"})
}

fn state(name: &str, expected: Value) -> (Value, Value) {
    (json!({"op":"loginState","name":name}), expected)
}

fn awaited(name: &str, kind: &str, expected: Value) -> (Value, Value) {
    (
        json!({"op":"awaitLoginState","name":name,"kind":kind}),
        expected,
    )
}

fn events(name: &str, expected: Value) -> (Value, Value) {
    let count = expected.as_array().map(Vec::len).unwrap_or(0);
    (
        json!({"op":"authEvents","name":name,"count":count}),
        expected,
    )
}

fn pause() -> (Value, Value) {
    done(json!({"op":"pause"}))
}

#[test]
fn login_updates_publish_token_events_and_popup_service_notifications_only() {
    let empty = json!({"kind":"none","testing":false,"contactSync":null});
    run(vec![
        open("a", 91, login(91, false)),
        done(json!({"op":"watchAuth","name":"a"})),
        updates("a", login_token()),
        updates("a", service(0, "silent")),
        updates("a", service(1, "Shown")),
        events("a", json!(["loginToken", "service:Shown"])),
        updates("a", sent_code(sms_code())),
        updates("a", sent_code(payment_required())),
        pause(),
        state("a", empty),
    ]);
}

#[test]
fn a_sent_code_update_advances_only_a_pending_payment_to_code_entry() {
    let payment = json!({"kind":"payment","dc":1,"testing":false,"value":["1555","pay-hash",false],"contactSync":null});
    let confirmation = json!({"kind":"confirmation","dc":1,"testing":false,"contactSync":null,
        "value":["1555","sms(length: 5)","h1",60,"call",false,true,false]});
    run(vec![
        open("a", 92, login(92, false)),
        done(json!({"op":"contents","name":"a","number":"1555","sync":false})),
        updates("a", sent_code(payment_required())),
        pause(),
        state("a", payment),
        updates("a", sent_code(sms_code())),
        awaited("a", "confirmation", confirmation.clone()),
        updates("a", sent_code(sign_up_required())),
        pause(),
        state("a", confirmation),
    ]);
}

#[test]
fn a_sign_up_required_update_continues_a_payment_into_registration() {
    let signup = json!({"kind":"signUp","dc":1,"testing":false,"contactSync":null,
        "value":["1666","pay-hash","","",["tos-1","Terms",16],true,true]});
    run(vec![
        open("a", 93, login(93, false)),
        done(json!({"op":"contents","name":"a","number":"1666","sync":true})),
        updates("a", sent_code(sign_up_required())),
        awaited("a", "signUp", signup),
    ]);
}

#[test]
fn an_authorization_update_authorizes_the_postbox_without_switching_the_account_record() {
    let authorized =
        json!({"kind":"authorized","peer":4242,"dc":1,"testing":false,"contactSync":false});
    let records = json!({"records":[],"current":null,"auth":"auth"});
    run(vec![
        done(json!({"op":"createAuth"})),
        (
            json!({"op":"open","name":"a","auth":true}),
            json!({"kind":"unauthorized","id":"auth","path":"auth","dc":1,"testing":false,"keys":[],"timers":true,"state":"none"}),
        ),
        done(json!({"op":"contents","name":"a","number":"4212","sync":false})),
        updates("a", sent_code(authorization("4212"))),
        awaited("a", "authorized", authorized),
        pause(),
        (json!({"op":"records"}), records),
        (json!({"op":"tokens"}), json!([[116, 111, 107]])),
    ]);
}

#[test]
fn an_unknown_permanent_key_is_dropped_only_for_the_current_datacenter_and_matching_id() {
    let forever = 2_147_483_647;
    let first = json!([1, 100, 256, 1, forever]);
    let second = json!([2, 200, 256, 2, forever]);
    let both = json!([first, second]);
    let keys = |expected: Value| (json!({"op":"keys","name":"a"}), expected);
    let put = |dc: i32, id: i64, key: u8| {
        done(json!({"op":"putKey","name":"a","dc":dc,"keyId":id,"key":key}))
    };
    let unknown = |dc: i32, id: i64| done(json!({"op":"unknownKey","name":"a","dc":dc,"keyId":id}));
    run(vec![
        open("a", 94, login(94, false)),
        put(1, 100, 1),
        put(2, 200, 2),
        unknown(2, 200),
        unknown(1, 999),
        keys(both),
        unknown(1, 100),
        keys(json!([second])),
        done(json!({"op":"master","name":"a","value":"always"})),
        (
            json!({"op":"keepConnection","name":"a","until":true}),
            json!(true),
        ),
        done(json!({"op":"master","name":"a","value":"never"})),
        (
            json!({"op":"keepConnection","name":"a","until":false}),
            json!(false),
        ),
    ]);
}

#[test]
fn only_the_main_app_open_reads_localization_discovers_backups_and_encrypts() {
    let open = |name: &str, id: i64, supplementary: bool, encrypts: bool| {
        (
            json!({"op":"open","name":name,"id":id,"supplementary":supplementary,"encrypts":encrypts}),
            login(id, false),
        )
    };
    let language = |name: &str, code: &str| (json!({"op":"language","name":name}), json!(code));
    let probe = |id: i64, outcome: &str| (json!({"op":"probeOtherKey","id":id}), json!(outcome));
    run(vec![
        done(json!({"op":"localize","code":"de"})),
        open("main", 95, false, true),
        open("extension", 96, true, true),
        open("plain", 97, false, false),
        language("main", "de"),
        language("extension", "en"),
        language("plain", "de"),
        probe(95, "locked"),
        probe(96, "opens"),
        probe(97, "opens"),
        (
            json!({"op":"discovery","count":2}),
            json!(["dns.google.com", "dns.google.com"]),
        ),
    ]);
}
