use serde_json::{json, Value};

const LARGE: i64 = 9_007_199_254_740_993;
const UNIQUE: i64 = 9_007_199_254_740_995;
const REJECT: &str = "FIXTURE_REJECTED";
const FORM: &str = "payments.getPaymentForm";
const SEND: &str = "payments.sendStarsForm";

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|p| p.to_le_bytes()).collect()
}
fn long(n: i64) -> Vec<u8> {
    n.to_le_bytes().to_vec()
}
fn bytes(data: &[u8]) -> Vec<u8> {
    assert!(data.len() < 254);
    let mut result = vec![data.len() as u8];
    result.extend_from_slice(data);
    while result.len() % 4 != 0 {
        result.push(0);
    }
    result
}
fn text(s: &str) -> Vec<u8> {
    bytes(s.as_bytes())
}
fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn peer(id: i64) -> Vec<u8> {
    [words(&[0x59511722]), long(id)].concat()
}
fn input_peer(id: i64) -> Vec<u8> {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn slug(s: &str) -> Vec<u8> {
    [words(&[0x2085c238]), text(s)].concat()
}
fn message(id: u32) -> Vec<u8> {
    words(&[0x69279795, id])
}
fn saved(id: i64) -> Vec<u8> {
    [words(&[0xf101aa7f]), input_peer(41), long(id)].concat()
}
fn stars(value: i64, nanos: u32) -> Vec<u8> {
    [words(&[0xbbb6b4a3]), long(value), words(&[nanos])].concat()
}
fn ton(value: i64) -> Vec<u8> {
    [words(&[0x74aee3e0]), long(value)].concat()
}
fn updates(items: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x74ae4240]),
        vector(items),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ]
    .concat()
}
fn bold(s: &str, len: u32) -> Vec<u8> {
    [
        words(&[0x751f3146]),
        text(s),
        vector(&[words(&[0xbd610bc9, 0, len])]),
    ]
    .concat()
}
fn document(id: i64) -> Vec<u8> {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(143),
        bytes(&[4, 7]),
        words(&[7200]),
        text("image/png"),
        long(321),
        words(&[4]),
        vector(&[]),
    ]
    .concat()
}
fn generic(id: i64, rich: bool, file: Vec<u8>) -> Vec<u8> {
    let mut data = [
        words(&[0x313a9547, if rich { 0x7fff } else { 0 }]),
        long(id),
        file,
        long(LARGE),
    ]
    .concat();
    if rich {
        data.extend([words(&[2, 7]), long(3)].concat());
    }
    data.extend(long(15));
    if rich {
        data.extend(
            [
                words(&[20, 21]),
                long(22),
                long(23),
                text("Fixture Gift"),
                peer(24),
                words(&[25, 26, 27]),
                text("fixture-auction"),
                words(&[28, 29, 30, 0xaff56398, 0xfffffff0, 31, 32]),
            ]
            .concat(),
        );
    }
    data
}
fn backdrop(rarity: &[u32]) -> Vec<u8> {
    [
        words(&[0x9f2504e4]),
        text("Ink"),
        words(&[7, 8, 9, 10, 11]),
        words(rarity),
    ]
    .concat()
}
fn unique(id: i64, name: &str, rich: bool) -> Vec<u8> {
    let mut data = words(&[0xc6f3afb3, if rich { 0x7d7fbf } else { 0 }]);
    if rich {
        data.extend([long(91), words(&[200])].concat());
    }
    data.extend(
        [
            long(id),
            long(21),
            text("Unique Fixture"),
            text(name),
            words(&[4]),
        ]
        .concat(),
    );
    if rich {
        data.extend(
            [
                peer(41),
                text("Fixture Owner"),
                text("fixture-owner-address"),
            ]
            .concat(),
        );
    }
    data.extend([vector(&[backdrop(&[0x36437737, 97])]), words(&[4, 16])].concat());
    if rich {
        data.extend(
            [
                text("fixture-gift-address"),
                vector(&[stars(72, 4), ton(88)]),
                peer(42),
                long(112),
                text("USD"),
                long(113),
                peer(43),
                words(&[0xb9c0639a, 3]),
                long(1),
                long(2),
                long(3),
                words(&[0xfffffff0]),
                vector(&[words(&[0xfffffff1]), words(&[12])]),
                words(&[0xfffffff2]),
                vector(&[words(&[13])]),
                peer(44),
                words(&[45, 46]),
                long(114),
            ]
            .concat(),
        );
    }
    data
}

fn run(users: &[i64], replies: Value, actions: Value, trace: Value, requests: Value) {
    super::require_linked_backend();
    let inputs = [json!({"users":users,"replies":replies,"actions":actions})];
    assert_eq!(
        crate::common::batch("linked-gifts", &inputs),
        vec![json!({"trace":trace,"requests":requests})]
    );
}
fn single(method: &str, replies: Value, actions: Value, trace: Value, requests: Value) {
    run(
        &[],
        json!({(method):replies}),
        actions,
        trace,
        json!({(method):requests}),
    );
}

#[test]
fn catalog_filters_missing_documents_retains_cache_across_failures_and_forces_refresh() {
    let missing = [words(&[0x36f8c871]), long(41)].concat();
    let initial = [
        words(&[0x2ed82995, 818]),
        vector(&[generic(21, true, document(41)), generic(77, false, missing)]),
        vector(&[]),
        vector(&[[words(&[0xd3bc4b7a]), long(24)].concat()]),
    ]
    .concat();
    let replacement = [
        words(&[0x2ed82995, 900]),
        vector(&[generic(31, false, document(41))]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let read = json!({"op":"catalog"});
    let sync = json!({"op":"sync","hash":true});
    let answered = json!(["answered", null]);
    let cached = json!([
        818,
        [[
            21,
            "Fixture Gift",
            41,
            LARGE,
            15,
            31,
            [2, 7, 3, 23],
            [20, 21],
            22,
            24,
            [25, 26],
            27,
            "fixture-auction",
            28,
            29,
            30,
            [-16, 31, 32]
        ]]
    ]);
    let refreshed = json!([
        900,
        [[
            31, null, 41, LARGE, 15, 0, null, null, null, null, null, null, null, null, null, null,
            null
        ]]
    ]);
    single(
        "payments.getStarGifts",
        json!([initial,words(&[0xa388a368]),REJECT,{"code":500,"error":"FIXTURE_INTERNAL"},replacement]),
        json!([read,sync,read,{"op":"peer","peer":24},sync,read,sync,read,sync,read,{"op":"sync","hash":false},read]),
        json!([
            null, answered, cached, 24, answered, cached, "refused", cached, "failed", cached,
            answered, refreshed
        ]),
        json!([0, 818, 818, 818, 0].map(|hash| words(&[0xc4563590, hash]))),
    );
}

#[test]
fn unique_lookup_preserves_owner_prices_and_color_cache_after_wrong_kind_or_errors() {
    let response = |gift| [words(&[0x416c56e8]), gift, vector(&[]), vector(&[])].concat();
    let read = json!({"op":"cachedUnique","slug":"fixture-4"});
    let fetch = json!({"op":"unique","slug":"fixture-4"});
    let gift = json!([
        UNIQUE,
        21,
        "Unique Fixture",
        "fixture-4",
        4,
        ["address", "fixture-owner-address"],
        4,
        16,
        31,
        true,
        [[0, 72, 4], [1, 88, 0]],
        42,
        112,
        "USD",
        113,
        43,
        44,
        45,
        91,
        200,
        46,
        114,
        [0xfffffff0_u32, [0xfffffff1_u32, 12], 0xfffffff2_u32, [13]]
    ]);
    single(
        "payments.getUniqueStarGift",
        json!([
            response(unique(UNIQUE, "fixture-4", true)),
            response(generic(21, false, document(41))),
            "STARGIFT_ALREADY_BURNED",
            "STARGIFT_SLUG_INVALID",
            REJECT
        ]),
        json!([read, fetch, read, fetch, read, fetch, read, fetch, read, fetch, read]),
        json!([
            null,
            gift,
            gift,
            "invalidSlug",
            gift,
            "alreadyBurned",
            gift,
            "invalidSlug",
            gift,
            "generic",
            gift
        ]),
        json!(vec![[words(&[0xa1974d72]), text("fixture-4")].concat(); 5]),
    );
}

#[test]
fn unlisted_pages_filter_generic_gifts_and_encode_all_attribute_discriminators() {
    let mixed = [
        words(&[0xff089caa, 1, 9]),
        vector(&[
            generic(21, false, document(41)),
            unique(UNIQUE, "fixture-4", false),
            unique(79, "other", false),
        ]),
        text("cursor"),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let empty = [
        words(&[0xff089caa, 0, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let ids = vector(&[long(21), long(LARGE)]);
    let attrs = vector(&[
        [words(&[0x48aaae3c]), long(71)].concat(),
        [words(&[0x4a162433]), long(72)].concat(),
        words(&[0x1f01c757, 73]),
    ]);
    let first = [
        words(&[0xfb9efc85, 3]),
        ids.clone(),
        attrs,
        text(""),
        words(&[12]),
    ]
    .concat();
    let second = [words(&[0xfb9efc85, 0]), ids, text("cursor"), words(&[12])].concat();
    let third = [words(&[0xfb9efc85, 0]), vector(&[]), text(""), words(&[1])].concat();
    single(
        "payments.getUnlistedStarGifts",
        json!([mixed, empty, REJECT]),
        json!([{"op":"unlisted","ids":[21,LARGE],"attributes":[{"type":"model","id":71},{"type":"pattern","id":72},{"type":"backdrop","id":73}],"offerable":true,"offset":"","limit":12},
               {"op":"unlisted","ids":[21,LARGE],"attributes":[],"offerable":false,"offset":"cursor","limit":12},
               {"op":"unlisted","ids":[],"attributes":[],"offerable":false,"offset":"","limit":1}]),
        json!([
            [[[UNIQUE, "fixture-4"], [79, "other"]], 9, "cursor"],
            [[], 0, null],
            null
        ]),
        json!([first, second, third]),
    );
}

#[test]
fn value_info_distinguishes_optional_market_fields_zero_and_rpc_failure() {
    let url = "https://example.invalid/market";
    let rich = [
        words(&[0x512fe446, 127]),
        text("USD"),
        long(LARGE),
        words(&[10]),
        long(11),
        long(12),
        words(&[13]),
        long(14),
        long(15),
        long(16),
        words(&[17, 18]),
        text(url),
    ]
    .concat();
    let zero = [
        words(&[0x512fe446, 0]),
        text("XTR"),
        long(0),
        words(&[0]),
        long(0),
        long(0),
    ]
    .concat();
    single(
        "payments.getUniqueStarGiftValueInfo",
        json!([rich, zero, REJECT]),
        json!(vec![json!({"op":"value","slug":"fixture"}); 3]),
        json!([
            [true, true, LARGE, "USD", 10, 11, 12, 13, 14, 15, 16, 17, 18, url],
            [false, false, 0, "XTR", 0, 0, 0, null, null, null, null, null, null, null],
            null
        ]),
        json!(vec![[words(&[0x4365af6b]), text("fixture")].concat(); 3]),
    );
}

fn ink(rarity: &str) -> Value {
    json!(["backdrop", "Ink", 7, 8, 9, 10, 11, rarity])
}

#[test]
fn upgrade_preview_skips_missing_files_and_preserves_rarities_and_price_lanes() {
    let model = [
        words(&[0x565251e2, 1]),
        text("Model"),
        document(31),
        words(&[0xf08d516b]),
    ]
    .concat();
    let pattern = [
        words(&[0x4e7085ea]),
        text("Pattern"),
        document(32),
        words(&[0x78fbf3a8]),
    ]
    .concat();
    let no_model = [
        words(&[0x565251e2, 0]),
        text("Skip"),
        words(&[0x36f8c871]),
        long(33),
        words(&[0xf08d516b]),
    ]
    .concat();
    let no_pattern = [
        words(&[0x4e7085ea]),
        text("Skip"),
        words(&[0x36f8c871]),
        long(34),
        words(&[0x78fbf3a8]),
    ]
    .concat();
    let original = [
        words(&[0xe0bff26c, 3]),
        peer(41),
        peer(42),
        words(&[7200]),
        bold("Gift", 4),
    ]
    .concat();
    let attrs = vector(&[
        model,
        pattern,
        no_model,
        no_pattern,
        backdrop(&[0xcef7e7a8]),
        backdrop(&[0xdbce6389]),
        backdrop(&[0x36437737, 97]),
        original,
    ]);
    let price = |date, value| [words(&[0x99ea331d, date]), long(value)].concat();
    let response = [
        words(&[0x3de1dfed]),
        attrs,
        vector(&[price(20, LARGE), price(10, 7)]),
        vector(&[price(30, 11)]),
    ]
    .concat();
    let expected = json!([["model","Model",31,"rare",true],["pattern","Pattern",32,"epic"],ink("legendary"),ink("uncommon"),ink("permille(97)"),
        ["original",41,42,7200,"Gift",[{"start":0,"end":4,"_rawValue":6}]]]);
    single(
        "payments.getStarGiftUpgradePreview",
        json!([response, REJECT]),
        json!([{"op":"preview","id":21},{"op":"withAttributes","indices":[]},{"op":"preview","id":21}]),
        json!([
            [expected, [[20, LARGE], [10, 7]], [[30, 11]]],
            [[], [[20, LARGE], [10, 7]], [[30, 11]]],
            null
        ]),
        json!(vec![[words(&[0x9c9abcb1]), long(21)].concat(); 2]),
    );
}

#[test]
fn upgrade_attributes_emit_cached_then_remote_and_retain_only_nonempty_replies() {
    let reply = |items: &[Vec<u8>]| [words(&[0x46c6e36f]), vector(items)].concat();
    let first = json!([ink("permille(97)")]);
    let next = json!([ink("rare")]);
    let fetch = json!({"op":"attributes","id":LARGE});
    single(
        "payments.getStarGiftUpgradeAttributes",
        json!([
            reply(&[backdrop(&[0x36437737, 97])]),
            reply(&[backdrop(&[0xf08d516b])]),
            reply(&[]),
            REJECT
        ]),
        json!([fetch,fetch,fetch,fetch,{"op":"cachedAttributes","id":LARGE}]),
        json!([
            [true, [first]],
            [true, [first, next]],
            [true, [next, []]],
            [true, [next, null]],
            next
        ]),
        json!(vec![[words(&[0x6d038b58]), long(LARGE)].concat(); 4]),
    );
}

#[test]
fn can_send_preserves_denial_entities_and_returns_empty_reason_on_error() {
    let denied = [words(&[0xd5e58274]), bold("Unavailable", 11)].concat();
    single(
        "payments.checkCanSendGift",
        json!([words(&[0x374fa7ad]), denied, REJECT]),
        json!(vec![json!({"op":"canSend","id":21}); 3]),
        json!(["available",["unavailable","Unavailable",[{"start":0,"end":11,"_rawValue":6}]],["unavailable","",[]]]),
        json!(vec![[words(&[0xc0c4edc9]), long(21)].concat(); 3]),
    );
}

#[test]
fn conversion_and_deletion_decrement_only_the_correct_cached_count_and_stop_at_zero() {
    let convert = "payments.convertStarGift";
    let delete = "payments.deleteStarGift";
    let replies = json!([
        words(&[0xbc799737]),
        REJECT,
        words(&[0x997275b5]),
        words(&[0x997275b5])
    ]);
    let read = json!({"op":"counts","peers":[1000,41]});
    let missing = json!({"peer":99,"id":7});
    let own = json!({"op":"convert","ref":{"peer":41,"namespace":0,"message":51}});
    let other = json!({"op":"delete","ref":{"peer":41,"id":71}});
    let mut deletes = vec![[words(&[0x3cdaf8aa]), saved(71)].concat(); 3];
    deletes.push([words(&[0x3cdaf8aa]), slug("own")].concat());
    run(
        &[1000, 41],
        json!({(convert):replies,(delete):replies}),
        json!([{"op":"seedCount","peer":1000,"count":1},{"op":"seedCount","peer":41,"count":2},
            {"op":"convert","ref":missing},{"op":"delete","ref":missing},read,
            own,read,own,read,own,read,own,read,other,read,other,read,other,read,{"op":"delete","ref":{"slug":"own"}},read]),
        json!([
            true,
            true,
            [1, 2],
            true,
            [1, 2],
            true,
            [1, 2],
            true,
            [0, 2],
            true,
            [0, 2],
            true,
            [0, 2],
            true,
            [0, 2],
            true,
            [0, 1],
            true,
            [0, 1]
        ]),
        json!({(convert):vec![[words(&[0x74bf076b]),message(51)].concat();4],(delete):deletes}),
    );
}

#[test]
fn save_and_pin_preserve_reference_order_and_skip_unresolved_peers() {
    let save = "payments.saveStarGift";
    let pin = "payments.toggleStarGiftsPinnedToTop";
    let msg = json!({"peer":41,"namespace":0,"message":17});
    let resolved = json!({"peer":41,"id":LARGE});
    let missing = json!({"peer":99,"id":9});
    let named = json!({"slug":"fixture"});
    let ok = words(&[0x997275b5]);
    let pins = |refs: &[Vec<u8>]| [words(&[0x1513e7b0]), input_peer(41), vector(refs)].concat();
    run(
        &[41],
        json!({(save):[ok,words(&[0xbc799737]),REJECT],(pin):[ok,REJECT]}),
        json!([{"op":"save","ref":missing,"added":true},{"op":"save","ref":msg,"added":true},
            {"op":"save","ref":resolved,"added":false},{"op":"save","ref":named,"added":false},
            {"op":"pin","peer":99,"refs":[msg]},{"op":"pin","peer":41,"refs":[named,missing,resolved,msg]},{"op":"pin","peer":41,"refs":[]}]),
        json!(vec![true; 7]),
        json!({(save):[([words(&[0x2a2a697c,0]),message(17)].concat()),([words(&[0x2a2a697c,1]),saved(LARGE)].concat()),([words(&[0x2a2a697c,1]),slug("fixture")].concat())],
        (pin):[pins(&[slug("fixture"),saved(LARGE),message(17)]),pins(&[])]}),
    );
}

#[test]
fn display_notifications_and_deposit_encode_independent_flags_and_binary_payloads() {
    let display = "payments.displayStarGift";
    let toggle = "payments.toggleChatStarGiftNotifications";
    let deposit = "payments.depositStarGift";
    let ok = words(&[0x997275b5]);
    let response = [
        words(&[0x725bb4eb]),
        text("fixture-nft-address"),
        bytes(&[7, 0, 9]),
        long(LARGE),
    ]
    .concat();
    let show = |id| json!({"op":"display","peer":id,"slug":"fixture"});
    let notify = |id, enabled| json!({"op":"toggle","peer":id,"enabled":enabled});
    let send = |id, hide| json!({"op":"deposit","peer":id,"slug":"fixture","hide":hide});
    let show_peer = [words(&[0x4aa5f0fe, 1]), input_peer(41), text("fixture")].concat();
    let toggles = [1, 0].map(|flag| [words(&[0x60eaefa1, flag]), input_peer(41)].concat());
    let deposits =
        [1, 0].map(|flag| [words(&[0xc0a2ea9f, flag]), input_peer(41), text("fixture")].concat());
    run(
        &[41],
        json!({(display):[words(&[0xbc799737]),ok,REJECT],(toggle):[ok,REJECT],(deposit):[response,REJECT]}),
        json!([show(99),{"op":"display","slug":"fixture"},show(41),show(41),notify(99,true),notify(41,true),notify(41,false),
            send(99,true),send(41,true),send(41,false)]),
        json!([
            false,
            true,
            true,
            false,
            true,
            true,
            true,
            "generic",
            ["fixture-nft-address", [7, 0, 9], LARGE],
            "generic"
        ]),
        json!({(display):[([words(&[0x4aa5f0fe,0]),text("fixture")].concat()),show_peer,show_peer],(toggle):toggles,(deposit):deposits}),
    );
}

#[test]
fn resale_unlists_with_zero_and_only_accepts_int32_error_timestamps() {
    let offer = json!({"op":"resale","ref":{"slug":"fixture"},"price":[0,55,6]});
    let request = |price| [words(&[0xedbe6ccb]), slug("fixture"), price].concat();
    let priced = request(stars(55, 6));
    single(
        "payments.updateStarGiftPrice",
        json!([
            updates(&[]),
            updates(&[]),
            "STARGIFT_RESELL_TOO_EARLY_2147483647",
            "STARGIFT_RESELL_TOO_EARLY_bad",
            "STARGIFT_RESELL_TOO_EARLY_2147483648"
        ]),
        json!([{"op":"resale","ref":{"peer":99,"id":12}},{"op":"resale","ref":{"slug":"fixture"}},
            {"op":"resale","ref":{"slug":"fixture"},"price":[1,34,0]},offer,offer,offer]),
        json!([
            "completed",
            "completed",
            "completed",
            "starGiftResellTooEarly(2147483647)",
            "generic",
            "generic"
        ]),
        json!([
            request(stars(0, 0)),
            request(ton(34)),
            priced,
            priced,
            priced
        ]),
    );
}

fn form(id: i64, currency: &str, amount: i64) -> Vec<u8> {
    let price = [words(&[0xcb296bf8]), text("Gift"), long(amount)].concat();
    [
        words(&[0xb425cfe1]),
        long(id),
        words(&[0x049ee584, 0]),
        text(currency),
        vector(&[price]),
    ]
    .concat()
}
fn payment(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x4e5f810d]), updates(items)].concat()
}
fn get_form(invoice: &[u8]) -> Vec<u8> {
    [words(&[0x37148dbb, 0]), invoice.to_vec()].concat()
}
fn send_form(id: i64, invoice: &[u8]) -> Vec<u8> {
    [words(&[0x7998c914]), long(id), invoice.to_vec()].concat()
}

#[test]
fn transfer_retries_directly_only_when_the_form_reports_no_payment_needed() {
    let transfer = "payments.transferStarGift";
    let direct = json!({"op":"transfer","prepaid":true,"peer":41,"ref":{"slug":"gift"}});
    let paid = json!({"op":"transfer","prepaid":false,"peer":41,"ref":{"slug":"gift"}});
    let denied = "USER_DISALLOWED_STARGIFTS";
    let invoice = [words(&[0x4a5f5bd9]), slug("gift"), input_peer(41)].concat();
    let request = [words(&[0x7f18176a]), slug("gift"), input_peer(41)].concat();
    run(
        &[41],
        json!({(transfer):[updates(&[]),denied,REJECT,updates(&[])],
          (FORM):["NO_PAYMENT_NEEDED",denied,REJECT,form(61,"XTR",14),form(62,"XTR",15)],(SEND):[payment(&[]),REJECT]}),
        json!([{"op":"transfer","prepaid":true,"peer":99,"ref":{"slug":"gift"}},
            {"op":"transfer","prepaid":true,"peer":41,"ref":{"peer":99,"id":9}},direct,direct,direct,paid,paid,paid,paid,paid]),
        json!([
            "completed",
            "completed",
            "completed",
            "disallowedStarGift",
            "generic",
            "completed",
            "disallowedStarGift",
            "generic",
            "completed",
            "generic"
        ]),
        json!({(transfer):vec![request;4],(FORM):vec![get_form(&invoice);5],(SEND):[send_form(61,&invoice),send_form(62,&invoice)]}),
    );
}

#[test]
fn checkout_rejects_price_increases_in_both_currencies_and_classifies_server_errors() {
    let named = json!({"op":"buy","slug":"fixture","peer":41,"price":[0,100,0],"hide":false,"text":"Gift","entities":[{"start":0,"end":4,"_rawValue":6}]});
    let ton_buy = json!({"op":"buy","slug":"fixture","peer":41,"price":[1,200,0],"hide":true});
    let star_buy = json!({"op":"buy","slug":"fixture","peer":41,"price":[0,100,0],"hide":true});
    let any = json!({"op":"buy","slug":"fixture","peer":41,"hide":true});
    let invoice = |flags| [words(&[0xe9b0c658, flags]), text("fixture"), input_peer(41)].concat();
    let stars = invoice(0);
    let ton = invoice(1);
    let with_text = [invoice(6), bold("Gift", 4)].concat();
    let forms = [&with_text, &ton, &stars, &stars, &ton, &stars, &stars].map(|data| get_form(data));
    run(
        &[41],
        json!({(FORM):[form(61,"XTR",101),form(62,"TON",201),"STARGIFT_RESELL_TOO_EARLY_120","STARGIFT_RESELL_TOO_EARLY_bad",
        form(63,"TON",200),form(64,"XTR",90),form(65,"XTR",91)],
        (SEND):[{"code":406,"error":"FIXTURE_SALE_LOCKED"},"PAYMENT_FAILED",payment(&[])]}),
        json!([named, ton_buy, any, any, ton_buy, star_buy, any]),
        json!([
            ["priceChanged", [0, 101, 0]],
            ["priceChanged", [1, 201, 0]],
            "starGiftResellTooEarly(120)",
            "generic",
            ["serverProvided", "FIXTURE_SALE_LOCKED"],
            "generic",
            "completed"
        ]),
        json!({(FORM):forms,(SEND):[send_form(63,&ton),send_form(64,&stars),send_form(65,&stars)]}),
    );
}

fn unique_update(message_id: u32, saved_id: Option<i64>, crafted: bool) -> Vec<u8> {
    let flags =
        0x6961c | if saved_id.is_some() { 0x80 } else { 0 } | if crafted { 0x10000 } else { 0 };
    let mut data = [
        words(&[0x1f2b0afd, 0x7a800e0a, 2, message_id]),
        peer(41),
        words(&[7200, 0x7e1c1187, flags]),
        unique(UNIQUE, "fixture-4", false),
        words(&[31]),
        long(32),
    ]
    .concat();
    if let Some(id) = saved_id {
        data.extend([peer(41), long(id)].concat());
    }
    data.extend(
        [
            words(&[33, 34]),
            long(35),
            words(&[36]),
            bold("Result", 6),
            words(&[0, 0]),
        ]
        .concat(),
    );
    data
}

fn gift_result(reference: Value) -> Value {
    json!([reference,21,"Unique Fixture",7200,"Result",[{"start":0,"end":6,"_rawValue":6}],true,true,31,32,33,34,35,36,false])
}

#[test]
fn craft_filters_unresolved_references_and_distinguishes_empty_updates_from_success() {
    let method = "payments.craftStarGift";
    let missing = json!({"peer":99,"id":7});
    let craft = json!({"op":"craft","refs":[missing,{"slug":"fixture"},{"peer":41,"id":71}],"details":true});
    let request = [words(&[0xb0f9684f]), vector(&[slug("fixture"), saved(71)])].concat();
    run(
        &[41],
        json!({(method):["STARGIFT_CRAFT_TOO_EARLY_19","STARGIFT_CRAFT_TOO_EARLY_bad","STARGIFT_CRAFT_UNAVAILABLE",updates(&[]),
                updates(&[unique_update(71,Some(801),true)])]}),
        json!([{"op":"craft","refs":[missing],"details":true},craft,craft,craft,craft,craft]),
        json!([
            "generic",
            "tooEarly(19)",
            "generic",
            "unavailable",
            "craftFailed",
            gift_result(json!(["peer", 41, 801]))
        ]),
        json!({(method):vec![request;5]}),
    );
}

fn saved_entry(gift: Vec<u8>, id: i64) -> Vec<u8> {
    [
        words(&[0x41df43fc, 2062]),
        peer(41),
        words(&[7201]),
        gift,
        words(&[0x751f3146]),
        text("Stored"),
        vector(&[]),
        words(&[55]),
        long(id),
    ]
    .concat()
}

#[test]
fn direct_and_paid_upgrades_recover_already_upgraded_references_from_saved_gifts() {
    let direct = "payments.upgradeStarGift";
    let lookup = "payments.getSavedStarGift";
    let already = "STARGIFT_ALREADY_UPGRADED";
    let entries = vector(&[
        saved_entry(generic(21, false, document(41)), 805),
        saved_entry(unique(UNIQUE, "fixture-4", false), 806),
    ]);
    let recovered = [
        words(&[0x95f389b1, 0, 2]),
        entries,
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let free = |peer, keep, details| json!({"op":"upgrade","ref":{"peer":peer,"id":81},"keep":keep,"details":details});
    let paid = |id, keep| json!({"op":"upgrade","ref":{"peer":41,"id":81},"form":id,"keep":keep,"details":true});
    let direct_requests = [1, 0, 0, 0].map(|flag| [words(&[0xaed6e4f5, flag]), saved(81)].concat());
    let paid_requests = [(61, 1), (62, 0), (63, 0), (64, 0)]
        .map(|(id, flag)| send_form(id, &[words(&[0x4d818d5d, flag]), saved(81)].concat()));
    let lookup_request = [words(&[0xb455a106]), vector(&[saved(81)])].concat();
    run(
        &[41],
        json!({(direct):[updates(&[unique_update(70,None,false)]),already,updates(&[]),REJECT],
          (SEND):[payment(&[unique_update(72,Some(803),false)]),payment(&[]),already,"PAYMENT_FAILED"],(lookup):[recovered,REJECT]}),
        json!([
            free(41, true, true),
            free(41, false, false),
            free(41, false, true),
            free(41, false, true),
            free(99, false, true),
            paid(61, true),
            paid(62, false),
            paid(63, false),
            paid(64, false)
        ]),
        json!([
            gift_result(json!(["message", 41, 0, 70])),
            [["peer", 41, 806], 21, "Unique Fixture", 7201, "Stored", 41],
            "generic",
            "generic",
            "generic",
            gift_result(json!(["peer", 41, 803])),
            "generic",
            "alreadyUpgraded",
            "generic"
        ]),
        json!({(direct):direct_requests,(SEND):paid_requests,(lookup):[lookup_request,lookup_request]}),
    );
}
