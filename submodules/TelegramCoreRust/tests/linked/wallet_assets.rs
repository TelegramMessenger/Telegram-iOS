use serde_json::{json, Value};

type Bytes = Vec<u8>;
const STICKERS: &str = "wallet.setCardStickers";
const NFTS: &str = "wallet.getNfts";
const INFO: &str = "wallet.getStakingInfo";
const STAKE: &str = "wallet.stake";
const UNSTAKE: &str = "wallet.unstake";
const STREAM: &str = "toncenter.getStreamingUrl";
const API: &str = "toncenter.performApiRequest";
const GASLESS: &str = "wallet.getGaslessInfo";
const FULL_USER: &str = "users.getFullUser";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn double(n: f64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn blob(s: &[u8]) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s);
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn text(s: &str) -> Bytes {
    blob(s.as_bytes())
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn rpc(code: i32, message: &str) -> Value {
    json!({"code":code,"text":message})
}
fn error(name: &str) -> Value {
    json!({ "error": name })
}
fn nft(address: &str) -> Bytes {
    [
        words(&[0x173dfaf3, 0]),
        text(address),
        text("EQowner"),
        text("1"),
    ]
    .concat()
}
fn coordinates(values: [f64; 5], radius: Option<f64>) -> Bytes {
    [
        words(&[0xcfc9e002, radius.is_some() as u32]),
        values.into_iter().flat_map(double).collect(),
        radius.map(double).unwrap_or_default(),
    ]
    .concat()
}
fn sticker(nft: &str, at: Value) -> Value {
    json!({"nft":nft,"at":at})
}
fn set(stickers: Value) -> Value {
    json!({"op":"stickers","stickers":stickers})
}
fn check(cases: Vec<(Value, Value, Value, Value)>) {
    super::require_linked_backend();
    let mut inputs = vec![];
    let mut expected = vec![];
    for (replies, actions, trace, requests) in cases {
        inputs.push(json!({"replies":replies,"actions":actions}));
        expected.push(json!({"trace":trace,"requests":requests}));
    }
    assert_eq!(
        crate::common::batch("linked-wallet_assets", &inputs),
        expected
    );
}

#[test]
fn card_stickers_are_validated_locally_before_the_request() {
    let fine = || json!([1, 1, 1, 1, 0]);
    let many: Vec<_> = (0..11).map(|n| sticker(&format!("n{n}"), fine())).collect();
    let invalid = [
        json!(["nan", 1, 1, 1, 0]),
        json!([1, "inf", 1, 1, 0]),
        json!([1, 1, 1, 1, "inf"]),
        json!([-1, 1, 1, 1, 0]),
        json!([101, 1, 1, 1, 0]),
        json!([1, -0.5, 1, 1, 0]),
        json!([1, 100.5, 1, 1, 0]),
        json!([1, 1, 0, 1, 0]),
        json!([1, 1, 101, 1, 0]),
        json!([1, 1, 1, 0, 0]),
        json!([1, 1, 1, 101, 0]),
        json!([1, 1, 1, 1, 0, -1]),
        json!([1, 1, 1, 1, 0, "nan"]),
    ];
    let mut actions = vec![
        json!({"op":"stickers","stickers":[sticker("a", fine())],"background":"b"}),
        set(json!(many)),
        set(json!([sticker("a", fine()), sticker("a", fine())])),
    ];
    actions.extend(
        invalid
            .iter()
            .map(|x| set(json!([sticker("a", x.clone())]))),
    );
    let mut trace = vec![
        error("invalidSticker"),
        error("limitExceeded"),
        error("duplicate"),
    ];
    trace.extend(vec![error("invalidSticker"); invalid.len()]);
    check(vec![(
        json!({(STICKERS):[]}),
        json!(actions),
        json!(trace),
        json!({(STICKERS):[]}),
    )]);
}

#[test]
fn card_update_maps_server_errors_and_the_card_view_follows_cached_user_data() {
    let request = [
        words(&[0x068509ac, 1]),
        vector(&[
            [
                words(&[0x57df45a7]),
                coordinates([0.0, 100.0, 100.0, 0.5, -15.0], Some(0.0)),
                text("a"),
            ]
            .concat(),
            [
                words(&[0x57df45a7]),
                coordinates([100.0, 0.0, 0.5, 100.0, 400.0], None),
                text("b"),
            ]
            .concat(),
        ]),
        text("b"),
    ]
    .concat();
    let empty_request = [words(&[0x068509ac, 0]), vector(&[])].concat();
    let card_sticker = [
        words(&[0xf3010cba]),
        coordinates([1.0, 2.0, 3.0, 4.0, 5.0], Some(6.0)),
        nft("worn"),
    ]
    .concat();
    let full_card = [
        words(&[0x20876ce1, 15]),
        vector(&[card_sticker]),
        nft("back"),
        text("EQcard"),
        long(900),
        long(70),
        long(8),
    ]
    .concat();
    let bare_card = [words(&[0x20876ce1, 0]), text("EQbare"), long(1)].concat();
    let full = json!(["EQcard", 900, [[1, 2, 3, 4, 5, 6, "worn"]], "back", 70, 8]);
    let bare = json!(["EQbare", 1, [], null, null, null]);
    let errors = [
        ("WALLET_UNAVAILABLE", "unavailable"),
        ("WALLET_STICKER_INVALID", "invalidSticker"),
        ("WALLET_STICKER_LIMIT_EXCEEDED", "limitExceeded"),
        ("WALLET_STICKER_DUPLICATE", "duplicate"),
        ("WALLET_ADDRESS_INVALID", "invalidAddress"),
        ("WALLET_NFT_NOT_OWNED", "notOwned"),
        ("WALLET_NFT_INVALID", "invalidNft"),
        ("WALLET_STICKER_SAVED_PROFILE", "savedInProfile"),
        ("WALLET_CARD_BG_NOT_ALLOWED", "backgroundNotAllowed"),
        ("FLOOD_WAIT_7", "floodWait(7)"),
        ("FLOOD_WAIT_x", "generic"),
        ("OTHER", "generic"),
    ];
    let mut replies = vec![json!(full_card), json!(bare_card)];
    replies.extend(errors.iter().map(|(code, _)| rpc(400, code)));
    let two = json!([
        sticker("a", json!([0, 100, 100, 0.5, -15, 0])),
        sticker("b", json!([100, 0, 0.5, 100, 400]))
    ]);
    let mut actions = vec![
        json!({"op":"card"}),
        json!({"op":"stickers","stickers":two,"background":"b"}),
        json!({"op":"storeCard","present":true}),
        json!({"op":"card"}),
        set(json!([])),
        json!({"op":"storeCard","present":true}),
        json!({"op":"card"}),
        json!({"op":"storeCard","present":false}),
        json!({"op":"card"}),
    ];
    actions.extend(errors.iter().map(|_| set(json!([]))));
    let mut trace = vec![
        json!(null),
        full.clone(),
        full,
        bare.clone(),
        bare,
        json!(null),
    ];
    trace.extend(errors.iter().map(|(_, name)| error(name)));
    let mut requests = vec![request];
    requests.extend(vec![empty_request; errors.len() + 1]);
    check(vec![(
        json!({ (STICKERS): replies }),
        json!(actions),
        json!(trace),
        json!({ (STICKERS): requests }),
    )]);
}

#[test]
fn refreshing_the_card_requests_the_full_self_user() {
    check(vec![(
        json!({(FULL_USER):[]}),
        json!([{"op":"users","ids":[1000]},{"op":"refreshStart","method":FULL_USER}]),
        json!([true]),
        json!({(FULL_USER):[words(&[0xb60f5918, 0xf7c1b13f])]}),
    )]);
}

#[test]
fn nft_pages_clamp_the_limit_and_keep_the_next_offset() {
    let page = |items: &[Bytes], next: Option<&str>| {
        [
            words(&[0x794d486f, next.is_some() as u32]),
            vector(items),
            next.map(text).unwrap_or_default(),
        ]
        .concat()
    };
    let row =
        json!([null, "one", "EQowner", "1", null, null, null, null, null, null, null, null, null]);
    let request =
        |offset: &str, limit: u32| [words(&[0x8c12f3a4]), text(offset), words(&[limit])].concat();
    check(vec![(
        json!({(NFTS):[page(&[nft("one")], Some("2")), page(&[], None), page(&[], None), page(&[], None), rpc(400, "NO")]}),
        json!([
            {"op":"nfts","offset":""},
            {"op":"nfts","offset":"2","limit":100},
            {"op":"nfts","offset":"3","limit":0},
            {"op":"nfts","offset":"4","limit":7},
            {"op":"nfts","offset":"5","limit":-3}
        ]),
        json!([
            [[row], "2"],
            [[], null],
            [[], null],
            [[], null],
            error("generic")
        ]),
        json!({(NFTS):[request("", 20), request("2", 20), request("3", 1), request("4", 7), request("5", 1)]}),
    )]);
}

#[test]
fn staking_position_and_prepared_messages_decode_every_error() {
    let info = |flags: u32| {
        [
            words(&[0xd90a0d4a, flags]),
            double(0.25),
            long(10),
            long(8),
            long(2),
            words(&[600]),
            if flags & 4 != 0 { long(1) } else { vec![] },
            if flags & 8 != 0 { long(30) } else { vec![] },
            if flags & 16 != 0 { long(40) } else { vec![] },
        ]
        .concat()
    };
    let prepared = [
        words(&[0x3ea23faf]),
        text("EQpool"),
        long(55),
        blob(&[9, 9]),
    ]
    .concat();
    let errors = [
        (400, "WALLET_STAKING_DISABLED", "disabled"),
        (400, "WALLET_CREATING", "unavailable"),
        (400, "WALLET_UNAVAILABLE", "unavailable"),
        (400, "WALLET_STAKE_AMOUNT_TOO_SMALL", "amountTooSmall"),
        (400, "WALLET_UNSTAKE_AMOUNT_TOO_SMALL", "amountTooSmall"),
        (400, "WALLET_STAKING_DEPOSITS_CLOSED", "depositsClosed"),
        (400, "WALLET_STAKING_POOL_HALTED", "halted"),
        (400, "WALLET_STAKING_POOL_UNREACHABLE", "unreachable"),
        (400, "WALLET_STAKING_NOTHING", "nothingStaked"),
        (-503, "Timeout", "network"),
        (500, "INTERNAL", "generic"),
    ];
    let mut stakes = vec![json!(prepared), json!(prepared)];
    stakes.extend(errors.iter().map(|x| rpc(x.0, x.1)));
    let stake = |unstake: bool, all: bool, amount: i64| json!({"op":"stake","unstake":unstake,"all":all,"amount":amount});
    let mut actions = vec![json!({"op":"staking"}); 5];
    actions.extend([stake(false, false, 100), stake(false, true, 0)]);
    actions.extend(errors.iter().map(|_| stake(false, false, 1)));
    actions.extend([
        stake(true, false, 3),
        stake(true, true, 0),
        stake(true, false, 4),
    ]);
    let sent = json!(["EQpool", 55, [9, 9]]);
    let position =
        |halted: bool, closed: bool, daily: Value, monthly: Value, earned: Value, open: bool| {
            json!([halted, closed, 0.25, 10, 8, 2, 600, daily, monthly, earned, open])
        };
    let mut trace = vec![
        position(false, false, json!(null), json!(null), json!(null), true),
        position(true, false, json!(null), json!(null), json!(null), false),
        position(false, true, json!(null), json!(null), json!(null), false),
        position(false, false, json!(1), json!(30), json!(40), true),
        error("disabled"),
        sent.clone(),
        sent.clone(),
    ];
    trace.extend(errors.iter().map(|x| error(x.2)));
    trace.extend([sent.clone(), sent, error("nothingStaked")]);
    let request =
        |code: u32, flags: u32, amount: i64| [words(&[code, flags]), long(amount)].concat();
    let mut stake_requests = vec![request(0x321d6b4f, 0, 100), request(0x321d6b4f, 1, 0)];
    stake_requests.extend(vec![request(0x321d6b4f, 0, 1); errors.len()]);
    check(vec![(
        json!({
            (INFO):[info(0), info(1), info(2), info(28), rpc(400, "WALLET_STAKING_DISABLED")],
            (STAKE): stakes,
            (UNSTAKE):[prepared, prepared, rpc(400, "WALLET_STAKING_NOTHING")]
        }),
        json!(actions),
        json!(trace),
        json!({
            (INFO):vec![words(&[0xa75d90fb]); 5],
            (STAKE): stake_requests,
            (UNSTAKE):[request(0xf46f432c, 0, 3), request(0xf46f432c, 1, 0), request(0xf46f432c, 0, 4)]
        }),
    )]);
}

#[test]
fn staking_cache_and_withdrawal_requests_are_kept_per_address() {
    let stored = json!([true, false, 1.5, 9, 8, 7, 6, 5, null, 3]);
    check(vec![(
        json!({}),
        json!([
            {"op":"cachedStaking","address":"a"},
            {"op":"requests","address":"a"},
            {"op":"saveStaking","address":"a","info":stored},
            {"op":"saveRequests","address":"a","requests":[[5, 100, "h"], [6, 101, null]]},
            {"op":"cachedStaking","address":"a"},
            {"op":"cachedStaking","address":"b"},
            {"op":"requests","address":"a"},
            {"op":"requests","address":"b"},
            {"op":"saveStaking","address":"a","info":null},
            {"op":"saveRequests","address":"a","requests":[]},
            {"op":"cachedStaking","address":"a"},
            {"op":"requests","address":"a"}
        ]),
        json!([
            null,
            [],
            [true, false, 1.5, 9, 8, 7, 6, 5, null, 3, false],
            null,
            [],
            [],
            null,
            []
        ]),
        json!({}),
    )]);
}

#[test]
fn toncenter_requests_follow_the_web_documents_datacenter() {
    let url = [words(&[0x19887601]), text("wss://t"), words(&[123])].concat();
    let answer = |data: &str| [words(&[0xac8dfe19, 0x7d748d04]), text(data)].concat();
    let api = |flags: u32, endpoint: &str, extra: Option<&str>| {
        [
            words(&[0x8d7bdd61, flags]),
            text(endpoint),
            extra.map(text).unwrap_or_default(),
        ]
        .concat()
    };
    let rows = json!([
        {"op":"streaming"},
        {"op":"streaming"},
        {"op":"get","endpoint":"/a"},
        {"op":"get","endpoint":"/b","query":"q=1"},
        {"op":"post","endpoint":"/c"},
        {"op":"post","endpoint":"/d","payload":"{}"},
        {"op":"get","endpoint":"/e"}
    ]);
    let trace = json!([
        ["wss://t", 123],
        {"error":"TonApiRequestError(code: 420, description: \"FLOOD\")"},
        "1",
        "2",
        "3",
        "4",
        {"error":"TonApiRequestError(code: 400, description: \"BAD\")"}
    ]);
    let replies = json!({
        (STREAM):[url, rpc(420, "FLOOD")],
        (API):[answer("1"), answer("2"), answer("3"), answer("4"), rpc(400, "BAD")]
    });
    let requests = json!({
        (STREAM):vec![words(&[0xcdaf63c7]); 2],
        (API):[
            api(0, "/a", None),
            api(2, "/b", Some("q=1")),
            api(1, "/c", None),
            api(5, "/d", Some("{}")),
            api(0, "/e", None)
        ]
    });
    let mut remote = vec![json!({"op":"datacenter","id":4})];
    remote.extend(rows.as_array().unwrap().clone());
    check(vec![
        (replies.clone(), rows, trace.clone(), requests.clone()),
        (replies, json!(remote), trace, requests),
    ]);
}

#[test]
fn stored_gift_actions_accept_legacy_raw_values_and_reject_unknown_ones() {
    let offer = r#""offer":{"offerAddress":"o"}"#;
    let inputs = [
        "0".to_string(),
        "1".to_string(),
        "2".to_string(),
        "3".to_string(),
        "99".to_string(),
        r#"{"kind":0}"#.to_string(),
        r#"{"kind":1}"#.to_string(),
        r#"{"kind":2}"#.to_string(),
        format!(r#"{{"kind":3,{offer},"price":1,"amount":2,"serviceFee":3}}"#),
        format!(r#"{{"kind":4,{offer},"isBuyer":false,"price":1,"serviceFee":3}}"#),
        format!(r#"{{"kind":5,{offer},"refundAmount":4}}"#),
        format!(r#"{{"kind":6,{offer},"refundAmount":4}}"#),
        format!(r#"{{"kind":7,{offer},"refundAmount":4}}"#),
        r#"{"kind":8,"price":5}"#.to_string(),
        r#"{"kind":9}"#.to_string(),
    ];
    let actions: Vec<_> = inputs
        .iter()
        .map(|x| json!({"op":"decodeAction","json":x}))
        .collect();
    let offered = |text: String| json!([text, "o"]);
    let bare = r#""offer":{"offerAddress":"o"}"#;
    check(vec![(
        json!({}),
        json!(actions),
        json!([
            ["0", null],
            ["1", null],
            ["2", null],
            "invalid",
            "invalid",
            ["0", null],
            ["1", null],
            ["2", null],
            offered(format!(
                r#"{{"amount":2,"kind":3,{bare},"price":1,"serviceFee":3}}"#
            )),
            offered(format!(
                r#"{{"isBuyer":false,"kind":4,{bare},"price":1,"serviceFee":3}}"#
            )),
            offered(format!(r#"{{"kind":5,{bare},"refundAmount":4}}"#)),
            offered(format!(r#"{{"kind":6,{bare},"refundAmount":4}}"#)),
            offered(format!(r#"{{"kind":7,{bare},"refundAmount":4}}"#)),
            [r#"{"kind":8,"price":5}"#, null],
            "invalid"
        ]),
        json!({}),
    )]);
}

#[test]
fn stored_collectibles_read_both_gift_encodings_and_drop_a_broken_one() {
    let base = r#""address":"a","ownerAddress":"o","index":"i""#;
    let gift = r#"{"id":1,"giftId":2,"title":"T","number":3,"slug":"s","attributes":[],"availability":{"issued":1,"total":2},"resellForTonOnly":false,"flags":0}"#;
    let encoded = "eyJpZCI6MSwiZ2lmdElkIjoyLCJ0aXRsZSI6IlQiLCJudW1iZXIiOjMsInNsdWciOiJzIiwiYXR0cmlidXRlcyI6W10sImF2YWlsYWJpbGl0eSI6eyJpc3N1ZWQiOjEsInRvdGFsIjoyfSwicmVzZWxsRm9yVG9uT25seSI6ZmFsc2UsImZsYWdzIjowfQ==";
    assert_eq!(base64(gift.as_bytes()), encoded);
    let file = r#"{"url":"u","accessHash":4,"size":5,"mimeType":"m"}"#;
    let decode = |json: String| json!({"op":"decodeNft","json":json});
    let snapshot = |gift: Value| {
        json!([null, "a", "o", "i", null, null, null, null, null, null, null, null, gift])
    };
    let keys = json!(["address", "index", "ownerAddress"]);
    check(vec![(
        json!({}),
        json!([
            decode(format!("{{{base}}}")),
            decode(format!(r#"{{{base},"giftData":"{encoded}"}}"#)),
            decode(format!(r#"{{{base},"giftData":"AAAA"}}"#)),
            decode(format!(
                r#"{{{base},"collectionAddress":"c","name":"n","description":"d","image":{file},"imageSmall":{file},"contentUrl":{file},"lottie":{file},"attributes":[{{"traitType":"t","value":"v"}}],"extra":"e"}}"#
            ))
        ]),
        json!([
            [snapshot(json!(null)), keys, true],
            [
                snapshot(json!([1, 2, "T", 3, "s"])),
                ["address", "gift", "index", "ownerAddress"],
                true
            ],
            [snapshot(json!(null)), keys, true],
            [
                [
                    "c",
                    "a",
                    "o",
                    "i",
                    "n",
                    "d",
                    ["u", 4, 5, "m"],
                    ["u", 4, 5, "m"],
                    ["u", 4, 5, "m"],
                    ["u", 4, 5, "m"],
                    [["t", "v"]],
                    "e",
                    null
                ],
                [
                    "address",
                    "attributes",
                    "collectionAddress",
                    "contentUrl",
                    "description",
                    "extra",
                    "image",
                    "imageSmall",
                    "index",
                    "lottie",
                    "name",
                    "ownerAddress"
                ],
                true
            ]
        ]),
        json!({}),
    )]);
}

fn base64(data: &[u8]) -> String {
    const TABLE: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::new();
    for chunk in data.chunks(3) {
        let n = chunk
            .iter()
            .enumerate()
            .fold(0u32, |n, (i, b)| n | (*b as u32) << (16 - 8 * i));
        for i in 0..4 {
            out.push(if i <= chunk.len() {
                TABLE[(n >> (18 - 6 * i) & 63) as usize] as char
            } else {
                '='
            });
        }
    }
    out
}

#[test]
fn pushed_updates_reach_the_transfer_state_and_connect_streams() {
    let ready = [words(&[0x95c5346b, 7]), text("EQme"), blob(&[1]), long(3)].concat();
    let gasless = [words(&[0xa8ae1cac, 1, 4, 5]), long(6), text("relay")].concat();
    let sent = [words(&[0xb1434d4a, 1]), text("msg")].concat();
    let state = [words(&[0x6ac3f2aa]), ready].concat();
    let session = [
        words(&[0x50a38e0e, 0x126556c6, 1]),
        long(31),
        text("dapp"),
        blob(&[]),
        words(&[9]),
    ]
    .concat();
    let disconnect = [words(&[0xd1ee8199]), vector(&[long(31), long(32)])].concat();
    let updates = [
        words(&[0x74ae4240]),
        vector(&[gasless, sent, state, session, disconnect]),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ]
    .concat();
    super::require_linked_backend();
    let inputs = [json!({
        "replies":{
            (GASLESS):[updates],
            "updates.getDifference":[words(&[0x5d75a138, 7200, 1])]
        },
        "actions":[{"op":"listen"},{"op":"push","states":1}]
    })];
    let result = crate::common::batch("linked-wallet_assets", &inputs);
    assert_eq!(
        result,
        [json!({
            "trace":[
                [4],
                [
                    [["gasless", true, 4, 5, 6, "relay"], ["sent", true, "msg", null]],
                    [["ready", true, true, true, "EQme", [1], 3]],
                    [["session", 31, 1], ["disconnect", [31, 32]]]
                ]
            ],
            "requests":{(GASLESS):[words(&[0x742df0a1])]}
        })]
    );
}
