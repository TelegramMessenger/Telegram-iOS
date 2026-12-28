use serde_json::{json, Value};

type Bytes = Vec<u8>;
const FINGERPRINT: i64 = 0x0102_0304_0506_0708;
const VECTOR: u32 = 0x1cb5_c415;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn tl_bytes(data: &[u8]) -> Bytes {
    assert!(data.len() < 254);
    let mut out = vec![data.len() as u8];
    out.extend_from_slice(data);
    out.resize((out.len() + 3) & !3, 0);
    out
}
fn text(value: &str) -> Bytes {
    tl_bytes(value.as_bytes())
}
fn hex(data: &[u8]) -> String {
    data.iter().map(|x| format!("{x:02x}")).collect()
}
fn chat(timeout: Value) -> Value {
    json!({"state":"sequence","layer":144,"keys":[[FINGERPRINT, 9, 0, 0]],"timeout":timeout})
}
fn standalone(gid: i64, body: &str, attributes: Value, media: Value, file: Value) -> Value {
    json!({"layer":144,"delivered":false,"standalone":{"gid":gid,"text":body,"attributes":attributes,
        "media":media,"file":file,"stored":!media.is_null()}})
}
fn input(chat: Value, op: Value, reply: Value) -> Value {
    json!({"chat":chat,"messages":[],"ops":[op],"replies":[reply],"tags":true,
        "thumbnail":[3, 4, "c0c1c2"]})
}
fn sent_at(date: u32) -> Value {
    json!({"ok":hex(&words(&[0x560f_8935, date]))})
}
fn sent_file(date: u32, id: i64) -> Value {
    json!({"ok":hex(&[words(&[0x9493_ff32, date, 0xa800_8cd8]), long(id), long(id + 1), long(4096), words(&[4, 77])].concat())})
}
fn upload() -> Value {
    json!({"ref":["regular", 900, 3, "md5", 12],"size":2222})
}
fn head(method: u32, flags: Option<u32>, random_id: i64) -> String {
    let mut out = words(&[method]);
    if let Some(flags) = flags {
        out.extend(words(&[flags]));
    }
    out.extend(words(&[0xf141_b5e1, 7]));
    out.extend(long(4007));
    out.extend(long(random_id));
    hex(&out)
}
fn message(flags: u32, gid: i64, ttl: u32, body: &str, rest: Bytes) -> String {
    hex(&[
        words(&[0x1be3_1789]),
        tl_bytes(&[0; 15]),
        words(&[144, 0, 1, 0x91cc_4674, flags]),
        long(gid),
        words(&[ttl]),
        text(body),
        rest,
    ]
    .concat())
}
fn key_iv() -> Bytes {
    [tl_bytes(&[0xa1; 32]), tl_bytes(&[0xb2; 32])].concat()
}
fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    let mut outputs = crate::common::batch("linked-secret_out_standalone", inputs);
    for output in &mut outputs {
        for item in output["sent"].as_array_mut().unwrap() {
            let plain = item["plain"].as_str().unwrap();
            let masked = format!("{}{}{}", &plain[..10], "00".repeat(15), &plain[40..]);
            item["plain"] = json!(masked);
        }
    }
    outputs
}
fn document(id: i64, attributes: Value) -> Value {
    json!({"kind":"file","id":id,"mime":"app/x","size":321,"cloud":true,"thumb":[32, 24, false],"attributes":attributes})
}

#[test]
fn standalone_text_takes_the_chat_timer_and_is_stored_only_after_the_server_accepts_it() {
    let attributes = json!([["muted", true], ["reply", 0], ["entities", [[0, 1, "url"]]]]);
    let with_reply = {
        let mut value = input(
            chat(json!(30)),
            standalone(101, "hi", attributes, Value::Null, Value::Null),
            sent_at(4000),
        );
        value["messages"] = json!([{"gid":100,"time":1,"text":"target","attributes":[],"media":null,
            "grouping":null,"forward":false,"stored":false}]);
        value
    };
    let own_timer = input(
        chat(json!(30)),
        standalone(
            102,
            "own",
            json!([["autoremove", 5]]),
            Value::Null,
            Value::Null,
        ),
        sent_at(4001),
    );
    let no_timer = input(
        chat(Value::Null),
        standalone(103, "none", json!([]), Value::Null, Value::Null),
        sent_at(4002),
    );
    let outputs = run(&[with_reply, own_timer, no_timer]);
    let entities = words(&[VECTOR, 1, 0x6ed0_2538, 0, 1]);
    assert_eq!(
        outputs[0]["sent"],
        json!([{"method":"messages.sendEncrypted","head":head(0x44fa_7a15, Some(1), 101),
            "plain":message((1 << 5) | (1 << 7), 101, 30, "hi", entities),"tail":""}])
    );
    assert_eq!(
        outputs[0]["messages"],
        json!([
            [1, 100, ["unsent", "sending"], 1, "target", [], [], 1000, ""],
            [2, 101, [], 4000, "hi", [], [30], 1000, ""]
        ])
    );
    assert_eq!(outputs[0]["tags"], json!([[0, 0], [8, 0]]));
    assert_eq!(outputs[0]["log"], json!([[0, false, true, "standalone"]]));
    assert_eq!(
        outputs[1]["sent"][0]["plain"],
        json!(message(0, 102, 5, "own", vec![]))
    );
    assert_eq!(
        outputs[1]["messages"],
        json!([[1, 102, [], 4001, "own", [], [5], 1000, ""]])
    );
    assert_eq!(
        outputs[2]["sent"][0]["plain"],
        json!(message(0, 103, 0, "none", vec![]))
    );
    assert_eq!(
        outputs[2]["messages"],
        json!([[1, 103, [], 4002, "none", [], [], 1000, ""]])
    );
}

#[test]
fn standalone_documents_ignore_the_prepared_thumbnail_and_are_stored_with_the_secret_file() {
    let media = document(7, json!([["sticker", "s", null]]));
    let outputs = run(&[
        input(
            chat(Value::Null),
            standalone(201, "d", json!([]), media.clone(), upload()),
            sent_file(50, 600),
        ),
        input(
            chat(Value::Null),
            standalone(202, "d", json!([]), media, upload()),
            sent_at(51),
        ),
    ]);
    let sticker = [words(&[0x3a55_6302]), text("s"), words(&[0xffb6_2b95])].concat();
    let body = [
        words(&[0x6abd_9782]),
        tl_bytes(&[]),
        words(&[0, 0]),
        text("app/x"),
        long(2222),
        key_iv(),
        words(&[VECTOR, 1]),
        sticker,
        text(""),
    ]
    .concat();
    let tail = [
        words(&[0x64bd_0306]),
        long(900),
        words(&[3]),
        text("md5"),
        words(&[12]),
    ]
    .concat();
    assert_eq!(
        outputs[0]["sent"],
        json!([{"method":"messages.sendEncryptedFile","head":head(0x5559_481d, Some(0), 201),
            "plain":message(1 << 9, 201, 0, "d", body.clone()),"tail":hex(&tail)}])
    );
    assert_eq!(outputs[0]["thumbnailSources"], json!([3]));
    assert_eq!(
        outputs[0]["messages"],
        json!([[
            1,
            201,
            [],
            50,
            "d",
            [[
                "file",
                10,
                600,
                ["secret", 600, 601, 4096, 2222, 4, 161, 178],
                "app/x",
                1,
                321,
                1
            ]],
            [],
            1000,
            ""
        ]])
    );
    assert_eq!(outputs[0]["stickers"], json!([7]));
    assert_eq!(
        outputs[1]["messages"],
        json!([[
            1,
            202,
            [],
            51,
            "d",
            [["file", 5, 7, ["other"], "app/x", 1, 321, 1]],
            [],
            1000,
            ""
        ]])
    );
}

#[test]
fn standalone_photos_keep_only_the_last_size_as_a_secret_image() {
    let image = json!({"kind":"image","id":3,"reps":[[10, 12], [640, 480]]});
    let empty = json!({"kind":"image","id":4,"reps":[]});
    let contact = json!({"kind":"contact","phone":"+1","first":"A","last":"B"});
    let outputs = run(&[
        input(
            chat(Value::Null),
            standalone(301, "p", json!([]), image, upload()),
            sent_file(60, 700),
        ),
        input(
            chat(Value::Null),
            standalone(302, "e", json!([]), empty, upload()),
            sent_file(61, 800),
        ),
        input(
            chat(Value::Null),
            standalone(303, "c", json!([]), contact, Value::Null),
            sent_at(62),
        ),
    ]);
    let photo = [
        words(&[0xf1fa_8d78]),
        tl_bytes(&[]),
        words(&[90, 90, 640, 480, 2222]),
        key_iv(),
        text(""),
    ]
    .concat();
    assert_eq!(
        outputs[0]["sent"][0]["plain"],
        json!(message(1 << 9, 301, 0, "p", photo))
    );
    assert_eq!(outputs[0]["thumbnailSources"], json!([3]));
    assert_eq!(
        outputs[0]["messages"],
        json!([[
            1,
            301,
            [],
            60,
            "p",
            [[
                "image",
                9,
                700,
                [[640, 480, ["secret", 700, 701, 4096, 2222, 4, 161, 178]]]
            ]],
            [],
            1000,
            ""
        ]])
    );
    assert_eq!(outputs[0]["tags"], json!([[257, 0]]));
    assert_eq!(
        outputs[1]["sent"][0]["plain"],
        json!(message(0, 302, 0, "e", vec![]))
    );
    assert_eq!(
        outputs[1]["messages"],
        json!([[1, 302, [], 61, "e", [["image", 7, 4, []]], [], 1000, ""]])
    );
    assert_eq!(
        outputs[2]["messages"],
        json!([[
            1,
            303,
            [],
            62,
            "c",
            [["TelegramMediaContact"]],
            [],
            1000,
            ""
        ]])
    );
}

#[test]
fn rejected_standalone_messages_leave_nothing_and_delivered_ones_become_service_calls() {
    let plain = |gid| standalone(gid, "x", json!([]), Value::Null, Value::Null);
    let mut delivered = plain(403);
    delivered["delivered"] = json!(true);
    let mut outputs = run(&[
        input(
            chat(Value::Null),
            plain(401),
            json!({"error":"ENCRYPTION_DECLINED"}),
        ),
        input(chat(Value::Null), plain(402), json!({"error":"INTERNAL"})),
        input(chat(Value::Null), delivered, sent_at(70)),
    ]);
    for output in &outputs[..2] {
        assert_eq!(output["messages"], json!([]));
        assert_eq!(output["log"], json!([]));
        assert_eq!(output["completed"], true);
    }
    let expected = head(0x32d4_39a4, None, 403);
    let actual = outputs[2]["sent"][0]["head"].as_str().unwrap().to_string();
    assert_eq!(&actual[..40], &expected[..40]);
    assert_ne!(actual, expected);
    outputs[2]["sent"][0]["head"] = json!(expected);
    assert_eq!(
        outputs[2]["sent"],
        json!([{"method":"messages.sendEncryptedService","head":expected,"plain":message(0, 403, 0, "x", vec![]),"tail":""}])
    );
    assert_eq!(
        outputs[2]["messages"],
        json!([[1, 403, [], 70, "x", [], [], 1000, ""]])
    );
}
