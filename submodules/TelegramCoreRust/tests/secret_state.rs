mod common;

use common::{batch, invoke};
use serde_json::json;

const SUITE: &str = "secret-state";

#[test]
fn unsupported_layers_return_before_sequence_fields_are_required() {
    let inputs = [i32::MIN, 0, 8, 45, 47, 72, 74, 100, 102, 143, 145, i32::MAX]
        .map(|layer| json!({"layer":layer}));
    assert_eq!(batch(SUITE, &inputs), vec![json!({"unsupported":true}); 12]);
}

#[test]
fn identical_edits_preserve_embedded_state_despite_shared_peer_status() {
    let result = invoke(
        SUITE,
        json!({
            "layer":46,"in":-2,"out":3,"indices":[-3,-2,0,3],
            "edit":{"layer":46,"local":null,"remote":null,"top":null}
        }),
    );
    assert_eq!(
        result,
        json!({
            "fields":[46,null,null,null,null],"same":true,"peerStates":[0,1,2,2,2],
            "indices":[[-1,-6,-3],[0,-5,-2],[2,-3,0],[5,0,3]],
            "equal":[
                [true,false,false,false,false],
                [false,true,false,false,false],
                [false,false,true,false,false],
                [false,false,false,true,true],
                [false,false,false,true,true]
            ]
        })
    );
}

#[test]
fn editing_one_negotiation_field_preserves_the_other_requests_and_cursor() {
    let edits = [
        json!({"local":null}),
        json!({"remote":0}),
        json!({"top":null}),
        json!({"layer":101}),
        json!({"session":"-9223372036854775808"}),
    ];
    let inputs = edits.map(|edit| {
        json!({
            "layer":73,"in":10,"out":21,"indices":[10,21],
            "local":144,"remote":101,"top":-1,"edit":edit
        })
    });
    let fields = [
        json!([73, null, 101, -1, null]),
        json!([73, 144, 0, -1, null]),
        json!([73, 144, 101, null, null]),
        json!([101, 144, 101, -1, null]),
        json!([73, 144, 101, -1, "-9223372036854775808"]),
    ];
    for (result, expected) in batch(SUITE, &inputs).iter().zip(fields) {
        assert_eq!(result["fields"], expected);
        assert_eq!(result["indices"], json!([[0, -11, 10], [11, 0, 21]]));
        assert_eq!(result["same"], false);
        assert_eq!(result["equal"][3][4], false);
        assert_eq!(result["equal"][4][3], false);
        assert_eq!(result["equal"][4][4], true);
    }
}

#[test]
fn combined_edit_keeps_both_operation_bases_at_signed_limits() {
    let results = batch(
        SUITE,
        &[
            json!({
                "layer":101,"in":i32::MIN,"out":-1,"indices":[i32::MIN,-1],
                "edit":{"layer":144,"local":46,"remote":73,"top":i32::MAX,"session":"9223372036854775807"}
            }),
            json!({"layer":144,"in":0,"out":i32::MAX,"indices":[-1,i32::MAX]}),
        ],
    );
    assert_eq!(
        results[0]["fields"],
        json!([144, 46, 73, i32::MAX, "9223372036854775807"])
    );
    assert_eq!(
        results[0]["indices"],
        json!([[0, -2147483647, i32::MIN], [i32::MAX, 0, -1]])
    );
    assert_eq!(
        results[1]["indices"],
        json!([[-1, i32::MIN, -1], [i32::MAX, 0, i32::MAX]])
    );
    assert_eq!(results[1]["same"], true);
}

#[test]
fn session_equality_distinguishes_adjacent_large_ids_but_ignores_config_version() {
    let result = invoke(
        SUITE,
        json!({"sessions":["9007199254740992","9007199254740993"]}),
    );
    assert_eq!(
        result["handshake"],
        json!([
            [true, false, false, false],
            [false, true, false, true],
            [false, false, true, false],
            [false, true, false, true]
        ])
    );
    let equivalence_classes = [0, 1, 2, 2, 3, 4, 5, 6, 7, 8, 9, 9, 10, 11, 12, 13];
    let matrix = equivalence_classes.map(|a| equivalence_classes.map(|b| a == b));
    assert_eq!(result["sessions"], json!(matrix));
}

#[test]
fn ties_choose_first_valid_range_then_first_indefinite_fallback() {
    let result = invoke(
        SUITE,
        json!({
            "keys":[["9",8,1],["6",null,2],["5",-2,3],["4",8,4],["3",null,5]],
            "target":"10","increment":true,"indices":[i32::MIN,-3,-2,7,8,i32::MAX]
        }),
    );
    assert_eq!(
        result,
        json!({
            "before":null,"ids":["9","6","5","4","3"],"counts":[1,2,3,4,5],
            "selected":["6","6","5","5","9","9"],"fallback":"6","same":true
        })
    );
}

#[test]
fn increment_changes_only_the_first_matching_fingerprint() {
    let result = invoke(
        SUITE,
        json!({
            "keys":[["9007199254740992",null,3],["9007199254740993",0,2147483646],["9007199254740993",4,9]],
            "target":"9007199254740993","increment":true,"indices":[-1,0,4]
        }),
    );
    assert_eq!(
        result,
        json!({
            "before":2147483646,"ids":["9007199254740992","9007199254740993","9007199254740993"],
            "counts":[3,i32::MAX,9],"selected":["9007199254740992","9007199254740993","9007199254740993"],
            "fallback":"9007199254740992","same":false
        })
    );
}

#[test]
fn removing_the_fallback_leaves_a_gap_until_the_final_canonical_index() {
    let result = invoke(
        SUITE,
        json!({
            "keys":[["-1",null,7],["0",i32::MAX,0]],"target":"-1",
            "indices":[i32::MIN,0,2147483646,i32::MAX]
        }),
    );
    assert_eq!(
        result,
        json!({
            "before":7,"ids":["0"],"counts":[0],"selected":[null,null,null,"0"],
            "fallback":null,"same":false
        })
    );
}

#[test]
fn replacement_takes_precedence_over_increment_and_can_move_activation() {
    let inputs = [
        json!(["2", 5, 8]),
        json!(["2", 7, 8]),
        json!(["2", null, 8]),
        json!(["-3", 5, 8]),
    ]
    .map(|replacement| {
        json!({
            "keys":[["2",5,8],["1",6,3]],"target":"2","indices":[4,5,6,7],
            "increment":true,"replace":replacement
        })
    });
    assert_eq!(
        batch(SUITE, &inputs),
        [
            json!({"before":8,"ids":["2","1"],"counts":[8,3],"selected":[null,"2","1","1"],"fallback":null,"same":true}),
            json!({"before":8,"ids":["2","1"],"counts":[8,3],"selected":[null,null,"1","2"],"fallback":null,"same":false}),
            json!({"before":8,"ids":["2","1"],"counts":[8,3],"selected":["2","2","1","1"],"fallback":"2","same":false}),
            json!({"before":8,"ids":["-3","1"],"counts":[8,3],"selected":[null,"-3","1","1"],"fallback":null,"same":false}),
        ]
    );
}

#[test]
fn only_a_replacement_creates_an_entry_in_an_empty_chain() {
    let inputs = [
        json!({"keys":[],"target":"0","indices":[0]}),
        json!({"keys":[],"target":"0","indices":[0],"increment":true}),
        json!({"keys":[],"target":"0","indices":[0],"replace":["0",i32::MIN,0]}),
    ];
    let empty =
        json!({"before":null,"ids":[],"counts":[],"selected":[null],"fallback":null,"same":true});
    assert_eq!(
        batch(SUITE, &inputs),
        [
            empty.clone(),
            empty,
            json!({"before":null,"ids":["0"],"counts":[0],"selected":["0"],"fallback":null,"same":false}),
        ]
    );
}
