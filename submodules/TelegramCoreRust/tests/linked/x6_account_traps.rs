use serde_json::{json, Value};

const CASES: &[(&str, &str, u32)] = &[
    ("secret_peer", "ApplyMaxReadIndexInteractively.swift", 156),
    (
        "secret_namespace",
        "ApplyMaxReadIndexInteractively.swift",
        160,
    ),
    ("actions_peer", "ApplyMaxReadIndexInteractively.swift", 175),
    (
        "actions_namespace",
        "ApplyMaxReadIndexInteractively.swift",
        179,
    ),
    ("peers_group", "UpdatePeers.swift", 402),
    ("peers_channel", "UpdatePeers.swift", 432),
    ("peers_secret", "UpdatePeers.swift", 445),
    ("peers_other", "UpdatePeers.swift", 448),
    ("stickers", "StickerPackInteractiveOperations.swift", 82),
    ("resource_custom", "TelegramEngineResources.swift", 364),
    ("cancel", "TelegramEngineResources.swift", 446),
    ("secure", "SecureIdConfiguration.swift", 27),
    ("dialogs_folder", "ChatListFiltering.swift", 1019),
    ("photo_upload", "PeerPhotoUpdater.swift", 353),
    ("photo_remove", "PeerPhotoUpdater.swift", 575),
    ("photo_sizes", "PeerPhotoUpdater.swift", 374),
    ("mark_read", "MarkAllChatsAsRead.swift", 60),
    ("live", "PeerLiveLocationsContext.swift", 30),
    ("resale", "StarGifts.swift", 4724),
    ("group", "GroupCalls.swift", 2278),
    ("password", "Account.swift", 545),
];

#[test]
fn crashes_on_inconsistent_account_data() {
    super::require_linked_backend();
    let inputs: Vec<Value> = CASES.iter().map(|x| json!({"case": x.0})).collect();
    let actual = crate::common::batch("linked-x6_account_traps", &inputs);
    let actual: Vec<Value> = CASES
        .iter()
        .zip(actual)
        .map(|(x, result)| json!([x.0, result]))
        .collect();
    let expected: Vec<Value> = CASES
        .iter()
        .map(|x| {
            let message = match x.0 {
                "resale" => "getResaleStarGifts has no descending sort",
                _ => "",
            };
            json!([
                x.0,
                super::expected_trap(
                    "x6_account_traps",
                    x.0,
                    json!({"trap": [format!("TelegramCore/{}", x.1), x.2, message]})
                )
            ])
        })
        .collect();
    assert_eq!(actual, expected);
}

#[test]
fn theme_address_update_aborts_in_serialization() {
    super::require_linked_backend();
    let actual = crate::common::batch("linked-x6_account_traps", &[json!({"case": "address"})]);
    assert_eq!(
        actual,
        [super::expected_trap(
            "x6_account_traps",
            "address",
            json!({"trap": [
                null,
                null,
                "TelegramApi: account.updateTheme.slug has its flag bit set but no value"
            ]})
        )]
    );
}
