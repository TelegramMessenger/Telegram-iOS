use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;
const EXPORT: &str = "auth.exportLoginToken";
const IMPORT: &str = "auth.importLoginToken";
const PASSWORD: &str = "account.getPassword";
const ACCEPT: &str = "auth.acceptLoginToken";
const METHODS: [&str; 4] = [EXPORT, IMPORT, PASSWORD, ACCEPT];

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn text(value: &str) -> Bytes {
    blob(value.as_bytes())
}

fn token(expires: u32, value: &[u8]) -> Bytes {
    [words(&[0x629f1980, expires]), blob(value)].concat()
}

fn migrate(dc: u32, value: &[u8]) -> Bytes {
    [words(&[0x068e9916, dc]), blob(value)].concat()
}

fn authorization(peer: i64, future: Option<&[u8]>) -> Bytes {
    [
        words(&[0x2ea2c0d4, if future.is_some() { 4 } else { 0 }]),
        future.map(blob).unwrap_or_default(),
        words(&[0xb1b8cc83, 0x400, 0]),
        long(peer),
    ]
    .concat()
}

fn success(authorization: Bytes) -> Bytes {
    [words(&[0x390d5c5e]), authorization].concat()
}

fn password(hint: Option<&str>) -> Bytes {
    [
        words(&[0x957b50fb, if hint.is_some() { 8 } else { 0 }]),
        hint.map(text).unwrap_or_default(),
        words(&[0xd45ab096, 0x004a8537]),
        blob(&[]),
    ]
    .concat()
}

fn observe(actions: Vec<Value>, replies: Value) -> Value {
    super::require_linked_backend();
    let inputs = [json!({"actions":actions,"replies":replies,"methods":METHODS})];
    batch("linked-login_transfer", &inputs).pop().unwrap()
}

fn requests(output: &Value, method: &str) -> Vec<Bytes> {
    serde_json::from_value(output["requests"][method].clone()).unwrap()
}

fn export() -> Value {
    json!(["export", [11, 12], false])
}

fn export_request() -> Bytes {
    [
        words(&[0xb7e085fe, 1]),
        text("fixture"),
        words(&[0x1cb5c415, 2]),
        long(11),
        long(12),
    ]
    .concat()
}

fn gave(value: Value) -> Value {
    json!([value, "done"])
}

fn failed(value: &str) -> Value {
    json!([["error", value]])
}

#[test]
fn exported_tokens_are_displayed_and_export_errors_are_classified() {
    let output = observe(
        vec![
            export(),
            export(),
            export(),
            export(),
            export(),
            json!(["state"]),
        ],
        json!({
            (EXPORT):[token(1_900_000_000, &[1, 2, 3]), "OTHER", "SESSION_PASSWORD_NEEDED", "SESSION_PASSWORD_NEEDED", success(words(&[0x44747e9a, 0]))],
            (PASSWORD):["FLOOD_WAIT_5", "OTHER"],
        }),
    );
    assert_eq!(
        output["trace"],
        json!([
            gave(json!(["token", [1, 2, 3], 1_900_000_000])),
            failed("generic"),
            failed("limitExceeded"),
            failed("generic"),
            failed("generic"),
            null,
        ])
    );
    assert_eq!(requests(&output, EXPORT), vec![export_request(); 5]);
    assert_eq!(requests(&output, PASSWORD), vec![words(&[0x548a30f5]); 2]);
}

#[test]
fn a_protected_account_moves_to_password_entry() {
    let output = observe(
        vec![
            export(),
            json!(["state"]),
            json!(["export", [], true]),
            json!(["state"]),
        ],
        json!({
            (EXPORT):["SESSION_PASSWORD_NEEDED", "SESSION_PASSWORD_NEEDED"],
            (PASSWORD):[password(Some("pet name")), password(None)],
        }),
    );
    assert_eq!(
        output["trace"],
        json!([
            gave(json!(["password", 2, true])),
            ["password", "pet name", null, true, false, false, 2],
            gave(json!(["password", 2, true])),
            ["password", "", null, true, false, true, 2],
        ])
    );
}

#[test]
fn an_immediately_accepted_token_authorizes_the_login_account() {
    let output = observe(
        vec![
            json!(["export", [], false]),
            json!(["state"]),
            json!(["contacts"]),
            json!(["current"]),
            json!(["futureToken"]),
        ],
        json!({(EXPORT):[success(authorization(501, Some(&[9, 9])))]}),
    );
    assert_eq!(
        output["trace"],
        json!([
            gave(json!(["loggedIn"])),
            ["authorized", 501, 2, true],
            false,
            [true, false],
            [9, 9],
        ])
    );
}

#[test]
fn a_migrating_token_is_imported_on_the_target_datacenter() {
    let case = |import: Value, password_reply: Value| {
        observe(
            vec![
                export(),
                json!(["state"]),
                json!(["current"]),
                json!(["futureToken"]),
            ],
            json!({(EXPORT):[migrate(4, &[5, 6, 7])],(IMPORT):[import],(PASSWORD):[password_reply]}),
        )
    };
    let unused = json!("UNUSED");
    let logged = case(
        json!(success(authorization(601, Some(&[8])))),
        unused.clone(),
    );
    assert_eq!(
        logged["trace"],
        json!([
            gave(json!(["loggedIn"])),
            ["authorized", 601, 4, true],
            [true, false],
            [8],
        ])
    );
    assert_eq!(
        requests(&logged, IMPORT),
        vec![[words(&[0x95ac5ce4]), blob(&[5, 6, 7])].concat()]
    );
    let retry = case(json!(token(1, &[4])), unused.clone());
    assert_eq!(
        retry["trace"],
        json!([gave(json!(["retry", 4, false])), null, [false, true], null])
    );
    let protected = case(json!("SESSION_PASSWORD_NEEDED"), json!(password(Some("h"))));
    assert_eq!(
        protected["trace"],
        json!([
            gave(json!(["password", 4, false])),
            ["password", "h", null, true, false, false, 4],
            [false, true],
            null,
        ])
    );
    for (import, reply, error) in [
        (
            json!("SESSION_PASSWORD_NEEDED"),
            json!("FLOOD_WAIT_1"),
            "limitExceeded",
        ),
        (json!("SESSION_PASSWORD_NEEDED"), json!("OTHER"), "generic"),
        (json!("OTHER"), unused.clone(), "generic"),
        (json!(success(words(&[0x44747e9a, 0]))), unused, "generic"),
    ] {
        let output = case(import, reply);
        assert_eq!(
            output["trace"],
            json!([failed(error), null, [false, true], null])
        );
    }
}

#[test]
fn approving_a_token_adds_the_returned_session() {
    let session = [
        words(&[0xad01d61d, 2 | 16]),
        long(77),
        text("Laptop"),
        text("macOS"),
        text("15.0"),
        words(&[9]),
        text("Telegram"),
        text("1.0"),
        words(&[100, 200]),
        text("192.0.2.1"),
        text("AE"),
        text("Dubai"),
    ]
    .concat();
    let output = observe(
        vec![json!(["approve", [1, 2]])],
        json!({(ACCEPT):[session]}),
    );
    let record = json!([
        77,
        "Laptop",
        "macOS",
        "15.0",
        9,
        "Telegram",
        "1.0",
        100,
        200,
        "192.0.2.1",
        "AE",
        "Dubai",
        output["trace"][0][0][0][12]
    ]);
    assert_eq!(
        output["trace"],
        json!([[gave(record.clone()), gave(json!([record]))]])
    );
    assert_eq!(
        requests(&output, ACCEPT),
        vec![[words(&[0xe894ad4d]), blob(&[1, 2])].concat()]
    );
    for (error, expected) in [
        ("AUTH_TOKEN_INVALID", "invalid"),
        ("AUTH_TOKEN_EXPIRED", "expired"),
        ("AUTH_TOKEN_ALREADY_ACCEPTED", "alreadyAccepted"),
        ("OTHER", "generic"),
    ] {
        let output = observe(vec![json!(["approve", []])], json!({(ACCEPT):[error]}));
        assert_eq!(output["trace"][0][0], failed(expected));
    }
}
