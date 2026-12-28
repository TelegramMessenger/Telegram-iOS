use serde_json::{json, Value};

type Bytes = Vec<u8>;
const PRIME: &str = concat!(
    "c71caeb9c6b1c9048e6c522f70f13f73980d40238e3e21c14934d037563d930f48198a0aa7c14058229493d2",
    "2530f4dbfa336f6e0ac925139543aed44cce7c3720fd51f69458705ac68cd4fe6b6b13abdc97465129693284",
    "54f18faf8c595f642477fe96bb2a941d5bcd1d4ac8cc49880708fa9b378e3c4f3a9060bee67cf9a4a4a69581",
    "1051907e162753b56b0f6b410dba74d8a84b2a14b3144e0ef1284754fd17ed950d5965b4b9dd46582db1178d",
    "169c6bc465b0d6ff9ca3928fef5b9ae4e418fc15e83ebea0f87fa9ff5eed70050ded2849f47bf959d956850c",
    "e929851f0d8115f635b105ee2e4e15d04b2454bf6f4fadf034b10403119cd8e3b92fcc5b"
);
const ACCEPT_OWN_PUBLIC: &str = concat!(
    "4a353ebc6c75b78bcf7b27d3f621ec27d371b5547fd01945a6c6b83f4790bfd59c265d7dada691d358768fd4",
    "9dc3a66f7173d57231735f6852592c79181f35f8970d8978ecbd689309288b5377348b61db755aa9a855704d",
    "60ac5449ad931bacbc1154f92241fc7ba705d6a42ed96631b0764bc77caf9369decc1343427bd9188e63b8e4",
    "3e4e3ec4d0371bcfadb43c53b29abf74917be2e2c833925fd3ebba122bea4ada600a6db1c7cf8e298bd2e4d3",
    "ded5bea20143a9aef103d9a3daeacd8822a2f59a9efc6183f0d9e5a793716e5c9335263173d242143a0a7bf6",
    "88a6e5011bd891ef07a598eb2b824cfb6aa2f403fe7636ee969cd3c0a062bdc80f2b51b9"
);
const ACCEPT_PEER_PUBLIC: &str = concat!(
    "a763bf6f4a37c297f1580c06beefc8d1cfd348730961d44489bac4c9ef628c98dc0ba2dc25678ba4bb64fd31",
    "6205e2c8e3da9474e149b4441cfd4924c551f61854186fce5ee2ce5ba4f2ae119b9d6306171a17b80f04d9a7",
    "1699d48ea0f47802d6941646a3e4a2a32d3c29f89cf7943ab28094affdf410ea675a945e5c26feb0d6634f2f",
    "9e3749532bb3459034a5c0e95d1fd377723281db13f96fd328bd0c5bf8e4051f92da1769db1f4d822028af78",
    "5e560b2157e92d8c6329811665b0e3f471308754e29f00aa3b55a9a5786e65ff3d606a44ac6eeff7b6945e3b",
    "00fb0c92965c548c8128c2761f7b476f53423003a741c461ff1db9e4d56c3ab32dd0f4c2"
);
const ACCEPT_KEY: &str = concat!(
    "47672568c453c188d5f631cd5a8cd9d752a3b92c8332193b8c23a812990a570cfed694234b0382e744115556",
    "dd35be6fdd6c04744553a24d2930397b557e380df2cef6e4cddb3ef6e79c3047a532a85c74863457f283a1dd",
    "9a9131d642777b6cdf93859b9468ce31a82a50307c6995f5c84dbabb5efcc9775a9b66409a50e89d86b5baca",
    "d3c65d95f8a86f79d948d9a3117421c90e2d3936b626b1009d5da8b41531880bfb2d9cea80d6689c7b535244",
    "f786c5c11dd968299c7616d08e3f3e07acc95e98ec4214745361fe7a33f12c71b9005c0884f601cd14f18ab4",
    "3010a53fb22c558801b8233c5d36dee14be1a5cfdb8718b960513083d158ba9a9fdda1df"
);
const ACCEPT_FINGERPRINT: i64 = 2194720609588131292;
const ACCEPT_SHA1: &str = concat!("d2ebaf5a73a5f42d9dd5ec82dcb5ba2bc436751e");
const ACCEPT_SHA256: &str =
    concat!("7a57f49064d5aceed35ad8d4868613f13c36b72c132c5d33e2276a1260d5e3ed");
const REKEY_OWN_PUBLIC: &str = concat!(
    "c15cc47fcee8375be640b067859d5d0467873f8b0834e3db6a439a69cc58a11f6ecbdcbe860623fc95e24a26",
    "30ff5abdae9aaa573b207a2ba0ab111bca2edf12163c1a38bf796c79010724b7cdda6af9654587f219bf0ff4",
    "a49f43a7af8eeb8592f7692d1f96e1c5c9c486c476979d62fac435dd3b8e521835cedc1a01d57147ce57d00f",
    "404eb5e90a28e3209f397b7f24d8b8f85dc449d9c05fdda38e9df0332de3e8f52287eb9e4e4098f88b99afdc",
    "0ed8cedeb090ca48e70b8b44599db0d0571d5c692ef1aaae8de76afd54c181e01ca5d8dc0e4986dede41ce45",
    "c4fdb623fa389207f478c983ed24f3e08bf48d4d82db1e6e250f02381ee21aec271fb4ef"
);
const REKEY_PEER_PUBLIC: &str = concat!(
    "1b05b9dc5225025e4a23fc245fe3b5235ef8a589346fbeb95174f617cfacc26c1c7e8498d4c0e6bb48186997",
    "9ab15c20684b1386fe03a68cb165dafe6c58751cde44e87b6abbb7f290414b81721ebedd6e6b125a61ed3ff9",
    "174f5747502ac5b7df895dd855cef9fc0f24f447e4aa66e067ea025b9fe5d393434281ffec70623297dd6cbe",
    "6d1665a4a562d5b99946a34b4266931a7868a34035fe4ff36889ab25eb06eb8dc100aa41b2b952ceee09278d",
    "a6505a2db1ef267397001cf66577db6d219000580fcee3943366aba6aeb69451fc408c2b5a7e39b5106c839b",
    "b0bcd84c9906bab261edd2dc273c9ae2b3ff4a8958b1436d8d5c0b60d1c6dc4bc7911d97"
);
const REKEY_KEY: &str = concat!(
    "44b78a9587ca9ddf5b95e64ae404c063cb9e793f00c0b5450443ba8e0527979f8697f2c9dc9a2fb49c493fd2",
    "3c63230d86d9ae378ebe50acbf34fbb5d64ae1d5f85da65c106bbc1e69777ec977f1245c8c0bba36bd0dcaad",
    "d2cdea3f0664a29712f156030db31f7a20e2d1ad631a4d388816dbcce195c442ec98e892f924252d36316eab",
    "877ec3fbcc1369489df4b959f530fa93d0f7a4fea975a2b52e2cae360b60a091d26d2ef92772bc96371ae97e",
    "124b48ce600d61a3b836a2e26ab6dfe8988baf3b8484f5e19595bc4b0ad6cd938319438ed855da98b34e30b0",
    "39f35ee4a97f4516f75cae792716c853a535a5af2863dddb0984644b4f994020d93e2c33"
);
const REKEY_FINGERPRINT: i64 = -6241020586084195584;
const REKEY_SHA1: &str = concat!("56066ab37ba8318a59ad518400238de2d77063a9");
const REKEY_SHA256: &str =
    concat!("d4440e956264becb95c9c0ce73f8dee2cec11f2705c406ddecf28f60bc4e050d");

const SHORT_ACCEPT_PEER_PUBLIC: &str = concat!(
    "9f5d6653670a89792be65f2d703116dc347ccd82a230fa63b3ed9a41dbf71d66853969f6c6f7cc6a89175157",
    "33e109ae2114ddeb8bbcdd5bbb626586d981a77d7e8b0133d07ed154976fc76b7fc4495ae14b128369daf234",
    "63e09a67b88892460b2ea02cce3982322aeffe6165777c3e4e09891d7ca1f50e5d28e285bad278b249dccf0e",
    "b401044743ff2b29fba23a1a099d45ad30d5bf16b6172cb4a7e6122609195d6efbdec59213177d391b4613d8",
    "3cf4051f9346d2c069638865c47d88ccd2680c2463ad7436dea24dd42a5009866f6d9b9e807a547164a75683",
    "16bb5f27940dbfc14ab8224f0165642c22a3609704a29b932e966b10255b78a499c3d78e"
);
const SHORT_ACCEPT_KEY: &str = concat!(
    "0003d2ebeec2a95c9775629ad7be03c34d61652fc3376bfa9718d58f2ecfa6222a19d764c6f839979302504c",
    "a21d9339e6ebaa101a40e6ad3fb0d2eb9cafa76ae8ed5b05746c4028e2aae2855b5052e1f7f41acffcb4ab92",
    "4422b86d93fe9229f9e24cd6ca981db8bb484eb9d0981a75ca1ddfe357c4a63ae94fd9f172d4ba6cb52308a9",
    "b8e258d40f5841f66613e927295786fc97c2e421c7e3fc2bd1f825d86a432fcec20f7e4a1612955a8edb46f1",
    "f956f17bfcec96da9ed15d2259dfaeb4f418350dc3408fb274885a73916c2fc052c3e5a9168d5ff0b36862df",
    "445e623e9ba60555ebd8622a7e33f83a35275899ef16d5f0c5fd064747d9331fbd79512d"
);
const SHORT_ACCEPT_FINGERPRINT: i64 = -280883126959372474;
const SHORT_ACCEPT_SHA1: &str = concat!("98313374c80afd0ced3fb9eb46872fc2481a1afc");
const SHORT_ACCEPT_SHA256: &str =
    concat!("df7389fe02e3717bf622e20992d2412f87052b5f6e186a5b256d93cfd1bc1223");
const SHORT_REKEY_PEER_PUBLIC: &str = concat!(
    "466ff48910062e18aa43761d4366d8f3e41ee353b174b14d8f860bda9d9e2648c50dfd91793e93d95c4043ae",
    "db7967c34c983832f4c8d9f1b3f86d636062dd00249865c777f57a8088b6c089edb9a92df4a23f6350677bcc",
    "d094bb5d303dfd8ee2d655f0379be15dae7ddb427ffca5c9ce1cb9911b4e08d5dece872e0b456d1eabfb06a8",
    "f1b5c754eaa53dadc8c92f3f5ccccaae5b0865af6975650617d5883d86b7a09f740c4abc7ab2fd167e8aaa7e",
    "26252b01d513efdde4b3ecffdea4c1bce1ca05c6ca6167645dadd6d5536f3065651fb81fa2e9903cdf7bd627",
    "1b9f49ce48ab466fd75e967bbcc58a4befa5e484e7d79d662554e5ef2ecc5d3450ff9416"
);
const SHORT_REKEY_KEY: &str = concat!(
    "00c086f8e77ca0183ea6b4bc6842614b65f634f2ebc9a1e8ede82ede737130511509523cf4168b863c7e805b",
    "ce7fc68e7627463c643460224cd2b348eb64032334f073450cbc7c49236d283cba9c64080939cb5720d49a6e",
    "95ab158bf36b4ff9025136050fc872375f6a03ccb46f4a15ead5254ed4d2ff410c237bdf394c7e27db5e4894",
    "7b2f8c749c98e05a791310b22f301cabd477a3a1f847884d3da0bc24e9b981d85148f3ec45609b220b4ed604",
    "fc9445b610f39607382fd733dc52a1403052dfd828584c32963d5396b04caa4538543189de72c40f820fe8fa",
    "918339bbc14e8d705e7a77dc48bf305ca43de495e8a8f181fe666211cd2bccb156dd4a10"
);
const SHORT_REKEY_FINGERPRINT: i64 = 8414986032321546763;
const OLD_FINGERPRINT: i64 = 5;
const SERVICE: &str = "messages.sendEncryptedService";
const CONFIG: &str = "messages.getDhConfig";
const ACCEPT: &str = "messages.acceptEncryption";
const DISCARD: &str = "messages.discardEncryption";
const SPAM: &str = "messages.reportEncryptedSpam";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn raw(value: &str) -> Bytes {
    (0..value.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&value[i..i + 2], 16).unwrap())
        .collect()
}
fn hex(data: &[u8]) -> String {
    data.iter().map(|x| format!("{x:02x}")).collect()
}
fn tl_bytes(data: &[u8]) -> Bytes {
    let mut out = if data.len() < 254 {
        vec![data.len() as u8]
    } else {
        let n = data.len();
        vec![254, n as u8, (n >> 8) as u8, (n >> 16) as u8]
    };
    out.extend_from_slice(data);
    out.resize((out.len() + 3) & !3, 0);
    out
}
fn seed(start: u8) -> String {
    hex(&(0..256)
        .map(|i| (i as u32 * 7 + start as u32) as u8)
        .collect::<Vec<_>>())
}
fn config(g: u32, prime: &str) -> Value {
    json!({"ok":hex(&[words(&[0x2c22_1edd, g]), tl_bytes(&raw(prime)), words(&[9]), tl_bytes(&[])].concat())})
}
fn good_config() -> Value {
    config(3, PRIME)
}
fn ok(data: Bytes) -> Value {
    json!({"ok":hex(&data)})
}
fn yes() -> Value {
    ok(words(&[0x9972_75b5]))
}
fn sent() -> Value {
    ok(words(&[0x560f_8935, 1]))
}
fn error(value: &str) -> Value {
    json!({"error":value})
}
fn handshake(role: &str) -> Value {
    json!({"kind":"accepting","role":role,"keys":[]})
}
fn sequence(rekey: Value) -> Value {
    json!({"kind":"sequence","role":"creator","rekey":rekey,"keys":[[OLD_FINGERPRINT, seed(3), 0]]})
}
fn input(chat: Value, op: Value, replies: Value) -> Value {
    json!({"chat":chat,"op":op,"replies":replies,"peer":true,"stuck":false})
}
fn stuck(mut value: Value) -> Value {
    value["stuck"] = json!(true);
    value
}
fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-secret_out_handshake", inputs)
}
fn config_request() -> Value {
    json!({"method":CONFIG,"payload":hex(&words(&[0x26cf_8950, 0, 0]))})
}
fn accept_request(access_hash: i64) -> Value {
    let payload = [
        words(&[0x3dbc_0415, 0xf141_b5e1, 7]),
        long(access_hash),
        tl_bytes(&raw(ACCEPT_OWN_PUBLIC)),
        long(ACCEPT_FINGERPRINT),
    ]
    .concat();
    json!({"method":ACCEPT,"payload":hex(&payload)})
}
fn service_head(random_id: &str) -> String {
    let mut out = words(&[0x32d4_39a4, 0xf141_b5e1, 7]);
    out.extend(long(4007));
    hex(&out) + random_id
}
fn plain(layer: u32, in_seq: u32, out_seq: u32, action_id: &str, action: Bytes) -> String {
    hex(&[
        words(&[0x1be3_1789]),
        tl_bytes(&[0; 15]),
        words(&[layer, in_seq, out_seq, 0x7316_4160]),
    ]
    .concat())
        + action_id
        + &hex(&action)
}
fn mask_random(value: &mut Value) {
    let text = value.as_str().unwrap();
    let masked = format!("{}{}{}", &text[..10], "00".repeat(15), &text[40..]);
    *value = json!(masked);
}
fn accept_op(g_a: &str, b: &str) -> Value {
    json!({"op":"accept","gA":g_a,"hash":-4007,"b":b})
}
fn accepted_state() -> Value {
    json!({"kind":"sequence","layer":[73, null, null],"base":[0, 1, null],"rekey":null,
        "keys":[[ACCEPT_FINGERPRINT, ACCEPT_KEY, null, 1]],"digest":[ACCEPT_SHA1, ACCEPT_SHA256]})
}

#[test]
fn accepting_a_handshake_derives_the_key_then_reports_layer_forty_six_on_the_new_chat() {
    let inputs = [input(
        handshake("participant"),
        accept_op(ACCEPT_PEER_PUBLIC, &seed(11)),
        json!({CONFIG:[error("INTERNAL"), good_config()],ACCEPT:[ok(words(&[0xab7e_c0a0, 7]))],SERVICE:[sent()]}),
    )];
    let mut output = run(&inputs).remove(0);
    let report = &mut output["requests"][3];
    mask_random(&mut report["plain"]);
    let random_id = report["head"].as_str().unwrap()[40..].to_string();
    assert_eq!(random_id.len(), 16);
    assert_eq!(
        output,
        json!({"completed":true,"state":accepted_state(),"peer":2,"status":null,
            "log":[[1,false,false,true,"report"]],
            "requests":[config_request(), config_request(), accept_request(-4007),
                {"method":SERVICE,"head":service_head(&random_id),"fingerprint":ACCEPT_FINGERPRINT,
                    "plain":plain(73, 1, 0, &random_id, words(&[0xf304_8883, 46]))}]})
    );
}

#[test]
fn a_refused_accept_request_still_activates_the_chat_locally() {
    let inputs = [input(
        handshake("participant"),
        accept_op(ACCEPT_PEER_PUBLIC, &seed(11)),
        json!({CONFIG:[good_config()],ACCEPT:[error("ENCRYPTION_ALREADY_DECLINED")],SERVICE:[error("ENCRYPTION_DECLINED")]}),
    )];
    let output = run(&inputs).remove(0);
    assert_eq!(output["state"], accepted_state());
    assert_eq!(output["peer"], 2);
    assert_eq!(output["log"], json!([]));
    assert_eq!(output["requests"].as_array().unwrap().len(), 3);
}

#[test]
fn an_unsafe_peer_value_terminates_and_an_unsafe_own_value_or_config_stalls() {
    let replies = |config: Value| json!({CONFIG:[config]});
    let op = |g_a: &str, b: &str| accept_op(g_a, b);
    let odd_prime = &PRIME[2..];
    let inputs = [
        input(
            handshake("participant"),
            op("01", &seed(11)),
            replies(good_config()),
        ),
        stuck(input(
            handshake("participant"),
            op(ACCEPT_PEER_PUBLIC, "02"),
            replies(good_config()),
        )),
        stuck(input(
            handshake("participant"),
            op(ACCEPT_PEER_PUBLIC, &seed(11)),
            replies(config(9, PRIME)),
        )),
        stuck(input(
            handshake("participant"),
            op(ACCEPT_PEER_PUBLIC, &seed(11)),
            replies(config(2, PRIME)),
        )),
        stuck(input(
            handshake("participant"),
            op(ACCEPT_PEER_PUBLIC, &seed(11)),
            replies(config(4, odd_prime)),
        )),
    ];
    let outputs = run(&inputs);
    assert_eq!(
        outputs[0],
        json!({"completed":true,"state":{"kind":"terminated","keys":[],"digest":null},"peer":0,"status":null,
            "log":[],"requests":[config_request()]})
    );
    for output in &outputs[1..] {
        assert_eq!(
            output,
            &json!({"completed":false,"state":{"kind":"handshake","keys":[],"digest":null},"peer":1,"status":null,
                "log":[[0,true,false,false,"accept"]],"requests":[config_request()]})
        );
    }
}

fn at_layer(layer: u32, mut value: Value) -> Value {
    value["op"]["layer"] = json!(layer);
    value
}
fn request_op(session: i64, a: &str) -> Value {
    json!({"op":"request","action":61,"session":session,"a":a})
}
fn accept_key_op(session: i64, g_a: &str, b: &str) -> Value {
    json!({"op":"acceptKey","action":62,"session":session,"gA":g_a,"b":b})
}
fn old_state(rekey: Value) -> Value {
    json!({"kind":"sequence","layer":[144, null, null],"base":[0, 0, null],"rekey":rekey,
        "keys":[[OLD_FINGERPRINT, seed(3), 0, 0]],"digest":null})
}
fn rekey_message(action_id: i64, action: Bytes) -> Value {
    let id = hex(&long(action_id));
    json!({"method":SERVICE,"head":service_head(&id),"fingerprint":OLD_FINGERPRINT,
        "plain":plain(144, 0, 1, &id, action)})
}
fn masked_rekey(inputs: &[Value]) -> Vec<Value> {
    let mut outputs = run(inputs);
    for output in &mut outputs {
        for request in output["requests"].as_array_mut().unwrap() {
            if request["method"] == SERVICE {
                mask_random(&mut request["plain"]);
            }
        }
    }
    outputs
}

#[test]
fn a_rekey_request_publishes_the_public_value_and_remembers_the_secret_and_config() {
    let replies = || json!({CONFIG:[good_config()],SERVICE:[sent()]});
    let outputs = masked_rekey(&[
        input(
            sequence(json!(["requesting", -90])),
            request_op(-90, &seed(31)),
            replies(),
        ),
        input(
            sequence(json!(["accepting", -90])),
            request_op(-90, &seed(31)),
            replies(),
        ),
        input(sequence(Value::Null), request_op(-90, &seed(31)), replies()),
    ]);
    let action = [
        words(&[0xf3c9_611b]),
        long(-90),
        tl_bytes(&raw(REKEY_OWN_PUBLIC)),
    ]
    .concat();
    let states = [
        json!([-90, "requested", seed(31), 3, PRIME, 9]),
        json!([-90, "accepting"]),
        Value::Null,
    ];
    for (output, rekey) in outputs.iter().zip(states) {
        assert_eq!(
            output,
            &json!({"completed":true,"state":old_state(rekey),"peer":2,"status":null,
                "log":[[0,false,false,true,"request"]],
                "requests":[config_request(), rekey_message(61, action.clone())]})
        );
    }
}

#[test]
fn accepting_a_rekey_stores_the_new_key_and_answers_with_its_fingerprint() {
    let replies = || json!({CONFIG:[good_config()],SERVICE:[sent()]});
    let outputs = masked_rekey(&[
        input(
            sequence(json!(["accepting", 91])),
            accept_key_op(91, REKEY_PEER_PUBLIC, &seed(31)),
            replies(),
        ),
        input(
            sequence(json!(["requesting", 91])),
            accept_key_op(91, REKEY_PEER_PUBLIC, &seed(31)),
            replies(),
        ),
    ]);
    let action = [
        words(&[0x6fe1_735b]),
        long(91),
        tl_bytes(&raw(REKEY_OWN_PUBLIC)),
        long(REKEY_FINGERPRINT),
    ]
    .concat();
    let states = [
        json!([91, "accepted", REKEY_KEY, REKEY_FINGERPRINT]),
        json!([91, "requesting"]),
    ];
    for (output, rekey) in outputs.iter().zip(states) {
        assert_eq!(
            output,
            &json!({"completed":true,"state":old_state(rekey),"peer":2,"status":null,
                "log":[[0,false,false,true,"acceptKey"]],
                "requests":[config_request(), rekey_message(62, action.clone())]})
        );
    }
}

#[test]
fn unsafe_rekey_values_leave_the_operation_taken_and_unsent() {
    let replies = || json!({CONFIG:[good_config()]});
    let cases = [
        (json!(["requesting", 1]), request_op(1, "01"), "request"),
        (
            json!(["accepting", 1]),
            accept_key_op(1, "01", &seed(31)),
            "acceptKey",
        ),
        (
            json!(["accepting", 1]),
            accept_key_op(1, REKEY_PEER_PUBLIC, "02"),
            "acceptKey",
        ),
    ];
    let inputs: Vec<_> = cases
        .iter()
        .map(|(rekey, op, _)| stuck(input(sequence(rekey.clone()), op.clone(), replies())))
        .collect();
    for (output, (rekey, _, name)) in run(&inputs).iter().zip(&cases) {
        assert_eq!(
            output,
            &json!({"completed":false,"state":old_state(json!([1, rekey[0]])),"peer":2,"status":null,
                "log":[[0,true,false,false,name]],"requests":[config_request()]})
        );
    }
}

fn terminate(spam: bool, history: bool, replies: Value) -> Value {
    let chat = json!({"kind":"terminated","role":"creator","keys":[]});
    let mut value = input(
        chat,
        json!({"op":"terminate","spam":spam,"history":history}),
        replies,
    );
    value["status"] = json!(7);
    value
}

#[test]
fn termination_discards_the_chat_and_clears_the_report_bar_only_when_the_spam_report_lands() {
    let discard =
        |flags: u32| json!({"method":DISCARD,"payload":hex(&words(&[0xf393_aea0, flags, 7]))});
    let spam = json!({"method":SPAM,"payload":hex(&[words(&[0x4b0c_8c0f, 0xf141_b5e1, 7]), long(4007)].concat())});
    let mut orphan = terminate(true, false, json!({DISCARD:[yes()]}));
    orphan["peer"] = json!(false);
    let mut uncached = terminate(true, false, json!({DISCARD:[yes()],SPAM:[yes()]}));
    uncached["status"] = Value::Null;
    let outputs = run(&[
        terminate(false, false, json!({DISCARD:[yes()]})),
        terminate(
            false,
            true,
            json!({DISCARD:[error("ENCRYPTION_ALREADY_DECLINED")]}),
        ),
        terminate(true, true, json!({DISCARD:[yes()],SPAM:[yes()]})),
        terminate(
            true,
            false,
            json!({DISCARD:[yes()],SPAM:[error("PEER_ID_INVALID")]}),
        ),
        orphan,
        uncached,
    ]);
    let kept = json!([7, "title"]);
    let expected = [
        (vec![discard(0)], kept.clone(), json!(0)),
        (vec![discard(1)], kept.clone(), json!(0)),
        (
            vec![discard(1), spam.clone()],
            json!([0, "title"]),
            json!(0),
        ),
        (vec![discard(0), spam.clone()], kept.clone(), json!(0)),
        (vec![discard(0)], kept, Value::Null),
        (vec![discard(0), spam], Value::Null, json!(0)),
    ];
    for (output, (requests, status, peer)) in outputs.iter().zip(expected) {
        assert_eq!(
            output,
            &json!({"completed":true,"state":{"kind":"terminated","keys":[],"digest":null},"peer":peer,
                "status":status,"log":[],"requests":requests})
        );
    }
}

#[test]
fn older_sequenced_layers_wrap_the_same_rekey_actions_in_their_own_envelope() {
    let layers = [46, 73, 101];
    let inputs: Vec<_> = layers
        .iter()
        .flat_map(|layer| {
            let replies = || json!({CONFIG:[good_config()],SERVICE:[sent()]});
            [
                at_layer(
                    *layer,
                    input(
                        sequence(json!(["requesting", -90])),
                        request_op(-90, &seed(31)),
                        replies(),
                    ),
                ),
                at_layer(
                    *layer,
                    input(
                        sequence(json!(["accepting", 91])),
                        accept_key_op(91, REKEY_PEER_PUBLIC, &seed(31)),
                        replies(),
                    ),
                ),
            ]
        })
        .collect();
    let request = [
        words(&[0xf3c9_611b]),
        long(-90),
        tl_bytes(&raw(REKEY_OWN_PUBLIC)),
    ]
    .concat();
    let accept = [
        words(&[0x6fe1_735b]),
        long(91),
        tl_bytes(&raw(REKEY_OWN_PUBLIC)),
        long(REKEY_FINGERPRINT),
    ]
    .concat();
    let outputs = masked_rekey(&inputs);
    for (layer, pair) in layers.iter().zip(outputs.chunks(2)) {
        for (output, (action_id, action)) in pair.iter().zip([(61, &request), (62, &accept)]) {
            let id = hex(&long(action_id));
            let plain = plain(*layer, 0, 1, &id, action.clone());
            assert_eq!(
                output["requests"][1]["plain"],
                json!(plain),
                "layer {layer}"
            );
        }
    }
}

#[test]
fn shared_keys_shorter_than_two_hundred_fifty_six_bytes_are_left_padded_before_hashing() {
    let outputs = masked_rekey(&[
        input(
            handshake("participant"),
            accept_op(SHORT_ACCEPT_PEER_PUBLIC, &seed(11)),
            json!({CONFIG:[good_config()],ACCEPT:[ok(words(&[0xab7e_c0a0, 7]))],SERVICE:[sent()]}),
        ),
        input(
            sequence(json!(["accepting", 91])),
            accept_key_op(91, SHORT_REKEY_PEER_PUBLIC, &seed(31)),
            json!({CONFIG:[good_config()],SERVICE:[sent()]}),
        ),
    ]);
    assert!(SHORT_ACCEPT_KEY.starts_with("00") && SHORT_REKEY_KEY.starts_with("00"));
    assert_eq!(
        outputs[0]["state"]["keys"],
        json!([[SHORT_ACCEPT_FINGERPRINT, SHORT_ACCEPT_KEY, null, 1]])
    );
    assert_eq!(
        outputs[0]["state"]["digest"],
        json!([SHORT_ACCEPT_SHA1, SHORT_ACCEPT_SHA256])
    );
    let request = [
        words(&[0x3dbc_0415, 0xf141_b5e1, 7]),
        long(-4007),
        tl_bytes(&raw(ACCEPT_OWN_PUBLIC)),
        long(SHORT_ACCEPT_FINGERPRINT),
    ]
    .concat();
    assert_eq!(
        outputs[0]["requests"][1],
        json!({"method":ACCEPT,"payload":hex(&request)})
    );
    assert_eq!(
        outputs[1]["state"]["rekey"],
        json!([91, "accepted", SHORT_REKEY_KEY, SHORT_REKEY_FINGERPRINT])
    );
}

#[test]
fn rekey_operations_on_a_terminated_chat_are_removed_without_being_sent() {
    let chat = || json!({"kind":"terminated","role":"creator","keys":[]});
    let replies = || json!({CONFIG:[good_config()]});
    let outputs = run(&[
        input(chat(), request_op(1, &seed(31)), replies()),
        input(
            chat(),
            accept_key_op(1, REKEY_PEER_PUBLIC, &seed(31)),
            replies(),
        ),
    ]);
    for output in &outputs {
        assert_eq!(
            output,
            &json!({"completed":true,"state":{"kind":"terminated","keys":[],"digest":null},"peer":0,"status":null,
                "log":[],"requests":[config_request()]})
        );
    }
}
