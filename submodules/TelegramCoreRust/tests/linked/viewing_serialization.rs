use serde_json::{json, Value};

const VECTOR: u32 = 0x1cb5c415;

fn run(redact: bool, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs = [json!({"redact": redact, "steps": steps })];
    crate::common::batch("linked-viewing_serialization", &inputs)
        .pop()
        .unwrap()
        .as_array()
        .unwrap()
        .clone()
}

fn check(redact: bool, cases: Vec<(Value, Value)>) {
    let (steps, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = run(redact, steps.clone());
    assert_eq!(actual.len(), expected.len());
    for ((step, expected), actual) in steps.iter().zip(expected).zip(actual) {
        assert_eq!(actual, expected, "{step}");
    }
}

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn text(value: &[u8]) -> Vec<u8> {
    assert!(value.len() < 254);
    let mut bytes = vec![value.len() as u8];
    bytes.extend_from_slice(value);
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn string(value: &str) -> Vec<u8> {
    text(value.as_bytes())
}

fn parse(bytes: Vec<u8>) -> Value {
    json!({"op":"parse","bytes":bytes})
}

fn samples() -> Vec<Vec<u8>> {
    let short = [
        words(&[0x313bc7f8, 0, 5]),
        long(7),
        string("secret"),
        words(&[1, 1, 7200]),
    ]
    .concat();
    let chat = [
        words(&[0x4d6deea5, 1 << 7, 6]),
        long(7),
        long(8),
        string("hidden"),
        words(&[2, 1, 7200, VECTOR, 1, 0xbd610bc9, 0, 4]),
    ]
    .concat();
    let phone = [words(&[0x05492a13]), long(7), string("15550100")].concat();
    let wrapped = [words(&[0x78d4dec1]), phone.clone(), words(&[7200])].concat();
    let widget = [
        words(&[0x2238f214, (1 << 3) | (1 << 4), 320, 200]),
        text(&[1, 2, 3]),
        string("public"),
        long(9),
        string("private"),
    ]
    .concat();
    let input_widget = [words(&[0x44f6c04e, 0, 320, 200]), string("<b>secret</b>")].concat();
    let single = [
        words(&[0x1cc6e91f, 0]),
        input_widget.clone(),
        long(11),
        string("caption"),
    ]
    .concat();
    let contact = [
        words(&[0x6a1dc4be, 0]),
        long(12),
        string("15550101"),
        string("Ada"),
        string("Lovelace"),
    ]
    .concat();
    let inline = [words(&[0x8c7f65e2, 0]), string("inline")].concat();
    let password = [words(&[0xdb64fd34]), text(&[1, 2]), words(&[7200])].concat();
    vec![
        short,
        chat,
        phone,
        wrapped,
        widget,
        input_widget,
        single,
        contact,
        inline,
        password,
        words(&[0x59511722, 7, 0]),
        words(&[0xdeadbeef]),
    ]
}

const SHORT: &str = "Updates.updateShortMessage(flags: 0, id: 5, userId: 7, message: MESSAGE, pts: 1, ptsCount: 1, date: 7200, fwdFrom: nil, viaBotId: nil, replyTo: nil, entities: nil, ttlPeriod: nil)";
const CHAT: &str = "Updates.updateShortChatMessage(flags: 128, id: 6, fromId: 7, chatId: 8, message: MESSAGE, pts: 2, ptsCount: 1, date: 7200, fwdFrom: nil, viaBotId: nil, replyTo: nil, entities: [MessageEntity.messageEntityBold(offset: 0, length: 4)], ttlPeriod: nil)";
const WIDGET: &str = "MessageMedia.messageMediaWidget(flags: 24, width: 320, height: 200, payload: PAYLOAD, publicData: PUBLIC, publicDataHash: 9, chatData: CHAT, widgetId: nil)";
const INPUT_WIDGET: &str = "InputMedia.inputMediaWidget(flags: 0, width: 320, height: 200, html: HTML, publicData: nil, chatData: nil)";
const SINGLE: &str = "InputSingleMedia.inputSingleMedia(flags: 0, media: MEDIA, randomId: 11, message: MESSAGE, entities: nil)";
const CONTACT: &str = "InputContact.inputPhoneContact(flags: 0, clientId: 12, phone: PHONE, firstName: Ada, lastName: Lovelace, note: nil)";
const INLINE: &str = "BotInlineMessage.botInlineMessageText(flags: 0, message: MESSAGE, entities: nil, replyMarkup: nil)";

fn descriptions(redact: bool) -> Vec<Value> {
    let secret = |plain: &str| {
        if redact {
            "[[redacted]]".to_owned()
        } else {
            plain.to_owned()
        }
    };
    let phone = format!(
        "Update.updateUserPhone(userId: 7, phone: {})",
        secret("15550100")
    );
    let input_widget = INPUT_WIDGET.replace("HTML", &secret("<b>secret</b>"));
    vec![
        json!(SHORT.replace("MESSAGE", &secret("secret"))),
        json!(CHAT.replace("MESSAGE", &secret("hidden"))),
        json!(phone),
        json!(format!("Updates.updateShort(update: {phone}, date: 7200)")),
        json!(WIDGET
            .replace("PAYLOAD", &secret("010203"))
            .replace("PUBLIC", &secret("public"))
            .replace("CHAT", &secret("private"))),
        json!(input_widget),
        json!(SINGLE
            .replace("MEDIA", &input_widget)
            .replace("MESSAGE", &secret("caption"))),
        json!(CONTACT.replace("PHONE", &secret("15550101"))),
        json!(INLINE.replace("MESSAGE", &secret("inline"))),
        json!("account.tmpPassword([[redacted]])"),
        json!("Peer.peerUser(userId: 7)"),
        Value::Null,
    ]
}

#[test]
fn parsed_messages_redact_private_fields_when_logging_hides_them() {
    check(
        true,
        samples()
            .into_iter()
            .map(parse)
            .zip(descriptions(true))
            .collect(),
    );
}

#[test]
fn parsed_messages_keep_every_field_when_redaction_is_off_except_the_temporary_password() {
    check(
        false,
        samples()
            .into_iter()
            .map(parse)
            .zip(descriptions(false))
            .collect(),
    );
}

fn function(name: &str, mut fields: Value) -> Value {
    fields["op"] = json!("function");
    fields["name"] = json!(name);
    fields
}

fn functions(redact: bool) -> Vec<(Value, Value)> {
    let secret = |plain: &str| {
        if redact {
            "[[redacted]]".to_owned()
        } else {
            plain.to_owned()
        }
    };
    let described = |name: &str, full: String| json!({"full":full,"short":name});
    vec![
        (
            function("help.getConfig", json!({})),
            described("help.getConfig", "help.getConfig".into()),
        ),
        (
            function("auth.exportAuthorization", json!({"dc":4})),
            described(
                "auth.exportAuthorization",
                "auth.exportAuthorization(dcId: 4)".into(),
            ),
        ),
        (
            function(
                "auth.importAuthorization",
                json!({"id":5,"bytes":[0,1,2,3,4,5,6,7,8,9]}),
            ),
            described(
                "auth.importAuthorization",
                "auth.importAuthorization(id: 5, bytes: 0001020304050607...10b)".into(),
            ),
        ),
        (
            function(
                "messages.getWebPagePreview",
                json!({"message":"private link","bold":[0,3]}),
            ),
            described(
                "messages.getWebPagePreview",
                format!(
                    "messages.getWebPagePreview(flags: 8, message: {}, entities: [MessageEntity.messageEntityBold(offset: 0, length: 2), MessageEntity.messageEntityBold(offset: 3, length: 2)])",
                    secret("private link")
                ),
            ),
        ),
        (
            function("agent.connect", json!({"provider":"host","key":"token"})),
            described(
                "agent.connect",
                "agent.connect(provider: host, key: [[redacted]])".into(),
            ),
        ),
        (
            function("account.getTmpPassword", json!({"period":60})),
            described(
                "account.getTmpPassword",
                "account.getTmpPassword(password: [[redacted]], period: 60)".into(),
            ),
        ),
        (
            function(
                "payments.withdrawStarsRevenueToWallet",
                json!({"password":[9,9]}),
            ),
            described(
                "payments.withdrawStarsRevenueToWallet",
                "payments.withdrawStarsRevenueToWallet(flags: 0, peer: InputPeer.inputPeerEmpty, amount: nil, tmpPassword: [[redacted]])".into(),
            ),
        ),
        (
            function(
                "phone.createConferenceCall",
                json!({"random":7,"key":[1,2,3,4],"params":"{}","block":[1,2]}),
            ),
            described(
                "phone.createConferenceCall",
                "phone.createConferenceCall(flags: 8, randomId: 7, publicKey: 0100000000000000020000000000000003000000000000000400000000000000, block: 0102, params: DataJSON.dataJSON(data: {}))".into(),
            ),
        ),
    ]
}

#[test]
fn function_descriptions_redact_listed_parameters_and_always_hide_credentials() {
    check(true, functions(true));
    check(false, functions(false));
}

fn config(options: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0xcc1a241e, 0, 7200, 7300, 0xbc799737, 2, VECTOR]);
    bytes.extend(words(&[options.len() as u32]));
    bytes.extend(options.concat());
    bytes.extend(string("apv3"));
    bytes.extend(words(&[0; 17]));
    bytes.extend(words(&[0; 4]));
    bytes.extend(string("https://t.me/"));
    bytes.extend(words(&[0; 3]));
    bytes
}

fn option(flags: u32, dc: u32, ip: &str, port: u32, secret: Option<&[u8]>) -> Vec<u8> {
    let mut bytes = words(&[0x18b7a10d, flags, dc]);
    bytes.extend(string(ip));
    bytes.extend(words(&[port]));
    if let Some(secret) = secret {
        bytes.extend(text(secret));
    }
    bytes
}

#[test]
fn transport_serialization_builds_bootstrap_requests_and_reads_their_replies() {
    let address = |ip: &str,
                   port: u32,
                   media: bool,
                   tcp: bool,
                   cdn: bool,
                   proxy: bool,
                   secret: Value| json!({"ip":ip,"port":port,"media":media,"tcp":tcp,"cdn":cdn,"proxy":proxy,"secret":secret});
    let exported = [words(&[0xb434e2b8]), long(77), text(&[4, 5, 6])].concat();
    let options = [
        option(1 << 1, 4, "10.0.0.4", 443, None),
        option((1 << 2) | (1 << 3), 2, "10.0.0.2", 80, None),
        option((1 << 4) | (1 << 10), 4, "10.0.0.5", 8888, Some(&[0xdd, 1])),
    ];
    let export_request = words(&[0xe5bfffcd, 4]);
    let get_config = words(&[0xc4f9186b]);
    let test = words(&[0xc0e202f7]);
    check(
        true,
        vec![
            (json!({"op":"layer"}), json!(240)),
            (
                json!({"op":"export","dc":4,"reply":exported}),
                json!({"request":export_request,"result":{"id":77,"bytes":[4,5,6]}}),
            ),
            (
                json!({"op":"export","dc":4,"reply":words(&[0xdeadbeef])}),
                json!({"request":export_request,"result":null}),
            ),
            (
                json!({"op":"import","id":77,"bytes":[4,5,6]}),
                json!([words(&[0xa57a7dad]), long(77), text(&[4, 5, 6])].concat()),
            ),
            (
                json!({"op":"datacenters","reply":config(&options)}),
                json!({"request":get_config,"result":[
                    {"dc":2,"addresses":[address("10.0.0.2", 80, false, true, true, false, Value::Null)]},
                    {"dc":4,"addresses":[
                        address("10.0.0.4", 443, true, false, false, false, Value::Null),
                        address("10.0.0.5", 8888, false, false, false, true, json!([0xdd, 1])),
                    ]},
                ]}),
            ),
            (
                json!({"op":"datacenters","reply":words(&[0xdeadbeef])}),
                json!({"request":get_config,"result":null}),
            ),
            (
                json!({"op":"noop","reply":words(&[0x997275b5])}),
                json!({"request":test,"result":true}),
            ),
            (
                json!({"op":"noop","reply":words(&[0xdeadbeef])}),
                json!({"request":test,"result":null}),
            ),
        ],
    );
}
