use serde_json::{json, Value};

const CASES: &[(&str, &str, u32, &str)] = &[
    (
        "stored_state",
        "Account.swift",
        431,
        "Unexpected accountState x6",
    ),
    (
        "standalone_state",
        "Account.swift",
        2029,
        "Unexpected accountState x6",
    ),
    (
        "upgrading",
        "Authorization.swift",
        1668,
        "Unexpected account state: upgrading",
    ),
    (
        "authorized",
        "Authorization.swift",
        1672,
        "Unexpected account state: authorized",
    ),
    (
        "logged_in",
        "Authorization.swift",
        1697,
        "Unexpected send code state: logged in",
    ),
    (
        "code_length",
        "Authorization.swift",
        1723,
        "Unexpected sent code length: 5 != 4",
    ),
    (
        "code_type",
        "Authorization.swift",
        1740,
        "Unexpected sent code type: flashCall(pattern: \"x6\")",
    ),
    (
        "password",
        "Authorization.swift",
        1743,
        "Unexpected account state: passwordEntry(hint: \"\", number: nil, code: nil, suggestReset: false, syncContacts: false)",
    ),
];

#[test]
fn crashes_on_unexpected_login_states() {
    super::require_linked_backend();
    let inputs: Vec<Value> = CASES.iter().map(|x| json!({"case": x.0})).collect();
    let actual = crate::common::batch("linked-x6_login_traps", &inputs);
    let actual: Vec<Value> = CASES
        .iter()
        .zip(actual)
        .map(|(x, result)| json!([x.0, result]))
        .collect();
    let expected: Vec<Value> = CASES
        .iter()
        .map(|x| {
            json!([
                x.0,
                super::expected_trap(
                    "x6_login_traps",
                    x.0,
                    json!({"trap": [format!("TelegramCore/{}", x.1), x.2, x.3]})
                )
            ])
        })
        .collect();
    assert_eq!(actual, expected);
}
