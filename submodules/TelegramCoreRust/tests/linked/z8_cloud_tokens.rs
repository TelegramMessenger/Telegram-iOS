use serde_json::{json, Value};

type Bytes = Vec<u8>;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn units(value: &str) -> Vec<u16> {
    value.encode_utf16().collect()
}

const ALPHABET: &[u8; 26] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZ";

fn cloud_entry(index: usize) -> String {
    format!("AAA{}", ALPHABET[index] as char)
}

fn cloud_bytes(index: usize) -> Bytes {
    vec![0, 0, index as u8]
}

#[test]
fn login_tokens_merge_cloud_values_and_resend_ignores_success_and_foreign_states() {
    super::require_linked_backend();
    let many: Vec<Vec<u16>> = (0..22).map(|i| units(&cloud_entry(i))).collect();
    let sms_sent = [words(&[0x5e002502, 0, 0xc000bba2, 5]), text("h1")].concat();
    let success = words(&[0x2390fe44, 0x44747e9a, 0]);
    let inputs = vec![
        json!({
            "kind": "store",
            "cloud": [units("AQI="), units("%%%"), vec![0xd800u16], units("AwQ="), units("AQI=")],
            "local": [[9, 9]],
            "token": [7, 7],
            "methods": []
        }),
        json!({"kind": "store", "cloud": many, "local": [], "token": [255], "methods": []}),
        json!({"kind": "store", "local": [[9, 9]], "token": [7, 7], "methods": []}),
        json!({
            "kind": "send",
            "cloud": [units("AQI="), units("%%%"), vec![0xd800u16], units("AwQ="), units("AQI=")],
            "local": [[9, 9]],
            "replies": {"auth.sendCode": [sms_sent]},
            "methods": ["auth.sendCode"]
        }),
        json!({
            "kind": "resend",
            "seed": "code",
            "replies": {"auth.resendCode": [success]},
            "methods": ["auth.resendCode"]
        }),
        json!({"kind": "resend", "seed": "password", "methods": ["auth.resendCode"]}),
    ];
    let out = crate::common::batch("linked-z8_cloud_tokens", &inputs);

    let mut twenty: Vec<Value> = vec![json!([255])];
    let mut twenty_cloud: Vec<Value> = vec![json!("/w==")];
    for index in (3..22).rev() {
        twenty.push(json!(cloud_bytes(index)));
        twenty_cloud.push(json!(cloud_entry(index)));
    }
    let send_request = [
        words(&[0xa677244f]),
        text("+100"),
        words(&[7]),
        text("hash"),
        words(&[0xf1313709, 96, 0x1cb5c415, 0]),
    ]
    .concat();
    let resend_request = [words(&[0xcae47523, 0]), text("+100"), text("h0")].concat();
    let seeded_code = json!(["code", "+100", "sms(length: 5)", "h0", 60, 1, true]);

    assert_eq!(
        out,
        vec![
            json!({
                "local": [[7, 7], [3, 4], [1, 2]],
                "cloudWrites": [["Bwc=", "AwQ=", "AQI="]],
                "requests": []
            }),
            json!({"local": twenty, "cloudWrites": [twenty_cloud], "requests": []}),
            json!({"local": [[7, 7]], "cloudWrites": [["Bwc="]], "requests": []}),
            json!({
                "outcome": [["sent", true], "done"],
                "local": [[9, 9]],
                "state": ["code", "+100", "sms(length: 5)", "h1", null, null, true],
                "cloudWrites": [],
                "requests": [[send_request]]
            }),
            json!({
                "outcome": ["value", "done"],
                "state": seeded_code,
                "cloudWrites": [],
                "requests": [[resend_request]]
            }),
            json!({
                "outcome": ["done"],
                "state": ["password", "h"],
                "cloudWrites": [],
                "requests": [[]]
            }),
        ]
    );
}
