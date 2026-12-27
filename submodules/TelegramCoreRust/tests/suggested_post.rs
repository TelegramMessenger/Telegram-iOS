mod common;

use common::{batch, invoke};
use serde_json::json;

const SUITE: &str = "suggested-post";

#[test]
fn accepted_wins_conflicts_and_optional_bits_follow_actual_fields() {
    let flags = [
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        -1,
        i32::MIN,
    ];
    let inputs =
        flags.map(|bits| json!({"flags":bits,"ts":0,"value":"9007199254740993","nanos":999999999}));
    let states = [
        None,
        None,
        Some(0),
        Some(0),
        Some(1),
        Some(1),
        Some(0),
        Some(0),
        None,
        None,
        Some(0),
        Some(0),
        Some(1),
        Some(1),
        Some(0),
        Some(0),
        Some(0),
        None,
    ];
    let canonical = [
        9, 9, 11, 11, 13, 13, 11, 11, 9, 9, 11, 11, 13, 13, 11, 11, 11, 9,
    ];
    let price = json!([0, "9007199254740993", 999999999]);
    for (i, post) in batch(SUITE, &inputs).iter().enumerate() {
        let nil_keys = if states[i].is_none() {
            vec!["st"]
        } else {
            vec![]
        };
        assert_eq!(
            post,
            &json!({"stored":[price,0,states[i]],"nilKeys":nil_keys,"wire":[canonical[i],price,0],"same":true}),
            "flags {}",
            flags[i]
        );
    }
}

#[test]
fn minimum_only_clamps_an_existing_wire_date_without_mutating_postbox() {
    for (date, minimum, expected) in [
        (i32::MIN, i32::MAX, i32::MAX),
        (-1, 0, 0),
        (3, 3, 3),
        (i32::MAX, i32::MIN, i32::MAX),
    ] {
        let actual = invoke(SUITE, json!({"st":1,"ts":date,"minimum":minimum}));
        assert_eq!(
            actual,
            json!({"wire":[5,null,expected],"stored":[null,date,1],"nilKeys":["amt"],"same":true})
        );
    }
    let absent = invoke(SUITE, json!({"flags":9,"minimum":123}));
    assert_eq!(
        absent,
        json!({"wire":[0,null,null],"stored":[null,null,null],"nilKeys":["amt","ts","st"],"same":true})
    );
}

#[test]
fn published_unknown_codes_fall_back_to_stars_but_unknown_decisions_disappear() {
    let published = invoke(SUITE, json!({"published":[null,i32::MIN,0,1,2,i32::MAX]}));
    assert_eq!(
        published,
        json!([
            [0, true],
            [0, true],
            [0, true],
            [1, false],
            [0, true],
            [0, true]
        ])
    );
    for state in [i32::MIN, -1, 2, i32::MAX] {
        let post = invoke(
            SUITE,
            json!({"st":state,"ton":true,"value":"-9223372036854775808"}),
        );
        let price = json!([1, "-9223372036854775808", 0]);
        assert_eq!(
            post,
            json!({"stored":[price,null,null],"wire":[8,price,null],"same":true,"nilKeys":["ts","st"]})
        );
    }
}

#[test]
fn equality_distinguishes_currency_fraction_schedule_and_decision() {
    let records = json!([
        {"value":"1","ts":0,"st":0},
        {"value":"1","ts":0,"flags":15},
        {"value":"1","ts":0,"st":0,"ton":true},
        {"value":"1","ts":0,"st":0,"nanos":1},
        {"value":"1","ts":1,"st":0},
        {"value":"1","ts":0,"st":1}
    ]);
    let matrix = invoke(SUITE, json!({"compare":records}));
    assert_eq!(
        matrix,
        json!([
            [true, true, false, false, false, false],
            [true, true, false, false, false, false],
            [false, false, true, false, false, false],
            [false, false, false, true, false, false],
            [false, false, false, false, true, false],
            [false, false, false, false, false, true]
        ])
    );
}

#[cfg(not(debug_assertions))]
#[test]
fn optimized_ton_conversion_omits_fraction_without_changing_storage() {
    let post = invoke(
        SUITE,
        json!({"value":"9223372036854775807","ton":true,"nanos":-1}),
    );
    assert_eq!(
        post,
        json!({"stored":[[1,"9223372036854775807",-1],null,null],"nilKeys":["ts","st"],"wire":[8,[1,"9223372036854775807",0],null],"same":true})
    );
}
