mod common;
use serde_json::json;

#[test]
fn legacy_hash_is_discarded_and_null_title_is_absent_after_reencoding() {
    let record = json!({"hash":15, "tags":[{"reaction":{"v":"💬"},"title":null,"count":-1}]});
    let actual = common::invoke("saved-tags", json!({"record":record}));
    assert_eq!(
        actual,
        json!({"newHash":0,"tags":[{"reaction":{"v":"💬"},"count":-1}]})
    );
}

#[test]
fn mixed_reaction_keys_select_builtin_before_stars_before_file_id() {
    let record = json!({"newHash":-11,"tags":[
        {"reaction":{"v":"","star":1,"cfid":11},"count":i32::MIN,"title":""},
        {"reaction":{"v":null,"star":-3,"cfid":19},"count":i32::MAX},
        {"reaction":{"star":null,"cfid":-31},"count":0}
    ]});
    let actual = common::invoke("saved-tags", json!({"record":record}));
    assert_eq!(
        actual,
        json!({"newHash":-11,"tags":[
            {"reaction":{"v":""},"count":i32::MIN,"title":""},
            {"reaction":{"star":0},"count":i32::MAX},
            {"reaction":{"cfid":-31},"count":0}
        ]})
    );
}

#[test]
fn malformed_tags_reject_the_entire_record() {
    let valid = json!({"reaction":{"v":"x"},"count":7});
    let inputs = [
        json!({"count":1}),
        json!({"reaction":{}}),
        json!({"reaction":{"star":"0"},"count":1}),
        json!({"reaction":{"v":2,"star":0},"count":2}),
        json!({"reaction":{"cfid":3},"title":7,"count":1}),
        json!({"reaction":{"cfid":3},"count":2147483648_i64}),
        json!({"reaction":{"cfid":3},"count":-2147483649_i64}),
        json!({"reaction":{"cfid":3},"count":1.5}),
        json!({"reaction":{"cfid":3}}),
    ]
    .map(|bad| json!({"record":{"tags":[valid,bad]}}));
    let results = common::batch("saved-tags", &inputs);
    assert_eq!(results, vec![json!({"invalid":true}); inputs.len()]);
}

#[test]
fn equality_checks_hash_order_multiplicity_titles_counts_and_reaction_identity() {
    let a = json!({"reaction":{"v":"A"},"count":9});
    let b = json!({"reaction":{"cfid":2},"count":9});
    let record = json!({"tags":[a,b,a]});
    let inputs = [
        json!({"newHash":0,"tags":[a,b,a]}),
        json!({"newHash":1,"tags":[a,b,a]}),
        json!({"tags":[a,a,b]}),
        json!({"tags":[a,b]}),
        json!({"tags":[a,b,{"reaction":{"v":"A"},"count":9,"title":""}]}),
        json!({"tags":[a,b,{"reaction":{"v":"A"},"count":8}]}),
        json!({"tags":[a,b,b]}),
    ]
    .map(|other| json!({"record":record,"other":other}));
    let results = common::batch("saved-tags", &inputs);
    assert_eq!(
        results,
        [true, false, false, false, false, false, false].map(|v| json!(v))
    );
}

#[test]
fn reaction_order_places_stars_first_and_compares_custom_ids_numerically() {
    let tags = [
        json!({"cfid":10}),
        json!({"v":"b"}),
        json!({"star":0}),
        json!({"cfid":2}),
        json!({"v":"a"}),
    ]
    .map(|reaction| json!({"reaction":reaction,"count":1}));
    let actual = common::invoke("saved-tags", json!({"order":true,"record":{"tags":tags}}));
    assert_eq!(
        actual,
        json!([
            [false, false, false, false, false],
            [true, false, false, true, false],
            [true, true, false, true, true],
            [true, false, false, false, false],
            [true, true, false, true, false]
        ])
    );
}
