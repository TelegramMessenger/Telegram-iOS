use serde_json::{json, Value};

type Bytes = Vec<u8>;
const STARS: &str = "payments.sendStarsForm";
const BOT: &str = "payments.sendPaymentForm";
const FORM: &str = "payments.getPaymentForm";
const VALIDATE: &str = "payments.validateRequestedInfo";
const RECEIPT: &str = "payments.getPaymentReceipt";
const CLEAR: &str = "payments.clearSavedInfo";
const CHANNEL: i64 = 2 << 32;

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
fn vector(records: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, records.len() as u32]), records.concat()].concat()
}
fn input_peer(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn peer(id: i64) -> Bytes {
    [words(&[0x59511722]), long(id)].concat()
}
fn updates(updates: &[Bytes], chats: &[Bytes]) -> Bytes {
    [
        words(&[0x4e5f810d, 0x74ae4240]),
        vector(updates),
        vector(&[]),
        vector(chats),
        words(&[7200, 0]),
    ]
    .concat()
}
fn service(id: u32, action: Bytes) -> Bytes {
    [
        words(&[0x1f2b0afd, 0x7a800e0a, 2, id]),
        peer(41),
        words(&[7200]),
        action,
        words(&[0, 0]),
    ]
    .concat()
}
fn paid() -> Bytes {
    [words(&[0xc624b16e, 0]), text("XTR"), long(17)].concat()
}
fn unique() -> Bytes {
    [
        words(&[0x7e1c1187, 0, 0xc6f3afb3, 0]),
        long(700),
        long(800),
        text("Gift"),
        text("gift-slug"),
        words(&[12]),
        vector(&[]),
        words(&[1, 100]),
    ]
    .concat()
}
fn channel(id: i64) -> Bytes {
    [
        words(&[0x7ad15240, (1 << 5) | (1 << 13), 0]),
        long(id),
        long(id + 1000),
        text("Paid"),
        words(&[0x37c1011c, 7200]),
    ]
    .concat()
}

fn run(users: &[i64], replies: Value, actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-stars_payments",
        &[json!({"users":users,"replies":replies,"actions":actions,
            "methods":[STARS, BOT, FORM, VALIDATE, RECEIPT, CLEAR]})],
    )
    .remove(0)
}

fn payloads(out: &Value, method: &str) -> Vec<Bytes> {
    serde_json::from_value(out["rpc"][method].clone()).unwrap()
}

fn slug(value: &str) -> Value {
    json!({"kind":"slug","value":value})
}
fn slug_invoice(value: &str) -> Bytes {
    [words(&[0xc326caef]), text(value)].concat()
}
fn stars(form: i64, source: Value) -> Value {
    json!({"op":"stars","form":form,"source":source})
}
fn bot(form: i64, source: Value) -> Value {
    json!({"op":"bot","form":form,"source":source,"data":"{}","save":false})
}
fn done(receipt: Value, subscription: Value, gift: Value) -> Value {
    json!(["done", receipt, subscription, gift])
}
fn stars_request(form: i64, invoice: Bytes) -> Bytes {
    [words(&[0x7998c914]), long(form), invoice].concat()
}
fn bot_request(flags: u32, form: i64, invoice: Bytes, rest: Bytes) -> Bytes {
    [words(&[0x2d03522f, flags]), long(form), invoice, rest].concat()
}
fn plain_credentials() -> Bytes {
    [words(&[0x3417d728, 0, 0x7d748d04]), text("{}")].concat()
}

#[test]
fn giveaway_payments_never_report_the_service_message_as_a_receipt() {
    let premium = json!({"kind":"premiumGiveaway","boost":41,"additional":[42, 99],"countries":["AE"],"newOnly":true,
        "winners":true,"prize":"cup","random":555,"until":9000,"amount":499,
        "option":{"users":10,"months":3,"product":"prod","quantity":2,"amount":499}});
    let plain = json!({"kind":"premiumGiveaway","boost":41,"additional":[],"countries":[],"newOnly":false,
        "winners":false,"prize":null,"random":556,"until":9001,"amount":1,
        "option":{"users":1,"months":1,"product":null,"quantity":0,"amount":1}});
    let star = json!({"kind":"starsGiveaway","stars":250,"boost":41,"additional":[42],"countries":["US"],"newOnly":true,
        "winners":true,"prize":"cup","random":777,"until":9002,"amount":600,"users":5});
    let reply = updates(&[service(5, paid())], &[]);
    let out = run(
        &[41, 42],
        json!({(STARS):[reply.clone(), reply.clone(), reply.clone()],(BOT):[reply.clone(), reply.clone(), reply.clone()]}),
        vec![
            stars(1, premium.clone()),
            stars(2, plain.clone()),
            stars(3, star.clone()),
            bot(4, premium),
            bot(5, plain),
            bot(6, star),
        ],
    );
    assert_eq!(
        out["trace"],
        json!(vec![done(json!(null), json!(null), json!(null)); 6])
    );
    let premium_invoice = [
        words(&[0x98986c0d, 0x160544ca, 31]),
        input_peer(41),
        vector(&[input_peer(42)]),
        vector(&[text("AE")]),
        text("cup"),
        long(555),
        words(&[9000]),
        text("USD"),
        long(499),
        words(&[0x257e962b, 3, 10, 3]),
        text("prod"),
        words(&[2]),
        text("USD"),
        long(499),
    ]
    .concat();
    let plain_invoice = [
        words(&[0x98986c0d, 0x160544ca, 0]),
        input_peer(41),
        long(556),
        words(&[9001]),
        text("USD"),
        long(1),
        words(&[0x257e962b, 0, 1, 1]),
        text("USD"),
        long(1),
    ]
    .concat();
    let star_invoice = [
        words(&[0x65f00ce3, 0x751f08fa, 31]),
        long(250),
        input_peer(41),
        vector(&[input_peer(42)]),
        vector(&[text("US")]),
        text("cup"),
        long(777),
        words(&[9002]),
        text("USD"),
        long(600),
        words(&[5]),
    ]
    .concat();
    assert_eq!(
        payloads(&out, STARS),
        vec![
            stars_request(1, premium_invoice.clone()),
            stars_request(2, plain_invoice.clone()),
            stars_request(3, star_invoice.clone())
        ]
    );
    assert_eq!(
        payloads(&out, BOT),
        vec![
            bot_request(0, 4, premium_invoice, plain_credentials()),
            bot_request(0, 5, plain_invoice, plain_credentials()),
            bot_request(0, 6, star_invoice, plain_credentials())
        ]
    );
}

#[test]
fn subscription_payments_report_the_first_chat_and_other_sources_ignore_it() {
    let subscription = json!({"kind":"subscription","value":"invite"});
    let joined = updates(&[service(5, paid())], &[channel(60), channel(61)]);
    let bare = updates(&[service(6, paid())], &[]);
    let gift = json!({"kind":"starsGift","peer":41,"count":50,"amount":99});
    let out = run(
        &[41],
        json!({(STARS):[joined.clone(), bare.clone(), joined.clone()],(BOT):[joined.clone(), bare]}),
        vec![
            stars(1, subscription.clone()),
            stars(2, subscription.clone()),
            stars(3, gift),
            bot(4, subscription.clone()),
            bot(5, subscription),
        ],
    );
    let nothing = done(json!(null), json!(null), json!(null));
    let subscribed = done(json!(null), json!(CHANNEL + 60), json!(null));
    assert_eq!(
        out["trace"],
        json!([subscribed, nothing, nothing, subscribed, nothing])
    );
    let invite = [words(&[0x34e793f1]), text("invite")].concat();
    let gift_invoice = [
        words(&[0x65f00ce3, 0x1d741ef7, 0xf21158c6]),
        long(41),
        long(1041),
        long(50),
        text("XTR"),
        long(99),
    ]
    .concat();
    assert_eq!(
        payloads(&out, STARS),
        vec![
            stars_request(1, invite.clone()),
            stars_request(2, invite.clone()),
            stars_request(3, gift_invoice)
        ]
    );
}

#[test]
fn a_unique_gift_without_a_saved_owner_is_referenced_by_its_message() {
    let reply = updates(&[service(8, unique())], &[]);
    let out = run(
        &[41],
        json!({(STARS):[reply.clone()],(BOT):vec![json!(reply), json!([words(&[0xd8411139]), text("https://verify")].concat()), json!("PAYMENT_FAILED")]}),
        vec![
            stars(1, slug("a")),
            json!({"op":"bot","form":2,"source":slug("b"),"saved":"card","password":"pw","info":"info","shipping":"ship","tip":30}),
            json!({"op":"bot","form":3,"source":slug("c"),"apple":"{}"}),
            json!({"op":"bot","form":4,"source":slug("d"),"data":"{}","save":true}),
        ],
    );
    assert_eq!(
        out["trace"],
        json!([
            done(
                json!(null),
                json!(null),
                json!({"date":7200,"saved":false,"nameHidden":false,"transferStars":null,"text":null,"refunded":false,
                    "gift":[700, 800, 12, "gift-slug"],"reference":["message", 41, 8]})
            ),
            done(json!(null), json!(null), json!(null)),
            ["verification", "https://verify"],
            ["error", "paymentFailed"]
        ])
    );
    let saved = [words(&[0xc10eb2cf]), text("card"), text("pw")].concat();
    let apple = [words(&[0x0aa1c39f, 0x7d748d04]), text("{}")].concat();
    let stored = [words(&[0x3417d728, 1, 0x7d748d04]), text("{}")].concat();
    assert_eq!(
        payloads(&out, BOT),
        vec![
            bot_request(
                7,
                2,
                slug_invoice("b"),
                [text("info"), text("ship"), saved, long(30)].concat()
            ),
            bot_request(0, 3, slug_invoice("c"), apple),
            bot_request(0, 4, slug_invoice("d"), stored)
        ]
    );
}

#[test]
fn bot_form_queries_go_through_the_engine_and_map_unknown_errors() {
    let out = run(
        &[41],
        json!({(FORM):["X", "X"],(VALIDATE):["X"],(RECEIPT):["X"],
            (CLEAR):[words(&[0x997275b5]), words(&[0x997275b5]), words(&[0x997275b5])]}),
        vec![
            json!({"op":"invoice","source":slug("one")}),
            json!({"op":"form","source":slug("two")}),
            json!({"op":"validate","source":slug("three"),"save":true,"name":"Ada"}),
            json!({"op":"receipt","peer":41,"id":9}),
            json!({"op":"clear","info":1}),
            json!({"op":"clear","info":2}),
            json!({"op":"clear","info":3}),
        ],
    );
    assert_eq!(
        out["trace"],
        json!(["generic", "generic", "generic", "generic", "cleared", "cleared", "cleared"])
    );
    assert_eq!(
        payloads(&out, FORM),
        vec![
            [words(&[0x37148dbb, 0]), slug_invoice("one")].concat(),
            [words(&[0x37148dbb, 0]), slug_invoice("two")].concat()
        ]
    );
    assert_eq!(
        payloads(&out, VALIDATE),
        vec![[
            words(&[0xb6c8f12b, 1]),
            slug_invoice("three"),
            words(&[0x909c3f94, 1]),
            text("Ada")
        ]
        .concat()]
    );
    assert_eq!(
        payloads(&out, RECEIPT),
        vec![[words(&[0x2478d1cc]), input_peer(41), words(&[9])].concat()]
    );
    assert_eq!(
        payloads(&out, CLEAR),
        vec![
            words(&[0xd83d70c1, 1]),
            words(&[0xd83d70c1, 2]),
            words(&[0xd83d70c1, 3])
        ]
    );
}
