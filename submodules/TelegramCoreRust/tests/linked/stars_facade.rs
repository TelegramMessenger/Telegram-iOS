use serde_json::{json, Value};

type Bytes = Vec<u8>;
const TRUE: u32 = 0x997275b5;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn user() -> Bytes {
    [words(&[0xdde8a54c]), long(41), long(1041)].concat()
}
fn slug() -> Bytes {
    [words(&[0x2085c238]), text("g")].concat()
}
fn form(invoice: Bytes) -> Bytes {
    [words(&[0x37148dbb, 0]), invoice].concat()
}

fn check(calls: Vec<(&str, &str, Value, Bytes)>, events: &[Value]) {
    super::require_linked_backend();
    let mut replies = serde_json::Map::new();
    let mut methods: Vec<&str> = Vec::new();
    for (_, method, reply, _) in calls.iter().filter(|call| !call.1.is_empty()) {
        if !methods.contains(method) {
            methods.push(method);
            replies.insert(method.to_string(), json!([]));
        }
        replies[*method].as_array_mut().unwrap().push(reply.clone());
    }
    let names: Vec<_> = calls
        .iter()
        .map(|call| call.0)
        .filter(|name| !name.is_empty())
        .collect();
    let out = crate::common::batch(
        "linked-stars_facade",
        &[json!({"calls":names,"replies":replies,"methods":methods})],
    )
    .remove(0);
    assert_eq!(out["trace"], json!(events));
    for method in methods {
        let expected: Vec<_> = calls
            .iter()
            .filter(|call| call.1 == method)
            .map(|call| call.3.clone())
            .collect();
        assert_eq!(out["rpc"][method], json!(expected), "{method}");
    }
}

#[test]
fn engine_star_queries_send_their_requests_and_swallow_failures() {
    check(
        vec![
            (
                "topUp",
                "payments.getStarsTopupOptions",
                json!("400:X"),
                words(&[0xc00ec7d3]),
            ),
            (
                "giftOptions",
                "payments.getStarsGiftOptions",
                json!("400:X"),
                words(&[0xd3c96bc8, 0]),
            ),
            (
                "giveawayOptions",
                "payments.getStarsGiveawayOptions",
                json!("400:X"),
                words(&[0xbd1efd3e]),
            ),
            (
                "fulfill",
                "payments.fulfillStarsSubscription",
                json!(words(&[TRUE])),
                [words(&[0xcc5bebb3]), user(), text("sub")].concat(),
            ),
            (
                "transaction",
                "payments.getStarsTransactionsByID",
                json!("400:X"),
                [
                    words(&[0x2dca16b8, 1]),
                    user(),
                    words(&[0x1cb5c415, 1, 0x206ae6d1, 1]),
                    text("t"),
                ]
                .concat(),
            ),
        ],
        &[
            json!(["[]", "completed"]),
            json!(["[]", "completed"]),
            json!(["[]", "completed"]),
            json!(["completed"]),
            json!(["nil", "completed"]),
        ],
    );
}

#[test]
fn engine_star_gift_changes_forward_their_reference() {
    check(
        vec![
            (
                "convert",
                "payments.convertStarGift",
                json!("400:X"),
                [words(&[0x74bf076b]), slug()].concat(),
            ),
            (
                "delete",
                "payments.deleteStarGift",
                json!("400:X"),
                words(&[0x3cdaf8aa, 0x69279795, 9]),
            ),
            (
                "save",
                "payments.saveStarGift",
                json!(words(&[TRUE])),
                [words(&[0x2a2a697c, 1]), slug()].concat(),
            ),
            (
                "transfer",
                "payments.transferStarGift",
                json!("400:USER_DISALLOWED_STARGIFTS"),
                [words(&[0x7f18176a]), slug(), user()].concat(),
            ),
            (
                "deposit",
                "payments.depositStarGift",
                json!("400:X"),
                [words(&[0xc0a2ea9f, 1]), user(), text("s")].concat(),
            ),
            (
                "display",
                "payments.displayStarGift",
                json!("400:X"),
                [words(&[0x4aa5f0fe, 1]), user(), text("s")].concat(),
            ),
            (
                "notifications",
                "payments.toggleChatStarGiftNotifications",
                json!("400:X"),
                [words(&[0x60eaefa1, 1]), user()].concat(),
            ),
            (
                "price",
                "payments.updateStarGiftPrice",
                json!("400:STARGIFT_RESELL_TOO_EARLY_60"),
                [
                    words(&[0xedbe6ccb, 0xf101aa7f]),
                    user(),
                    long(77),
                    words(&[0xbbb6b4a3]),
                    long(500),
                    words(&[0]),
                ]
                .concat(),
            ),
        ],
        &[
            json!(["completed"]),
            json!(["completed"]),
            json!(["completed"]),
            json!(["error disallowedStarGift"]),
            json!(["error generic"]),
            json!(["error generic"]),
            json!(["completed"]),
            json!(["error starGiftResellTooEarly(60)"]),
        ],
    );
}

#[test]
fn engine_star_gift_purchases_stop_at_the_failed_request() {
    check(
        vec![
            (
                "drop",
                "payments.getPaymentForm",
                json!("400:X"),
                form([words(&[0x0923d8d1]), slug()].concat()),
            ),
            (
                "buy",
                "payments.getPaymentForm",
                json!("400:X"),
                form(
                    [
                        words(&[0xe9b0c658, 6]),
                        text("s"),
                        user(),
                        words(&[0x751f3146]),
                        text("hi"),
                        words(&[0x1cb5c415, 0]),
                    ]
                    .concat(),
                ),
            ),
            (
                "upgrade",
                "payments.sendStarsForm",
                json!("400:STARGIFT_ALREADY_UPGRADED"),
                [
                    words(&[0x7998c914]),
                    long(5),
                    words(&[0x4d818d5d, 1]),
                    slug(),
                ]
                .concat(),
            ),
            (
                "",
                "payments.getSavedStarGift",
                json!("400:X"),
                [words(&[0xb455a106, 0x1cb5c415, 1]), slug()].concat(),
            ),
        ],
        &[
            json!(["error generic"]),
            json!(["error generic"]),
            json!(["error alreadyUpgraded"]),
        ],
    );
}

#[test]
fn engine_star_gift_lookups_return_fallbacks_for_failures() {
    check(
        vec![
            (
                "preview",
                "payments.getStarGiftUpgradePreview",
                json!("400:X"),
                [words(&[0x9c9abcb1]), long(61)].concat(),
            ),
            (
                "canSend",
                "payments.checkCanSendGift",
                json!("400:X"),
                [words(&[0xc0c4edc9]), long(62)].concat(),
            ),
            (
                "unlisted",
                "payments.getUnlistedStarGifts",
                json!("400:X"),
                [
                    words(&[0xfb9efc85, 1, 0x1cb5c415, 1]),
                    long(11),
                    text("o"),
                    words(&[3]),
                ]
                .concat(),
            ),
            (
                "unique",
                "payments.getUniqueStarGift",
                json!("400:STARGIFT_SLUG_INVALID"),
                [words(&[0xa1974d72]), text("s")].concat(),
            ),
            ("cached", "", json!(null), Bytes::new()),
            (
                "value",
                "payments.getUniqueStarGiftValueInfo",
                json!("400:X"),
                [words(&[0x4365af6b]), text("s")].concat(),
            ),
            (
                "attributes",
                "payments.getStarGiftUpgradeAttributes",
                json!("400:X"),
                [words(&[0x6d038b58]), long(63)].concat(),
            ),
        ],
        &[
            json!(["nil", "completed"]),
            json!(["unavailable(text: \"\", entities: [])", "completed"]),
            json!(["nil", "completed"]),
            json!(["error invalidSlug"]),
            json!(["nil", "completed"]),
            json!(["nil", "completed"]),
            json!(["nil", "completed"]),
        ],
    );
}

#[test]
fn engine_cache_reads_and_unauthorized_purchases_use_the_same_account_network() {
    check(
        vec![
            (
                "canPurchase",
                "payments.canPurchaseStore",
                json!(words(&[TRUE])),
                words(&[0x4fdc5ea7, 0xa6751e66, 0]),
            ),
            (
                "appStore",
                "payments.assignAppStoreTransaction",
                json!("406:X"),
                words(&[0x80ed747d, 0x03020103, 0xa6751e66, 1]),
            ),
        ],
        &[
            json!(["true", "completed"]),
            json!(["error serverProvided"]),
        ],
    );
}
