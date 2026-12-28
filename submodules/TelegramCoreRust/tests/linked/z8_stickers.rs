use serde_json::json;

const BOOL_TRUE: [u8; 4] = 0x997275b5u32.to_le_bytes();

#[test]
fn sticker_pack_ref_non_telegram_import_premium_limit_and_non_sticker_item() {
    super::require_linked_backend();
    let inputs = vec![
        json!({"kind": "packRef", "id": 123456, "hash": -987654}),
        json!({"kind": "importNonTelegram"}),
        json!({"kind": "premiumSavedLimit", "maxCount": 2, "existing": 2, "reply": BOOL_TRUE.to_vec()}),
        json!({"kind": "searchNonStickerItem"}),
    ];
    let out = crate::common::batch("linked-z8_stickers", &inputs);
    assert_eq!(
        out,
        vec![
            json!({"id": 123456, "hash": -987654}),
            json!(true),
            json!({"result": ["limitExceeded", 2, 2], "locallyApplied": true}),
            json!(0),
        ]
    );
}
