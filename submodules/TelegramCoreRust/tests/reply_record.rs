mod common;

use common::{batch, invoke};
use serde_json::json;

const SUITE: &str = "reply-record";

#[test]
fn packed_ids_keep_peer_namespace_and_id_distinct_at_signed_limits() {
    let input = json!({"i":"9223372034707292159","p":"41","ti":"9223372032559808512","tp":"42"});
    let value = invoke(SUITE, input);
    assert_eq!(
        value,
        json!({
            "messages":[["41",2147483647,2147483647]], "thread":["42",0,2147483647],
            "fields":{"i":"9223372034707292159","p":"41","ti":"9223372032559808512","tp":"42","iq":false,"pid":null,"tid":null,"qu":null}
        })
    );
}

#[test]
fn partial_thread_fields_disappear_including_invalid_id_without_thread_peer() {
    let results = batch(
        SUITE,
        &[
            json!({}),
            json!({"tp":"51"}),
            json!({"ti":"-1"}),
            json!({"ti":"9"}),
        ],
    );
    let expected = json!({"messages":[["0",0,0]],"fields":{"p":"0","i":"0","iq":false,"pid":null,"tid":null,"qu":null}});
    assert_eq!(results, vec![expected; 4]);
}

#[test]
fn todo_wins_even_at_zero_and_poll_bytes_remain_binary_otherwise() {
    for todo in [i32::MIN, 0, i32::MAX] {
        let result = invoke(SUITE, json!({"tid":todo,"pid":[0,128,255]}));
        assert_eq!(
            result["fields"],
            json!({"p":"0","i":"0","iq":false,"pid":null,"tid":todo,"qu":null})
        );
    }
    for bytes in [vec![], vec![0, 128, 255], vec![255; 257]] {
        let result = invoke(SUITE, json!({"pid":bytes}));
        assert_eq!(
            result["fields"],
            json!({"p":"0","i":"0","iq":false,"pid":bytes,"tid":null,"qu":null})
        );
    }
}

#[test]
fn omitted_quote_flag_depends_on_record_kind_and_presence_of_quote() {
    for (input, expected) in [
        (json!({}), false),
        (json!({"quoted":true}), true),
        (json!({"qu":""}), true),
        (json!({"qu":"α","iq":false}), false),
        (json!({"iq":true}), true),
        (json!({"quoted":true,"iq":false}), false),
    ] {
        let actual = invoke(SUITE, input);
        assert_eq!(actual["fields"]["iq"], expected);
    }
}

#[test]
fn quoted_author_records_keep_only_the_peer_association_and_quote_fields() {
    let result = invoke(
        SUITE,
        json!({"quoted":true,"p":"8","a":"","qu":"🗨️","tid":1,"i":"47","ti":"1","tp":"9"}),
    );
    assert_eq!(
        result,
        json!({"messages":[],"peers":["8"],"fields":{"p":"8","a":"","qu":"🗨️","iq":true}})
    );
}
