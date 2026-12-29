use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;

const PERSONAL: u32 = 0x9d2a81e3;
const PASSPORT: u32 = 0x3dac6a00;
const DRIVER: u32 = 0x06e425c4;
const ID_CARD: u32 = 0xa0d0744b;
const INTERNAL: u32 = 0x99a48f23;
const ADDRESS_TYPE: u32 = 0xcbe31e26;
const UTILITY: u32 = 0xfc36954e;
const BANK: u32 = 0x89137c0d;
const RENTAL: u32 = 0x8b883488;
const REGISTRATION: u32 = 0x99e3806a;
const TEMPORARY: u32 = 0xea02ec33;
const PHONE: u32 = 0xb320aadb;
const EMAIL: u32 = 0x8e3ca7ee;
const SECRET_ID: i64 = 1457169811911372200;
const SAVE: &str = "account.saveSecureValue";
const DELETE: &str = "account.deleteSecureValue";
const SEND_PHONE: &str = "account.sendVerifyPhoneCode";
const VERIFY_PHONE: &str = "account.verifyPhone";
const SEND_EMAIL: &str = "account.sendVerifyEmailCode";
const VERIFY_EMAIL: &str = "account.verifyEmail";
const CONFIG: &str = "help.getPassportConfig";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Bytes {
    let mut data = if value.len() < 254 {
        vec![value.len() as u8]
    } else {
        let length = (value.len() as u32).to_le_bytes();
        vec![254, length[0], length[1], length[2]]
    };
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn text(value: &str) -> Bytes {
    blob(value.as_bytes())
}

fn unhex(value: &str) -> Bytes {
    (0..value.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&value[i..i + 2], 16).unwrap())
        .collect()
}

fn hex(value: &[u8]) -> String {
    value.iter().map(|x| format!("{x:02x}")).collect()
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn yes() -> Bytes {
    words(&[0x997275b5])
}

fn reply(bytes: Bytes) -> Value {
    json!([hex(&bytes)])
}

fn observe(actions: Vec<Value>, replies: Value) -> Value {
    super::require_linked_backend();
    let methods = [
        SAVE,
        DELETE,
        SEND_PHONE,
        VERIFY_PHONE,
        SEND_EMAIL,
        VERIFY_EMAIL,
        CONFIG,
    ];
    let inputs = [json!({
        "secret": CONTEXT_SECRET,
        "id": SECRET_ID,
        "actions": actions,
        "replies": replies,
        "methods": methods,
    })];
    batch("linked-secureid_save", &inputs).pop().unwrap()
}

fn requests(output: &Value, method: &str) -> Vec<Bytes> {
    serde_json::from_value(output["requests"][method].clone()).unwrap()
}

fn gave(value: Value) -> Value {
    json!([value, "done"])
}

fn done() -> Value {
    json!(["done"])
}

fn failed(value: &str) -> Value {
    json!([["error", value]])
}

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn word(&mut self) -> u32 {
        let (head, tail) = self.0.split_at(4);
        self.0 = tail;
        u32::from_le_bytes(head.try_into().unwrap())
    }

    fn bytes(&mut self) -> Bytes {
        let (start, length) = if self.0[0] < 254 {
            (1, self.0[0] as usize)
        } else {
            (
                4,
                u32::from_le_bytes([self.0[1], self.0[2], self.0[3], 0]) as usize,
            )
        };
        let value = self.0[start..start + length].to_vec();
        self.0 = &self.0[(start + length + 3) & !3..];
        value
    }
}

fn remote_spec(id: i64) -> Value {
    json!({"remote": [id, id + 100, 1000, 2, 500, "aa", "bb"]})
}

fn uploaded_spec(id: i64) -> Value {
    json!({"uploaded": [id, 3, "sum", "cc", "dd"]})
}

fn remote_input(id: i64) -> Bytes {
    [words(&[0x5367e5be]), long(id), long(id + 100)].concat()
}

fn uploaded_input(id: i64) -> Bytes {
    [
        words(&[0x3334b0f0]),
        long(id),
        words(&[3]),
        text("sum"),
        blob(&[0xcc]),
        blob(&[0xdd]),
    ]
    .concat()
}

struct Case {
    spec: Value,
    kind: u32,
    flags: u32,
    stored: Option<Value>,
    tail: Bytes,
}

fn cases() -> Vec<Case> {
    let person = json!({"type": "personalDetails", "latin": ["Ann", "Lee", "B"], "native": ["A", "L", "m"],
        "birth": [5, 11, 1990], "text": ["AE", "GB", "female"]});
    let minimal = json!({"type": "personalDetails", "latin": ["Bo", "Ng", ""], "native": null,
        "birth": [12, 3, 2000], "text": ["US", "CA", "male"]});
    let native = json!({"type": "personalDetails", "latin": ["Bo", "Ng", ""], "native": ["B", "N", ""],
        "birth": [1, 2, 2000], "text": ["US", "CA", "male"]});
    let case = |spec, kind, flags, stored, tail| Case {
        spec,
        kind,
        flags,
        stored,
        tail,
    };
    vec![
        case(
            person,
            PERSONAL,
            1,
            Some(
                json!({"first_name": "Ann", "middle_name": "B", "last_name": "Lee",
                "first_name_native": "A", "middle_name_native": "m", "last_name_native": "L",
                "birth_date": "05.11.1990", "gender": "female", "country_code": "AE",
                "residence_country_code": "GB"}),
            ),
            vec![],
        ),
        case(
            minimal,
            PERSONAL,
            1,
            Some(
                json!({"first_name": "Bo", "last_name": "Ng", "birth_date": "12.03.2000",
                "gender": "male", "country_code": "US", "residence_country_code": "CA"}),
            ),
            vec![],
        ),
        case(
            native,
            PERSONAL,
            1,
            Some(
                json!({"first_name": "Bo", "last_name": "Ng", "first_name_native": "B",
                "last_name_native": "N", "birth_date": "01.02.2000", "gender": "male",
                "country_code": "US", "residence_country_code": "CA"}),
            ),
            vec![],
        ),
        case(
            json!({"type": "passport", "number": "P1", "expiry": [1, 2, 2030],
                "files": [remote_spec(1), uploaded_spec(2)], "translations": [uploaded_spec(3)],
                "selfie": remote_spec(4), "front": uploaded_spec(5)}),
            PASSPORT,
            91,
            Some(json!({"document_no": "P1", "expiry_date": "01.02.2030"})),
            [
                uploaded_input(5),
                remote_input(4),
                vector(&[uploaded_input(3)]),
                vector(&[remote_input(1), uploaded_input(2)]),
            ]
            .concat(),
        ),
        case(
            json!({"type": "internalPassport", "number": "I1", "expiry": [2, 3, 2032]}),
            INTERNAL,
            1,
            Some(json!({"document_no": "I1", "expiry_date": "02.03.2032"})),
            vec![],
        ),
        case(
            json!({"type": "driversLicense", "number": "D1", "expiry": [10, 10, 2031],
                "files": [remote_spec(1)], "translations": [remote_spec(2)],
                "selfie": remote_spec(3), "front": remote_spec(4), "back": remote_spec(5)}),
            DRIVER,
            95,
            Some(json!({"document_no": "D1", "expiry_date": "10.10.2031"})),
            [
                remote_input(4),
                remote_input(5),
                remote_input(3),
                vector(&[remote_input(2)]),
                vector(&[remote_input(1)]),
            ]
            .concat(),
        ),
        case(
            json!({"type": "idCard", "number": "C1", "expiry": [4, 5, 2033], "files": [remote_spec(1)], "back": remote_spec(2)}),
            ID_CARD,
            21,
            Some(json!({"document_no": "C1", "expiry_date": "04.05.2033"})),
            [remote_input(2), vector(&[remote_input(1)])].concat(),
        ),
        case(
            json!({"type": "address", "text": ["1 Main", "Flat 2", "City", "State", "AE", "00"]}),
            ADDRESS_TYPE,
            1,
            Some(
                json!({"street_line1": "1 Main", "street_line2": "Flat 2", "city": "City",
                "state": "State", "country_code": "AE", "post_code": "00"}),
            ),
            vec![],
        ),
        case(
            json!({"type": "address", "text": ["1 Main", "", "City", "", "AE", ""]}),
            ADDRESS_TYPE,
            1,
            Some(
                json!({"street_line1": "1 Main", "city": "City", "state": "",
                "country_code": "AE", "post_code": ""}),
            ),
            vec![],
        ),
        case(
            json!({"type": "passportRegistration", "files": [remote_spec(1)], "translations": [remote_spec(2)]}),
            REGISTRATION,
            81,
            Some(json!({})),
            [vector(&[remote_input(2)]), vector(&[remote_input(1)])].concat(),
        ),
        case(
            json!({"type": "temporaryRegistration", "files": [remote_spec(1)]}),
            TEMPORARY,
            17,
            Some(json!({})),
            vector(&[remote_input(1)]),
        ),
        case(
            json!({"type": "utilityBill", "translations": [remote_spec(1)]}),
            UTILITY,
            65,
            Some(json!({})),
            vector(&[remote_input(1)]),
        ),
        case(
            json!({"type": "bankStatement"}),
            BANK,
            1,
            Some(json!({})),
            vec![],
        ),
        case(
            json!({"type": "rentalAgreement", "files": [uploaded_spec(1)]}),
            RENTAL,
            17,
            Some(json!({})),
            vector(&[uploaded_input(1)]),
        ),
        case(
            json!({"type": "phone", "text": ["+1"]}),
            PHONE,
            32,
            None,
            [words(&[0x7d6099dd]), text("+1")].concat(),
        ),
        case(
            json!({"type": "email", "text": ["a@b.c"]}),
            EMAIL,
            32,
            None,
            [words(&[0x21ec5a5f]), text("a@b.c")].concat(),
        ),
    ]
}

#[test]
fn saving_replaces_the_type_with_an_encrypted_value() {
    let cases = cases();
    let count = cases.len();
    let actions = cases
        .iter()
        .map(|case| json!(["save", case.spec, []]))
        .collect();
    let output = observe(
        actions,
        json!({
            (DELETE): vec![reply(yes()); count],
            (SAVE): vec!["OTHER"; count],
        }),
    );
    assert_eq!(
        output["trace"],
        json!(vec![json!([failed("generic"), []]); count])
    );
    let deletes: Vec<Bytes> = cases
        .iter()
        .map(|case| [words(&[0xb880bc4b]), vector(&[words(&[case.kind])])].concat())
        .collect();
    assert_eq!(requests(&output, DELETE), deletes);
    let saves = requests(&output, SAVE);
    assert_eq!(saves.len(), count);
    let mut opens = Vec::new();
    let mut plain = Vec::new();
    for (case, request) in cases.iter().zip(&saves) {
        let mut reader = Reader(request);
        assert_eq!(
            [reader.word(), reader.word(), reader.word(), reader.word()],
            [0x899fe31d, 0xdb21d0a7, case.flags, case.kind]
        );
        if let Some(stored) = &case.stored {
            assert_eq!(reader.word(), 0x8aeabec3);
            let (data, hash, secret) = (reader.bytes(), reader.bytes(), reader.bytes());
            assert_eq!(data.len() % 16, 0);
            assert_eq!(hash.len(), 32);
            assert_eq!(secret.len(), 32);
            opens.push(json!(["open", hex(&data), hex(&hash), hex(&secret)]));
            plain.push(stored.clone());
        }
        assert_eq!(reader.0, [case.tail.clone(), long(SECRET_ID)].concat());
    }
    let opened = observe(opens, json!({}));
    assert_eq!(opened["trace"], json!(plain));
}

fn phone_value(number: &str) -> Bytes {
    [
        words(&[0x187fa0ca, 32, PHONE, 0x7d6099dd]),
        text(number),
        blob(&[2]),
    ]
    .concat()
}

fn email_value(email: &str) -> Bytes {
    [
        words(&[0x187fa0ca, 32, EMAIL, 0x21ec5a5f]),
        text(email),
        blob(&[2]),
    ]
    .concat()
}

fn contact(kind: &str, value: &str) -> Value {
    json!({
        "value": [kind, value],
        "errors": [],
        "files": [],
        "translations": [],
        "selfie": null,
        "front": null,
        "back": null,
        "data": null,
        "hash": "02",
    })
}

#[test]
fn save_answers_are_decoded_and_save_errors_are_classified() {
    let spec = json!({"type": "phone", "text": ["+1"]});
    let save = || json!(["save", spec, []]);
    let empty = [words(&[0x187fa0ca, 0, PHONE]), blob(&[2])].concat();
    let output = observe(
        (0..7).map(|_| save()).collect(),
        json!({
            (DELETE): ["APP_VERSION_OUTDATED", reply(yes()), reply(yes()), reply(yes()), reply(yes()), reply(yes()), reply(yes())],
            (SAVE): [
                reply(phone_value("+1")),
                "PHONE_VERIFICATION_NEEDED",
                "EMAIL_VERIFICATION_NEEDED",
                "APP_VERSION_OUTDATED",
                "OTHER",
                reply(empty),
                reply(phone_value("+9")),
            ],
        }),
    );
    let result = |value: Value| json!([value, []]);
    assert_eq!(
        output["trace"],
        json!([
            result(gave(contact("phone", "+1"))),
            result(failed("verificationRequired")),
            result(failed("verificationRequired")),
            result(failed("versionOutdated")),
            result(failed("generic")),
            result(failed("generic")),
            result(gave(contact("phone", "+9"))),
        ])
    );
}

#[test]
fn uploaded_bytes_are_kept_for_the_files_the_server_returns() {
    let file = |id: i64, pair: [&str; 2]| {
        [
            words(&[0x7d09c27e]),
            long(id),
            long(id + 100),
            long(1000),
            words(&[2, 500]),
            blob(&unhex(pair[0])),
            blob(&unhex(pair[1])),
        ]
        .concat()
    };
    let value = [
        words(&[0x187fa0ca, 17, PASSPORT, 0x8aeabec3]),
        blob(&unhex(DOCUMENT.data)),
        blob(&unhex(DOCUMENT.hash)),
        blob(&unhex(DOCUMENT.secret)),
        vector(&[file(1, FILE_4), file(2, FILE_5)]),
        blob(&[3]),
    ]
    .concat();
    let output = observe(
        vec![json!([
            "save",
            {"type": "passport", "number": "X1"},
            [[FILE_4[0], "01020304"]]
        ])],
        json!({(DELETE): [reply(yes())], (SAVE): [reply(value)]}),
    );
    assert_eq!(
        output["trace"][0][0][0]["files"],
        json!([[FILE_4[0], FILE_SECRET], [FILE_5[0], FILE_SECRET]])
    );
    assert_eq!(output["trace"][0][1], json!(["01020304", null]));
}

#[test]
fn deleting_values_classifies_errors() {
    let output = observe(
        vec![
            json!(["delete", [11]]),
            json!(["delete", [12]]),
            json!(["delete", []]),
        ],
        json!({(DELETE): [reply(yes()), "APP_VERSION_OUTDATED", "OTHER"]}),
    );
    assert_eq!(
        output["trace"],
        json!([done(), failed("versionOutdated"), failed("generic")])
    );
    assert_eq!(
        requests(&output, DELETE),
        vec![
            [words(&[0xb880bc4b]), vector(&[words(&[PHONE])])].concat(),
            [words(&[0xb880bc4b]), vector(&[words(&[EMAIL])])].concat(),
            [words(&[0xb880bc4b]), vector(&[])].concat(),
        ]
    );
}

fn changed(base: &Value, key: &str, value: Value) -> Value {
    let mut result = base.clone();
    result[key] = value;
    result
}

fn full_document(kind: &str) -> Value {
    json!({"type": kind, "number": "N", "expiry": [1, 1, 2030], "files": [remote_spec(1)],
        "translations": [remote_spec(2)], "selfie": remote_spec(3), "front": remote_spec(4),
        "back": remote_spec(5)})
}

#[test]
fn values_are_equal_only_when_every_part_matches() {
    let mut pairs: Vec<(Value, Value, bool)> = Vec::new();
    for (kind, two_sided) in [
        ("passport", false),
        ("internalPassport", false),
        ("driversLicense", true),
        ("idCard", true),
    ] {
        let base = full_document(kind);
        pairs.push((base.clone(), base.clone(), true));
        let mut fields = vec![
            ("number", json!("M")),
            ("expiry", json!(null)),
            ("files", json!([])),
            ("translations", json!([])),
            ("selfie", json!(null)),
            ("front", remote_spec(9)),
        ];
        if two_sided {
            fields.push(("back", json!(null)));
        }
        for (key, value) in fields {
            pairs.push((base.clone(), changed(&base, key, value), false));
        }
    }
    for kind in [
        "utilityBill",
        "bankStatement",
        "rentalAgreement",
        "passportRegistration",
        "temporaryRegistration",
    ] {
        let base = full_document(kind);
        pairs.push((base.clone(), base.clone(), true));
        pairs.push((base.clone(), changed(&base, "files", json!([])), false));
        pairs.push((
            base.clone(),
            changed(&base, "translations", json!([])),
            false,
        ));
    }
    let address = json!({"type": "address", "text": ["1", "2", "3", "4", "5", "6"]});
    pairs.push((address.clone(), address.clone(), true));
    for index in 0..6 {
        let mut other = address.clone();
        other["text"][index] = json!("x");
        pairs.push((address.clone(), other, false));
    }
    for kind in ["phone", "email"] {
        let base = json!({"type": kind, "text": ["a"]});
        pairs.push((base.clone(), base.clone(), true));
        pairs.push((base.clone(), changed(&base, "text", json!(["b"])), false));
    }
    let files = |value: Value| json!({"type": "utilityBill", "files": [value]});
    pairs.push((files(uploaded_spec(1)), files(uploaded_spec(1)), true));
    pairs.push((files(uploaded_spec(1)), files(uploaded_spec(2)), false));
    pairs.push((files(uploaded_spec(1)), files(remote_spec(1)), false));
    pairs.push((files(remote_spec(1)), files(uploaded_spec(1)), false));
    pairs.push((files(remote_spec(1)), files(remote_spec(2)), false));
    let actions = pairs
        .iter()
        .map(|(a, b, _)| json!(["equal", a, b]))
        .collect();
    let output = observe(actions, json!({}));
    let expected: Vec<Value> = pairs.iter().map(|(_, _, x)| json!([x, x])).collect();
    assert_eq!(output["trace"], json!(expected));
}

#[test]
fn values_report_their_key_documents_and_extra_requirements() {
    let person = |native: Value| {
        json!({"type": "personalDetails", "latin": ["a", "b", ""], "native": native,
            "birth": [1, 1, 2000], "text": ["AE", "AE", "male"]})
    };
    let pages = |kind: &str| json!({"type": kind, "files": [remote_spec(1)], "translations": [remote_spec(2)]});
    let specs = [
        person(json!(["n", "m", ""])),
        person(json!(["n", "", ""])),
        person(json!(null)),
        full_document("passport"),
        full_document("internalPassport"),
        full_document("driversLicense"),
        full_document("idCard"),
        json!({"type": "passport", "number": "1"}),
        json!({"type": "address", "text": ["1", "2", "3", "4", "5", "6"]}),
        pages("utilityBill"),
        pages("bankStatement"),
        pages("rentalAgreement"),
        pages("passportRegistration"),
        pages("temporaryRegistration"),
        json!({"type": "phone", "text": ["1"]}),
        json!({"type": "email", "text": ["1"]}),
    ];
    let actions = specs.iter().map(|x| json!(["describe", x])).collect();
    let output = observe(actions, json!({}));
    assert_eq!(
        output["trace"],
        json!([
            [0, 0, true, false, false],
            [0, 0, false, false, false],
            [0, 0, false, false, false],
            [1, 4, false, true, true],
            [2, 4, false, true, true],
            [3, 5, false, true, true],
            [4, 5, false, true, true],
            [1, 0, false, false, false],
            [5, 0, false, false, false],
            [6, 2, false, false, true],
            [7, 2, false, false, true],
            [8, 2, false, false, true],
            [9, 2, false, false, true],
            [10, 2, false, false, true],
            [11, 0, false, false, false],
            [12, 0, false, false, false],
        ])
    );
}

fn sent_code() -> Bytes {
    [
        words(&[0x5e002502, 6, 0xc000bba2, 5]),
        text("ph"),
        words(&[0x741cd3e3, 60]),
    ]
    .concat()
}

#[test]
fn a_phone_number_is_confirmed_and_then_saved() {
    let success = [
        words(&[0x2390fe44, 0x2ea2c0d4, 0, 0xb1b8cc83, 0, 0]),
        long(1),
    ]
    .concat();
    let output = observe(
        vec![
            json!(["preparePhone", "+5", 10]),
            json!(["preparePhone", "+5", 10]),
            json!(["preparePhone", "+5", 10]),
            json!(["preparePhone", "+5", 1]),
            json!(["commitPhone", "1"]),
            json!(["commitPhone", "2"]),
            json!(["commitPhone", "3"]),
            json!(["commitPhone", "4"]),
            json!(["commitPhone", "5"]),
        ],
        json!({
            (SEND_PHONE): [reply(sent_code()), "FLOOD_WAIT_1", "OTHER", reply(success)],
            (VERIFY_PHONE): ["FLOOD_WAIT_1", "PHONE_CODE_INVALID", "OTHER", reply(yes()), reply(yes())],
            (DELETE): [reply(yes()), reply(yes())],
            (SAVE): ["OTHER", reply(phone_value("+5"))],
        }),
    );
    assert_eq!(
        output["trace"],
        json!([
            gave(json!(["sms(length: 5)", "call", 60])),
            failed("flood"),
            failed("generic"),
            ["pending"],
            failed("flood"),
            failed("invalid"),
            failed("generic"),
            failed("generic"),
            gave(contact("phone", "+5")),
        ])
    );
    assert_eq!(
        requests(&output, SEND_PHONE)[0],
        [words(&[0xa5a356f9]), text("+5"), words(&[0xf1313709, 0])].concat()
    );
    assert_eq!(
        requests(&output, VERIFY_PHONE)[0],
        [words(&[0x4dd3a7f6]), text("+5"), text("ph"), text("1")].concat()
    );
}

#[test]
fn an_email_address_is_confirmed_and_then_saved() {
    let sent = [words(&[0x811f854f]), text("a*@b"), words(&[6])].concat();
    let verified = [words(&[0x2b96cd1b]), text("e@x")].concat();
    let output = observe(
        vec![
            json!(["prepareEmail", "e@x"]),
            json!(["prepareEmail", "e@x"]),
            json!(["prepareEmail", "e@x"]),
            json!(["prepareEmail", "e@x"]),
            json!(["commitEmail", "1"]),
            json!(["commitEmail", "2"]),
            json!(["commitEmail", "3"]),
            json!(["commitEmail", "4"]),
        ],
        json!({
            (SEND_EMAIL): [reply(sent), "FLOOD_WAIT_1", "EMAIL_INVALID", "OTHER"],
            (VERIFY_EMAIL): ["FLOOD_WAIT_1", "OTHER", reply(verified.clone()), reply(verified)],
            (DELETE): [reply(yes()), reply(yes())],
            (SAVE): ["OTHER", reply(email_value("e@x"))],
        }),
    );
    assert_eq!(
        output["trace"],
        json!([
            gave(json!(6)),
            failed("flood"),
            failed("invalidEmail"),
            failed("generic"),
            failed("flood"),
            failed("generic"),
            failed("generic"),
            gave(contact("email", "e@x")),
        ])
    );
    assert_eq!(
        requests(&output, SEND_EMAIL)[0],
        [words(&[0x98e037bb, 0xbbf51685]), text("e@x")].concat()
    );
    assert_eq!(
        requests(&output, VERIFY_EMAIL)[0],
        [words(&[0x032da4cf, 0xbbf51685, 0x922e55a9]), text("1")].concat()
    );
}

#[test]
fn passport_configuration_is_cached_by_hash() {
    let config = |hash: u32, json: &str| {
        reply([words(&[0xa098d6af, hash, 0x7d748d04]), text(json)].concat())
    };
    let output = observe(
        vec![
            json!(["config"]),
            json!(["config"]),
            json!(["config"]),
            json!(["config"]),
        ],
        json!({(CONFIG): [
            config(5, "{\"AE\":\"ar\"}"),
            reply(words(&[0xbfb9f457])),
            config(6, "not json"),
            reply(words(&[0xbfb9f457])),
        ]}),
    );
    assert_eq!(
        output["trace"],
        json!([
            gave(json!({"AE": "ar"})),
            gave(json!({"AE": "ar"})),
            gave(json!({})),
            gave(json!({})),
        ])
    );
    let request = |hash: u32| words(&[0xc661ad08, hash]);
    assert_eq!(
        requests(&output, CONFIG),
        vec![request(0), request(5), request(5), request(6)]
    );
}

#[test]
fn value_access_contexts_derive_their_id_from_the_secret() {
    let output = observe(vec![json!(["accessContext"])], json!({}));
    let trace = &output["trace"][0];
    assert_eq!(trace[0], json!(""));
    assert_eq!(trace[1], json!(0));
    let secret = unhex(trace[2].as_str().unwrap());
    assert_eq!(secret.len(), 32);
    assert_eq!(secret.iter().map(|x| u32::from(*x)).sum::<u32>() % 255, 239);
    let digest = unhex(trace[4].as_str().unwrap());
    assert_eq!(digest.len(), 64);
    assert_eq!(
        trace[3],
        json!(i64::from_le_bytes(digest[56..].try_into().unwrap()))
    );
    assert_eq!(
        trace.as_array().unwrap()[5..],
        [json!(true), json!(false), json!(false)]
    );
}

#[test]
fn engine_access_reports_password_failures() {
    let unprotected = [words(&[0x957b50fb, 0, 0xd45ab096, 0x004a8537]), blob(&[])].concat();
    let output = observe(
        vec![
            json!(["access", "p"]),
            json!(["access", "p"]),
            json!(["access", "p"]),
        ],
        json!({"account.getPassword": ["FLOOD_WAIT_1", "OTHER", reply(unprotected)]}),
    );
    let password = |kind: &str| {
        failed(&format!(
            "passwordError(AuthorizationPasswordVerificationError.{kind})"
        ))
    };
    assert_eq!(
        output["trace"],
        json!([
            password("limitExceeded"),
            password("generic"),
            password("generic")
        ])
    );
}
const CONTEXT_SECRET: &str = "0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1ffd";
const FILE_SECRET: &str = "0505050505050505050505050505050505050505050505050505050505050554";
const FILE_4: [&str; 2] = [
    "a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4a4",
    "bd61588e51d07fc841806fc8aedb8e7c6130f2e4c9fa566633012cc0f3f7cab1",
];
const FILE_5: [&str; 2] = [
    "a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5",
    "843693302a136e0af958aefe90bfb243c737e1fce1d0c50550bfcb7314f569b3",
];
const DOCUMENT: Sealed = Sealed {
    data: "e5411aef180551473c0cf25f516aa80e889650c90dedbbc82a734169486493b73c0512f5180fdba115536c09b0e24001",
    hash: "f8958697b58138558f8f0acdfef66f7a8a3b273b749f1531e445403601e3e350",
    secret: "28f620921148590d5a7158ba210e9270a667656213793a5fc629a238208d6227",
};

struct Sealed {
    data: &'static str,
    hash: &'static str,
    secret: &'static str,
}
