use crate::common::batch;
use serde_json::{json, Value};

const PROFILE: &str = "payments.getSavedStarGifts";
const MARKET: &str = "payments.getResaleStarGifts";
const FORM: &str = "payments.getPaymentForm";
const SEND: &str = "payments.sendStarsForm";
const PRICE: &str = "payments.updateStarGiftPrice";
const PIN: &str = "payments.toggleStarGiftsPinnedToTop";
const DISPLAY: &str = "payments.saveStarGift";
const WITHDRAW: &str = "payments.withdrawStarGift";
const WITHDRAW_URL: &str = "payments.getStarGiftWithdrawalUrl";
const YES: u32 = 0x997275b5;
const NO: u32 = 0xbc799737;
const ALL_FILTER: u32 = 63;
const DISPLAYED_UNIQUE: u32 = (1 << 3) | (1 << 4);
const TON_FILTER: u32 = (1 << 3) | (1 << 4) | (1 << 5) | (1 << 7);

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn bytes(value: &[u8]) -> Vec<u8> {
    let mut encoded = vec![u8::try_from(value.len()).unwrap()];
    assert!(value.len() < 254);
    encoded.extend_from_slice(value);
    encoded.resize(encoded.len().next_multiple_of(4), 0);
    encoded
}

fn text(value: &str) -> Vec<u8> {
    bytes(value.as_bytes())
}

fn vector(values: &[Vec<u8>]) -> Vec<u8> {
    let mut result = words(&[0x1cb5c415, values.len() as u32]);
    result.extend(values.iter().flatten().copied());
    result
}

fn input_peer(id: i64) -> Vec<u8> {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn saved_ref(peer: i64, id: i64) -> Vec<u8> {
    [words(&[0xf101aa7f]), input_peer(peer), long(id)].concat()
}

fn stars(value: i64) -> Vec<u8> {
    [words(&[0xbbb6b4a3]), long(value), words(&[0])].concat()
}

fn ton(value: i64) -> Vec<u8> {
    [words(&[0x74aee3e0]), long(value)].concat()
}

fn unique(id: i64, slug: &str, flags: u32, prices: &[Vec<u8>], original: bool) -> Vec<u8> {
    let mut attributes = vec![[
        words(&[0x9f2504e4]),
        text("Ink"),
        words(&[7, 8, 9, 10, 11, 0x36437737, 92]),
    ]
    .concat()];
    if original {
        attributes.push(
            [
                words(&[0xe0bff26c, 1, 0x59511722]),
                long(42),
                words(&[0x59511722]),
                long(41),
                words(&[7150]),
            ]
            .concat(),
        );
    }
    let flags = flags | if prices.is_empty() { 0 } else { 16 };
    let mut gift = [
        words(&[0xc6f3afb3, flags]),
        long(id),
        long(21),
        text("Fixture"),
        text(slug),
        words(&[17]),
        vector(&attributes),
        words(&[4, 100]),
    ]
    .concat();
    if !prices.is_empty() {
        gift.extend(vector(prices));
    }
    gift
}

fn saved(gift: Vec<u8>, id: i64, date: u32, flags: u32) -> Vec<u8> {
    [words(&[0x41df43fc, flags | 0x800, date]), gift, long(id)].concat()
}

fn saved_message(gift: Vec<u8>, id: u32, drop_price: i64) -> Vec<u8> {
    [
        words(&[0x41df43fc, 0x4000a, 0x59511722]),
        long(42),
        words(&[7200]),
        gift,
        words(&[id]),
        long(drop_price),
    ]
    .concat()
}

fn profile_page(rows: &[Vec<u8>], notifications: Option<bool>) -> Vec<u8> {
    let mut info = words(&[
        0x95f389b1,
        if notifications.is_some() { 2 } else { 0 },
        rows.len() as u32,
    ]);
    if let Some(enabled) = notifications {
        info.extend(words(&[if enabled { YES } else { NO }]));
    }
    [info, vector(rows), vector(&[]), vector(&[])].concat()
}

fn profile_request(flags: u32) -> Vec<u8> {
    [
        words(&[0xa319e569, flags]),
        input_peer(41),
        text(""),
        words(&[36]),
    ]
    .concat()
}

fn updates() -> Vec<u8> {
    words(&[
        0x74ae4240, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 7200, 0,
    ])
}

fn payment_confirmation() -> Vec<u8> {
    [words(&[0x4e5f810d]), updates()].concat()
}

fn payment_form(id: i64, amount: i64) -> Vec<u8> {
    let price = [words(&[0xcb296bf8]), text("Fixture"), long(amount)].concat();
    [
        words(&[0xb425cfe1]),
        long(id),
        words(&[0x049ee584, 0]),
        text("XTR"),
        vector(&[price]),
    ]
    .concat()
}

fn form_request(invoice: &[u8]) -> Vec<u8> {
    [words(&[0x37148dbb, 0]), invoice.to_vec()].concat()
}

fn send_request(form_id: i64, invoice: &[u8]) -> Vec<u8> {
    [words(&[0x7998c914]), long(form_id), invoice.to_vec()].concat()
}

fn price_request(slug: &str, amount: Vec<u8>) -> Vec<u8> {
    [words(&[0xedbe6ccb, 0x2085c238]), text(slug), amount].concat()
}

fn profile(context: &str) -> Value {
    json!({"op":"profile","context":context,"peer":41})
}

fn observe_profile(context: &str, wait: Value) -> Value {
    json!({"op":"profileState","context":context,"wait":wait})
}

fn ready_profile(context: &str, count: u32) -> Value {
    observe_profile(context, json!({"count":count,"ready":true}))
}

fn profile_state(
    count: u32,
    filter: u32,
    notifications: Option<bool>,
    gifts: &[Value],
    filtered: &[Value],
) -> Value {
    json!({"count":count,"filter":filter,"notifications":notifications,"gifts":gifts,
        "filtered":filtered,"page":["ready",false,null]})
}

fn all_gifts(gifts: &[Value]) -> Value {
    profile_state(gifts.len() as u32, ALL_FILTER, None, gifts, gifts)
}

fn collectible(
    id: i64,
    slug: &str,
    ton_only: bool,
    listed: bool,
    amounts: Value,
    attributes: &[&str],
) -> Value {
    json!([id, slug, ton_only, listed, amounts, attributes])
}

fn plain(id: i64, slug: &str) -> Value {
    collectible(id, slug, false, false, Value::Null, &["backdrop"])
}

fn gift_row(
    reference: Value,
    gift: Value,
    date: u32,
    saved: bool,
    pinned: bool,
    drop: Option<i64>,
) -> Value {
    json!([reference, gift, date, saved, pinned, drop])
}

fn profile_row(saved_id: i64, gift: Value, date: u32, saved: bool, pinned: bool) -> Value {
    gift_row(
        json!(["peer", 41, saved_id]),
        gift,
        date,
        saved,
        pinned,
        None,
    )
}

fn market_state(count: u32, gifts: &[Value]) -> Value {
    json!({"count":count,"gifts":gifts,"page":["ready",false,null]})
}

#[test]
fn market_mutations_respect_cooldown_and_price_changes_before_committing_listing_changes() {
    super::require_linked_backend();
    let edit = unique(91, "edit", 0, &[stars(65)], false);
    let buy = unique(92, "buy", 0, &[stars(82)], false);
    let page = [
        words(&[0x4f4956e5, 0, 2]),
        vector(&[edit, buy]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let state = json!({"op":"marketState","context":"market","wait":{"ready":true}});
    let buy = json!({"op":"marketBuy","context":"market","slug":"buy","peer":41,"hideName":true});
    let reprice = json!({"op":"marketPrice","context":"market","slug":"edit","price":[1,880,0]});
    let inputs = [json!({"users":[41],"replies":{
        (MARKET):[page,page], (FORM):[payment_form(56,83),payment_form(57,82)],
        (SEND):[payment_confirmation()],
        (PRICE):["STARGIFT_RESELL_TOO_EARLY_15",updates(),updates()],
    },"actions":[
        {"op":"market","context":"market","collection":21,"crafting":false},
        {"op":"marketState","context":"market","wait":{"count":2,"ready":true}},
        reprice,state,reprice,state,{"op":"marketPrice","context":"market","slug":"edit"},state,
        buy,state,buy,{"op":"marketState","context":"market","wait":{"count":1,"gifts":0,"ready":true}},
        {"op":"marketReload","context":"market"},{"op":"marketState","context":"market","wait":{"count":2,"gifts":1,"ready":true}},
    ]})];
    let edit = collectible(91, "edit", false, false, json!([[0, 65, 0]]), &["backdrop"]);
    let buy = collectible(92, "buy", false, false, json!([[0, 82, 0]]), &["backdrop"]);
    let repriced = collectible(91, "edit", true, false, json!([[1, 880, 0]]), &["backdrop"]);
    let market = market_state(2, &[edit.clone(), buy.clone()]);
    let shortened = market_state(2, std::slice::from_ref(&buy));
    let invoice = [words(&[0xe9b0c658, 0]), text("buy"), input_peer(41)].concat();
    let list = [
        words(&[0x7a5fa236, 3]),
        long(0),
        long(21),
        text(""),
        words(&[36]),
    ]
    .concat();
    assert_eq!(
        batch("linked-gift_mutations", &inputs),
        vec![json!({"trace":[
            market,["starGiftResellTooEarly",15],market,["completed"],market_state(2,&[repriced,buy]),
            ["completed"],shortened,["priceChanged",[0,83,0]],shortened,
            ["completed"],market_state(1,&[]),market_state(2,&[edit]),
        ],"requests":{
            (MARKET):[list,list],(FORM):[form_request(&invoice),form_request(&invoice)],
            (SEND):[send_request(57,&invoice)],
            (PRICE):[price_request("edit",ton(880)),price_request("edit",ton(880)),price_request("edit",stars(0))],
        }})]
    );
}

#[test]
fn profile_mutations_propagate_confirmed_delisting_and_persist_the_reconciled_cache() {
    super::require_linked_backend();
    let high_price = 9_007_199_254_740_993_i64;
    let listed = saved(
        unique(91, "listed", 0xa0000, &[ton(42)], false),
        301,
        7200,
        0,
    );
    let ordinary = saved(unique(88, "ordinary", 0, &[], false), 308, 7200, 0);
    let complete_page = profile_page(&[listed.clone(), ordinary], None);
    let limited_page = profile_page(&[listed], None);
    let read_main = observe_profile("main", json!({"ready":true}));
    let run_price = json!({"op":"profilePrice","context":"main","ref":{"slug":"listed"},"giftId":91,"price":[1,high_price,0]});
    let inputs = [json!({"users":[41],"replies":{
        (PROFILE):[complete_page,complete_page,limited_page],
        (PRICE):["STARGIFT_RESELL_TOO_EARLY_51",updates()],
    },"actions":[
        profile("main"),ready_profile("main",2),profile("second"),ready_profile("second",2),
        {"op":"filter","context":"main","flags":TON_FILTER},ready_profile("main",1),
        {"op":"localGift","context":"main","source":"main","giftId":91,"ref":{"slug":"older-reference"},"price":[1,73,0],"confirmed":false},
        read_main,ready_profile("second",2),
        run_price,read_main,run_price,read_main,
        {"op":"localGift","context":"second","source":"second","giftId":91,"ref":{"slug":"older-reference"},"flags":0,"confirmed":true},
        ready_profile("main",0),observe_profile("second",json!({"listed":false,"count":2,"ready":true})),
        {"op":"profileCache","peer":41},
    ]})];
    let listed = |price, ton_only| {
        profile_row(
            301,
            collectible(
                91,
                "listed",
                ton_only,
                true,
                json!([[1, price, 0]]),
                &["backdrop"],
            ),
            7200,
            true,
            false,
        )
    };
    let ordinary = profile_row(308, plain(88, "ordinary"), 7200, true, false);
    let unfiltered = all_gifts(&[listed(42, false), ordinary.clone()]);
    let filtered = |price, ton_only| {
        let row = listed(price, ton_only);
        profile_state(
            1,
            TON_FILTER,
            None,
            &[row.clone(), ordinary.clone()],
            &[row],
        )
    };
    let delisted = profile_row(301, plain(91, "listed"), 7200, true, false);
    let cache_listed = profile_row(
        301,
        collectible(91, "listed", false, false, json!([]), &["backdrop"]),
        7200,
        true,
        false,
    );
    let cache_ordinary = profile_row(
        308,
        collectible(88, "ordinary", false, false, json!([]), &["backdrop"]),
        7200,
        true,
        false,
    );
    let delisted_gifts = [delisted, ordinary.clone()];
    assert_eq!(
        batch("linked-gift_mutations", &inputs),
        vec![json!({"trace":[
            unfiltered,unfiltered,filtered(42,false),filtered(73,false),unfiltered,
            ["starGiftResellTooEarly",51],filtered(73,false),["completed"],filtered(high_price,true),
            profile_state(0,TON_FILTER,None,&delisted_gifts,&[]),all_gifts(&delisted_gifts),
            {"count":2,"notifications":null,"gifts":[cache_listed,cache_ordinary]},
        ],"requests":{
            (PROFILE):[profile_request(0),profile_request(0),profile_request(4484)],
            (PRICE):[price_request("listed",ton(high_price)),price_request("listed",ton(high_price))],
        }})]
    );
}

#[test]
fn bulk_pinning_preserves_requested_order_and_hiding_removes_the_pin_from_displayed_gifts() {
    super::require_linked_backend();
    let old = saved(unique(91, "old-pin", 0, &[], false), 301, 7200, 4096);
    let hidden_gift = unique(92, "new-pin", 0, &[], false);
    let hidden = saved(hidden_gift.clone(), 302, 7299, 32);
    let pinned = saved(hidden_gift, 302, 7299, 4096);
    let fresh = saved(unique(93, "fresh", 0, &[], false), 303, 7400, 0);
    let ordinary = saved(unique(94, "ordinary", 0, &[], false), 304, 7390, 0);
    let initial = profile_page(
        &[old.clone(), fresh.clone(), ordinary.clone(), hidden],
        None,
    );
    let reordered = [pinned, old, fresh, ordinary];
    let new_pin = json!({"peer":41,"id":302});
    let inputs = [json!({"users":[41],"gates":{(DISPLAY):1},"replies":{
        (PROFILE):[initial,profile_page(&reordered,Some(true)),profile_page(&reordered,Some(false))],
        (PIN):[words(&[YES])],(DISPLAY):[words(&[YES]),words(&[YES])],
    },"actions":[
        profile("main"),ready_profile("main",4),
        {"op":"pin","context":"main","refs":[new_pin,{"slug":"unknown"},{"peer":41,"id":301}]},
        observe_profile("main",json!({"count":4,"notifications":true,"ready":true})),
        {"op":"filter","context":"main","flags":DISPLAYED_UNIQUE},
        observe_profile("main",json!({"count":4,"notifications":false,"ready":true})),
        {"op":"display","context":"main","ref":new_pin,"added":false},
        observe_profile("main",json!({"filtered":3,"ready":true})),
        {"op":"waitReply","method":DISPLAY},
    ]})];
    let old = profile_row(301, plain(91, "old-pin"), 7200, true, true);
    let hidden = profile_row(302, plain(92, "new-pin"), 7299, false, false);
    let pinned = profile_row(302, plain(92, "new-pin"), 7299, true, true);
    let fresh = profile_row(303, plain(93, "fresh"), 7400, true, false);
    let ordinary = profile_row(304, plain(94, "ordinary"), 7390, true, false);
    let initial = [old.clone(), fresh.clone(), ordinary.clone(), hidden];
    let pinned = [pinned, old, fresh, ordinary];
    let pin_packet = [
        words(&[0x1513e7b0]),
        input_peer(41),
        vector(&[saved_ref(41, 302), saved_ref(41, 301)]),
    ]
    .concat();
    let save_packets =
        [0, 1].map(|flags| [words(&[0x2a2a697c, flags]), saved_ref(41, 302)].concat());
    assert_eq!(
        batch("linked-gift_mutations", &inputs),
        vec![json!({"trace":[
            all_gifts(&initial),profile_state(4,ALL_FILTER,Some(true),&pinned,&pinned),
            profile_state(4,DISPLAYED_UNIQUE,Some(false),&pinned,&pinned),
            profile_state(4,DISPLAYED_UNIQUE,Some(false),&initial,&initial[..3]),true,
        ],"requests":{
            (PROFILE):[profile_request(0),profile_request(0),profile_request(389)],(PIN):[pin_packet],(DISPLAY):save_packets,
        }})]
    );
}

#[test]
fn dropping_original_details_charges_the_invoice_and_preserves_unrelated_message_fields() {
    super::require_linked_backend();
    let wire = saved_message(unique(91, "original", 0, &[], true), 71, 68);
    let reference = json!({"peer":42,"namespace":0,"message":71});
    let read_message = json!({"op":"message","ref":reference});
    let drop = json!({"op":"dropDetails","context":"main","ref":reference});
    let inputs = [json!({"users":[41,42],"replies":{
        (PROFILE):[profile_page(&[wire],None)],(FORM):[payment_form(93,68),"FORM_UNAVAILABLE",payment_form(94,68)],
        (SEND):[payment_confirmation(),"PAYMENT_UNAVAILABLE"],
    },"actions":[
        profile("main"),ready_profile("main",1),
        {"op":"seedMessage","ref":reference,"source":"main","giftId":91,"row":{
            "peer":41,"author":42,"forwardDate":7000,"signature":"Fixture Author","bold":[0,5],
            "upgrade":true,"transferred":false,"saved":true,"export":7300,"transferStars":20,"refunded":false,
            "prepaid":false,"transferDate":7400,"resaleDate":7500,"dropPrice":68,"assigned":false,"offer":false,
            "craftDate":7600,"crafted":false,"note":"Keeps this note","hiddenName":true,
            "timestamp":7200,"flags":4,"text":"Stored text",
        }},
        read_message,drop,ready_profile("main",1),read_message,drop,drop,read_message,
    ]})];
    let original = collectible(
        91,
        "original",
        false,
        false,
        Value::Null,
        &["backdrop", "originalInfo"],
    );
    let updated = plain(91, "original");
    let reference = json!(["message", 42, 0, 71]);
    let snapshot = |gift| {
        all_gifts(&[gift_row(
            reference.clone(),
            gift,
            7200,
            true,
            false,
            Some(68),
        )])
    };
    let stored = |gift, drop: Option<i64>| {
        json!([
            reference,
            "Stored text",
            7200,
            42,
            "Fixture Author",
            7000,
            4,
            1,
            [[
                gift,
                true,
                false,
                true,
                7300,
                20,
                false,
                false,
                41,
                42,
                null,
                null,
                7400,
                7500,
                drop,
                false,
                false,
                7600,
                false,
                "Keeps this note",
                [[0, 5, "Bold"]],
                true
            ]]
        ])
    };
    let rewritten = stored(updated.clone(), None);
    let invoice = words(&[0x0923d8d1, 0x69279795, 71]);
    assert_eq!(
        batch("linked-gift_mutations", &inputs),
        vec![json!({"trace":[
            snapshot(original.clone()),true,stored(original,Some(68)),true,snapshot(updated),rewritten,false,false,rewritten,
        ],"requests":{
            (PROFILE):[profile_request(0)],(FORM):[form_request(&invoice),form_request(&invoice),form_request(&invoice)],
            (SEND):[send_request(93,&invoice),send_request(94,&invoice)],
        }})]
    );
}

#[test]
fn withdrawal_distinguishes_error_local_removal_and_a_confirmed_profile_reload() {
    super::require_linked_backend();
    let token = [0x41, 0x42, 0xa0];
    let remove = saved(unique(91, "remove", 0, &[], false), 301, 7200, 0);
    let keep = saved(unique(92, "keep", 0, &[], false), 302, 7200, 0);
    let exported = saved(unique(92, "kept-on-profile", 0, &[], false), 302, 7200, 0);
    let withdraw =
        json!({"op":"withdraw","context":"main","ref":{"peer":41,"id":301},"keep":false});
    let inputs = [json!({"users":[41],"replies":{
        (PROFILE):[profile_page(&[remove,keep],None),profile_page(&[exported],None)],
        (WITHDRAW):["SESSION_TOO_FRESH_37",words(&[YES]),words(&[YES])],
    },"actions":[
        {"op":"seedToken","bytes":token,"expires":i32::MAX,"biometrics":false,"key":1},
        profile("main"),ready_profile("main",2),
        withdraw,ready_profile("main",2),withdraw,ready_profile("main",1),
        {"op":"withdraw","context":"main","ref":{"peer":41,"id":302},"keep":true},
        observe_profile("main",json!({"slug":"kept-on-profile","count":1,"ready":true})),
    ]})];
    let keep = profile_row(302, plain(92, "keep"), 7200, true, false);
    let initial = all_gifts(&[
        profile_row(301, plain(91, "remove"), 7200, true, false),
        keep.clone(),
    ]);
    let removed = all_gifts(&[keep]);
    let exported = all_gifts(&[profile_row(
        302,
        plain(92, "kept-on-profile"),
        7200,
        true,
        false,
    )]);
    let packet = |flags, id| {
        [
            words(&[0xec2030ae, flags]),
            saved_ref(41, id),
            bytes(&token),
        ]
        .concat()
    };
    assert_eq!(
        batch("linked-gift_mutations", &inputs),
        vec![json!({"trace":[
            true,initial,["authSessionTooFresh",37],initial,["completed"],removed,["completed"],exported,
        ],"requests":{
            (PROFILE):[profile_request(0),profile_request(0)],
            (WITHDRAW):[packet(0,301),packet(0,301),packet(1,302)],
        }})]
    );
}

#[test]
fn withdrawal_availability_rejects_unresolved_references_and_maps_mock_server_challenges() {
    super::require_linked_backend();
    let saved_id = 9_007_199_254_740_993_i64;
    let errors = [
        "PASSWORD_HASH_INVALID",
        "TMP_PASSWORD_REQUIRED",
        "PASSWORD_MISSING",
        "PASSWORD_TOO_FRESH_481",
        "SESSION_TOO_FRESH_96",
        "PASSWORD_TOO_FRESH_BAD",
        "SESSION_TOO_FRESH_2147483648",
        "UNKNOWN",
    ];
    let success = [
        words(&[0x84aa3a9c]),
        text("https://fixture.invalid/gift-withdrawal"),
    ]
    .concat();
    let mut replies = errors.map(|error| json!(error)).to_vec();
    replies.push(json!(success));
    let probe = |peer| json!({"op":"withdrawAvailability","ref":{"peer":peer,"id":saved_id}});
    let mut actions = vec![probe(991)];
    actions.extend(std::iter::repeat_with(|| probe(41)).take(replies.len()));
    let inputs = [json!({"users":[41],"replies":{(WITHDRAW_URL):replies},"actions":actions})];
    let packet = [
        words(&[0xc8ca817b, 0]),
        saved_ref(41, saved_id),
        words(&[0]),
    ]
    .concat();
    assert_eq!(
        batch("linked-gift_mutations", &inputs),
        vec![json!({"trace":[
        ["generic"],["requestPassword"],["requestPassword"],["twoStepAuthMissing"],["twoStepAuthTooFresh",481],
        ["authSessionTooFresh",96],["generic"],["generic"],["generic"],["completed"],
    ],"requests":{(WITHDRAW_URL):vec![packet;9]}})]
    );
}

#[test]
fn cached_withdrawal_token_survives_routine_errors_and_is_removed_after_server_rejection() {
    super::require_linked_backend();
    let slug = "fixture-gift";
    let url = "https://fixture.invalid/gift/claim";
    let token = [0, 0xa9, 0xff, 7];
    let read_token = json!({"op":"token","key":1});
    let request = json!({"op":"withdrawURL","ref":{"slug":slug}});
    let seed = |expires| json!({"op":"seedToken","bytes":token,"expires":expires,"biometrics":false,"key":1});
    let success = [words(&[0x84aa3a9c]), text(url)].concat();
    let inputs = [json!({"users":[],"replies":{
        (WITHDRAW_URL):[success,"FLOOD_WAIT_25","PASSWORD_MISSING","PASSWORD_TOO_FRESH_80","SESSION_TOO_FRESH_66",
            "PASSWORD_TOO_FRESH_BAD","TMP_PASSWORD_INVALID"],
        "account.getPassword":[],
    },"actions":[
        request,seed(1),request,read_token,seed(i32::MAX),
        {"op":"withdrawURL","ref":{"slug":slug},"password":""},request,
        request,read_token,request,read_token,request,read_token,request,read_token,request,read_token,
        request,read_token,request,
    ]})];
    let retained = json!([token, i32::MAX, false]);
    let packet = [
        words(&[0xc8ca817b, 0, 0x2085c238]),
        text(slug),
        bytes(&token),
    ]
    .concat();
    assert_eq!(
        batch("linked-gift_mutations", &inputs),
        vec![json!({"trace":[
        ["requestPassword"],true,["requestPassword"],[token,1,false],true,["invalidPassword"],["url",url],
        ["limitExceeded"],retained,["twoStepAuthMissing"],retained,["twoStepAuthTooFresh",80],retained,
        ["authSessionTooFresh",66],retained,["generic"],retained,["requestPassword"],null,["requestPassword"],
    ],"requests":{(WITHDRAW_URL):vec![packet;7],"account.getPassword":[]}})]
    );
}
