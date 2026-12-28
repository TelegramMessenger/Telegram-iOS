use serde_json::{json, Value};

fn run(kind: &str, text: &[u16]) -> Value {
    super::require_linked_backend();
    let input = json!({"type":kind,"text":text});
    crate::common::batch("linked-z8d_secureid_text", &[input]).remove(0)
}

fn refused_before_sending() -> Value {
    json!({"completed":false,"error":"generic","saves":0,"deletes":0})
}

#[test]
fn an_address_with_an_unpaired_surrogate_fails_without_a_request() {
    assert_eq!(
        run("address", &[0x61, 0xd800, 0x62]),
        refused_before_sending()
    );
}

#[test]
fn a_passport_number_with_an_unpaired_surrogate_fails_without_a_request() {
    assert_eq!(run("passport", &[0xdc00]), refused_before_sending());
}

#[test]
fn a_surrogate_pair_is_encoded_and_saved_after_a_failed_delete_is_ignored() {
    for kind in ["address", "passport"] {
        assert_eq!(
            run(kind, &[0xd83d, 0xde00]),
            json!({"completed":false,"error":"versionOutdated","saves":1,"deletes":1})
        );
    }
}
