mod common;

use common::invoke;
use serde_json::json;

#[test]
fn cdn_accepts_short_parts_that_finish_at_known_eof() {
    let input = json!({"parts": [
        {"offset": "196608", "requestedLength": "131072", "receivedLength": "65536", "knownSize": "262144"},
        {"offset": "196608", "requestedLength": "131072", "receivedLength": "65535", "knownSize": "262144"},
        {"offset": "196608", "requestedLength": "131072", "receivedLength": "65537", "knownSize": "262144"},
        {"offset": "262144", "requestedLength": "131072", "receivedLength": "0", "knownSize": "262144"}
    ]});
    let actual = invoke("network-rules", input);
    assert_eq!(actual, json!([true, false, false, true]));
}

#[test]
fn cdn_rejects_lengths_above_the_request_even_at_known_eof() {
    let input = json!({"parts": [
        {"offset": "65536", "requestedLength": "32768", "receivedLength": "32769", "knownSize": "98305"},
        {"offset": "65536", "requestedLength": "32768", "receivedLength": "32769"},
        {"offset": "65536", "requestedLength": "32768", "receivedLength": "32768", "knownSize": "98304"},
        {"offset": "65536", "requestedLength": "32768", "receivedLength": "32768", "knownSize": "98303"},
        {"offset": "65536", "requestedLength": "32768", "receivedLength": "32768", "knownSize": "1000000"}
    ]});
    let actual = invoke("network-rules", input);
    assert_eq!(actual, json!([false, false, true, false, true]));
}

#[test]
fn cdn_unknown_size_checks_hash_boundaries_only_for_short_parts() {
    let input = json!({"parts": [
        {"offset": "131072", "requestedLength": "262144", "receivedLength": "131071"},
        {"offset": "131072", "requestedLength": "262144", "receivedLength": "131072"},
        {"offset": "131072", "requestedLength": "262144", "receivedLength": "131073"},
        {"offset": "131072", "requestedLength": "262144", "receivedLength": "262144"},
        {"offset": "262144", "requestedLength": "131072", "receivedLength": "0"}
    ]});
    let actual = invoke("network-rules", input);
    assert_eq!(actual, json!([true, false, true, true, false]));
}

#[test]
fn cdn_known_end_stays_exact_at_maximum_signed_file_size() {
    let input = json!({"parts": [
        {"offset": "9223372036854644736", "requestedLength": "131072", "receivedLength": "131071", "knownSize": "9223372036854775807"},
        {"offset": "9223372036854644736", "requestedLength": "131072", "receivedLength": "131070", "knownSize": "9223372036854775807"},
        {"offset": "9223372036854644736", "requestedLength": "131072", "receivedLength": "131071", "knownSize": "9223372036854775806"},
        {"offset": "9223372036854644736", "requestedLength": "131072", "receivedLength": "131071"}
    ]});
    let actual = invoke("network-rules", input);
    assert_eq!(actual, json!([true, false, false, true]));
}
