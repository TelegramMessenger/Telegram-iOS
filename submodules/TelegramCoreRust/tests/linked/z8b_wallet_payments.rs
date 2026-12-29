use crate::common::batch;
use serde_json::{json, Value};

fn int(value: i32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn bytes_tl(data: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    if data.len() < 254 {
        out.push(data.len() as u8);
    } else {
        out.push(254);
        let len = data.len();
        out.push((len & 0xff) as u8);
        out.push(((len >> 8) & 0xff) as u8);
        out.push(((len >> 16) & 0xff) as u8);
    }
    out.extend_from_slice(data);
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn text(value: &str) -> Vec<u8> {
    bytes_tl(value.as_bytes())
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

fn hex(bytes: Vec<u8>) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn channel(id: i64, title: &str) -> Vec<u8> {
    tl(
        0x7ad15240,
        &[
            int((1 << 13) | (1 << 5)),
            int(0),
            long(id),
            long(7),
            text(title),
            tl(0x37c1011c, &[]),
            int(100),
        ],
    )
}

fn account_password_srp() -> Vec<u8> {
    let mut p = vec![0xffu8; 256];
    p[0] = 0xc7;
    let mut srp_b = vec![0x11u8; 256];
    srp_b[0] = 0x10;
    let algo = tl(
        0x3a912d4a,
        &[
            bytes_tl(&[1, 2, 3, 4]),
            bytes_tl(&[5, 6, 7, 8]),
            int(3),
            bytes_tl(&p),
        ],
    );
    tl(
        0x957b50fb,
        &[
            int(1 << 2),
            algo,
            bytes_tl(&srp_b),
            long(42),
            tl(0xd45ab096, &[]),
            tl(0x004a8537, &[]),
            bytes_tl(&[9, 9, 9, 9]),
        ],
    )
}

fn wallet_secret_phrase_parts() -> Vec<u8> {
    tl(
        0xe6d0ef01,
        &[text("tok-srp"), list(&[int(2), int(4), int(5)])],
    )
}

fn saved_page(count: i32, next: Option<&str>) -> Vec<u8> {
    let mut parts = vec![int(i32::from(next.is_some())), int(count), list(&[])];
    if let Some(next) = next {
        parts.push(text(next));
    }
    parts.push(list(&[]));
    parts.push(list(&[]));
    tl(0x95f389b1, &parts)
}

fn saved_request(offset: &str) -> Vec<u8> {
    tl(
        0xd3f89908,
        &[
            int(0),
            tl(0xdde8a54c, &[long(1000), long(2000)]),
            text(offset),
            int(36),
        ],
    )
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    batch("linked-z8b_wallet_payments", inputs)
}

#[test]
fn wallet_export_answers_a_password_request_with_an_srp_proof() {
    let got = run(&[json!({
        "case": "wallet_srp_export",
        "passwordReply": hex(account_password_srp()),
        "exportReply": hex(wallet_secret_phrase_parts())
    })]);
    let mut proof_a = vec![0u8; 256];
    proof_a[255] = 2;
    let m1: Vec<u8> = "0dedc8a63a2cf1793debef10bd2cd715cf33a99e66c0d5760132378a5554dfb7"
        .as_bytes()
        .chunks(2)
        .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap())
        .collect();
    let proof = tl(0xd27ff082, &[long(42), bytes_tl(&proof_a), bytes_tl(&m1)]);
    assert_eq!(
        got[0],
        json!({
            "token": "tok-srp",
            "dcs": [2, 4, 5],
            "export": [tl(0x9077c9ac, &[int(0)]), tl(0x9077c9ac, &[int(1), proof])],
            "password": [tl(0x548a30f5, &[])]
        })
    );
}

#[test]
fn upgrade_keeps_already_upgraded_when_the_reference_can_no_longer_be_built() {
    let got = run(&[json!({
        "case": "upgrade_already_missing_ref",
        "channel": hex(channel(400, "GiftCh"))
    })]);
    let chat = tl(0x27bcbbfc, &[long(400), long(7)]);
    let reference = tl(0xf101aa7f, &[chat, long(1)]);
    assert_eq!(
        got[0],
        json!({
            "error": "alreadyUpgraded",
            "upgrade": [tl(0xaed6e4f5, &[int(0), reference])],
            "saved": 0
        })
    );
}

#[test]
fn profile_gifts_reload_from_a_loading_state_subscriber_leaves_the_list_loading() {
    let got = run(&[json!({
        "case": "profile_gifts_reload_during_loading",
        "pages": [
            hex(saved_page(5, Some("x"))),
            hex(saved_page(5, Some("y"))),
            hex(saved_page(0, None))
        ]
    })]);
    assert_eq!(
        got[0],
        json!({
            "stuck": [["loading", null], ["ready", 5, true, "x"], ["loading", 5]],
            "stuckRequests": 2,
            "recovered": ["ready", 0, false, null],
            "requests": [saved_request(""), saved_request("x"), saved_request("")]
        })
    );
}
