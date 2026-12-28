use serde_json::{json, Value};

type Bytes = Vec<u8>;

const FINGERPRINT: i64 = -4267347248658475759;
const CONFIG: &str = "messages.getDhConfig";
const ACCEPT: &str = "messages.acceptEncryption";
const SERVICE: &str = "messages.sendEncryptedService";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn hex(data: &[u8]) -> String {
    data.iter().map(|x| format!("{x:02x}")).collect()
}
fn tl_bytes(data: &[u8]) -> Bytes {
    let mut out = if data.len() < 254 {
        vec![data.len() as u8]
    } else {
        let n = data.len();
        vec![254, n as u8, (n >> 8) as u8, (n >> 16) as u8]
    };
    out.extend_from_slice(data);
    out.resize((out.len() + 3) & !3, 0);
    out
}
fn power_of_two_2000() -> Bytes {
    [vec![1], vec![0; 250]].concat()
}
fn truncated_key() -> Bytes {
    [vec![1], vec![0; 255]].concat()
}
fn input(op: &str) -> Value {
    let prime = vec![0xff; 264];
    let config = [
        words(&[0x2c22_1edd, 4]),
        tl_bytes(&prime),
        words(&[9]),
        tl_bytes(&[]),
    ]
    .concat();
    json!({
        "op": op,
        "prime": hex(&prime),
        "gA": hex(&power_of_two_2000()),
        "b": "03e8",
        "replies": {
            CONFIG: hex(&config),
            ACCEPT: hex(&words(&[0xab7e_c0a0, 7])),
            SERVICE: hex(&words(&[0x560f_8935, 1])),
        },
    })
}
fn service_head() -> String {
    hex(&[words(&[0x32d4_39a4, 0xf141_b5e1, 7]), long(4007)].concat())
}
fn config_request() -> Value {
    json!([CONFIG, hex(&words(&[0x26cf_8950, 0, 0]))])
}

#[test]
fn a_cached_264_byte_prime_makes_both_key_exchanges_keep_the_first_256_bytes() {
    super::require_linked_backend();
    let output = crate::common::batch(
        "linked-r5_secret_prime",
        &[input("accept"), input("acceptKey")],
    );
    let accept = [
        words(&[0x3dbc_0415, 0xf141_b5e1, 7]),
        long(4007),
        tl_bytes(&power_of_two_2000()),
        long(FINGERPRINT),
    ]
    .concat();
    assert_eq!(
        output,
        [
            json!({
                "completed": true,
                "keys": [[FINGERPRINT, 256, hex(&truncated_key())]],
                "requests": [config_request(), [ACCEPT, hex(&accept)], [SERVICE, service_head()]],
            }),
            json!({
                "completed": true,
                "rekey": [22, 256, hex(&truncated_key()), FINGERPRINT],
                "keys": [[5, 256, hex(&[3; 256])]],
                "requests": [config_request(), [SERVICE, service_head()]],
            }),
        ]
    );
}
