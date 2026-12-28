use serde_json::{json, Value};

type Bytes = Vec<u8>;
const HOLDERS: &str = "wallet.getBackupHolderDcs";
const REPLACE: &str = "wallet.replaceWallet";
const DISABLE: &str = "wallet.disableBackup";
const ENABLE: &str = "wallet.enableBackup";
const EXPORT: &str = "wallet.exportSecretPhrase";
const PART: &str = "wallet.fetchEncryptedSecretPhrasePart";
const CHALLENGE: &str = "wallet.getProofChallenge";
const PASSWORD: &str = "account.getPassword";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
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
fn empty_state(creating: u32) -> Bytes {
    words(&[0x9cb9b2ec, creating])
}
fn key(n: u8) -> Vec<u8> {
    vec![n; 32]
}
fn signature() -> Vec<u8> {
    vec![7; 64]
}
fn proof(time: i32, signature: Vec<u8>) -> Value {
    json!({"time":time,"signature":signature})
}
fn ownership(time: u32) -> Bytes {
    [words(&[0x60bccb0d, time]), blob(&signature())].concat()
}
fn holder(dc: u32, public: &[u8]) -> Bytes {
    [words(&[0xf9d612ef, dc]), blob(public)].concat()
}
fn parts(token: &str, dcs: &[u32]) -> Bytes {
    [
        words(&[0xe6d0ef01]),
        text(token),
        words(&[0x1cb5c415, dcs.len() as u32]),
        words(dcs),
    ]
    .concat()
}
fn no_password() -> Bytes {
    [words(&[0x957b50fb, 0, 0xd45ab096, 0x004a8537]), blob(&[])].concat()
}
fn unknown_password() -> Bytes {
    [
        words(&[0x957b50fb, 4, 0xd45ab096]),
        blob(&[1, 2]),
        long(9),
        words(&[0xd45ab096, 0x004a8537]),
        blob(&[]),
    ]
    .concat()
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
        crate::common::batch("linked-wallet_backup", &inputs),
        expected
    );
}

#[test]
fn server_errors_map_to_wallet_operation_errors() {
    let table: Vec<(i32, &str, Value)> = vec![
        (400, "PASSWORD_HASH_INVALID", error("generic")),
        (400, "PASSWORD_MISSING", error("requestPassword")),
        (500, "PASSWORD_MISSING", error("network")),
        (400, "INTERNAL_NO_PASSWORD", error("twoStepAuthMissing")),
        (400, "NO_PASSWORD", error("twoStepAuthMissing")),
        (400, "PASSWORD_TOO_FRESH_60", error("passwordTooFresh(60)")),
        (400, "PASSWORD_TOO_FRESH_x", error("generic")),
        (400, "SESSION_TOO_FRESH_90", error("sessionTooFresh(90)")),
        (500, "SESSION_TOO_FRESH_", error("network")),
        (400, "WALLET_BACKUP_DISABLED", error("backupDisabled")),
        (
            400,
            "WALLET_BACKUP_NOT_AVAILABLE",
            error("backupNotAvailable"),
        ),
        (
            400,
            "WALLET_REPLACEMENT_INVALID",
            error("replacementInvalid"),
        ),
        (400, "WALLET_PUBLIC_KEY_INVALID", error("publicKeyInvalid")),
        (400, "WALLET_PROOF_INVALID", error("proofInvalid")),
        (400, "WALLET_PROOF_EXPIRED", error("proofExpired")),
        (400, "WALLET_ROTATION_NOT_FOUND", error("rotationNotFound")),
        (400, "WALLET_TOKEN_INVALID", error("tokenInvalid")),
        (400, "WALLET_TOKEN_EXPIRED", error("tokenExpired")),
        (400, "WALLET_CLIENT_KEY_INVALID", error("clientKeyInvalid")),
        (400, "WALLET_PART_UNAVAILABLE", error("partUnavailable")),
        (
            400,
            "WALLET_MNEMONIC_PARTS_INVALID",
            error("invalidBackupData"),
        ),
        (400, "SOMETHING", error("generic")),
        (406, "SOMETHING", error("generic")),
        (403, "SOMETHING", error("network")),
    ];
    let replies: Vec<_> = table.iter().map(|(c, m, _)| rpc(*c, m)).collect();
    let trace: Vec<_> = table.iter().map(|x| x.2.clone()).collect();
    check(vec![(
        json!({ (HOLDERS): replies }),
        json!(vec![json!({"op":"holders"}); table.len()]),
        json!(trace),
        json!({(HOLDERS):vec![words(&[0xd179d494]); table.len()]}),
    )]);
}

#[test]
fn backup_holders_require_three_distinct_valid_keys() {
    let list = |items: &[Bytes]| vector(items);
    check(vec![(
        json!({(HOLDERS):[
            list(&[holder(1, &key(1)), holder(4, &key(2)), holder(5, &key(3))]),
            list(&[holder(1, &key(1)), holder(4, &key(2))]),
            list(&[holder(1, &key(1)), holder(1, &key(2)), holder(5, &key(3))]),
            list(&[holder(1, &key(1)), holder(4, &[2; 31]), holder(5, &key(3))])
        ]}),
        json!(vec![json!({"op":"holders"}); 4]),
        json!([
            [[1, key(1)], [4, key(2)], [5, key(3)]],
            error("invalidBackupData"),
            error("invalidBackupData"),
            error("invalidBackupData")
        ]),
        json!({(HOLDERS):vec![words(&[0xd179d494]); 4]}),
    )]);
}

#[test]
fn replace_validates_imports_before_sending_and_drops_a_redundant_anchor() {
    let import = |public: Vec<u8>, anchor: Value, value: Value| json!({"op":"replaceImported","key":public,"anchor":anchor,"proof":value});
    let request = |flags: u32, public: u8, anchor: Option<u8>| {
        [
            words(&[0xd8c72eec, 0, 0x66a66a3b, flags]),
            blob(&key(public)),
            anchor.map(|x| blob(&key(x))).unwrap_or_default(),
            ownership(10),
        ]
        .concat()
    };
    check(vec![(
        json!({(REPLACE):[empty_state(1), empty_state(0), empty_state(0), empty_state(0), rpc(400, "WALLET_REPLACEMENT_INVALID"), rpc(500, "INTERNAL")]}),
        json!([
            import(vec![1; 31], json!(null), proof(10, signature())),
            import(key(1), json!(vec![2; 33]), proof(10, signature())),
            import(key(1), json!(null), proof(0, signature())),
            import(key(1), json!(null), proof(10, vec![7; 63])),
            {"op":"replaceNew"},
            import(key(1), json!(null), proof(10, signature())),
            import(key(2), json!(key(2)), proof(10, signature())),
            import(key(3), json!(key(4)), proof(10, signature())),
            {"op":"replaceNew"},
            {"op":"replaceNew","password":"secret"}
        ]),
        json!([
            error("publicKeyInvalid"),
            error("publicKeyInvalid"),
            error("proofInvalid"),
            error("proofInvalid"),
            ["empty", true],
            ["empty", false],
            ["empty", false],
            ["empty", false],
            error("replacementInvalid"),
            error("network")
        ]),
        json!({(REPLACE):[
            words(&[0xd8c72eec, 0, 0x63a440dc]),
            request(0, 1, None),
            request(0, 2, None),
            request(1, 3, Some(4)),
            words(&[0xd8c72eec, 0, 0x63a440dc]),
            words(&[0xd8c72eec, 0, 0x63a440dc])
        ]}),
    )]);
}

#[test]
fn password_is_fetched_only_after_the_server_asks_for_it() {
    let missing = || rpc(400, "PASSWORD_MISSING");
    let new_wallet = words(&[0xd8c72eec, 0, 0x63a440dc]);
    check(vec![
        (
            json!({
                (REPLACE):[missing(), missing(), missing(), missing(), missing(), missing()],
                (PASSWORD):[rpc(500, "INTERNAL"), rpc(400, "PASSWORD_HASH_INVALID"), no_password(), unknown_password()]
            }),
            json!([
                {"op":"replaceNew"},
                {"op":"replaceNew","password":""},
                {"op":"replaceNew","password":"p"},
                {"op":"replaceNew","password":"p"},
                {"op":"replaceNew","password":"p"},
                {"op":"replaceNew","password":"p"}
            ]),
            json!([
                error("requestPassword"),
                error("invalidPassword"),
                error("preflightNetwork"),
                error("invalidPassword"),
                error("twoStepAuthMissing"),
                error("generic")
            ]),
            json!({(REPLACE):vec![new_wallet; 6],(PASSWORD):vec![words(&[0x548a30f5]); 4]}),
        ),
        (
            json!({
                (DISABLE):[missing()],
                (EXPORT):[missing(), missing()],
                (PASSWORD):[no_password(), rpc(500, "INTERNAL")]
            }),
            json!([
                {"op":"disable","password":"p"},
                {"op":"export","password":"p"},
                {"op":"export"}
            ]),
            json!([
                error("twoStepAuthMissing"),
                error("network"),
                error("requestPassword")
            ]),
            json!({
                (DISABLE):[words(&[0x0b0bf0da, 0])],
                (EXPORT):[words(&[0x9077c9ac, 0]), words(&[0x9077c9ac, 0])],
                (PASSWORD):vec![words(&[0x548a30f5]); 2]
            }),
        ),
    ]);
}

#[test]
fn disable_and_enable_validate_key_and_proof_shapes() {
    let disable = |public: Value, value: Value| json!({"op":"disable","key":public,"proof":value});
    let enable = |items: Value, public: Vec<u8>, value: Value| json!({"op":"enable","parts":items,"key":public,"proof":value});
    let three = json!([[1], [2, 2], [3, 3, 3]]);
    let enabled = [
        words(&[0x4500c525, 6]),
        vector(&[blob(&[1]), blob(&[2, 2]), blob(&[3, 3, 3])]),
        blob(&key(8)),
        ownership(6),
    ]
    .concat();
    check(vec![(
        json!({
            (DISABLE):[empty_state(0), empty_state(1), rpc(400, "WALLET_BACKUP_DISABLED")],
            (ENABLE):[empty_state(1), rpc(400, "WALLET_BACKUP_NOT_AVAILABLE")]
        }),
        json!([
            disable(json!(null), proof(5, signature())),
            disable(json!(vec![1; 31]), proof(5, signature())),
            disable(json!(key(1)), proof(0, signature())),
            disable(json!(key(1)), proof(5, vec![1; 65])),
            disable(json!(key(1)), json!(null)),
            disable(json!(null), json!(null)),
            disable(json!(key(9)), proof(5, signature())),
            disable(json!(null), json!(null)),
            enable(json!([[1], [2]]), key(1), proof(5, signature())),
            enable(json!([[1], [], [3]]), key(1), proof(5, signature())),
            enable(three.clone(), vec![1; 31], proof(5, signature())),
            enable(three.clone(), key(1), proof(-1, signature())),
            enable(three.clone(), key(1), proof(5, vec![])),
            enable(three.clone(), key(8), proof(6, signature())),
            enable(three.clone(), key(8), proof(6, signature()))
        ]),
        json!([
            error("publicKeyInvalid"),
            error("publicKeyInvalid"),
            error("proofInvalid"),
            error("proofInvalid"),
            error("proofInvalid"),
            ["empty", false],
            ["empty", true],
            error("backupDisabled"),
            error("invalidBackupData"),
            error("invalidBackupData"),
            error("publicKeyInvalid"),
            error("proofInvalid"),
            error("proofInvalid"),
            ["empty", true],
            error("backupNotAvailable")
        ]),
        json!({
            (DISABLE):[
                words(&[0x0b0bf0da, 0]),
                ([words(&[0x0b0bf0da, 6]), blob(&key(9)), ownership(5)].concat()),
                words(&[0x0b0bf0da, 0])
            ],
            (ENABLE):vec![enabled; 2]
        }),
    )]);
}

#[test]
fn phrase_export_and_parts_reject_malformed_server_answers() {
    let part = |data: &[u8]| [words(&[0x18e82537]), blob(data)].concat();
    let fetch = |dc: i32, public: Vec<u8>| json!({"op":"part","dc":dc,"token":"t","key":public});
    let request = [words(&[0xf53925cf]), text("t"), blob(&key(5))].concat();
    check(vec![(
        json!({
            (EXPORT):[parts("tok", &[1, 4, 5]), parts("tok", &[1, 1, 5]), parts("tok", &[1, 4]), parts("tok", &[1, 4, 5, 2]), rpc(400, "WALLET_BACKUP_DISABLED")],
            (PART):[part(&[9, 8]), part(&[]), rpc(400, "WALLET_TOKEN_EXPIRED"), part(&[4]), rpc(400, "WALLET_PART_UNAVAILABLE")]
        }),
        json!([
            {"op":"export"},
            {"op":"export"},
            {"op":"export"},
            {"op":"export"},
            {"op":"export"},
            fetch(2, vec![5; 31]),
            fetch(2, key(5)),
            fetch(2, key(5)),
            fetch(2, key(5)),
            fetch(4, key(5)),
            fetch(4, key(5))
        ]),
        json!([
            ["tok", [1, 4, 5]],
            error("invalidBackupData"),
            error("invalidBackupData"),
            error("invalidBackupData"),
            error("backupDisabled"),
            error("invalidBackupData"),
            [9, 8],
            error("invalidBackupData"),
            error("tokenExpired"),
            [4],
            error("partUnavailable")
        ]),
        json!({
            (EXPORT):vec![words(&[0x9077c9ac, 0]); 5],
            (PART):vec![request; 5]
        }),
    )]);
}

#[test]
fn proof_challenge_marks_transport_failures_as_preflight() {
    let challenge = [
        words(&[0x99e41707]),
        text("payload"),
        words(&[500]),
        text("wallet.example"),
    ]
    .concat();
    check(vec![(
        json!({(CHALLENGE):[challenge, rpc(500, "INTERNAL"), rpc(400, "WALLET_PROOF_EXPIRED")]}),
        json!(vec![json!({"op":"challenge"}); 3]),
        json!([
            ["payload", 500, "wallet.example", true],
            error("preflightNetwork"),
            error("proofExpired")
        ]),
        json!({(CHALLENGE):vec![words(&[0x2025e697]); 3]}),
    )]);
}
