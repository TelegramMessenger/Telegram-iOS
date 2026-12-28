use serde_json::{json, Value};

const PRIME: &str = "c71caeb9c6b1c9048e6c522f70f13f73980d40238e3e21c14934d037563d930f48198a0aa7c14058229493d22530f4dbfa336f6e0ac925139543aed44cce7c3720fd51f69458705ac68cd4fe6b6b13abdc9746512969328454f18faf8c595f642477fe96bb2a941d5bcd1d4ac8cc49880708fa9b378e3c4f3a9060bee67cf9a4a4a695811051907e162753b56b0f6b410dba74d8a84b2a14b3144e0ef1284754fd17ed950d5965b4b9dd46582db1178d169c6bc465b0d6ff9ca3928fef5b9ae4e418fc15e83ebea0f87fa9ff5eed70050ded2849f47bf959d956850ce929851f0d8115f635b105ee2e4e15d04b2454bf6f4fadf034b10403119cd8e3b92fcc5b";
const X: &str = "997ec884bcc51060a479b938c050fed41c2b008c0c709dfe735c0697b8b69613";
const S1: &str = "bde44021a41451928de2770cd591790c49023afe5e45e1babb63546ce7db0cacddec1840cae0f6e4300b7b6e131c5031771c5c98b61e75335e94db1b5b3d0ec6cb2ef877f42049574fb2fd87ef62bbf5ecae18ce5c50f1e582823bb74bafb3fc4aa505e29b7bd533596b36f741ae39d0b24abfd5b87d80963a3e102c1014511fbd83a3dd4ea4736ee4ede4a9ecf782b5ed538e539e13393db034237c4a67794dd43e60a5668d393b6237f3599e4f6b5acabe25ce145c2390b36fec7b77c6523ae9bcc96ac7339c069a7a92041df0f59728c856451101b2751c7bf4f83113c78a8100effa3238f795f4471bef209f0859eb1c72e9b1000d6b092762945a8ce90b";
const M1: &str = "d2030406d2515a797b57bf9a22f63a6d609ea821e00447302c3996f5d6336c87";
const BAD_GX: &str = "18c9fdf17c197c78b3e04027bc49d8c3f6ef2b0eb8b4f8838e08c7455313a4aa794966a9aaca365da96031d9f66b59238f6491e757d7b1931fbfe72d9047960657b833faf3f79aa3661de4c093ae9b8a2f24acabbb5197e5329b9f89543b71b5b9474db1daf352f5b92e432596283621cb93fd7785eef67c5ba9bba0ab7211a6955a9ac643a442170fd6874626d5f1189dd415d073a1e6a780aaedb8b46ba13a5b1cde58e0ef91ce50c5e1458c757f327d94bd84b6cc00ecd6b170cc32949f13c4f21d578cf02bea87bcd476196548f7b6e253b4a83c3b92297ed290e3a34b9f92bcd2d1297e47b118ece4f3ab57262a9849986bd65324d25e6714adf038de21";
const KEY_ID: &str = "32d1586ea457dfc8";
const GOOD: &str =
    "32d1586ea457dfc8c4f9d170a2d8fa10922cd95e2c5c7ed257e9749fbd7c48cd3d9e706c87c6184e";
const EMPTY: &str =
    "32d1586ea457dfc8297b7c09fce2dfbe77c3a3ce6da1464ba1bd3c94e69d2f4fff6d7696b962c829";
const NEGATIVE: &str =
    "32d1586ea457dfc89a17107528679a1725de0e581ca9016f089b5c5230f3f8b8554c6eed0b4a1192";
const TOO_LONG: &str =
    "32d1586ea457dfc80ee40a693471a4de4eae49be8cdb0970c1b7231ee6960de63dc4f97f9f1696bd";
const FULL: &str =
    "32d1586ea457dfc855e6ce7b508533883dc5b932a2a6fff8fed4ca2b0b8b1d3e9043a79b47c233cf";
const FORGED: &str =
    "32d1586ea457dfc809090909090909090909090909090909bb27977fea404d69ac341b0879a3c8fc";
const SHA1: &str = "a9993e364706816aba3e25717850c26c9cd0d89d";
const SHA256: &str = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
const SHA512: &str = "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f";
const SECURE_SHA: &str = "eb6472ba5573f457173a72fa3dcd1674e5347e8822aadca78f7395bd4f187efcd629414b669a9e73e1c41807142069985dd44677e326b3c99dc9f1371452491f";
const SECURE_PBKDF: &str = "09a031a352bf0dce11fa4a62ac1fdedcf6139a817a53f43ac1bb4cdb234fd4db6ff48616594966debd73992f48f89673d585879a1d48fa9c130b586c4eecdaf7";
const SECRET_ID: &str = "32d1586ea457dfc8";
const OTHER_ID: &str = "23cb9431a56e812f";

fn run(steps: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = steps.into_iter().unzip();
    let observed = crate::common::batch("linked-acct_keys", &[json!({"steps":inputs})]);
    let observed = observed[0].as_array().expect("step list").clone();
    for (index, (actual, wanted)) in observed.iter().zip(&expected).enumerate() {
        assert_eq!(actual, wanted, "step {index}: {}", inputs[index]);
    }
    assert_eq!(observed.len(), expected.len());
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}

fn hex(value: &str) -> Vec<u8> {
    (0..value.len())
        .step_by(2)
        .map(|index| u8::from_str_radix(&value[index..index + 2], 16).unwrap())
        .collect()
}

fn word(value: u32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn tl(value: &[u8]) -> Vec<u8> {
    let mut bytes = if value.len() < 254 {
        vec![value.len() as u8]
    } else {
        let length = (value.len() as u32).to_le_bytes();
        vec![254, length[0], length[1], length[2]]
    };
    bytes.extend_from_slice(value);
    while bytes.len() % 4 != 0 {
        bytes.push(0);
    }
    bytes
}

fn text(value: &str) -> Vec<u8> {
    tl(value.as_bytes())
}

fn srp_algorithm(salt1: &[u8], salt2: &[u8], g: i32, p: &[u8]) -> Vec<u8> {
    [
        word(0x3a912d4a),
        tl(salt1),
        tl(salt2),
        word(g as u32),
        tl(p),
    ]
    .concat()
}

fn pbkdf2_algorithm(salt: &[u8]) -> Vec<u8> {
    [word(0xbbf2dda0), tl(salt)].concat()
}

fn password_reply(current: Option<(Vec<u8>, Vec<u8>)>) -> Vec<u8> {
    let next = srp_algorithm(&[9; 8], &[8; 16], 3, &hex(PRIME));
    let secure = pbkdf2_algorithm(&[7; 8]);
    let mut bytes = vec![word(0x957b50fb)];
    match current {
        Some((algorithm, b)) => bytes.extend([word(4), algorithm, tl(&b), long(77)]),
        None => bytes.push(word(0)),
    }
    bytes.extend([next, secure, tl(&[6; 4])]);
    bytes.concat()
}

fn reply(method: &str, bytes: Vec<u8>) -> Value {
    json!({"method":method,"bytes":bytes})
}

fn failed(method: &str) -> Value {
    json!({"method":method,"error":"FIXTURE_FAILURE"})
}

#[test]
fn hex_strings_and_digests_are_lowercase_and_reject_malformed_text() {
    let unhex = |value: &str, expected: Value| (json!({"op":"unhex","value":value}), expected);
    run(vec![
        (json!({"op":"hex","bytes":[0,1,171,255]}), json!("0001abff")),
        (json!({"op":"hex","bytes":[]}), json!("")),
        unhex("0001abFF", json!([0, 1, 171, 255])),
        unhex("abc", json!([])),
        unhex("00zz", json!([])),
        unhex("", json!([])),
        (
            json!({"op":"digests","bytes":[97,98,99]}),
            json!([SHA1, SHA256, SHA512]),
        ),
    ]);
}

#[test]
fn running_tasks_combine_by_union_and_addition() {
    run(vec![(
        json!({"op":"tasks","values":[[1,0,0],[2,3,0],[0,0,4],[0,0,0],[1,0,0],[0,1,0]]}),
        json!({"combined":[3,4,4],"empty":[false,false,false,true,false,false]}),
    )]);
}

#[test]
fn notification_payloads_decrypt_only_with_the_matching_key_length_and_message_key() {
    let key: Vec<u8> = (0..=255).collect();
    let good = hex(GOOD);
    let mut foreign = good.clone();
    foreign[0] ^= 1;
    let payloads = json!([
        good,
        hex(EMPTY),
        hex(FULL),
        hex(NEGATIVE),
        hex(TOO_LONG),
        hex(FORGED),
        foreign,
        &good[..good.len() - 1],
        &good[..24],
        [1, 2, 3],
    ]);
    run(vec![
        (
            json!({"op":"decrypt","id":hex(KEY_ID),"key":key,"payloads":payloads}),
            json!([
                b"hello world".to_vec(),
                [],
                [121, 121, 121, 121, 121, 121, 121, 121, 121, 121, 121, 121],
                null,
                null,
                null,
                null,
                null,
                null,
                null
            ]),
        ),
        (
            json!({"op":"keyIds","values":[[1,2,3,4,5,6,7],[1,2,3,4,5,6,7,8],[9,2,3,4,5,6,7,8,10,11]]}),
            json!([null, [1, 2, 3, 4, 5, 6, 7, 8], [9, 2, 3, 4, 5, 6, 7, 8]]),
        ),
    ]);
}

#[test]
fn the_master_notification_key_is_created_at_launch_cached_per_account_and_reread_on_reopen() {
    let secret: Vec<u8> = (0..=255).collect();
    let stored = json!({"id":hex(SECRET_ID),"data":secret});
    let other = vec![3u8; 256];
    let replaced = json!({"id":hex(OTHER_ID),"data":other});
    let decrypt = |expected: Value| (json!({"op":"accountDecrypt","bytes":hex(GOOD)}), expected);
    let master = |length: u32, current: bool, data: Value| {
        (
            json!({"op":"master","reveal":!data.is_null()}),
            json!({"length":length,"idMatches":true,"stored":current,"data":data}),
        )
    };
    let hello = json!(b"hello world".to_vec());
    run(vec![
        done(json!({"op":"settle"})),
        done(json!({"op":"secret","bytes":[]})),
        (json!({"op":"existing"}), json!(null)),
        done(json!({"op":"secret","bytes":secret})),
        (json!({"op":"existing"}), stored),
        master(256, false, json!(null)),
        decrypt(json!(null)),
        done(json!({"op":"reopen"})),
        master(256, true, json!(secret)),
        decrypt(hello.clone()),
        done(json!({"op":"secret","bytes":other})),
        (json!({"op":"existing"}), replaced),
        master(256, false, json!(secret)),
        decrypt(hello),
        done(json!({"op":"secret","bytes":[]})),
        done(json!({"op":"reopen"})),
        master(256, true, json!(null)),
    ]);
}

#[test]
fn the_notification_key_file_beside_the_database_holds_the_launch_key() {
    let secret: Vec<u8> = (0..=255).collect();
    let written = super::reference_platform() == "macos";
    let file = if written {
        json!({"id":hex(SECRET_ID),"data":secret})
    } else {
        Value::Null
    };
    run(vec![
        done(json!({"op":"settle"})),
        done(json!({"op":"secret","bytes":secret})),
        done(json!({"op":"reopen"})),
        (json!({"op":"keyFile","written":written}), file),
    ]);
}

#[test]
fn backup_data_needs_an_authorized_state_with_the_master_key_and_keeps_only_datacenter_keys() {
    let secret: Vec<u8> = (0..=255).collect();
    let none = |step: Value| (step, Value::Null);
    let auth = json!([
        [4, 68, 400],
        [2, 34, 200],
        [5, 85, 500],
        [11, 1, 1],
        [0, 1, 1],
        [4294967299i64, 1, 1],
        [3]
    ]);
    run(vec![
        done(json!({"op":"settle"})),
        done(json!({"op":"secret","bytes":secret})),
        none(json!({"op":"backup","state":"unauthorized","dc":4,"auth":auth})),
        none(json!({"op":"backup","state":"authorized","dc":4,"raw":[1,2,3]})),
        none(json!({"op":"backup","state":"authorized","dc":4,"auth":[[2,34,200]]})),
        (
            json!({"op":"backup","state":"authorized","dc":4,"auth":auth,"named":true}),
            json!({"dc":4,"peer":1000,"keyId":400,"key":[68,256],"notification":[hex(SECRET_ID),secret],
                "extra":[[2,2,200,34,256],[5,5,500,85,256]]}),
        ),
    ]);
    run(vec![none(
        json!({"op":"backup","state":"authorized","dc":4}),
    )]);
}

#[test]
fn the_connection_test_maps_booleans_and_errors() {
    let probe = |bytes: Value, result: Value| {
        (
            json!({"op":"test","replies":[bytes]}),
            json!({"result":result,"request":word(0xc0e202f7)}),
        )
    };
    run(vec![
        probe(reply("help.test", word(0x997275b5)), json!({"value":true})),
        probe(reply("help.test", word(0xbc799737)), json!({"value":false})),
        probe(failed("help.test"), json!({"error":"400: FIXTURE_FAILURE"})),
    ]);
}

#[test]
fn password_configuration_maps_every_optional_field_and_secure_algorithm() {
    let current = srp_algorithm(&[1; 8], &[2; 16], 3, &hex(PRIME));
    let next = srp_algorithm(&[9; 8], &[8; 16], 3, &hex(PRIME));
    let unknown = word(0xd45ab096);
    let full = [
        word(0x957b50fb),
        word(127),
        current.clone(),
        tl(&[5; 3]),
        long(-2),
        text("hint"),
        text("m***@e"),
        next.clone(),
        pbkdf2_algorithm(&[7; 8]),
        tl(&[6; 4]),
        word(1234),
        text("l***@e"),
    ]
    .concat();
    let bare = [
        word(0x957b50fb),
        word(0),
        unknown.clone(),
        word(0x004a8537),
        tl(&[]),
    ]
    .concat();
    let data = |bytes: Vec<u8>, expected: Value| {
        (
            json!({"op":"authData","replies":[reply("account.getPassword", bytes)]}),
            expected,
        )
    };
    let sha = [word(0x86471d92), tl(&[4; 5])].concat();
    let algorithms = json!([sha, pbkdf2_algorithm(&[7; 8]), word(0x004a8537)]);
    run(vec![
        data(
            full,
            json!({"value":{"next":next,"current":current,"srp":[-2,[5,5,5]],"recovery":true,"secure":true,"hint":"hint",
                "unconfirmed":"m***@e","random":[6,6,6,6],"nextSecure":pbkdf2_algorithm(&[7;8]),"reset":1234,"email":"l***@e"}}),
        ),
        data(
            bare,
            json!({"value":{"next":unknown,"current":null,"srp":null,"recovery":false,"secure":false,"hint":null,
                "unconfirmed":null,"random":[],"nextSecure":word(0x004a8537),"reset":null,"email":null}}),
        ),
        (
            json!({"op":"algorithms","values":algorithms}),
            algorithms.clone(),
        ),
    ]);
}

#[test]
fn passkey_requests_map_results_and_swallow_server_errors() {
    let passkey = [
        word(0x98613ebf),
        word(3),
        text("key-1"),
        text("Laptop"),
        word(100),
        long(55),
        word(200),
    ]
    .concat();
    let plain = [
        word(0x98613ebf),
        word(0),
        text("key-2"),
        text("Phone"),
        word(101),
    ]
    .concat();
    let first = json!(["key-1", "Laptop", 100, 55, 200]);
    let second = json!(["key-2", "Phone", 101, null, null]);
    let list = [
        word(0xf8e0aa1c),
        word(0x1cb5c415),
        word(2),
        passkey.clone(),
        plain,
    ]
    .concat();
    let json_reply =
        |constructor: u32, value: &str| [word(constructor), word(0x7d748d04), text(value)].concat();
    let call = |mut step: Value, replies: Value, expected: Value| {
        step["replies"] = json!([replies]);
        (step, expected)
    };
    let sent = |method: &str, payloads: Value| (json!({"op":"requests","method":method}), payloads);
    let create = json!({"op":"createPasskey","id":"cred","clientData":"{}","attestation":[1,2,3]});
    let registration = [
        word(0x55b41fd6),
        word(0x3c27b78f),
        text("cred"),
        text("cred"),
        word(0x3e63935c),
        word(0x7d748d04),
        text("{}"),
        tl(&[1, 2, 3]),
    ]
    .concat();
    let login = json!({"op":"passkeyLoginOptions","apiId":17,"apiHash":"hash"});
    let login_request = [word(0x518ad0b7), word(17), text("hash")].concat();
    let delete = json!({"op":"deletePasskey","id":"key-1"});
    let delete_bytes = [word(0xf5b5563f), text("key-1")].concat();
    run(vec![
        call(
            json!({"op":"passkeys"}),
            reply("account.getPasskeys", list),
            json!([first, second]),
        ),
        call(
            json!({"op":"passkeys"}),
            failed("account.getPasskeys"),
            json!([]),
        ),
        sent(
            "account.getPasskeys",
            json!([word(0xea1f0c52), word(0xea1f0c52)]),
        ),
        call(
            json!({"op":"passkeyOptions"}),
            reply(
                "account.initPasskeyRegistration",
                json_reply(0xe16b5ce1, "register"),
            ),
            json!("register"),
        ),
        call(
            json!({"op":"passkeyOptions"}),
            failed("account.initPasskeyRegistration"),
            json!(null),
        ),
        call(
            login.clone(),
            reply("auth.initPasskeyLogin", json_reply(0xe2037789, "login")),
            json!("login"),
        ),
        call(login, failed("auth.initPasskeyLogin"), json!(null)),
        sent(
            "auth.initPasskeyLogin",
            json!([login_request, login_request]),
        ),
        call(
            create.clone(),
            reply("account.registerPasskey", passkey),
            first.clone(),
        ),
        call(create, failed("account.registerPasskey"), json!(null)),
        sent(
            "account.registerPasskey",
            json!([registration, registration]),
        ),
        call(
            delete.clone(),
            reply("account.deletePasskey", word(0x997275b5)),
            json!(true),
        ),
        call(
            delete.clone(),
            reply("account.deletePasskey", word(0xbc799737)),
            json!(false),
        ),
        call(delete, failed("account.deletePasskey"), json!(false)),
        sent(
            "account.deletePasskey",
            json!([delete_bytes, delete_bytes, delete_bytes]),
        ),
        (
            json!({"op":"samePasskeys","values":[["a","n",1,2,3],["a","n",1,2,3],["b","n",1,2,3],["a","m",1,2,3],
                ["a","n",9,2,3],["a","n",1,null,3],["a","n",1,2,null]]}),
            json!([true, true, false, false, false, false, false]),
        ),
    ]);
}

fn padded(value: &[u8]) -> Vec<u8> {
    let mut bytes = vec![0; 256 - value.len()];
    bytes.extend_from_slice(value);
    bytes
}

fn verify(
    current: Option<(Vec<u8>, Vec<u8>)>,
    powers: Vec<Vec<u8>>,
    expected: Value,
) -> (Value, Value) {
    let mut replies = vec![reply("account.getPassword", password_reply(current))];
    if expected["requests"]
        .as_array()
        .is_some_and(|requests| !requests.is_empty())
    {
        replies.push(reply(
            "auth.checkPassword",
            [word(0x44747e9a), word(0)].concat(),
        ));
    }
    (
        json!({"op":"verify","password":"hunter2","p":hex(PRIME),"powers":powers,"reveal":[1],"replies":replies}),
        expected,
    )
}

fn rejected(reason: &str, powers: Value) -> Value {
    json!({"outcome":{"error":[400,reason]},"powers":powers,"requests":[]})
}

#[test]
fn password_login_sends_the_srp_proof_built_from_the_server_parameters() {
    let prime = hex(PRIME);
    let current = srp_algorithm(&[0x11; 8], &[0x22; 16], 3, &prime);
    let a = vec![0xa1u8; 200];
    let gx = vec![0x5cu8; 256];
    let shared = vec![0x77u8; 100];
    let b = vec![0x42u8; 256];
    let proof = [
        word(0xd18b4d16),
        word(0xd27ff082),
        long(77),
        tl(&padded(&a)),
        tl(&hex(M1)),
    ]
    .concat();
    let g = [0u8, 0, 0, 3];
    let calls = json!([[g, null, true], [g, hex(X), true], [hex(S1), null, true]]);
    let accepted = [word(0x44747e9a), word(0)].concat();
    run(vec![verify(
        Some((current, b)),
        vec![a, gx, shared],
        json!({"outcome":{"value":accepted},"powers":calls,"requests":[proof]}),
    )]);
}

#[test]
fn password_login_refuses_unsafe_server_parameters_before_sending_a_proof() {
    let prime = hex(PRIME);
    let good = srp_algorithm(&[0x11; 8], &[0x22; 16], 3, &prime);
    let b = vec![0x42u8; 256];
    let group = |g: i32, p: &[u8]| {
        verify(
            Some((srp_algorithm(&[0x11; 8], &[0x22; 16], g, p), b.clone())),
            vec![],
            rejected("KDF_ERROR", json!([])),
        )
    };
    let g = [0u8, 0, 0, 3];
    let cancelling = json!([[g, null, true], [g, hex(X), true]]);
    run(vec![
        verify(None, vec![], rejected("INTERNAL_NO_PASSWORD", json!([]))),
        verify(
            Some((word(0xd45ab096), b.clone())),
            vec![],
            rejected("KDF_ERROR", json!([])),
        ),
        group(8, &prime),
        group(-1, &prime),
        group(2, &prime),
        group(4, &[0x81; 100]),
        verify(
            Some((good.clone(), vec![0; 256])),
            vec![],
            rejected("KDF_ERROR", json!([])),
        ),
        verify(
            Some((good.clone(), prime.clone())),
            vec![],
            rejected("KDF_ERROR", json!([])),
        ),
        verify(
            Some((good, b.clone())),
            vec![vec![0xa1; 200], hex(BAD_GX)],
            rejected("KDF_ERROR", cancelling),
        ),
    ]);
}

#[test]
fn a_new_password_hash_extends_the_first_salt_and_validates_the_group() {
    let prime = hex(PRIME);
    let update = |derivation: Value, powers: Value, expected: Value| {
        (
            json!({"op":"update","password":"hunter2","derivation":derivation,"powers":powers}),
            expected,
        )
    };
    let algorithm = |g: i32| json!({"salt1":[17,17,17,17],"salt2":[34,34],"g":g,"p":prime.clone()});
    let gx = vec![0x5cu8; 256];
    run(vec![
        update(
            algorithm(3),
            json!([gx]),
            json!({"hash":gx,"salt1Prefix":[17,17,17,17],"salt1Length":36,"salt2":[34,34],"iterations":100000,"g":3,"p":true,
                "calls":[[[0,0,0,3],32,true]]}),
        ),
        update(algorithm(8), json!([]), json!(null)),
        update(json!({"unknown":true}), json!([]), json!(null)),
    ]);
}

#[test]
fn secure_password_keys_follow_the_requested_algorithm() {
    let derive = |kind: &str, expected: Value| {
        (
            json!({"op":"secureDerive","password":"hunter2","kind":kind,"salt":[5,5,5,5]}),
            expected,
        )
    };
    let update = |kind: &str, expected: Value| {
        (
            json!({"op":"secureUpdate","password":"hunter2","kind":kind,"salt":[5,5,5,5]}),
            expected,
        )
    };
    let renewed = |kind: &str| json!({"kind":kind,"prefix":[5,5,5,5],"length":36,"hashLength":64,"derives":true});
    run(vec![
        derive("sha512", json!(hex(SECURE_SHA))),
        derive("pbkdf2", json!(hex(SECURE_PBKDF))),
        derive("unknown", json!(null)),
        update("sha512", renewed("sha512")),
        update("pbkdf2", renewed("pbkdf2")),
        update("unknown", json!(null)),
    ]);
}
