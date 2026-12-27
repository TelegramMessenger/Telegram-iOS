use serde_json::{json, Value};

const FORM: &str = "payments.getPaymentForm";
const VALIDATE: &str = "payments.validateRequestedInfo";
const SEND: &str = "payments.sendPaymentForm";
const RECEIPT: &str = "payments.getPaymentReceipt";
const CLEAR: &str = "payments.clearSavedInfo";
const CARD_ID: i64 = 9_007_199_254_740_993;
const TERMS: &str = "https://example.invalid/terms";
const BANK: &str = "https://example.invalid/bank";
const PAY: &str = "https://example.invalid/pay";
const VERIFY: &str = "https://example.invalid/verify";
type Bytes = Vec<u8>;

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = crate::common::batch("linked-payments", &inputs);
    for ((input, expected), actual) in inputs.iter().zip(expected).zip(actual) {
        assert_eq!(actual, expected, "{}", input["actions"]);
    }
}
fn case(users: &[i64], replies: Value, actions: Value, trace: Value, rpc: Value) -> (Value, Value) {
    (
        json!({"users":users,"replies":replies,"actions":actions}),
        json!({"trace":trace,"rpc":rpc}),
    )
}
fn w(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(id: i64) -> Bytes {
    id.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(items: Vec<Bytes>) -> Bytes {
    [w(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn peer(id: i64) -> Bytes {
    [w(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn user(id: i64) -> Bytes {
    [w(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}
fn price(label: &str, n: i64) -> Bytes {
    [w(&[0xcb296bf8]), text(label), long(n)].concat()
}
fn slug() -> Bytes {
    [w(&[0xc326caef]), text("order")].concat()
}
fn plain() -> Bytes {
    [w(&[0x37148dbb, 0]), slug()].concat()
}
fn bot() -> Bytes {
    vector(vec![[w(&[0xd3bc4b7a]), long(71)].concat()])
}
fn caption() -> Bytes {
    [text("Book"), text("First edition")].concat()
}
fn details() -> Value {
    json!({"name":"Léo","phone":"123","email":"a@example.invalid","address":["Line 1","","Paris","IDF","FR","75001"]})
}
fn details_wire() -> Bytes {
    [
        w(&[0x909c3f94, 15]),
        text("Léo"),
        text("123"),
        text("a@example.invalid"),
        w(&[0x1e8caaeb]),
        text("Line 1"),
        text(""),
        text("Paris"),
        text("IDF"),
        text("FR"),
        text("75001"),
    ]
    .concat()
}
fn shipping() -> Value {
    json!(["mail", "Postal", [["Box", 200], ["Coupon", -30]]])
}
fn shipping_wire() -> Bytes {
    [
        w(&[0xb6213cdf]),
        text("mail"),
        text("Postal"),
        vector(vec![price("Box", 200), price("Coupon", -30)]),
    ]
    .concat()
}
fn invoice() -> Bytes {
    [
        w(&[0x049ee584, 0xfff]),
        text("EUR"),
        vector(vec![price("Book", 1200), price("Offer", -99)]),
        long(500),
        vector(vec![long(100), long(250)]),
        text(TERMS),
        w(&[3600]),
    ]
    .concat()
}
fn stars_invoice() -> Bytes {
    [
        w(&[0x049ee584, 0]),
        text("XTR"),
        vector(vec![price("Base", 75), price("Credit", -4)]),
    ]
    .concat()
}
fn card() -> Bytes {
    let method = [w(&[0x88f8f21b]), text(BANK), text("Bank")].concat();
    let saved = [w(&[0xcdc27a1f]), text("card-id"), text("Visa 1234")].concat();
    [
        w(&[0xa0058751, 0x5f]),
        long(CARD_ID),
        long(71),
        caption(),
        invoice(),
        long(72),
        text(PAY),
        text("provider"),
        w(&[0x7d748d04]),
        text("{}"),
        vector(vec![method]),
        details_wire(),
        vector(vec![saved]),
        bot(),
    ]
    .concat()
}
fn stars() -> Bytes {
    [
        w(&[0x7bf6b15c, 0]),
        long(52),
        long(71),
        caption(),
        stars_invoice(),
        bot(),
    ]
    .concat()
}
fn gift() -> Bytes {
    [w(&[0xb425cfe1]), long(53), stars_invoice()].concat()
}
fn invoice_row() -> Value {
    json!([
        true,
        127,
        "EUR",
        [["Book", 1200], ["Offer", -99]],
        500,
        [100, 250],
        TERMS,
        true,
        3600
    ])
}
fn stars_row() -> Value {
    json!([
        false,
        0,
        "XTR",
        [["Base", 75], ["Credit", -4]],
        null,
        null,
        null,
        null,
        null
    ])
}
fn simple_form(id: i64, bot: Option<i64>) -> Value {
    json!([
        id,
        false,
        false,
        bot,
        null,
        null,
        null,
        null,
        null,
        [],
        [],
        stars_row()
    ])
}
fn order() -> Value {
    json!({"kind":"slug","slug":"order"})
}
fn message() -> Value {
    json!({"kind":"message","peer":41,"namespace":0,"id":19})
}
fn form(source: Value) -> Value {
    json!({"op":"form","source":source})
}
fn receipt() -> Value {
    json!({"op":"receipt","peer":41,"namespace":0,"id":19})
}
fn stored() -> Value {
    json!({"op":"peer","id":71})
}
fn validation(source: Value, save: bool, info: Value) -> Value {
    json!({"op":"validate","source":source,"save":save,"info":info})
}
fn send(source: Value, credentials: Value) -> Value {
    json!({"op":"send","form":81,"source":source,"credentials":credentials})
}
fn generic(save: bool) -> Value {
    json!({"kind":"generic","data":"{}","save":save})
}
fn apple() -> Value {
    json!({"kind":"apple","data":"{}"})
}
fn error(reason: &str) -> Value {
    json!({"error":reason})
}

#[test]
fn themed_provider_form_preserves_64_bit_id_saved_card_and_bot_while_stars_and_gifts_omit_provider_fields(
) {
    let mut themed = form(order());
    themed["theme"] = json!({"bg_color":42});
    let request = [
        w(&[0x37148dbb, 1]),
        slug(),
        w(&[0x7d748d04]),
        text(r#"{"bg_color":42}"#),
    ]
    .concat();
    let provider = json!([
        CARD_ID,
        true,
        true,
        71,
        72,
        PAY,
        "provider",
        "{}",
        details(),
        [["card-id", "Visa 1234"]],
        [["Bank", BANK]],
        invoice_row()
    ]);
    check([case(
        &[],
        json!({(FORM):[card(),stars(),gift()]}),
        json!([stored(), themed, stored(), form(order()), form(order())]),
        json!([
            null,
            provider,
            71,
            simple_form(52, Some(71)),
            simple_form(53, None)
        ]),
        json!({(FORM):[request,plain(),plain()]}),
    )]);
}

#[test]
fn previews_sum_star_prices_and_map_subscription_errors_without_persisting_bot() {
    let replies =
        json!({(FORM):[card(),stars(),gift(),"SUBSCRIPTION_ALREADY_ACTIVE","NO_PAYMENT_NEEDED"]});
    let mut actions = vec![json!({"op":"preview","source":order()}); 5];
    actions.push(stored());
    let trace = json!([
        ["Book", "First edition", "EUR", 0, 3, 3600, null],
        ["Book", "First edition", "XTR", 71, 0, null, null],
        ["", "", "XTR", 71, 0, null, null],
        error("alreadyActive"),
        error("generic"),
        null
    ]);
    check([case(
        &[],
        replies,
        json!(actions),
        trace,
        json!({(FORM):vec![plain();5]}),
    )]);
}

fn errors(method: &str, action: Value, request: Bytes, mapping: &[(&str, &str)]) -> (Value, Value) {
    let replies: Vec<_> = mapping.iter().map(|x| x.0).collect();
    let trace: Vec<_> = mapping.iter().map(|x| error(x.1)).collect();
    case(
        &[],
        json!({(method):replies}),
        json!(vec![action; mapping.len()]),
        json!(trace),
        json!({(method):vec![request;mapping.len()]}),
    )
}

#[test]
fn form_errors_distinguish_resale_timeout_limits_from_malformed_values() {
    check([errors(
        FORM,
        form(order()),
        plain(),
        &[
            ("NO_PAYMENT_NEEDED", "noPaymentNeeded"),
            ("USER_DISALLOWED_STARGIFTS", "disallowedStarGift"),
            (
                "STARGIFT_RESELL_TOO_EARLY_2147483647",
                "starGiftResellTooEarly(2147483647)",
            ),
            ("STARGIFT_RESELL_TOO_EARLY_2147483648", "generic"),
            ("STARGIFT_RESELL_TOO_EARLY_x", "generic"),
            ("STARGIFT_RESELL_TOO_EARLY_", "generic"),
            ("STARGIFT_RESELL_TOO_EARLY_0", "starGiftResellTooEarly(0)"),
            ("STARGIFT_USER_USAGE_LIMITED", "starGiftUserLimit"),
            ("SUBSCRIPTION_ALREADY_ACTIVE", "generic"),
        ],
    )]);
}

#[test]
fn address_validation_distinguishes_missing_empty_and_priced_shipping_options() {
    let priced = [
        w(&[0xd1451883, 3]),
        text("details"),
        vector(vec![shipping_wire()]),
    ]
    .concat();
    let empty = [w(&[0xd1451883, 2]), vector(vec![])].concat();
    let email_reply = [w(&[0xd1451883, 1]), text("email")].concat();
    let replies = json!({(VALIDATE):[priced,w(&[0xd1451883,0]),empty,email_reply]});
    let minimal = validation(order(), false, json!({}));
    let actions = json!([
        validation(order(), true, details()),
        minimal,
        minimal,
        validation(order(), false, json!({"email":"contact"}))
    ]);
    let full = [w(&[0xb6c8f12b, 1]), slug(), details_wire()].concat();
    let blank = [w(&[0xb6c8f12b, 0]), slug(), w(&[0x909c3f94, 0])].concat();
    let email = [
        w(&[0xb6c8f12b, 0]),
        slug(),
        w(&[0x909c3f94, 4]),
        text("contact"),
    ]
    .concat();
    check([case(
        &[],
        replies,
        actions,
        json!([
            ["details", [shipping()]],
            [null, null],
            [null, []],
            ["email", null]
        ]),
        json!({(VALIDATE):[full,blank,blank,email]}),
    )]);
}

#[test]
fn validation_and_checkout_report_field_and_processing_errors() {
    let request = [w(&[0xb6c8f12b, 0]), slug(), details_wire()].concat();
    let checkout = [
        w(&[0x2d03522f, 0]),
        long(81),
        slug(),
        w(&[0x3417d728, 0, 0x7d748d04]),
        text("{}"),
    ]
    .concat();
    check([
        errors(
            VALIDATE,
            validation(order(), false, details()),
            request,
            &[
                ("SHIPPING_NOT_AVAILABLE", "shippingNotAvailable"),
                ("ADDRESS_STATE_INVALID", "addressStateInvalid"),
                ("ADDRESS_POSTCODE_INVALID", "addressPostcodeInvalid"),
                ("ADDRESS_CITY_INVALID", "addressCityInvalid"),
                ("REQ_INFO_NAME_INVALID", "nameInvalid"),
                ("REQ_INFO_EMAIL_INVALID", "emailInvalid"),
                ("REQ_INFO_PHONE_INVALID", "phoneInvalid"),
                ("UNKNOWN", "generic"),
            ],
        ),
        errors(
            SEND,
            send(order(), generic(false)),
            checkout,
            &[
                ("BOT_PRECHECKOUT_FAILED", "precheckoutFailed"),
                ("PAYMENT_FAILED", "paymentFailed"),
                ("INVOICE_ALREADY_PAID", "alreadyPaid"),
                ("OTHER", "generic"),
            ],
        ),
    ]);
}

fn paid_message(id: u32, slug: Option<&str>, reply: Option<u32>) -> Bytes {
    let mut msg = [
        w(&[
            0x1f2b0afd,
            0x7a800e0a,
            if reply.is_some() { 10 } else { 2 },
            id,
            0x59511722,
        ]),
        long(41),
    ]
    .concat();
    if let Some(target) = reply {
        msg.extend(w(&[0xddb5ab75, 16, target]));
    }
    msg.extend(
        [
            w(&[7200, 0xc624b16e, slug.is_some() as u32]),
            text("EUR"),
            long(1101),
        ]
        .concat(),
    );
    if let Some(value) = slug {
        msg.extend(text(value));
    }
    msg.extend(w(&[0, 0]));
    msg
}
fn updates(messages: Vec<Bytes>, chats: Vec<Bytes>) -> Bytes {
    [
        w(&[0x4e5f810d, 0x74ae4240]),
        vector(messages),
        vector(vec![]),
        vector(chats),
        w(&[7200, 0]),
    ]
    .concat()
}

#[test]
fn checkout_serializes_three_credentials_and_selects_only_matching_receipts_or_subscriptions() {
    let verify = [w(&[0xd8411139]), text(VERIFY)].concat();
    let by_slug = updates(
        vec![
            paid_message(70, Some("order"), None),
            paid_message(71, Some("wrong"), None),
        ],
        vec![],
    );
    let by_reply = updates(
        vec![
            paid_message(72, None, Some(19)),
            paid_message(73, None, Some(20)),
        ],
        vec![],
    );
    let group = [w(&[0x6592a1a7]), long(73), text("Club")].concat();
    let subscription = updates(vec![], vec![group]);
    let replies = json!({(SEND):[verify,by_slug,by_reply,subscription]});
    let mut full = send(order(), generic(true));
    full["info"] = json!("details");
    full["shipping"] = json!("mail");
    full["tip"] = json!(0);
    let saved = json!({"kind":"saved","id":"card","password":[0,255,8]});
    let actions = json!([
        full,
        send(order(), saved),
        send(message(), apple()),
        send(json!({"kind":"subscription","hash":"club"}), generic(true))
    ]);
    let trace = json!([
        ["verify", VERIFY],
        ["done", [41, 0, 70], null, false],
        ["done", [41, 0, 72], null, false],
        ["done", null, (1_i64 << 32) | 73, false]
    ]);
    let base = [w(&[0x2d03522f, 0]), long(81)].concat();
    let credentials = [w(&[0x3417d728, 1, 0x7d748d04]), text("{}")].concat();
    let requests = vec![
        [
            w(&[0x2d03522f, 7]),
            long(81),
            slug(),
            text("details"),
            text("mail"),
            credentials.clone(),
            long(0),
        ]
        .concat(),
        [
            base.clone(),
            slug(),
            w(&[0xc10eb2cf]),
            text("card"),
            vec![3, 0, 255, 8],
        ]
        .concat(),
        [
            base.clone(),
            w(&[0xc5b56859]),
            peer(41),
            w(&[19, 0x0aa1c39f, 0x7d748d04]),
            text("{}"),
        ]
        .concat(),
        [base, w(&[0x34e793f1]), text("club"), credentials].concat(),
    ];
    check([case(
        &[41],
        replies,
        actions,
        trace,
        json!({(SEND):requests}),
    )]);
}

#[test]
fn provider_and_stars_receipts_persist_the_bot_and_preserve_payment_metadata() {
    let provider = [
        w(&[0x70c4fe03, 11, 200]),
        long(71),
        long(72),
        caption(),
        invoice(),
        details_wire(),
        shipping_wire(),
        long(25),
        text("EUR"),
        long(1296),
        text("Visa 1234"),
        bot(),
    ]
    .concat();
    let star = [
        w(&[0xdabbf83a, 0, 201]),
        long(71),
        caption(),
        stars_invoice(),
        text("XTR"),
        long(71),
        text("transaction-4"),
        bot(),
    ]
    .concat();
    let request = [w(&[0x2478d1cc]), peer(41), w(&[19])].concat();
    let card_row = json!([
        200,
        71,
        details(),
        shipping(),
        25,
        "Visa 1234",
        ["Book", "First edition", "EUR", 1296, 0, 3600, null],
        null,
        invoice_row()
    ]);
    let star_row = json!([
        201,
        71,
        null,
        null,
        null,
        "",
        ["Book", "First edition", "XTR", 71, 0, null, null],
        "transaction-4",
        stars_row()
    ]);
    check([case(
        &[41],
        json!({(RECEIPT):[provider,star,"MSG_ID_INVALID"]}),
        json!([
            stored(),
            receipt(),
            stored(),
            receipt(),
            receipt(),
            stored()
        ]),
        json!([null, card_row, 71, star_row, error("generic"), 71]),
        json!({(RECEIPT):vec![request;3]}),
    )]);
}

#[test]
fn clear_saved_info_masks_unknown_bits_and_completes_even_on_false() {
    let actions = [0, 1, 2, 3, 4, 7].map(|mask| json!({"op":"clear","mask":mask}));
    let requests = [0, 1, 2, 3, 0, 3].map(|flags| w(&[0xd83d70c1, flags]));
    check([case(
        &[],
        json!({(CLEAR):vec![w(&[0xbc799737]);6]}),
        json!(actions),
        json!(vec![true; 6]),
        json!({(CLEAR):requests}),
    )]);
}

fn annotated(mut fields: Value) -> Value {
    fields["text"] = json!("Hi");
    fields["bold"] = json!([[0, 2]]);
    fields
}
fn note() -> Bytes {
    [
        w(&[0x751f3146]),
        text("Hi"),
        vector(vec![w(&[0xbd610bc9, 0, 2])]),
    ]
    .concat()
}
fn source_case(
    users: &[i64],
    sources: Vec<Value>,
    invoices: Vec<Bytes>,
    reply: Bytes,
    expected: Value,
) -> (Value, Value) {
    let count = sources.len();
    let actions: Vec<_> = sources.into_iter().map(form).collect();
    let requests: Vec<_> = invoices
        .into_iter()
        .map(|invoice| [w(&[0x37148dbb, 0]), invoice].concat())
        .collect();
    case(
        users,
        json!({(FORM):vec![reply;count]}),
        json!(actions),
        json!(vec![expected; count]),
        json!({(FORM):requests}),
    )
}
fn gift_sources() -> Vec<Value> {
    vec![
        annotated(json!({"kind":"gift","hide":true,"upgrade":true,"peer":41,"gift":123})),
        json!({"kind":"upgrade","keep":true,"reference":message()}),
        json!({"kind":"transfer","peer":41,"reference":message()}),
        annotated(json!({"kind":"premium","peer":41,"months":3,"currency":"XTR","amount":600})),
        annotated(json!({"kind":"resale","slug":"lot","peer":41,"ton":true,"hide":false})),
        json!({"kind":"prepaid","peer":41,"hash":"prepaid"}),
        json!({"kind":"drop","reference":message()}),
        annotated(json!({"kind":"bid","update":true,"hide":true,"peer":41,"gift":88,"bid":900})),
        annotated(json!({"kind":"bid","update":true,"hide":true,"gift":88,"bid":901})),
    ]
}

#[test]
fn gift_requests_keep_target_message_and_annotation_flags_in_their_own_positions() {
    let reference = w(&[0x69279795, 19]);
    let invoices = vec![
        [w(&[0xe8625e92, 7]), peer(41), long(123), note()].concat(),
        [w(&[0x4d818d5d, 1]), reference.clone()].concat(),
        [w(&[0x4a5f5bd9]), reference.clone(), peer(41)].concat(),
        [w(&[0xdabab2ef, 1]), user(41), w(&[3]), note()].concat(),
        [w(&[0xe9b0c658, 7]), text("lot"), peer(41), note()].concat(),
        [w(&[0x9a0b48b8]), peer(41), text("prepaid")].concat(),
        [w(&[0x0923d8d1]), reference].concat(),
        [w(&[0x1ecafa10, 15]), peer(41), long(88), long(900), note()].concat(),
        [w(&[0x1ecafa10, 4]), long(88), long(901)].concat(),
    ];
    check([source_case(
        &[41],
        gift_sources(),
        invoices,
        gift(),
        simple_form(53, None),
    )]);
}

fn store_sources() -> Vec<Value> {
    let top_up = json!({"count":80,"currency":"EUR","amount":330,"isExtended":false});
    let option = json!({"users":1,"months":6,"storeProductId":"offer","storeQuantity":2,"currency":"USD","amount":500});
    let mut giveaway = json!({"kind":"starsGiveaway","peer":41,"peers":[99,42],"countries":["FR"],"new":true,
        "show":true,"prize":"Box","random":1234,"until":9000,"currency":"EUR","amount":330,"count":80,"users":2});
    let stars = giveaway.clone();
    giveaway["kind"] = json!("premiumGiveaway");
    giveaway["option"] = option.clone();
    vec![
        json!({"kind":"stars","option":top_up,"peer":41}),
        json!({"kind":"stars","option":top_up,"peer":99}),
        json!({"kind":"starsGift","peer":41,"count":80,"currency":"EUR","amount":330}),
        stars,
        giveaway,
        annotated(
            json!({"kind":"code","peers":[41,99],"currency":"EUR","amount":330,"option":option}),
        ),
    ]
}

#[test]
fn topups_giveaways_and_codes_filter_unresolved_optional_peers_before_serialization() {
    let amount = [text("EUR"), long(330)].concat();
    let option = [
        w(&[0x257e962b, 3, 1, 6]),
        text("offer"),
        w(&[2]),
        text("USD"),
        long(500),
    ]
    .concat();
    let giveaway = [
        peer(41),
        vector(vec![peer(42)]),
        vector(vec![text("FR")]),
        text("Box"),
        long(1234),
        w(&[9000]),
        amount.clone(),
    ]
    .concat();
    let invoices = vec![
        [
            w(&[0x65f00ce3, 0xf9a2a6cb, 1]),
            long(80),
            amount.clone(),
            peer(41),
        ]
        .concat(),
        [w(&[0x65f00ce3, 0xf9a2a6cb, 0]), long(80), amount.clone()].concat(),
        [
            w(&[0x65f00ce3, 0x1d741ef7]),
            user(41),
            long(80),
            amount.clone(),
        ]
        .concat(),
        [
            w(&[0x65f00ce3, 0x751f08fa, 31]),
            long(80),
            giveaway.clone(),
            w(&[2]),
        ]
        .concat(),
        [w(&[0x98986c0d, 0x160544ca, 31]), giveaway, option.clone()].concat(),
        [
            w(&[0x98986c0d, 0xfb790393, 2]),
            vector(vec![user(41)]),
            amount,
            note(),
            option,
        ]
        .concat(),
    ];
    check([source_case(
        &[41, 42],
        store_sources(),
        invoices,
        stars(),
        simple_form(52, Some(71)),
    )]);
}

#[test]
fn mandatory_peer_lookup_fails_before_form_preview_validation_checkout_and_receipt_transport() {
    let mut actions = vec![form(message())];
    let gifts = gift_sources();
    let store = store_sources();
    for i in [0, 2, 3, 4, 5, 7] {
        actions.push(form(gifts[i].clone()));
    }
    for i in [2, 3, 4] {
        actions.push(form(store[i].clone()));
    }
    actions.extend([
        json!({"op":"preview","source":message()}),
        validation(message(), true, json!({})),
        send(message(), apple()),
        receipt(),
    ]);
    let no_rpc = json!({(FORM):[],(VALIDATE):[],(SEND):[],(RECEIPT):[]});
    check([case(
        &[],
        no_rpc.clone(),
        json!(actions),
        json!(vec![error("generic"); 14]),
        no_rpc,
    )]);
}
