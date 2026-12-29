use crate::common::batch;
use serde_json::{json, Value};

const TOP_UP: &str = "payments.getStarsTopupOptions";
const GIFT: &str = "payments.getStarsGiftOptions";
const GIVEAWAY: &str = "payments.getStarsGiveawayOptions";
const PAY: &str = "payments.sendStarsForm";
const LOOKUP: &str = "payments.getStarsTransactionsByID";
const CHANGE: &str = "payments.changeStarsSubscription";
const FULFILL: &str = "payments.fulfillStarsSubscription";
const HISTORY: &str = "payments.getStarsTransactions";
const SUBSCRIPTIONS: &str = "payments.getStarsSubscriptions";
const STATUS: &str = "payments.getStarsStatus";
const WIDE: i64 = 9_007_199_254_740_993;
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;

fn check(cases: &[(&str, Value, Value)]) {
    super::require_linked_backend();
    let inputs: Vec<_> = cases.iter().map(|(_, input, _)| input.clone()).collect();
    for ((name, _, expected), actual) in cases.iter().zip(batch("linked-stars", &inputs)) {
        assert_eq!(&actual, expected, "{name}");
    }
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn wire<const N: usize>(parts: [Vec<u8>; N]) -> Vec<u8> {
    parts.into_iter().flatten().collect()
}

fn text(value: &str) -> Vec<u8> {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    let mut data = words(&[0x1cb5c415, records.len() as u32]);
    data.extend(records.iter().flatten().copied());
    data
}

fn input_peer(id: i64) -> Vec<u8> {
    wire([words(&[0xdde8a54c]), long(id), long(id + 1000)])
}

fn peer(id: i64) -> Vec<u8> {
    wire([words(&[0x59511722]), long(id)])
}

fn user(id: i64, name: &str) -> Vec<u8> {
    wire([
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ])
}

fn balance(value: i64, nanos: u32) -> Vec<u8> {
    wire([words(&[0xbbb6b4a3]), long(value), words(&[nanos])])
}

fn ton(value: i64) -> Vec<u8> {
    wire([words(&[0x74aee3e0]), long(value)])
}

#[derive(Default)]
struct Status<'a> {
    balance: Option<Vec<u8>>,
    subscriptions: Option<&'a [Vec<u8>]>,
    subscriptions_next: Option<&'a str>,
    missing_balance: Option<i64>,
    history: Option<&'a [Vec<u8>]>,
    next: Option<&'a str>,
    users: &'a [Vec<u8>],
}

fn status(fields: Status<'_>) -> Vec<u8> {
    let flags = u32::from(fields.next.is_some())
        | (u32::from(fields.subscriptions.is_some()) << 1)
        | (u32::from(fields.subscriptions_next.is_some()) << 2)
        | (u32::from(fields.history.is_some()) << 3)
        | (u32::from(fields.missing_balance.is_some()) << 4);
    wire([
        words(&[0x6c9ce8ed, flags]),
        fields.balance.unwrap_or_else(|| balance(0, 0)),
        fields.subscriptions.map_or_else(Vec::new, vector),
        fields.subscriptions_next.map_or_else(Vec::new, text),
        fields.missing_balance.map_or_else(Vec::new, long),
        fields.history.map_or_else(Vec::new, vector),
        fields.next.map_or_else(Vec::new, text),
        vector(&[]),
        vector(fields.users),
    ])
}

fn offer(
    constructor: u32,
    flags: u32,
    count: i64,
    product: Option<&str>,
    currency: &str,
    price: i64,
) -> Vec<u8> {
    wire([
        words(&[constructor, flags]),
        long(count),
        product.map_or_else(Vec::new, text),
        text(currency),
        long(price),
    ])
}

fn transaction(id: &str, amount: Vec<u8>, peer: Vec<u8>, flags: u32) -> Vec<u8> {
    wire([
        words(&[0x412c50f7, flags]),
        text(id),
        amount,
        words(&[7200]),
        peer,
    ])
}

fn subscription(
    id: &str,
    peer_id: i64,
    flags: u32,
    amount: i64,
    offer: Option<[&str; 3]>,
) -> Vec<u8> {
    wire([
        words(&[0x2e6eab1a, flags]),
        text(id),
        peer(peer_id),
        words(&[7500, 0x05416d58, 2_592_000]),
        long(amount),
        offer.map_or_else(Vec::new, |[invite, title, invoice]| {
            wire([text(invite), text(title), text(invoice)])
        }),
    ])
}

fn receipt(id: u32, peer_id: i64, slug: Option<&str>, reply: Option<u32>) -> Vec<u8> {
    wire([
        words(&[
            0x1f2b0afd,
            0x7a800e0a,
            if reply.is_none() { 2 } else { 10 },
            id,
        ]),
        peer(peer_id),
        reply.map_or_else(Vec::new, |reply| words(&[0xddb5ab75, 16, reply])),
        words(&[7200, 0xc624b16e, u32::from(slug.is_some())]),
        text("XTR"),
        long(17),
        slug.map_or_else(Vec::new, text),
        words(&[0, 0]),
    ])
}

fn payment_result(updates: &[Vec<u8>]) -> Vec<u8> {
    wire([
        words(&[0x4e5f810d, 0x74ae4240]),
        vector(updates),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ])
}

fn request(users: &[i64], method: &str, replies: Value, actions: Value) -> Value {
    json!({"users": users, "methods": [method], "replies": {(method): replies}, "actions": actions})
}

fn option(count: i64, product: Option<&str>, currency: &str, price: i64, extended: bool) -> Value {
    json!({"count": count.to_string(), "product": product, "currency": currency, "amount": price.to_string(), "extended": extended})
}

fn amount(value: i64, nanos: i32) -> Value {
    json!({"value": value.to_string(), "nanos": nanos})
}

fn message(peer: i64, id: i32) -> Value {
    json!({"peer": peer, "namespace": 0, "id": id})
}

fn done(receipt: Value) -> Value {
    json!({"kind": "done", "receipt": receipt, "subscriptionPeer": null, "hasGift": false})
}

fn pay(form: i64, source: Value) -> Value {
    json!({"op": "payment", "form": form.to_string(), "source": source})
}

fn slug(value: &str) -> Value {
    json!({"kind": "slug", "value": value})
}

fn invoice_message(peer: i64, id: i32) -> Value {
    json!({"kind": "message", "peer": peer, "message": id, "namespace": 0})
}

fn payment_wire(form: i64, invoice: Vec<u8>) -> Vec<u8> {
    wire([words(&[0x7998c914]), long(form), invoice])
}

fn slug_wire(value: &str) -> Vec<u8> {
    wire([words(&[0xc326caef]), text(value)])
}

fn overlay(mut base: Value, changes: Value) -> Value {
    base.as_object_mut()
        .unwrap()
        .extend(changes.as_object().unwrap().clone());
    base
}

fn transaction_state(
    id: &str,
    value: i64,
    nanos: i32,
    currency: i32,
    kind: Value,
    extra: Value,
) -> Value {
    overlay(
        json!({
            "id": id, "amount": amount(value, nanos), "currency": currency, "peer": kind, "flags": 0, "date": 7200,
            "title": null, "description": null, "transactionDate": null, "transactionUrl": null, "paidMessage": null,
            "giveawayMessage": null, "mediaCount": 0, "subscriptionPeriod": null, "floodskipNumber": null,
            "starrefCommissionPermille": null, "starrefPeerId": null, "starrefAmount": null,
            "paidMessageCount": null, "premiumGiftMonths": null, "adsProceedsFromDate": null, "adsProceedsToDate": null
        }),
        extra,
    )
}

fn lookup(peer: i64, id: &str, ton: bool, refund: bool) -> Value {
    json!({"op": "lookup", "peer": peer, "id": id, "ton": ton, "refund": refund})
}

fn lookup_wire(flags: u32, transaction_flags: u32, id: &str) -> Vec<u8> {
    wire([
        words(&[0x2dca16b8, flags]),
        input_peer(41),
        vector(&[wire([words(&[0x206ae6d1, transaction_flags]), text(id)])]),
    ])
}

#[test]
fn top_up_options_preserve_order_and_full_width_amounts() {
    let reply = vector(&[
        offer(
            0x0bd915c0,
            3,
            WIDE,
            Some("fixture.stars.12"),
            "USD",
            i64::MAX,
        ),
        offer(0x0bd915c0, 0, 4, None, "EUR", 0),
    ]);
    check(&[(
        "ordered top-up options and error fallback",
        request(
            &[],
            TOP_UP,
            json!([reply, "STARS_OPTIONS_UNAVAILABLE"]),
            json!([{"op": "topUp"}, {"op": "topUp"}]),
        ),
        json!({
            "trace": [[option(WIDE, Some("fixture.stars.12"), "USD", i64::MAX, true), option(4, None, "EUR", 0, false)], []],
            "payloads": {(TOP_UP): vec![words(&[0xc00ec7d3]); 2]}
        }),
    )]);
}

#[test]
fn gift_options_send_a_user_only_when_the_peer_resolves() {
    let reply = vector(&[offer(0x5e0589f1, 2, 27, None, "XTR", 45)]);
    check(&[(
        "specific user, unresolved user, and absent user flag",
        request(
            &[41],
            GIFT,
            json!([reply, vector(&[]), "FIXTURE_REJECTED"]),
            json!([
                {"op": "giftOptions", "peer": 41}, {"op": "giftOptions", "peer": 99}, {"op": "giftOptions"}
            ]),
        ),
        json!({
            "trace": [[option(27, None, "XTR", 45, true)], [], []],
            "payloads": {(GIFT): [
                wire([words(&[0xd3c96bc8, 1, 0xf21158c6]), long(41), long(1041)]),
                words(&[0xd3c96bc8, 0]), words(&[0xd3c96bc8, 0])
            ]}
        }),
    )]);
}

#[test]
fn giveaway_options_map_winner_flags_and_the_canonical_product_id() {
    let winners = vector(&[
        wire([words(&[0x54236209, 1, 3]), long(WIDE)]),
        wire([words(&[0x54236209, 0, 5]), long(11)]),
    ]);
    let reply = vector(&[wire([
        words(&[0x94ce852a, 7]),
        long(700),
        words(&[13]),
        text("telegram_stars.topup.700"),
        text("EUR"),
        long(999),
        winners,
    ])]);
    check(&[(
        "giveaway options and winner variants",
        request(
            &[],
            GIVEAWAY,
            json!([reply, "FIXTURE_REJECTED"]),
            json!([{"op": "giveawayOptions"}, {"op": "giveawayOptions"}]),
        ),
        json!({
            "trace": [[overlay(option(700, Some("org.telegram.telegramStars.topup.700"), "EUR", 999, true), json!({
                "yearlyBoosts": 13, "isDefault": true, "winners": [
                    {"users": 3, "starsPerUser": "9007199254740993", "isDefault": true},
                    {"users": 5, "starsPerUser": "11", "isDefault": false}
                ]
            }))], []],
            "payloads": {(GIVEAWAY): vec![words(&[0xbd1efd3e]); 2]}
        }),
    )]);
}

#[test]
fn payment_errors_map_server_codes_and_missing_invoice_does_not_send() {
    let server_error =
        |message| json!({"kind": "error", "error": "serverProvided", "message": message});
    let mapped_error = |error| json!({"kind": "error", "error": error});
    let errors = [
        (
            "STARGIFT_ALREADY_UPGRADED",
            server_error("STARGIFT_ALREADY_UPGRADED"),
        ),
        ("BOT_PRECHECKOUT_FAILED", mapped_error("precheckoutFailed")),
        ("PAYMENT_FAILED", mapped_error("paymentFailed")),
        ("INVOICE_ALREADY_PAID", mapped_error("alreadyPaid")),
        ("MEDIA_ALREADY_PAID", mapped_error("alreadyPaid")),
        ("STARGIFT_USAGE_LIMITED", mapped_error("starGiftOutOfStock")),
        (
            "STARGIFT_USER_USAGE_LIMITED",
            mapped_error("starGiftUserLimit"),
        ),
        ("FIXTURE_REJECTED", mapped_error("generic")),
        ("406:FIXTURE_REJECTED", server_error("FIXTURE_REJECTED")),
    ];
    let replies: Vec<_> = errors.iter().map(|(error, _)| *error).collect();
    let mut expected = vec![mapped_error("generic")];
    expected.extend(errors.iter().map(|(_, result)| result.clone()));
    let mut actions = vec![pay(1, invoice_message(99, 77))];
    actions.extend(vec![pay(WIDE, slug("gift-order")); errors.len()]);
    check(&[(
        "missing peer, mapped payment failures, and RPC 406",
        request(&[], PAY, json!(replies), json!(actions)),
        json!({
            "trace": expected,
            "payloads": {(PAY): vec![payment_wire(WIDE, slug_wire("gift-order")); errors.len()]}
        }),
    )]);
}

#[test]
fn payment_verification_and_receipts_match_the_requested_invoice() {
    let verification = "https://example.invalid/verify";
    check(&[(
        "external verification, slug receipt, message receipt, and subscription with no receipt",
        request(
            &[41],
            PAY,
            json!([
                wire([words(&[0xd8411139]), text(verification)]),
                payment_result(&[
                    receipt(70, 41, Some("other"), None),
                    receipt(71, 41, Some("order"), None)
                ]),
                payment_result(&[
                    receipt(72, 41, None, Some(18)),
                    receipt(73, 41, None, Some(19))
                ]),
                payment_result(&[])
            ]),
            json!([
                pay(11, slug("order")),
                pay(12, slug("order")),
                pay(13, invoice_message(41, 19)),
                pay(14, json!({"kind": "subscription", "value": "invite"}))
            ]),
        ),
        json!({
            "trace": [{"kind": "verification", "url": verification}, done(message(41, 71)), done(message(41, 73)), done(Value::Null)],
            "payloads": {(PAY): [
                payment_wire(11, slug_wire("order")), payment_wire(12, slug_wire("order")),
                payment_wire(13, wire([words(&[0xc5b56859]), input_peer(41), words(&[19])])),
                payment_wire(14, wire([words(&[0x34e793f1]), text("invite")]))
            ]}
        }),
    )]);
}

#[test]
fn transaction_lookup_stops_at_the_first_row_even_if_its_peer_is_missing() {
    let missing = transaction(
        "missing-peer",
        balance(1, 0),
        wire([words(&[0xd80da15d]), peer(99)]),
        0,
    );
    let fallback = transaction("fallback", balance(2, 0), words(&[0xb457b375]), 0);
    let query = lookup(41, "lookup", true, true);
    check(&[(
        "missing request peer, error, absent and empty history, and missing transaction peer",
        request(
            &[41],
            LOOKUP,
            json!([
                "FIXTURE_REJECTED",
                status(Status::default()),
                status(Status {
                    history: Some(&[]),
                    ..Status::default()
                }),
                status(Status {
                    history: Some(&[missing, fallback]),
                    ..Status::default()
                })
            ]),
            json!([
                lookup(99, "missing", false, false),
                query,
                query,
                query,
                query
            ]),
        ),
        json!({"trace": [null, null, null, null, null], "payloads": {(LOOKUP): vec![lookup_wire(1, 1, "lookup"); 4]}}),
    )]);
}

#[test]
fn transaction_lookup_maps_store_and_service_peers_and_signed_amounts() {
    let kinds = [
        (0xb457b375, "appStore"),
        (0x7b560a0b, "playMarket"),
        (0xe92fd902, "fragment"),
        (0x250dbaf8, "premiumBot"),
        (0x60682812, "ads"),
        (0xf9677aad, "apiLimitExtension"),
        (0x95f2bfe4, "unsupported"),
    ];
    let fallback = transaction("fallback", balance(2, 0), words(&[0xb457b375]), 0);
    let replies = kinds.map(|(kind, _)| {
        status(Status {
            history: Some(&[
                transaction("lookup", balance(-9, 17), words(&[kind]), 0),
                fallback.clone(),
            ]),
            ..Status::default()
        })
    });
    let expected =
        kinds.map(|(_, kind)| transaction_state("lookup", -9, 17, 0, json!(kind), json!({})));
    check(&[(
        "ordered first-row lookup across transaction kinds",
        request(
            &[41],
            LOOKUP,
            json!(replies),
            json!(vec![lookup(41, "lookup", false, false); kinds.len()]),
        ),
        json!({"trace": expected, "payloads": {(LOOKUP): vec![lookup_wire(0, 0, "lookup"); kinds.len()]}}),
    )]);
}

#[test]
fn rich_refund_lookup_imports_response_peers_and_preserves_commerce_metadata() {
    let rich = wire([
        transaction(
            "rich",
            ton(-WIDE),
            wire([words(&[0xd80da15d]), peer(42)]),
            0x3fffbf7b,
        ),
        text("Receipt"),
        text("Commerce fixture"),
        words(&[7300]),
        text("https://example.invalid/receipt"),
        words(&[73]),
        vector(&[]),
        words(&[2_592_000, 74, 5, 16]),
        peer(43),
        balance(17, 18),
        words(&[19, 20, 7100, 7199]),
    ]);
    let response = status(Status {
        history: Some(&[rich]),
        users: &[user(42, "Receipt owner"), user(43, "Referrer")],
        ..Status::default()
    });
    check(&[(
        "lookup merges a returned user before resolving transaction peer",
        request(
            &[41],
            LOOKUP,
            json!([response]),
            json!([
                {"op": "peerName", "peer": 42}, lookup(41, "rich", true, true),
                {"op": "peerName", "peer": 42}, {"op": "peerName", "peer": 43}
            ]),
        ),
        json!({
            "trace": [
                null,
                transaction_state("rich", -WIDE, 0, 1, json!(42), json!({
                    "flags": 65_533, "title": "Receipt", "description": "Commerce fixture", "transactionDate": 7300,
                    "transactionUrl": "https://example.invalid/receipt", "paidMessage": message(41, 73),
                    "giveawayMessage": message(42, 74), "subscriptionPeriod": 2_592_000, "floodskipNumber": 5,
                    "starrefCommissionPermille": 16, "starrefPeerId": 43, "starrefAmount": amount(17, 18),
                    "paidMessageCount": 19, "premiumGiftMonths": 20, "adsProceedsFromDate": 7100, "adsProceedsToDate": 7199
                })),
                "Receipt owner", "Referrer"
            ],
            "payloads": {(LOOKUP): [lookup_wire(1, 1, "rich")]}
        }),
    )]);
}

#[test]
fn subscription_mutations_keep_cancel_flags_and_treat_missing_peers_as_noops() {
    let change = |peer, cancel: bool| json!({"op": "changeSubscription", "peer": peer, "id": "sub", "cancel": cancel});
    let fulfill = |peer| json!({"op": "fulfillSubscription", "peer": peer, "id": "sub"});
    let change_wire = |value| {
        wire([
            words(&[0xc7770878, 1]),
            input_peer(41),
            text("sub"),
            words(&[value]),
        ])
    };
    let fulfill_wire = wire([words(&[0xcc5bebb3]), input_peer(41), text("sub")]);
    check(&[(
        "cancel and fulfill distinguish completion from RPC errors",
        json!({
            "users": [41], "methods": [CHANGE, FULFILL], "replies": {
                (CHANGE): [words(&[TRUE]), words(&[FALSE]), "FIXTURE_REJECTED"],
                (FULFILL): [words(&[TRUE]), words(&[FALSE]), "FIXTURE_REJECTED"]
            },
            "actions": [
                change(99, true), fulfill(99), change(41, true), change(41, false),
                change(41, true), fulfill(41), fulfill(41), fulfill(41)
            ]
        }),
        json!({
            "trace": [true, true, true, true, false, true, true, false],
            "payloads": {
                (CHANGE): [change_wire(TRUE), change_wire(FALSE), change_wire(TRUE)],
                (FULFILL): vec![fulfill_wire; 3]
            }
        }),
    )]);
}

fn history_state(transactions: Value, can_load_more: bool) -> Value {
    json!({"transactions": transactions, "canLoadMore": can_load_more, "isLoading": false})
}

#[test]
fn history_pagination_uses_direction_currency_and_server_offsets() {
    let first = transaction("first", ton(8), words(&[0xe92fd902]), 0);
    let second = transaction("second", ton(9), words(&[0xe92fd902]), 0);
    let replacement = transaction("replacement", ton(11), words(&[0xe92fd902]), 0);
    let page = |id, value| transaction_state(id, value, 0, 1, json!("fragment"), json!({}));
    let rpc = |flags, offset, limit| {
        wire([
            words(&[0x69da4557, flags]),
            input_peer(41),
            text(offset),
            words(&[limit]),
        ])
    };
    check(&[(
        "incoming TON pagination, reload, and outgoing Stars",
        request(
            &[41],
            HISTORY,
            json!([
                status(Status {
                    history: Some(&[first]),
                    next: Some("after"),
                    ..Status::default()
                }),
                status(Status {
                    history: Some(&[second]),
                    ..Status::default()
                }),
                status(Status {
                    history: Some(&[replacement]),
                    ..Status::default()
                }),
                status(Status {
                    history: Some(&[]),
                    ..Status::default()
                })
            ]),
            json!([
                {"op": "openTransactions", "context": "incoming", "peer": 41, "ton": true, "mode": "incoming"},
                {"op": "loadTransactions", "context": "incoming"},
                {"op": "transactions", "context": "incoming", "waitFor": {"ids": ["first"], "isLoading": false}},
                {"op": "loadTransactions", "context": "incoming"},
                {"op": "transactions", "context": "incoming", "waitFor": {"ids": ["first", "second"], "isLoading": false}},
                {"op": "loadTransactions", "context": "incoming"},
                {"op": "reloadTransactions", "context": "incoming"},
                {"op": "transactions", "context": "incoming", "waitFor": {"ids": ["replacement"], "isLoading": false}},
                {"op": "openTransactions", "context": "outgoing", "peer": 41, "ton": false, "mode": "outgoing"},
                {"op": "loadTransactions", "context": "outgoing"},
                {"op": "transactions", "context": "outgoing", "waitFor": {"isLoading": false, "canLoadMore": false}}
            ]),
        ),
        json!({
            "trace": [
                null, null, history_state(json!([page("first", 8)]), true),
                null, history_state(json!([page("first", 8), page("second", 9)]), false),
                null, null, history_state(json!([page("replacement", 11)]), false), null, null, history_state(json!([]), false)
            ],
            "payloads": {(HISTORY): [rpc(17, "", 25), rpc(17, "after", 50), rpc(17, "", 25), rpc(2, "", 25)]}
        }),
    )]);
}

#[test]
fn subscription_pages_filter_missing_balance_and_finish_on_frozen_method() {
    let due = subscription(
        "past-due",
        41,
        223,
        WIDE,
        Some(["invite", "Fixture subscription", "invoice"]),
    );
    let paid = subscription("paid", 41, 0, 3, None);
    let unknown = subscription("unknown", 99, 4, 5, None);
    let second_wire = subscription("second", 41, 4, 6, None);
    let first = json!({
        "id": "past-due", "flags": 15, "peer": 41, "untilDate": 7500, "period": 2_592_000, "amount": amount(WIDE, 0),
        "inviteHash": "invite", "title": "Fixture subscription", "invoiceSlug": "invoice"
    });
    let second = json!({
        "id": "second", "flags": 4, "peer": 41, "untilDate": 7500, "period": 2_592_000, "amount": amount(6, 0),
        "inviteHash": null, "title": null, "invoiceSlug": null
    });
    let rpc = |flags, offset| wire([words(&[0x032512c5, flags, 0x7da07ec9]), text(offset)]);
    check(&[(
        "filtered subscriptions across pages and frozen-method fallback",
        request(
            &[1000, 41],
            SUBSCRIPTIONS,
            json!([
                status(Status {
                    balance: Some(balance(990, 0)),
                    subscriptions: Some(&[paid, unknown, due]),
                    subscriptions_next: Some("next"),
                    missing_balance: Some(9),
                    ..Status::default()
                }),
                status(Status {
                    subscriptions: Some(&[second_wire]),
                    ..Status::default()
                }),
                "FROZEN_METHOD_INVALID"
            ]),
            json!([
                {"op": "openSubscriptions", "context": "due", "missingBalance": true},
                {"op": "subscriptions", "context": "due", "waitFor": {"ids": ["past-due"], "isLoading": false}},
                {"op": "loadSubscriptions", "context": "due"},
                {"op": "subscriptions", "context": "due", "waitFor": {"ids": ["past-due", "second"], "isLoading": false}},
                {"op": "openSubscriptions", "context": "frozen", "missingBalance": false},
                {"op": "subscriptions", "context": "frozen", "waitFor": {"isLoading": false, "canLoadMore": false}}
            ]),
        ),
        json!({
            "trace": [
                null, {"subscriptions": [first], "balance": amount(9, 0), "canLoadMore": true, "isLoading": false},
                null, {"subscriptions": [first, second], "balance": amount(0, 0), "canLoadMore": false, "isLoading": false},
                null, {"subscriptions": [], "balance": amount(0, 0), "canLoadMore": false, "isLoading": false}
            ],
            "payloads": {(SUBSCRIPTIONS): [rpc(1, ""), rpc(1, "next"), rpc(0, "")]}
        }),
    )]);
}

fn balance_state(flags: i32, value: i64, nanos: i32, rows: Value, can_load_more: bool) -> Value {
    json!({
        "flags": flags, "balance": amount(value, nanos), "transactions": rows,
        "canLoadMore": can_load_more, "isLoading": false
    })
}

fn now() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs() as i64
}

#[test]
fn balance_refresh_replaces_optimistic_entries_and_keeps_ton_separate() {
    super::require_linked_backend();
    let server = transaction("server", balance(5, 900_000_000), words(&[0xb457b375]), 0);
    let refreshed = transaction("refreshed", balance(7, 1), words(&[0xb457b375]), 0);
    let input = request(
        &[1000],
        STATUS,
        json!([
            status(Status {
                balance: Some(balance(5, 900_000_000)),
                history: Some(&[server]),
                next: Some("more"),
                ..Status::default()
            }),
            status(Status {
                balance: Some(balance(7, 1)),
                history: Some(&[refreshed]),
                ..Status::default()
            }),
            status(Status {
                balance: Some(ton(99)),
                ..Status::default()
            })
        ]),
        json!([
            {"op": "openBalance", "context": "stars", "ton": false},
            {"op": "balance", "context": "stars", "waitFor": {"ids": ["server"]}},
            {"op": "addBalance", "context": "stars", "amount": amount(0, 200_000_000), "addTransaction": true},
            {"op": "balance", "context": "stars", "waitFor": {"count": 2}},
            {"op": "addBalance", "context": "stars", "amount": amount(-7, 0), "addTransaction": false},
            {"op": "balance", "context": "stars", "waitFor": {"balance": amount(0, 0)}},
            {"op": "loadBalance", "context": "stars", "force": false},
            {"op": "loadBalance", "context": "stars", "force": true},
            {"op": "balance", "context": "stars", "waitFor": {"ids": ["refreshed"]}},
            {"op": "openBalance", "context": "ton", "ton": true},
            {"op": "balance", "context": "ton", "waitFor": {"balance": amount(99, 0)}}
        ]),
    );
    let before = now();
    let actual = batch("linked-stars", &[input]).pop().unwrap();
    let after = now();
    let created = &actual["trace"][3]["transactions"][0];
    let id = created["id"].as_str().unwrap();
    let date = created["date"].as_i64().unwrap();
    assert!(
        id.parse::<u32>().is_ok(),
        "unexpected local transaction ID {id}"
    );
    assert!(
        (before..=after).contains(&date),
        "local transaction date {date} outside {before}..={after}"
    );
    let local = transaction_state(
        id,
        0,
        200_000_000,
        0,
        json!("appStore"),
        json!({"flags": 2, "date": date}),
    );
    let server = transaction_state("server", 5, 900_000_000, 0, json!("appStore"), json!({}));
    let refreshed = transaction_state("refreshed", 7, 1, 0, json!("appStore"), json!({}));
    let rpc = |flags| wire([words(&[0x4ea9b3bf, flags]), input_peer(1000)]);
    assert_eq!(
        actual,
        json!({
            "trace": [
                null, balance_state(0, 5, 900_000_000, json!([server]), true),
                null, balance_state(1, 6, 100_000_000, json!([local, server]), true),
                null, balance_state(1, 0, 0, json!([local, server]), true),
                null, null, balance_state(0, 7, 1, json!([refreshed]), false),
                null, balance_state(0, 99, 0, json!([]), false)
            ],
            "payloads": {(STATUS): [rpc(0), rpc(0), rpc(1)]}
        })
    );
}

#[test]
fn api_amounts_preserve_unscaled_signed_fields_outside_the_json_safe_integer_range() {
    super::require_linked_backend();
    let inputs = [
        json!({"op":"apiStars","fields":{"value":"-9007199254740993","nanos":2147483647}}),
        json!({"op":"apiStars","fields":{"value":"9007199254740993","nanos":-2147483648_i32}}),
        json!({"op":"apiTon","value":"9007199254740993"}),
        json!({"op":"apiStars","fields":{"value":"0","nanos":-1}}),
        json!({"op":"apiTon","value":"0"}),
    ];
    let actual = batch("stars", &inputs);
    assert_eq!(
        actual,
        [
            json!({"value":"-9007199254740993","nanos":2147483647}),
            json!({"value":"9007199254740993","nanos":-2147483648_i32}),
            json!({"value":"9007199254740993","nanos":0}),
            json!({"value":"0","nanos":-1}),
            json!({"value":"0","nanos":0}),
        ]
    );
}
