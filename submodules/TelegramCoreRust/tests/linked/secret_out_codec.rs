#[path = "codec_wire.rs"]
mod wire;

use serde_json::{json, Value};
use wire::{bytes, d, hex, hex_of, i, l, o, s, Rec, V};

fn run(kind: &str, records: &[Rec]) -> Value {
    super::require_linked_backend();
    crate::common::invoke(
        "linked-secret_out_codec",
        json!({"type":kind,"records":records.iter().map(hex).collect::<Vec<_>>()}),
    )
}
fn raw(kind: &str, records: &[String]) -> Value {
    super::require_linked_backend();
    crate::common::invoke(
        "linked-secret_out_codec",
        json!({"type":kind,"records":records}),
    )
}
fn hexes(records: &[Rec]) -> Vec<String> {
    records.iter().map(hex).collect()
}
fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}
fn tl_text(value: &str) -> Vec<u8> {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    out.resize((out.len() + 3) & !3, 0);
    out
}
fn regular() -> Rec {
    vec![
        ("v", i(1)),
        ("i", l(-2)),
        ("p", i(3)),
        ("d", s("md5")),
        ("f", i(-4)),
    ]
}
fn remote() -> Rec {
    vec![("v", i(0)), ("i", l(9_007_199_254_740_993)), ("a", l(-5))]
}
fn large() -> Rec {
    vec![("v", i(2)), ("i", l(8)), ("p", i(9)), ("f", i(10))]
}
fn outgoing(reference: Rec, size: (&'static str, V)) -> Rec {
    vec![
        ("r", o("SecretChatOutgoingFileReference", reference)),
        size,
        ("k", d(&[1, 2])),
        ("i", d(&[3])),
    ]
}

#[test]
fn server_input_files_map_to_stored_references_and_back_to_the_same_request_bytes() {
    let uploaded = [
        words(&[0x64bd_0306]),
        long(-2),
        words(&[3]),
        tl_text("md5"),
        words(&[-4i32 as u32]),
    ]
    .concat();
    let existing = [words(&[0x5a17_b5e5]), long(9_007_199_254_740_993), long(-5)].concat();
    let big = [words(&[0x2dc1_73c8]), long(8), words(&[9, 10])].concat();
    let empty = words(&[0x1837_c364]);
    assert_eq!(
        raw(
            "inputFile",
            &[
                hex_of(&uploaded),
                hex_of(&existing),
                hex_of(&big),
                hex_of(&empty)
            ]
        ),
        json!([
            {"record":hex(&regular()),"request":hex_of(&uploaded)},
            {"record":hex(&remote()),"request":hex_of(&existing)},
            {"record":hex(&large()),"request":hex_of(&big)},
            null
        ])
    );
}

#[test]
fn server_files_keep_wide_sizes_and_read_the_legacy_narrow_size() {
    let file = [
        words(&[0xa800_8cd8]),
        long(1),
        long(2),
        long(5_000_000_000),
        words(&[4, -7i32 as u32]),
    ]
    .concat();
    let empty = words(&[0xc21f_497e]);
    let stored =
        |size: (&'static str, V)| vec![("i", l(1)), ("a", l(2)), size, ("d", i(4)), ("f", i(-7))];
    let wide = stored(("s64", l(5_000_000_000)));
    assert_eq!(
        raw("encryptedFile", &[hex_of(&file), hex_of(&empty)]),
        json!([hex(&wide), null])
    );
    assert_eq!(
        run("serverFile", &[wide.clone(), stored(("s", i(-6)))]),
        json!([hex(&wide), hex(&stored(("s64", l(-6))))])
    );
}

#[test]
fn outgoing_files_store_a_wide_size_upgrade_the_legacy_one_and_serialize_as_json() {
    let wide = outgoing(regular(), ("s64", l(5_000_000_000)));
    let legacy = outgoing(remote(), ("s", i(-1)));
    let big = outgoing(large(), ("s64", l(0)));
    let json_regular =
        r#"{"i":"Aw==","k":"AQI=","r":{"d":"md5","f":-4,"i":-2,"p":3,"v":1},"s64":5000000000}"#;
    let json_remote = r#"{"i":"Aw==","k":"AQI=","r":{"a":-5,"i":9007199254740993,"v":0},"s64":-1}"#;
    let json_large = r#"{"i":"Aw==","k":"AQI=","r":{"f":10,"i":8,"p":9,"v":2},"s64":0}"#;
    let upgraded = outgoing(remote(), ("s64", l(-1)));
    let expected = json!([
        {"record":hex(&wide),"json":json_regular},
        {"record":hex(&upgraded),"json":json_remote},
        {"record":hex(&big),"json":json_large}
    ]);
    assert_eq!(run("outgoingFile", &[wide, legacy, big]), expected);
    super::require_linked_backend();
    assert_eq!(
        crate::common::invoke(
            "linked-secret_out_codec",
            json!({"type":"json","values":[json_regular, json_remote, json_large]})
        ),
        expected
    );
}

fn file_key(key: usize, iv: usize, seed: u8) -> Rec {
    vec![("k", d(&vec![seed; key])), ("i", d(&vec![seed; iv]))]
}

#[test]
fn file_keys_are_valid_only_with_thirty_two_byte_halves_and_compare_both() {
    let records = [
        file_key(32, 32, 1),
        file_key(31, 32, 1),
        file_key(32, 16, 1),
        file_key(32, 32, 2),
    ];
    assert_eq!(
        run("key", &records),
        json!({"records":hexes(&records),"valid":[true,false,false,true],
            "equal":[[true,false,false,false],[false,true,false,false],[false,false,true,false],[false,false,false,true]]})
    );
}

fn sha1(k0: i64, k1: i64, k2: i32) -> Rec {
    vec![("k0", l(k0)), ("k1", l(k1)), ("k2", i(k2))]
}
fn sha256(k: [i64; 4]) -> Rec {
    vec![
        ("k0", l(k[0])),
        ("k1", l(k[1])),
        ("k2", l(k[2])),
        ("k3", l(k[3])),
    ]
}
fn identity(n: usize) -> Value {
    json!((0..n)
        .map(|a| (0..n).map(|b| a == b).collect::<Vec<_>>())
        .collect::<Vec<_>>())
}

#[test]
fn fingerprints_compare_every_word_and_export_little_endian_digests() {
    let short = [sha1(1, 2, 3), sha1(9, 2, 3), sha1(1, 9, 3), sha1(1, 2, 9)];
    let data: Vec<_> = [(1i64, 2i64, 3u32), (9, 2, 3), (1, 9, 3), (1, 2, 9)]
        .iter()
        .map(|(a, b, c)| hex_of(&[long(*a), long(*b), words(&[*c])].concat()))
        .collect();
    assert_eq!(
        run("sha1", &short),
        json!({"records":hexes(&short),"equal":identity(4),"data":data,"rebuilt":[true,true,true,true]})
    );
    let values = [
        [1, 2, 3, 4],
        [9, 2, 3, 4],
        [1, 9, 3, 4],
        [1, 2, 9, 4],
        [1, 2, 3, 9],
    ];
    let wide: Vec<_> = values.iter().map(|k| sha256(*k)).collect();
    let data: Vec<_> = values
        .iter()
        .map(|k| hex_of(&k.iter().flat_map(|x| x.to_le_bytes()).collect::<Vec<_>>()))
        .collect();
    assert_eq!(
        run("sha256", &wide),
        json!({"records":hexes(&wide),"equal":identity(5),"data":data,"rebuilt":[true,true,true,true,true]})
    );
    let pair = |one: Rec, two: Rec| -> Rec {
        vec![
            ("1", o("SecretChatKeySha1Fingerprint", one)),
            ("2", o("SecretChatKeySha256Fingerprint", two)),
        ]
    };
    let pairs = [
        pair(sha1(1, 2, 3), sha256([1, 2, 3, 4])),
        pair(sha1(1, 2, 4), sha256([1, 2, 3, 4])),
        pair(sha1(1, 2, 3), sha256([1, 2, 3, 5])),
    ];
    assert_eq!(
        run("fingerprint", &pairs),
        json!({"records":hexes(&pairs),"equal":identity(3)})
    );
}

fn requested(g: i32, p: u8, a: u8) -> Rec {
    vec![("r", i(1)), ("g", i(g)), ("p", d(&[p])), ("a", d(&[a]))]
}

#[test]
fn handshake_and_chat_phase_equality_follows_the_stored_payload() {
    let handshakes = [
        vec![("r", i(0))],
        requested(3, 1, 2),
        requested(3, 1, 9),
        requested(2, 1, 2),
    ];
    assert_eq!(
        run("handshake", &handshakes),
        json!({"records":hexes(&handshakes),"equal":identity(4)})
    );
    let phase =
        |value: Rec| -> Rec { vec![("r", i(1)), ("s", o("SecretChatHandshakeState", value))] };
    let phases = [
        vec![("r", i(0))],
        phase(vec![("r", i(0))]),
        phase(requested(3, 1, 2)),
        vec![("r", i(2))],
    ];
    assert_eq!(
        run("embedded", &phases),
        json!({"records":hexes(&phases),"equal":identity(4)})
    );
}

fn config(p: u8) -> Rec {
    vec![("g", i(3)), ("p", d(&[p])), ("v", i(1))]
}
fn rekey(id: i64, data: Rec) -> Rec {
    vec![("i", l(id)), ("d", o("SecretChatRekeySessionData", data))]
}

#[test]
fn rekey_sessions_ignore_the_config_but_not_the_secret_or_accepted_key() {
    let requested = |a: u8, p: u8| {
        rekey(
            1,
            vec![
                ("r", i(1)),
                ("a", d(&[a])),
                ("c", o("SecretChatEncryptionConfig", config(p))),
            ],
        )
    };
    let accepted =
        |key: u8, print: i64| rekey(1, vec![("r", i(3)), ("k", d(&[key])), ("f", l(print))]);
    let records = [
        requested(1, 1),
        requested(1, 2),
        requested(2, 1),
        accepted(1, 2),
        accepted(1, 3),
        accepted(2, 2),
        rekey(1, vec![("r", i(0))]),
        rekey(2, vec![("r", i(0))]),
        rekey(1, vec![("r", i(2))]),
    ];
    let equal: Vec<Vec<bool>> = (0..9)
        .map(|a| (0..9).map(|b| a == b || (a < 2 && b < 2)).collect())
        .collect();
    assert_eq!(
        run("rekey", &records),
        json!({"records":hexes(&records),"equal":equal})
    );
}

fn secret_key(print: i64, key: u8, from: Option<i32>, uses: i32) -> Rec {
    let validity = match from {
        Some(from) => vec![("r", i(1)), ("l", i(from))],
        None => vec![("r", i(0))],
    };
    vec![
        ("f", l(print)),
        ("k", d(&[key])),
        ("v", o("SecretChatKeyValidity", validity)),
        ("u", i(uses)),
    ]
}

#[test]
fn chat_keys_compare_fingerprint_validity_and_uses_but_never_the_key_bytes() {
    let records = [
        secret_key(1, 1, None, 0),
        secret_key(1, 2, None, 0),
        secret_key(2, 1, None, 0),
        secret_key(1, 1, Some(0), 0),
        secret_key(1, 1, Some(5), 0),
        secret_key(1, 1, None, 1),
    ];
    let equal: Vec<Vec<bool>> = (0..6)
        .map(|a| (0..6).map(|b| a == b || (a < 2 && b < 2)).collect())
        .collect();
    assert_eq!(
        run("secretKey", &records),
        json!({"records":hexes(&records),"equal":equal})
    );
}

#[test]
fn chat_state_equality_ignores_the_key_fingerprint() {
    let state = |role: i32, phase: i32, keys: usize, fingerprint: V, timer: V| -> Rec {
        let keys = (0..keys)
            .map(|n| ("SecretChatKey", secret_key(n as i64, 1, None, 0)))
            .collect();
        vec![
            ("r", i(role)),
            ("s", o("SecretChatEmbeddedState", vec![("r", i(phase))])),
            ("k", o("SecretChatKeychain", vec![("k", V::Objects(keys))])),
            ("f", fingerprint),
            ("a", timer),
        ]
    };
    let fingerprint = o(
        "SecretChatKeyFingerprint",
        vec![
            ("1", o("SecretChatKeySha1Fingerprint", sha1(1, 2, 3))),
            (
                "2",
                o("SecretChatKeySha256Fingerprint", sha256([1, 2, 3, 4])),
            ),
        ],
    );
    let records = [
        state(0, 2, 1, V::Nil, V::Nil),
        state(0, 2, 1, fingerprint, V::Nil),
        state(1, 2, 1, V::Nil, V::Nil),
        state(0, 0, 1, V::Nil, V::Nil),
        state(0, 2, 0, V::Nil, V::Nil),
        state(0, 2, 1, V::Nil, i(0)),
    ];
    let equal: Vec<Vec<bool>> = (0..6)
        .map(|a| (0..6).map(|b| a == b || (a < 2 && b < 2)).collect())
        .collect();
    assert_eq!(
        run("state", &records),
        json!({"records":hexes(&records),"equal":equal,"sameChatState":equal})
    );
}

fn peer(id: i64, regular: i64, hash: i64, date: i32, role: i32, state: i32, timer: V) -> Rec {
    vec![
        ("i", l(id)),
        ("r", l(regular)),
        ("h", l(hash)),
        ("d", i(date)),
        ("o", i(role)),
        ("s", i(state)),
        ("at", timer),
    ]
}

#[test]
fn secret_chat_peers_compare_every_stored_field_and_point_at_the_regular_peer() {
    let records = [
        peer(7, 77, 4007, 1, 0, 2, V::Nil),
        peer(8, 77, 4007, 1, 0, 2, V::Nil),
        peer(7, 78, 4007, 1, 0, 2, V::Nil),
        peer(7, 77, 4008, 1, 0, 2, V::Nil),
        peer(7, 77, 4007, 2, 0, 2, V::Nil),
        peer(7, 77, 4007, 1, 1, 2, V::Nil),
        peer(7, 77, 4007, 1, 0, 0, V::Nil),
        peer(7, 77, 4007, 1, 0, 2, i(5)),
    ];
    let peers: Vec<_> = records
        .iter()
        .zip([77, 77, 78, 77, 77, 77, 77, 77])
        .map(|(record, regular)| {
            json!([hex(record), regular, regular, true, true, true, true, true])
        })
        .collect();
    assert_eq!(
        run("peer", &records),
        json!({"peers":peers,"equal":identity(8),"equalsUser":false,
            "handshake":hex(&peer(7, 77, 4007, 1, 0, 1, V::Nil)),
            "timed":hex(&peer(7, 77, 4007, 1, 0, 2, i(30))),
            "untimed":hex(&records[0])})
    );
}

fn settings(flags: i32) -> V {
    o(
        "PeerStatusSettings",
        vec![
            ("flags", i(flags)),
            ("requestChatTitle", V::Nil),
            ("requestChatDate", V::Nil),
            ("requestChatIsChannel", V::Nil),
            ("managingBot", V::Nil),
            ("paidMessageStars", V::Nil),
            ("registrationDate", V::Nil),
            ("phoneCountry", V::Nil),
            ("nameChangeDate", V::Nil),
            ("photoChangeDate", V::Nil),
        ],
    )
}

#[test]
fn cached_secret_chat_data_upgrades_the_legacy_report_bar_flags() {
    let records = [
        vec![("pss", settings(6))],
        vec![("pcs", i(6))],
        vec![("pss", V::Nil)],
        vec![],
    ];
    let current = hex(&vec![("pss", settings(6))]);
    let empty = hex(&vec![("pss", V::Nil)]);
    let same = |a: usize, b: usize| (a < 2) == (b < 2);
    let equal: Vec<Vec<bool>> = (0..4)
        .map(|a| (0..4).map(|b| same(a, b)).collect())
        .collect();
    assert_eq!(
        run("cached", &records),
        json!({"records":[current.clone(), current, empty.clone(), empty],"equal":equal,"equalsOther":false,
            "references":[[0,0,0],[0,0,0],[0,0,0],[0,0,0]],"updated":hex(&vec![("pss", settings(8))])})
    );
}

#[test]
fn secret_chat_acceptance_setting_defaults_to_on_for_missing_or_foreign_values() {
    let stored = |fields: Rec| wire::root("SecretChatSettings", fields);
    let flag = |value: i32| stored(vec![("acceptOnThisDevice", i(value))]);
    let outputs = raw(
        "settings",
        &[
            flag(0),
            flag(1),
            flag(5),
            stored(vec![]),
            stored(vec![("acceptOnThisDevice", s("no"))]),
        ],
    );
    assert_eq!(
        outputs,
        json!({"stored":[
                [false, flag(0)],
                [true, flag(1)],
                [true, flag(1)],
                [true, flag(1)],
                [true, flag(1)]],
            "default":flag(1)})
    );
}

fn base64(data: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::new();
    for chunk in data.chunks(3) {
        let mut block = [0u8; 3];
        block[..chunk.len()].copy_from_slice(chunk);
        let value = u32::from_be_bytes([0, block[0], block[1], block[2]]);
        for n in 0..4 {
            if n <= chunk.len() {
                out.push(TABLE[(value >> (18 - 6 * n)) as usize & 63] as char);
            } else {
                out.push('=');
            }
        }
    }
    out
}

#[test]
fn standalone_operations_keep_their_contents_as_json_inside_the_record() {
    let attribute = vec![("t", i(60)), ("c", V::Nil)];
    let contact: Rec = vec![
        ("n.f", s("Ann")),
        ("n.l", s("Lee")),
        ("pn", s("+1")),
        ("vc", V::Nil),
    ];
    let root = |kind: &'static str, record: Rec| bytes(&vec![("_", o(kind, record))]);
    let file = outgoing(remote(), ("s64", l(5)));
    let file_json = r#"{"r":{"v":0,"i":9007199254740993,"a":-5},"s64":5,"k":"AQI=","i":"Aw=="}"#;
    let operation = |contents: String| -> Rec {
        vec![
            (
                "c",
                o(
                    "SecretChatOutgoingOperationContents",
                    vec![("r", i(15)), ("l", i(101)), ("c", d(contents.as_bytes()))],
                ),
            ),
            ("m", i(1)),
            ("d", i(0)),
        ]
    };
    let full = format!(
        r#"{{"i":-9,"t":"hi","a":["{}"],"m":"{}","f":{}}}"#,
        base64(&root(
            "AutoremoveTimeoutMessageAttribute",
            attribute.clone()
        )),
        base64(&root("TelegramMediaContact", contact.clone())),
        file_json
    );
    let bare = r#"{"i":1,"t":"","a":["AAAA"]}"#.to_string();
    assert_eq!(
        run("operation", &[operation(full), operation(bare)]),
        json!([
            [
                101,
                true,
                false,
                [
                    [-9, "hi", [hex(&attribute)], hex(&contact), hex(&file)],
                    [-9, "hi", [hex(&attribute)], hex(&contact), hex(&file)]
                ]
            ],
            [
                101,
                true,
                false,
                [[1, "", [], null, null], [1, "", [], null, null]]
            ]
        ])
    );
}
