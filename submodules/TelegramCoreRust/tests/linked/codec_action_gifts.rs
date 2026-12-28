#[path = "codec_action_records.rs"]
mod records;
#[path = "codec_wire.rs"]
mod wire;

use records::{
    action, captioned, entity, json_bytes, kept, nils, peers, recode, CHANNEL, GROUP, PI,
};
use serde_json::{json, Value};
use wire::*;

const SUITE: &str = "linked-codec_action_gifts";

fn gift(released_by: Option<i64>) -> V {
    let inner = vec![
        ("id", l(41)),
        ("title", V::Nil),
        ("file", o("TelegramMediaFile", file_record(12))),
        ("price", l(50)),
        ("convertStars", l(25)),
        ("availability", V::Nil),
        ("soldOut", V::Nil),
        ("flags", i(0)),
        ("upgradeStars", V::Nil),
        ("releasedBy", released_by.map(l).unwrap_or(V::Nil)),
        ("perUserLimit", V::Nil),
        ("lockedUntilDate", V::Nil),
        ("auctionSlug", V::Nil),
        ("auctionGiftsPerRound", V::Nil),
        ("auctionStartDate", V::Nil),
        ("upgradeVariantsCount", V::Nil),
        ("background", V::Nil),
    ];
    o(
        "StarGift",
        vec![("type", i(0)), ("value", o("Gift", inner))],
    )
}

fn unique_gift(released_by: Option<i64>) -> V {
    let mut inner = vec![
        ("id", l(1)),
        ("giftId", l(2)),
        ("title", s("t")),
        ("number", i(3)),
        ("slug", s("s")),
        ("ownerName", s("o")),
        ("attributes", oa(vec![])),
        (
            "availability",
            o("Availability", vec![("issued", i(1)), ("total", i(2))]),
        ),
    ];
    inner.extend(nils(&["giftAddress", "resellAmounts"]));
    inner.push(("resellForTonOnly", b(false)));
    inner.push(("releasedBy", released_by.map(l).unwrap_or(V::Nil)));
    inner.extend(nils(&["valueAmount", "valueCurrency", "valueUsdAmount"]));
    inner.push(("flags", i(0)));
    inner.extend(nils(&[
        "themePeerId",
        "peerColor",
        "hostPeerId",
        "minOfferStars",
        "minOfferNanotons",
        "feeBps",
        "craftChancePermille",
        "valueWeekAgoUsdAmount",
    ]));
    o(
        "StarGift",
        vec![("type", i(1)), ("value", o("UniqueGift", inner))],
    )
}

#[test]
fn gift_code_actions_keep_each_optional_value_independently() {
    let head = || {
        vec![
            ("slug", s("abc")),
            ("give", b(true)),
            ("unclaimed", b(true)),
        ]
    };
    let full = action(
        36,
        [
            head(),
            vec![
                ("pi", l(CHANNEL)),
                ("months", i(6)),
                ("currency", s("USD")),
                ("amount", l(10)),
                ("cryptoCurrency", s("TON")),
                ("cryptoAmount", l(11)),
            ],
            captioned(true),
        ]
        .concat(),
    );
    let empty = action(
        36,
        [
            head(),
            nils(&["pi"]),
            vec![("months", i(6))],
            nils(&["currency", "amount", "cryptoCurrency", "cryptoAmount"]),
            captioned(false),
        ]
        .concat(),
    );
    let probes = recode(&[
        (full.clone(), full),
        (
            action(
                36,
                [
                    head(),
                    vec![("months", i(6)), ("entities", oa(vec![entity()]))],
                ]
                .concat(),
            ),
            empty,
        ),
    ]);
    assert_eq!(peers(&probes), json!([[[2, 9]], []]));
}

#[test]
fn prize_stars_keep_the_giveaway_message_only_with_its_channel() {
    let prize = |peer: V, transaction: V, message: V| {
        action(
            43,
            vec![
                ("amount", l(50)),
                ("unclaimed", b(true)),
                ("pi", peer),
                ("transactionId", transaction),
                ("giveawayMsgId", message),
            ],
        )
    };
    let probes = recode(&[
        (
            prize(l(CHANNEL), s("tx"), i(12)),
            prize(l(CHANNEL), s("tx"), i(12)),
        ),
        (prize(V::Nil, V::Nil, i(12)), prize(V::Nil, V::Nil, V::Nil)),
        (
            prize(l(CHANNEL), V::Nil, V::Nil),
            prize(l(CHANNEL), V::Nil, V::Nil),
        ),
    ]);
    assert_eq!(peers(&probes), json!([[[2, 9]], [], [[2, 9]]]));
}

#[test]
fn star_gift_actions_list_recipient_sender_releaser_and_destination() {
    let flags = |keys: &[&'static str], value: bool| -> Rec {
        keys.iter().map(|key| (*key, b(value))).collect()
    };
    let full = action(
        44,
        [
            vec![("gift", gift(Some(CHANNEL))), ("convertStars", l(25))],
            captioned(true),
            flags(
                &[
                    "nameHidden",
                    "savedToProfile",
                    "converted",
                    "upgraded",
                    "canUpgrade",
                ],
                true,
            ),
            vec![("upgradeStars", l(75))],
            flags(&["isRefunded", "isPrepaidUpgrade"], true),
            vec![
                ("upgradeMessageId", i(15)),
                ("peerId", l(PI)),
                ("senderId", l(GROUP)),
                ("savedId", l(16)),
                ("prepaidUpgradeHash", s("hash")),
                ("giftMessageId", i(17)),
            ],
            flags(&["upgradeSeparate", "isAuctionAcquired"], true),
            vec![("toPeerId", l(8)), ("number", i(18))],
        ]
        .concat(),
    );
    let empty = action(
        44,
        [
            vec![("gift", gift(None)), ("convertStars", V::Nil)],
            captioned(false),
            flags(
                &[
                    "nameHidden",
                    "savedToProfile",
                    "converted",
                    "upgraded",
                    "canUpgrade",
                ],
                false,
            ),
            nils(&["upgradeStars"]),
            flags(&["isRefunded", "isPrepaidUpgrade"], false),
            nils(&[
                "upgradeMessageId",
                "peerId",
                "senderId",
                "savedId",
                "prepaidUpgradeHash",
                "giftMessageId",
            ]),
            flags(&["upgradeSeparate", "isAuctionAcquired"], false),
            nils(&["toPeerId", "number"]),
        ]
        .concat(),
    );
    let probes = recode(&[
        (full.clone(), full),
        (action(44, vec![("gift", gift(None))]), empty),
    ]);
    assert_eq!(
        peers(&probes),
        json!([[[0, 5], [1, 7], [2, 9], [0, 8]], []])
    );
}

#[test]
fn unique_gift_actions_read_legacy_resale_stars_and_hide_hidden_senders() {
    let pick =
        |present: bool, key: &'static str, value: V| (key, if present { value } else { V::Nil });
    let unique = |present: bool, hidden: bool, resale: V| {
        action(
            45,
            [
                vec![
                    ("gift", unique_gift(present.then_some(CHANNEL))),
                    ("isUpgrade", b(present)),
                    ("isTransferred", b(present)),
                    ("savedToProfile", b(present)),
                    pick(present, "canExportDate", i(1)),
                    pick(present, "transferStars", l(2)),
                    ("isRefunded", b(present)),
                    ("isPrepaidUpgrade", b(present)),
                    pick(present, "peerId", l(PI)),
                    pick(present, "senderId", l(GROUP)),
                    pick(present, "savedId", l(3)),
                    ("resaleAmount", resale),
                    pick(present, "canTransferDate", i(4)),
                    pick(present, "canResaleDate", i(5)),
                    pick(present, "dropOriginalDetailsStars", l(6)),
                    ("assigned", b(present)),
                    ("fromOffer", b(present)),
                    pick(present, "canCraftAt", i(7)),
                    ("isCrafted", b(present)),
                ],
                captioned(present),
                vec![("nameHidden", b(hidden))],
            ]
            .concat(),
        )
    };
    let ton = || json_bytes(r#"{"a":{"value":8,"nanos":0},"c":1}"#);
    let legacy = |resale: Option<i64>| {
        let mut out = vec![("gift", unique_gift(None))];
        out.extend(resale.map(|x| ("resaleStars", l(x))));
        action(45, out)
    };
    let probes = recode(&[
        (unique(true, false, ton()), unique(true, false, ton())),
        (unique(true, true, ton()), unique(true, true, ton())),
        (
            legacy(Some(12)),
            unique(
                false,
                false,
                json_bytes(r#"{"a":{"value":12,"nanos":0},"c":0}"#),
            ),
        ),
        (legacy(None), unique(false, false, V::Nil)),
    ]);
    assert_eq!(
        peers(&probes),
        json!([[[0, 5], [1, 7], [2, 9]], [[0, 5], [2, 9]], [], []])
    );
}

#[test]
fn gift_purchase_offers_keep_amounts_and_default_to_zero_stars() {
    let amount = || json_bytes(r#"{"a":{"value":40,"nanos":1},"c":0}"#);
    let zero = || json_bytes(r#"{"a":{"value":0,"nanos":0},"c":0}"#);
    let offer = |amount: V, date: i32, flag: bool| {
        action(
            56,
            vec![
                ("gift", unique_gift(None)),
                ("amount", amount),
                ("expireDate", i(date)),
                ("isAccepted", b(flag)),
                ("isDeclined", b(flag)),
            ],
        )
    };
    let declined = action(
        57,
        vec![
            ("gift", gift(None)),
            ("amount", amount()),
            ("hasExpired", b(true)),
        ],
    );
    recode(&[
        (offer(amount(), 9, true), offer(amount(), 9, true)),
        (
            action(56, vec![("gift", unique_gift(None))]),
            offer(zero(), 0, false),
        ),
        (declined.clone(), declined),
    ]);
}

struct Offer {
    flags: i32,
    amount: i64,
    fee: i32,
    gift: Value,
}

fn offer(offer: Offer) -> Rec {
    let value = json!({
        "flags": offer.flags,
        "offerId": 9,
        "gift": offer.gift,
        "amount": offer.amount,
        "feeBps": offer.fee,
        "expiresAt": 100,
        "offerAddress": "a"
    });
    action(70, vec![("offer", d(value.to_string().as_bytes()))])
}

fn hosted_gift(host: Option<i64>) -> Value {
    let mut value = json!({
        "id": 1, "giftId": 2, "title": "t", "number": 3, "slug": "s", "attributes": [],
        "availability": {"issued": 1, "total": 2}, "resellAmounts": [],
        "resellForTonOnly": false, "flags": 0
    });
    if let Some(host) = host {
        value["hostPeerId"] = json!(host);
    }
    json!({"type": 1, "value": value})
}

#[test]
fn onchain_offers_give_the_owner_the_amount_less_a_clamped_fee() {
    let cases = [
        (1000, 250, 975),
        (1000, 0, 1000),
        (1000, -5, 1000),
        (1000, 10_000, 0),
        (1000, 20_000, 0),
        (19_999, 1, 19_998),
        (i64::MAX, 10_000, 5807),
        (-1000, 0, 0),
    ];
    let records: Vec<Rec> = cases
        .iter()
        .map(|(amount, fee, _)| {
            offer(Offer {
                flags: 0,
                amount: *amount,
                fee: *fee,
                gift: hosted_gift(None),
            })
        })
        .collect();
    let probes = kept(&records);
    let owners: Vec<i64> = probes
        .iter()
        .map(|x| x["offer"]["owner"].as_i64().unwrap())
        .collect();
    assert_eq!(owners, cases.iter().map(|x| x.2).collect::<Vec<_>>());
}

#[test]
fn onchain_offers_show_the_bought_gift_and_drop_the_sellers_host_after_a_sale() {
    let file = base64(&bytes(&vec![(
        "_",
        o("TelegramMediaFile", file_record(12)),
    )]));
    let generic = json!({"type": 0, "value": {
        "id": 41, "file": file, "price": 50, "convertStars": 25, "flags": 0
    }});
    let host = json!([0, 77]);
    let cases = [
        (0, hosted_gift(Some(77)), false, host.clone()),
        (1, hosted_gift(Some(77)), false, Value::Null),
        (64, hosted_gift(Some(77)), false, Value::Null),
        (128, hosted_gift(Some(77)), false, host.clone()),
        (129, hosted_gift(Some(77)), true, host.clone()),
        (192, hosted_gift(Some(77)), false, host),
        (129, hosted_gift(None), true, Value::Null),
        (129, generic, false, Value::Null),
    ];
    let records: Vec<Rec> = cases
        .iter()
        .map(|case| {
            offer(Offer {
                flags: case.0,
                amount: 10,
                fee: 0,
                gift: case.1.clone(),
            })
        })
        .collect();
    super::require_linked_backend();
    let out = observe(SUITE, "action", &records, &["probe"]);
    for (index, case) in cases.iter().enumerate() {
        let probe = &out["probe"][index]["offer"];
        assert_eq!(probe["bought"], json!(case.2), "case {index}");
        assert_eq!(probe["displayedHost"], case.3, "case {index}");
    }
}
