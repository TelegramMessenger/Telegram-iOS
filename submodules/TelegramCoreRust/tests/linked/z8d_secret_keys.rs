use serde_json::{json, Value};

const LONG_FINGERPRINT: i64 = 3_922_478_415_210_350_428;
const SHORT_FINGERPRINT: i64 = 7_795_205_789_531_321_707;

fn public_value(length: usize) -> Vec<u8> {
    let mut value = vec![0x5a];
    value.extend((0..length - 1).map(|i| (i % 251) as u8));
    value
}

fn hex(data: &[u8]) -> String {
    data.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn run(path: &str, gb: &[u8], fingerprint: i64) -> Value {
    super::require_linked_backend();
    let input =
        json!({"path":path,"p":vec![0xff_u8; 257],"gb":gb,"a":[1],"fingerprint":fingerprint});
    crate::common::batch("linked-z8d_secret_keys", &[input]).remove(0)
}

fn truncated_key() -> String {
    hex(&public_value(257)[..256])
}

fn padded_key() -> String {
    format!("{}{}", "00".repeat(6), hex(&public_value(250)))
}

#[test]
fn handshake_keeps_the_first_256_bytes_of_a_longer_shared_key_and_counts_one_use() {
    assert_eq!(
        run("handshake", &public_value(257), LONG_FINGERPRINT),
        json!({
            "keys":[[LONG_FINGERPRINT, truncated_key(), "indefinite", 1]],
            "operations":["reportLayerSupport"],
            "rekeying":false,
            "sha1":"e23bcdbf8abc7ac74ebba5095c07c02156716f36",
            "sha256":"0136714a09f5d6a051883180740d38ed1bfe4784f1f3499292c967785aabb2c8"
        })
    );
}

#[test]
fn handshake_left_pads_a_shorter_shared_key_with_zeros() {
    assert_eq!(
        run("handshake", &public_value(250), SHORT_FINGERPRINT),
        json!({
            "keys":[[SHORT_FINGERPRINT, padded_key(), "indefinite", 1]],
            "operations":["reportLayerSupport"],
            "rekeying":false,
            "sha1":"e13bde43498df131d1d00a136b3515645d222e6c",
            "sha256":"e5823c009b3da7a2f6ae7b3d8493fed3d15a21646927f04050f5eff8d692e2f2"
        })
    );
}

#[test]
fn accepted_rekey_keeps_the_first_256_bytes_of_a_longer_shared_key() {
    assert_eq!(
        run("rekey", &public_value(257), LONG_FINGERPRINT),
        json!({
            "keys":[[LONG_FINGERPRINT, truncated_key(), 1, 0]],
            "operations":["pfsCommitKey"],
            "rekeying":false
        })
    );
}

#[test]
fn accepted_rekey_left_pads_a_shorter_shared_key_with_zeros() {
    assert_eq!(
        run("rekey", &public_value(250), SHORT_FINGERPRINT),
        json!({
            "keys":[[SHORT_FINGERPRINT, padded_key(), 1, 0]],
            "operations":["pfsCommitKey"],
            "rekeying":false
        })
    );
}
