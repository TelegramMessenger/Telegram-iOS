use crate::common::batch;
use serde_json::{json, Map, Value};

type Bytes = Vec<u8>;

const OK: &str = "=b5757299";
const KINDS: [(&str, u32, &str); 13] = [
    ("personalDetails", 0x9d2a81e3, "personal_details"),
    ("passport", 0x3dac6a00, "passport"),
    ("internalPassport", 0x99a48f23, "internal_passport"),
    ("driversLicense", 0x06e425c4, "driver_license"),
    ("idCard", 0xa0d0744b, "identity_card"),
    ("address", 0xcbe31e26, "address"),
    ("passportRegistration", 0x99e3806a, "passport_registration"),
    (
        "temporaryRegistration",
        0xea02ec33,
        "temporary_registration",
    ),
    ("bankStatement", 0x89137c0d, "bank_statement"),
    ("utilityBill", 0xfc36954e, "utility_bill"),
    ("rentalAgreement", 0x8b883488, "rental_agreement"),
    ("phone", 0xb320aadb, "phone"),
    ("email", 0x8e3ca7ee, "email"),
];
const UNFILTERED: [&str; 4] = ["personalDetails", "address", "phone", "email"];
const TWO_SIDED_REQUESTS: [&str; 4] = ["passport", "internalPassport", "driversLicense", "idCard"];

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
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

fn hex(value: &[u8]) -> String {
    value.iter().map(|x| format!("{x:02x}")).collect()
}

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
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

fn observe(actions: Vec<Value>, replies: Value) -> Value {
    super::require_linked_backend();
    let inputs = [json!({"actions": actions, "replies": replies})];
    batch("linked-secureid_grant", &inputs).pop().unwrap()
}

fn full(kind: &str) -> Value {
    json!({
        "type": kind,
        "files": [["616161", "626262"]],
        "translations": [["636363", "646464"]],
        "selfie": ["656565", "666666"],
        "front": ["676767", "686868"],
        "back": ["616161", "686868"],
        "data": ["626262", "636363"],
        "opaque": "0102",
    })
}

fn credentials(translation: bool, selfie: bool) -> Value {
    let mut result = json!({
        "data": {"data_hash": "YmJi", "secret": "Y2Nj"},
        "files": [{"file_hash": "YWFh", "secret": "YmJi"}],
        "front_side": {"file_hash": "Z2dn", "secret": "aGho"},
        "reverse_side": {"file_hash": "YWFh", "secret": "aGho"},
    });
    if translation {
        result["translation"] = json!([{"file_hash": "Y2Nj", "secret": "ZGRk"}]);
    }
    if selfie {
        result["selfie"] = json!({"file_hash": "ZWVl", "secret": "ZmZm"});
    }
    result
}

fn requested(selfie: bool, translation: bool) -> Vec<Value> {
    let mut fields = vec![
        json!(["just", ["phone"]]),
        json!(["just", ["email"]]),
        json!(["just", ["address"]]),
        json!(["just", ["personalDetails", true]]),
    ];
    for (kind, _, _) in KINDS {
        if UNFILTERED.contains(&kind) {
            continue;
        }
        let value = if TWO_SIDED_REQUESTS.contains(&kind) {
            json!([kind, selfie, translation])
        } else {
            json!([kind, translation])
        };
        fields.push(json!(["just", value]));
    }
    fields
}

fn grant(payload: &str, nonce: &str, values: Vec<Value>, fields: Vec<Value>) -> Value {
    json!(["grant", 0, 4242, "key", "scope", payload, nonce, values, fields, true])
}

fn secure_data(translation: bool, selfie: bool, registration_translation: bool) -> Value {
    let mut result = Map::new();
    for (kind, _, name) in KINDS {
        let value = if UNFILTERED.contains(&kind) {
            credentials(true, true)
        } else if TWO_SIDED_REQUESTS.contains(&kind) {
            credentials(translation, selfie)
        } else {
            credentials(registration_translation, false)
        };
        result.insert(name.to_string(), value);
    }
    Value::Object(result)
}

struct Sent {
    data: Bytes,
    hash: Bytes,
    secret: Bytes,
}

fn parse(request: &[u8], hashes: &[u32]) -> Sent {
    let mut head = [
        words(&[0xf3ed4c73, 4242, 0]),
        blob(b"scope"),
        blob(b"key"),
        words(&[0x1cb5c415, hashes.len() as u32]),
    ]
    .concat();
    for kind in hashes {
        head.extend([words(&[0xed1ecdb0, *kind]), blob(&[1, 2])].concat());
    }
    head.extend(words(&[0x33f0ea47]));
    assert_eq!(request[..head.len()], head[..]);
    let mut reader = Reader(&request[head.len()..]);
    let (data, hash, secret) = (reader.bytes(), reader.bytes(), reader.bytes());
    assert_eq!(reader.0.len(), 0);
    Sent { data, hash, secret }
}

fn open(output: &Value, hashes: &[Vec<u32>]) -> Vec<Value> {
    let requests: Vec<Bytes> = serde_json::from_value(output["requests"].clone()).unwrap();
    assert_eq!(requests.len(), hashes.len());
    let actions = requests
        .iter()
        .zip(hashes)
        .map(|(request, hashes)| {
            let sent = parse(request, hashes);
            assert_eq!(sent.data.len() % 16, 0);
            assert_eq!(sent.hash.len(), 32);
            assert_eq!(sent.secret.len(), 32);
            assert_eq!(
                sent.secret.iter().map(|x| u32::from(*x)).sum::<u32>() % 255,
                239
            );
            json!(["open", hex(&sent.data), hex(&sent.hash), hex(&sent.secret)])
        })
        .collect();
    serde_json::from_value(observe(actions, json!([]))["trace"].clone()).unwrap()
}

#[test]
fn credentials_list_every_value_and_drop_what_was_not_requested() {
    let values: Vec<Value> = KINDS.iter().map(|(kind, _, _)| full(kind)).collect();
    let nothing = vec![json!(["just", ["phone"]])];
    let first_match_wins = vec![
        json!([
            "oneOf",
            [["passport", false, false], ["idCard", true, true]]
        ]),
        json!(["just", ["passport", true, true]]),
    ];
    let pair = vec![full("passport"), full("idCard")];
    let output = observe(
        vec![
            grant(
                "7061796c6f6164",
                "6e6f6e6365",
                values.clone(),
                requested(false, false),
            ),
            grant("7061796c6f6164", "", values.clone(), requested(true, true)),
            grant("", "6e6f6e6365", values.clone(), requested(true, false)),
            grant("ff", "ff", values, nothing),
            grant("", "", pair, first_match_wins),
        ],
        json!([OK, OK, OK, OK, OK]),
    );
    assert_eq!(output["trace"], json!(vec![["done"]; 5]));
    assert_eq!(output["keys"], json!(vec!["key"; 5]));
    let all: Vec<u32> = KINDS.iter().map(|x| x.1).collect();
    let opened = open(
        &output,
        &[
            all.clone(),
            all.clone(),
            all.clone(),
            all,
            vec![KINDS[1].1, KINDS[4].1],
        ],
    );
    assert_eq!(
        opened[0],
        json!({"secure_data": secure_data(false, false, false), "payload": "payload", "nonce": "nonce"})
    );
    assert_eq!(
        opened[1],
        json!({"secure_data": secure_data(true, true, true), "payload": "payload"})
    );
    assert_eq!(
        opened[2],
        json!({"secure_data": secure_data(false, true, false), "nonce": "nonce"})
    );
    let mut everything = Map::new();
    for (_, _, name) in KINDS {
        everything.insert(name.to_string(), credentials(true, true));
    }
    assert_eq!(opened[3], json!({"secure_data": everything}));
    assert_eq!(
        opened[4],
        json!({"secure_data": {
            "passport": credentials(false, false),
            "identity_card": credentials(true, true),
        }})
    );
}

#[test]
fn values_without_documents_are_left_out_of_the_credentials() {
    let bare = json!({"type": "phone", "opaque": "0102"});
    let output = observe(vec![grant("", "", vec![bare], vec![])], json!([OK]));
    assert_eq!(output["trace"], json!([["done"]]));
    assert_eq!(
        open(&output, &[vec![KINDS[11].1]]),
        vec![json!({"secure_data": {}})]
    );
}

#[test]
fn access_is_refused_for_non_users_failed_encryption_and_server_errors() {
    let request = |namespace: i32, rsa: bool| {
        json!([
            "grant",
            namespace,
            4242,
            "key",
            "scope",
            "",
            "",
            [],
            [],
            rsa
        ])
    };
    let output = observe(
        vec![request(2, true), request(0, false), request(0, true)],
        json!(["PUBLIC_KEY_INVALID"]),
    );
    let failed = json!([["error", "generic"]]);
    assert_eq!(output["trace"], json!([failed, failed, failed]));
    assert_eq!(output["keys"], json!(["key", "key"]));
    assert_eq!(output["requests"].as_array().unwrap().len(), 1);
}
