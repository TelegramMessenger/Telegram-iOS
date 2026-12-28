use serde_json::json;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

const HASH: [u8; 64] = [
    21, 115, 173, 193, 233, 240, 221, 42, 173, 250, 57, 77, 92, 86, 52, 108, 98, 86, 152, 77, 191,
    5, 53, 89, 207, 105, 12, 74, 210, 39, 49, 17, 66, 151, 25, 248, 179, 184, 148, 105, 120, 196,
    47, 178, 14, 104, 22, 157, 114, 208, 195, 76, 241, 158, 153, 65, 216, 118, 31, 5, 180, 82, 7,
    185,
];

#[test]
fn account_paths_kdf_backup_callbacks_intermediate_and_notices() {
    super::require_linked_backend();
    let updates_too_long = words(&[0xe317af7e]);
    let diff_empty = words(&[0x5d75a138, 7200, 0]);
    let promo_empty = words(&[0x98f6ac75, 10000]);
    let inputs = vec![
        json!({"kind": "networkUsagePath", "base": "/tmp/acct1"}),
        json!({"kind": "passwordKdfZeroU"}),
        json!({"kind": "decryptWithoutSecret"}),
        json!({"kind": "backupDataMissingKeys"}),
        json!({"kind": "accountCallbacks", "updatesReply": updates_too_long, "diffEmpty": diff_empty}),
        json!({"kind": "intermediateState"}),
        json!({"kind": "noticesAndView", "promoReply": promo_empty}),
        json!({"kind": "postboxUpgrading"}),
        json!({"kind": "kdfRounds", "rounds": 1}),
        json!({"kind": "kdfRounds", "rounds": 2}),
    ];
    let out = crate::common::batch("linked-z8_account_notices", &inputs);
    assert_eq!(
        out,
        vec![
            json!("/tmp/acct1/network-usage"),
            json!(true),
            json!(true),
            json!([{"master": 2, "extraIds": [4]}, true]),
            json!({
                "wasMaster": false,
                "becameMaster": true,
                "simBindToggled": true,
                "declineSent": 1,
                "resetHoleCalled": true
            }),
            json!({
                "mergedStory": true,
                "isForum": true,
                "isEmptyForum": false,
                "isUnknownForum": false,
                "memberCount": 77,
                "delays": [100, 250, 250]
            }),
            json!({
                "stored1": ["hello", 7],
                "stored2Nil": true,
                "suggestionsCount": 0,
                "promoCalls": 1,
                "mgrSeen": [null, "updated"]
            }),
            json!({
                "accountUpgrading": true,
                "standaloneNil": true
            }),
            json!({
                "updated": false,
                "multiplied": false,
                "secureUpdatedLength": null,
                "secureHash": null
            }),
            json!({
                "updated": true,
                "multiplied": true,
                "secureUpdatedLength": 64,
                "secureHash": HASH.to_vec()
            }),
        ]
    );
}
