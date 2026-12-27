use crate::common::batch;
use serde_json::{json, Value};

const SENT_CODE: u32 = 0x5647_7d23;
const CODE: u32 = 0xbafd_de9f;
const CONTENTS: u32 = 0x0e38_da58;
const TERMS: u32 = 0x310d_d4ce;
const ENTITY: u32 = 0x7d52_0d1e;
const STATE: u32 = 0xd8a3_b17c;
const INVALIDATED_CHANNEL: u32 = 0x365b_9811;

#[derive(Clone)]
enum Field {
    Int(i32),
    Long(i64),
    Text(&'static str),
    Null,
    Object(u32, Vec<u8>),
    Objects(u32, Vec<Vec<u8>>),
}

use Field::{Int, Long, Null, Object, Objects, Text};
type Entry = (&'static str, Field);
type Case = (&'static str, Value, Value);

fn length_prefixed(output: &mut Vec<u8>, bytes: &[u8]) {
    output.extend(i32::try_from(bytes.len()).unwrap().to_le_bytes());
    output.extend_from_slice(bytes);
}

fn postbox(fields: &[Entry]) -> Vec<u8> {
    let mut bytes = Vec::new();
    for (key, value) in fields {
        bytes.push(u8::try_from(key.len()).unwrap());
        bytes.extend_from_slice(key.as_bytes());
        match value {
            Int(value) => {
                bytes.push(0);
                bytes.extend(value.to_le_bytes());
            }
            Long(value) => {
                bytes.push(1);
                bytes.extend(value.to_le_bytes());
            }
            Text(value) => {
                bytes.push(4);
                length_prefixed(&mut bytes, value.as_bytes());
            }
            Object(hash, value) => {
                bytes.push(5);
                bytes.extend(hash.to_le_bytes());
                length_prefixed(&mut bytes, value);
            }
            Objects(hash, values) => {
                bytes.push(8);
                bytes.extend(i32::try_from(values.len()).unwrap().to_le_bytes());
                for value in values {
                    bytes.extend(hash.to_le_bytes());
                    length_prefixed(&mut bytes, value);
                }
            }
            Null => bytes.push(11),
        }
    }
    bytes
}

fn nested(hash: u32, fields: &[Entry]) -> Field {
    Object(hash, postbox(fields))
}

fn check(cases: Vec<Case>) {
    super::require_linked_backend();
    let inputs: Vec<_> = cases.iter().map(|(_, input, _)| input.clone()).collect();
    for ((name, _, expected), observed) in cases.into_iter().zip(batch("linked-accounts", &inputs))
    {
        assert_eq!(observed, expected, "{name}");
    }
}

fn rewrites(name: &'static str, model: &str, input: &[Entry], stored: &[Entry]) -> Case {
    (
        name,
        json!({"op": "postbox", "model": model, "bytes": postbox(input)}),
        json!(postbox(stored)),
    )
}

fn persists(name: &'static str, model: &str, fields: &[Entry]) -> Case {
    rewrites(name, model, fields, fields)
}

fn compares(
    name: &'static str,
    left: (&str, &[Entry]),
    right: (&str, &[Entry]),
    equal: bool,
) -> Case {
    (
        name,
        json!({
            "op": "equals",
            "lhs": {"model": left.0, "bytes": postbox(left.1)},
            "rhs": {"model": right.0, "bytes": postbox(right.1)}
        }),
        json!(equal),
    )
}

fn with_field(fields: &[Entry], key: &str, value: Field) -> Vec<Entry> {
    let mut changed = fields.to_vec();
    changed.iter_mut().find(|(name, _)| *name == key).unwrap().1 = value;
    changed
}

fn sent_length(tag: i32, length: i32) -> [Entry; 2] {
    [("v", Int(tag)), ("l", Int(length))]
}

fn code(tag: i32, value: &'static str) -> [Entry; 2] {
    [("t", Int(tag)), ("c", Text(value))]
}

fn phone(country: i32, number: &'static str) -> [Entry; 3] {
    [("v", Int(1)), ("cc", Int(country)), ("n", Text(number))]
}

fn confirmation() -> [Entry; 9] {
    [
        ("v", Int(2)),
        ("num", Text("+12025550101")),
        ("t", nested(SENT_CODE, &sent_length(1, 6))),
        ("h", Text("fixture-hash")),
        ("tm", Int(30)),
        ("nt", Int(1)),
        ("syncContacts", Int(1)),
        (
            "previousCodeEntry",
            nested(CONTENTS, &phone(1, "2025550101")),
        ),
        ("usePrevious", Int(1)),
    ]
}

fn password(
    hint: &'static str,
    number: Field,
    credential: Field,
    reset: i32,
    sync: i32,
) -> [Entry; 6] {
    [
        ("v", Int(3)),
        ("h", Text(hint)),
        ("n", number),
        ("modernCode", credential),
        ("suggestReset", Int(reset)),
        ("syncContacts", Int(sync)),
    ]
}

fn recovery(
    hint: &'static str,
    number: Field,
    credential: Field,
    email: &'static str,
    sync: i32,
) -> [Entry; 6] {
    [
        ("v", Int(6)),
        ("hint", Text(hint)),
        ("number", number),
        ("modernCode", credential),
        ("emailPattern", Text(email)),
        ("syncContacts", Int(sync)),
    ]
}

fn unauthorized(testing: i32, dc: i32, contents: &[Entry]) -> [Entry; 3] {
    [
        ("isTestingEnvironment", Int(testing)),
        ("dc", Int(dc)),
        ("c", nested(CONTENTS, contents)),
    ]
}

fn authorized(
    testing: i32,
    dc: i32,
    peer: i64,
    state: Option<&[Entry]>,
    channels: &[Vec<u8>],
) -> Vec<Entry> {
    let mut fields = vec![
        ("isTestingEnvironment", Int(testing)),
        ("masterDatacenterId", Int(dc)),
        ("peerId", Long(peer)),
    ];
    if let Some(state) = state {
        fields.push(("state", nested(STATE, state)));
    }
    fields.push((
        "invalidatedChannels",
        Objects(INVALIDATED_CHANNEL, channels.to_vec()),
    ));
    fields
}

#[test]
fn sent_code_formats_preserve_tags_payloads_and_explicit_nulls() {
    let formats = vec![
        ("other session", sent_length(0, 5).to_vec()),
        ("sms", sent_length(1, 6).to_vec()),
        ("call", sent_length(2, 4).to_vec()),
        ("flash call", vec![("v", Int(3)), ("p", Text("*123"))]),
        (
            "missed call",
            vec![("v", Int(4)), ("n", Text("+1202")), ("l", Int(3))],
        ),
        (
            "email with a reset scheduled",
            vec![
                ("v", Int(5)),
                ("e", Text("a***@example.invalid")),
                ("l", Int(6)),
                ("ra", Int(60)),
                ("rp", Int(1234)),
                ("a", Int(1)),
                ("s", Int(0)),
            ],
        ),
        (
            "email without a reset scheduled",
            vec![
                ("v", Int(5)),
                ("e", Text("")),
                ("l", Int(1)),
                ("ra", Null),
                ("rp", Null),
                ("a", Int(0)),
                ("s", Int(1)),
            ],
        ),
        ("email setup", vec![("v", Int(6)), ("a", Int(1))]),
        (
            "fragment",
            vec![
                ("v", Int(7)),
                ("u", Text("https://example.invalid/code")),
                ("l", Int(5)),
            ],
        ),
        (
            "firebase timeout",
            vec![("v", Int(8)), ("pushTimeout", Int(30)), ("length", Int(7))],
        ),
        (
            "firebase without timeout",
            vec![("v", Int(8)), ("pushTimeout", Null), ("length", Int(8))],
        ),
        ("word prefix", vec![("v", Int(9)), ("w", Text("leaf"))]),
        ("word without prefix", vec![("v", Int(9)), ("w", Null)]),
        (
            "phrase prefix",
            vec![("v", Int(10)), ("ph", Text("blue lake"))],
        ),
        ("phrase without prefix", vec![("v", Int(10)), ("ph", Null)]),
    ];
    let mut cases: Vec<_> = formats
        .iter()
        .map(|(name, fields)| persists(name, "sentCode", fields))
        .collect();
    cases.push(rewrites(
        "missing format defaults to other session",
        "sentCode",
        &[],
        &sent_length(0, 0),
    ));
    check(cases);
}

#[test]
fn unauthorized_cases_and_terms_keep_their_persisted_fields() {
    let bold = [("start", Int(0)), ("end", Int(5)), ("_rawValue", Int(6))];
    let terms = [
        ("id", Text("fixture-terms")),
        ("text", Text("Terms")),
        ("entities", Objects(ENTITY, vec![postbox(&bold)])),
        ("ageConfirmation", Int(18)),
    ];
    let empty_terms = [
        ("id", Text("fixture-empty")),
        ("text", Text("")),
        ("entities", Objects(ENTITY, vec![])),
        ("ageConfirmation", Null),
    ];
    let old_confirmation = [
        ("v", Int(2)),
        ("num", Text("+12025550101")),
        ("t", nested(SENT_CODE, &sent_length(2, 4))),
        ("h", Text("old-fixture")),
        ("tm", Null),
        ("nt", Null),
        ("syncContacts", Int(0)),
        ("previousCodeEntry", Null),
        ("usePrevious", Int(0)),
    ];
    let mut current_confirmation = confirmation();
    current_confirmation[3].1 = Text("new-fixture");
    current_confirmation[4].1 = Int(45);
    current_confirmation[5].1 = Int(4);
    current_confirmation[7].1 = nested(CONTENTS, &old_confirmation);
    let email_code = nested(CODE, &code(1, "fixture-email-code"));
    check(vec![
        persists("empty", "contents", &[("v", Int(0))]),
        persists("international phone", "contents", &phone(44, "7700900123")),
        persists("first confirmation", "contents", &old_confirmation),
        persists(
            "confirmation with previous entry",
            "contents",
            &current_confirmation,
        ),
        persists(
            "password with saved email code",
            "contents",
            &password("hint", Text("+12025550101"), email_code.clone(), 1, 0),
        ),
        persists(
            "password without saved code",
            "contents",
            &password("", Null, Null, 0, 1),
        ),
        persists(
            "recovery with saved email code",
            "contents",
            &recovery(
                "recovery",
                Text("+12025550102"),
                email_code,
                "b***@example.invalid",
                0,
            ),
        ),
        persists(
            "recovery without saved code",
            "contents",
            &recovery("", Null, Null, "", 1),
        ),
        persists(
            "scheduled reset",
            "contents",
            &[
                ("v", Int(7)),
                ("protectedUntil", Int(123456)),
                ("number", Text("+12025550103")),
                ("syncContacts", Int(0)),
            ],
        ),
        persists(
            "reset without a phone",
            "contents",
            &[
                ("v", Int(7)),
                ("protectedUntil", Int(0)),
                ("number", Null),
                ("syncContacts", Int(1)),
            ],
        ),
        persists("terms with age and entities", "terms", &terms),
        persists("terms without either optional", "terms", &empty_terms),
        persists(
            "signup with terms and SIM check",
            "contents",
            &[
                ("v", Int(5)),
                ("n", Text("+12025550101")),
                ("h", Text("fixture-hash")),
                ("f", Text("Ari")),
                ("l", Text("Lee")),
                ("tos", nested(TERMS, &terms)),
                ("syncContacts", Int(0)),
                ("simCheck", Int(1)),
            ],
        ),
        persists(
            "payment",
            "contents",
            &[
                ("v", Int(8)),
                ("n", Text("+12025550104")),
                ("h", Text("fixture-hash")),
                ("storeProduct", Text("fixture.week")),
                ("premiumDays", Int(14)),
                ("supportEmailAddress", Text("support@example.invalid")),
                ("supportEmailSubject", Text("Fixture support")),
                ("syncContacts", Int(0)),
            ],
        ),
        (
            "entity Codable and Postbox forms",
            json!({"op": "entityJSON", "entity": {"start": 0, "end": 5, "_rawValue": 6}}),
            json!({"entity": {"start": 0, "end": 5, "_rawValue": 6}, "bytes": postbox(&bold)}),
        ),
    ]);
}

#[test]
fn legacy_records_fill_defaults_and_rewrite_saved_codes() {
    let legacy_confirmation = [
        ("v", Int(2)),
        ("t", nested(SENT_CODE, &sent_length(1, 6))),
        ("nt", Int(99)),
    ];
    let canonical_confirmation = [
        ("v", Int(2)),
        ("num", Text("")),
        ("t", nested(SENT_CODE, &sent_length(1, 6))),
        ("h", Text("")),
        ("tm", Null),
        ("nt", Null),
        ("syncContacts", Int(1)),
        ("previousCodeEntry", Null),
        ("usePrevious", Int(0)),
    ];
    let signup = [
        ("v", Int(5)),
        ("n", Text("")),
        ("h", Text("")),
        ("f", Text("")),
        ("l", Text("")),
        ("tos", Null),
        ("syncContacts", Int(1)),
    ];
    let apple_token = nested(CODE, &code(2, "fixture-token"));
    check(vec![
        rewrites("missing state case", "contents", &[], &[("v", Int(0))]),
        rewrites(
            "legacy phone defaults",
            "contents",
            &[("v", Int(1))],
            &phone(1, ""),
        ),
        rewrites(
            "unknown next format and missing confirmation flags",
            "contents",
            &legacy_confirmation,
            &canonical_confirmation,
        ),
        compares(
            "missing usePrevious decodes as true",
            ("contents", &legacy_confirmation),
            (
                "contents",
                &with_field(&canonical_confirmation, "usePrevious", Int(1)),
            ),
            true,
        ),
        compares(
            "stored usePrevious false differs from legacy default",
            ("contents", &legacy_confirmation),
            ("contents", &canonical_confirmation),
            false,
        ),
        rewrites(
            "legacy password code becomes a modern phone code",
            "contents",
            &[("v", Int(3)), ("c", Text("legacy"))],
            &password("", Null, nested(CODE, &code(0, "legacy")), 0, 1),
        ),
        rewrites(
            "modern password code takes precedence",
            "contents",
            &[
                ("v", Int(3)),
                ("c", Text("legacy")),
                ("modernCode", apple_token.clone()),
            ],
            &password("", Null, apple_token.clone(), 0, 1),
        ),
        rewrites(
            "legacy recovery code becomes a modern phone code",
            "contents",
            &[("v", Int(6)), ("code", Text("legacy-recovery"))],
            &recovery("", Null, nested(CODE, &code(0, "legacy-recovery")), "", 1),
        ),
        rewrites(
            "modern recovery code takes precedence",
            "contents",
            &[
                ("v", Int(6)),
                ("code", Text("legacy-recovery")),
                ("modernCode", apple_token.clone()),
            ],
            &recovery("", Null, apple_token, "", 1),
        ),
        rewrites(
            "signup defaults omit the SIM check field",
            "contents",
            &[("v", Int(5))],
            &signup,
        ),
        rewrites(
            "explicit false SIM check is omitted on rewrite",
            "contents",
            &[("v", Int(5)), ("simCheck", Int(0))],
            &signup,
        ),
        rewrites(
            "nonzero SIM check is normalized to one",
            "contents",
            &[("v", Int(5)), ("simCheck", Int(-1))],
            &[signup.as_slice(), &[("simCheck", Int(1))]].concat(),
        ),
        rewrites(
            "payment defaults",
            "contents",
            &[("v", Int(8))],
            &[
                ("v", Int(8)),
                ("n", Text("")),
                ("h", Text("")),
                ("storeProduct", Text("")),
                ("premiumDays", Int(7)),
                ("supportEmailAddress", Text("")),
                ("supportEmailSubject", Text("")),
                ("syncContacts", Int(1)),
            ],
        ),
        rewrites(
            "missing authorization code discriminator",
            "code",
            &[],
            &code(0, ""),
        ),
        persists("phone credential", "code", &code(0, "001234")),
        persists("email credential", "code", &code(1, "a1b2c3")),
        persists("Apple credential", "code", &code(2, "fixture-apple")),
        persists("Google credential", "code", &code(3, "fixture-google")),
        compares(
            "matching payloads of different credential kinds",
            ("code", &code(2, "fixture")),
            ("code", &code(3, "fixture")),
            false,
        ),
    ]);
}

#[test]
fn unauthorized_identity_includes_nested_confirmation_and_envelope_fields() {
    let current = confirmation();
    let mut cases = vec![compares(
        "identical confirmation",
        ("contents", &current),
        ("contents", &current),
        true,
    )];
    let changes = [
        ("num", Text("+12025550102")),
        ("t", nested(SENT_CODE, &sent_length(2, 6))),
        ("h", Text("different-hash")),
        ("tm", Null),
        ("nt", Int(0)),
        ("syncContacts", Int(0)),
        (
            "previousCodeEntry",
            nested(CONTENTS, &phone(44, "2025550101")),
        ),
        ("usePrevious", Int(0)),
    ];
    for (key, value) in changes {
        cases.push(compares(
            key,
            ("contents", &current),
            ("contents", &with_field(&current, key, value)),
            false,
        ));
    }

    let variants = [
        ("empty", vec![("v", Int(0))]),
        ("phone", phone(1, "2025550101").to_vec()),
        ("confirmation", current.to_vec()),
        ("password", password("hint", Null, Null, 0, 1).to_vec()),
        ("recovery", recovery("hint", Null, Null, "", 1).to_vec()),
        ("reset", vec![("v", Int(7)), ("protectedUntil", Int(60))]),
        ("signup", vec![("v", Int(5))]),
        ("payment", vec![("v", Int(8))]),
    ];
    for (index, (name, fields)) in variants.iter().enumerate() {
        for (other_index, (_, other)) in variants.iter().enumerate() {
            cases.push(compares(
                name,
                ("contents", fields),
                ("contents", other),
                index == other_index,
            ));
        }
    }
    let changes = [
        (
            "phone country",
            1,
            vec![("v", Int(1)), ("cc", Int(44)), ("n", Text("2025550101"))],
        ),
        (
            "password reset suggestion",
            3,
            password("hint", Null, Null, 1, 1).to_vec(),
        ),
        (
            "recovery email pattern",
            4,
            recovery("hint", Null, Null, "c***@example.invalid", 1).to_vec(),
        ),
        (
            "reset timestamp",
            5,
            vec![("v", Int(7)), ("protectedUntil", Int(61))],
        ),
        (
            "signup SIM check",
            6,
            vec![("v", Int(5)), ("simCheck", Int(1))],
        ),
        (
            "payment duration",
            7,
            vec![("v", Int(8)), ("premiumDays", Int(8))],
        ),
    ];
    for (name, index, changed) in changes {
        cases.push(compares(
            name,
            ("contents", &variants[index].1),
            ("contents", &changed),
            false,
        ));
    }

    let empty = [("v", Int(0))];
    let phone_entry = phone(1, "2025550101");
    let state = unauthorized(1, 4, &phone_entry);
    let legacy_state = [("c", nested(CONTENTS, &empty))];
    cases.extend([
        persists("full unauthorized envelope", "unauthorized", &state),
        rewrites(
            "legacy unauthorized envelope",
            "unauthorized",
            &legacy_state,
            &unauthorized(0, 0, &empty),
        ),
        compares(
            "identical unauthorized envelope",
            ("unauthorized", &state),
            ("unauthorized", &state),
            true,
        ),
        compares(
            "unauthorized environment",
            ("unauthorized", &state),
            ("unauthorized", &unauthorized(0, 4, &phone_entry)),
            false,
        ),
        compares(
            "unauthorized datacenter",
            ("unauthorized", &state),
            ("unauthorized", &unauthorized(1, 5, &phone_entry)),
            false,
        ),
        compares(
            "unauthorized contents",
            ("unauthorized", &state),
            ("unauthorized", &unauthorized(1, 4, &empty)),
            false,
        ),
        compares(
            "unauthorized versus authorized",
            ("unauthorized", &state),
            ("authorized", &authorized(1, 4, 1, None, &[])),
            false,
        ),
        compares(
            "authorized versus unauthorized",
            ("authorized", &authorized(1, 4, 1, None, &[])),
            ("unauthorized", &state),
            false,
        ),
    ]);
    check(cases);
}

fn counters(pts: i32, qts: i32, date: i32, seq: i32) -> [Entry; 4] {
    [
        ("pts", Int(pts)),
        ("qts", Int(qts)),
        ("date", Int(date)),
        ("seq", Int(seq)),
    ]
}

fn channel(peer_id: i64, pts: Field, marker: i64) -> Vec<u8> {
    postbox(&[("i", Long(peer_id)), ("p", pts), ("m", Long(marker))])
}

#[test]
fn authorized_updates_replace_only_the_requested_model_state() {
    let peer = 9_007_199_254_740_993;
    let initial_channels = [channel(8_589_934_693, Int(108), i64::MAX)];
    let new_channels = [
        channel(8_589_934_695, Null, i64::MIN),
        channel(8_589_934_694, Int(0), 9_007_199_254_740_995),
    ];
    let initial = authorized(1, 4, peer, None, &initial_channels);
    let first = counters(100, 200, 123456, 2);
    let second = counters(112, 201, 123490, 3);
    let first_update = postbox(&authorized(1, 4, peer, Some(&first), &initial_channels));
    let channels_replaced = postbox(&authorized(1, 4, peer, Some(&first), &new_channels));
    let second_update = postbox(&authorized(1, 4, peer, Some(&second), &new_channels));
    let channels_cleared = postbox(&authorized(1, 4, peer, Some(&second), &[]));
    check(vec![
        (
            "set counters, replace channels, reload, then clear channels",
            json!({
                "op": "authorizedTransitions", "initial": postbox(&initial),
                "actions": [
                    {"op": "changedState", "bytes": postbox(&first)},
                    {"op": "withInvalidatedChannels", "channels": new_channels},
                    {"op": "changedState", "bytes": postbox(&second)},
                    {"op": "reload"},
                    {"op": "withInvalidatedChannels", "channels": []},
                    {"op": "reload"}
                ]
            }),
            json!({
                "original": postbox(&initial),
                "snapshots": [first_update, channels_replaced, second_update, second_update, channels_cleared, channels_cleared]
            }),
        ),
        rewrites(
            "missing authorized envelope fields",
            "authorized",
            &[],
            &authorized(0, 0, 0, None, &[]),
        ),
        rewrites(
            "partially stored counters and invalidation",
            "authorized",
            &authorized(
                0,
                4,
                peer,
                Some(&[("qts", Int(7))]),
                &[postbox(&[("i", Long(8_589_934_693))])],
            ),
            &authorized(
                0,
                4,
                peer,
                Some(&counters(0, 7, 0, 0)),
                &[channel(8_589_934_693, Null, 0)],
            ),
        ),
    ]);
}

#[test]
fn authorized_equality_includes_peer_counters_and_ordered_invalidations() {
    let current = counters(3, 4, 500, 6);
    let channels = [
        channel(8_589_934_693, Int(101), 20),
        channel(8_589_934_694, Null, 21),
    ];
    let original = authorized(1, 4, 100, Some(&current), &channels);
    let variants = [
        (
            "testing environment",
            authorized(0, 4, 100, Some(&current), &channels),
        ),
        (
            "datacenter",
            authorized(1, 5, 100, Some(&current), &channels),
        ),
        (
            "account peer",
            authorized(1, 4, 101, Some(&current), &channels),
        ),
        ("missing counters", authorized(1, 4, 100, None, &channels)),
        (
            "remaining invalidations",
            authorized(1, 4, 100, Some(&current), &channels[..1]),
        ),
        (
            "invalidation order",
            authorized(
                1,
                4,
                100,
                Some(&current),
                &[channels[1].clone(), channels[0].clone()],
            ),
        ),
        (
            "invalidation peer",
            authorized(
                1,
                4,
                100,
                Some(&current),
                &[channel(8_589_934_695, Int(101), 20), channels[1].clone()],
            ),
        ),
        (
            "invalidation pts",
            authorized(
                1,
                4,
                100,
                Some(&current),
                &[channel(8_589_934_693, Null, 20), channels[1].clone()],
            ),
        ),
        (
            "invalidation marker",
            authorized(
                1,
                4,
                100,
                Some(&current),
                &[channel(8_589_934_693, Int(101), 22), channels[1].clone()],
            ),
        ),
    ];
    let mut cases = vec![compares(
        "identical authorized envelopes",
        ("authorized", &original),
        ("authorized", &original),
        true,
    )];
    for (name, variant) in variants {
        cases.push(compares(
            name,
            ("authorized", &original),
            ("authorized", &variant),
            false,
        ));
    }
    for (key, value) in [
        ("pts", Int(7)),
        ("qts", Int(8)),
        ("date", Int(501)),
        ("seq", Int(9)),
    ] {
        let variant = authorized(
            1,
            4,
            100,
            Some(&with_field(&current, key, value)),
            &channels,
        );
        cases.push(compares(
            key,
            ("authorized", &original),
            ("authorized", &variant),
            false,
        ));
    }
    check(cases);
}

#[test]
fn account_records_keep_signed_identity_and_migrate_legacy_storage() {
    let attributes = json!([{"environment": {"environment": 1}}, {"sortOrder": {"order": 7}}, {"supportUserInfo": {}}]);
    let original = json!({"id": "-9007199254740993", "temporarySessionId": "9007199254740995", "attributes": attributes});
    let legacy = json!({"id": {"rawValue": -9_007_199_254_740_993_i64}, "temporarySessionId": 9_007_199_254_740_995_i64, "attributes": attributes});
    let mut cases = vec![
        (
            "signed sort and unsigned account paths",
            json!({"op": "identity", "ids": ["-1", "9223372036854775807", "-9223372036854775808", "0", "-1"]}),
            json!({
                "ids": ["-1", "9223372036854775807", "-9223372036854775808", "0", "-1"],
                "sorted": ["-9223372036854775808", "-1", "-1", "0", "9223372036854775807"],
                "distinct": 4,
                "paths": ["account-18446744073709551615", "account-9223372036854775807", "account-9223372036854775808", "account-0", "account-18446744073709551615"]
            }),
        ),
        (
            "modern record round trip",
            json!({"op": "record", "record": original}),
            original.clone(),
        ),
        (
            "legacy integers rewrite as decimal strings",
            json!({"op": "record", "record": legacy}),
            original.clone(),
        ),
        (
            "legacy and modern records have equal identity",
            json!({"op": "recordEquals", "lhs": original, "rhs": legacy}),
            json!(true),
        ),
        (
            "legacy binary attribute rewrites to its JSON form",
            json!({"op": "record", "record": {"id": "1", "attributes": ["CXNvcnRPcmRlcgWF6qsECwAAAAVvcmRlcgAHAAAA"]}}),
            json!({"id": "1", "attributes": [{"sortOrder": {"order": 7}}]}),
        ),
        (
            "invalid optional session id is omitted and unknown environment defaults to production",
            json!({"op": "record", "record": {"id": "2", "temporarySessionId": "unknown", "attributes": [{"environment": {"environment": 999}}]}}),
            json!({"id": "2", "attributes": [{"environment": {"environment": 0}}]}),
        ),
        (
            "explicit null session id is omitted for a logged-out record",
            json!({"op": "record", "record": {"id": "3", "temporarySessionId": null, "attributes": [{"loggedOut": {}}]}}),
            json!({"id": "3", "attributes": [{"loggedOut": {}}]}),
        ),
    ];
    let changes = [
        ("record id", "id", json!("-9007199254740992")),
        (
            "temporary session id",
            "temporarySessionId",
            json!("9007199254740996"),
        ),
        (
            "ordered attributes",
            "attributes",
            json!([attributes[1], attributes[0], attributes[2]]),
        ),
        (
            "attribute count",
            "attributes",
            json!([attributes[0], attributes[1]]),
        ),
        (
            "attribute payload",
            "attributes",
            json!([attributes[0], {"sortOrder": {"order": 8}}, attributes[2]]),
        ),
    ];
    for (name, key, field) in changes {
        let mut changed = original.clone();
        changed[key] = field;
        cases.push((
            name,
            json!({"op": "recordEquals", "lhs": original, "rhs": changed}),
            json!(false),
        ));
    }
    check(cases);
}
