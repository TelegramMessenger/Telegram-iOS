use serde_json::json;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(v: i64) -> Vec<u8> {
    v.to_le_bytes().to_vec()
}

fn tl_bytes(data: &[u8]) -> Vec<u8> {
    let mut out = if data.len() < 254 {
        vec![data.len() as u8]
    } else {
        vec![
            254,
            (data.len() & 0xff) as u8,
            ((data.len() >> 8) & 0xff) as u8,
            ((data.len() >> 16) & 0xff) as u8,
        ]
    };
    out.extend_from_slice(data);
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn text(s: &str) -> Vec<u8> {
    tl_bytes(s.as_bytes())
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    let mut out = words(&[0x1cb5c415, items.len() as u32]);
    for item in items {
        out.extend_from_slice(item);
    }
    out
}

const PRIME_HEX: &str = concat!(
    "c71caeb9c6b1c9048e6c522f70f13f73980d40238e3e21c14934d037563d930f",
    "48198a0aa7c14058229493d22530f4dbfa336f6e0ac925139543aed44cce7c37",
    "20fd51f69458705ac68cd4fe6b6b13abdc9746512969328454f18faf8c595f64",
    "2477fe96bb2a941d5bcd1d4ac8cc49880708fa9b378e3c4f3a9060bee67cf9a4",
    "a4a695811051907e162753b56b0f6b410dba74d8a84b2a14b3144e0ef1284754",
    "fd17ed950d5965b4b9dd46582db1178d169c6bc465b0d6ff9ca3928fef5b9ae4",
    "e418fc15e83ebea0f87fa9ff5eed70050ded2849f47bf959d956850ce929851f",
    "0d8115f635b105ee2e4e15d04b2454bf6f4fadf034b10403119cd8e3b92fcc5b",
);

fn prime256() -> Vec<u8> {
    (0..PRIME_HEX.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&PRIME_HEX[i..i + 2], 16).unwrap())
        .collect()
}

fn fixed_256(seed: u8) -> Vec<u8> {
    let mut out = vec![seed; 256];
    out[0] = 0x11;
    out[255] = 0x22;
    out
}

fn sha256_of_fixed_ga() -> Vec<u8> {
    vec![0u8; 32]
}

fn dh_config() -> Vec<u8> {
    [
        words(&[0x2c221edd, 3]),
        tl_bytes(&prime256()),
        words(&[1]),
        tl_bytes(&[]),
    ]
    .concat()
}

fn phone_protocol() -> Vec<u8> {
    [
        words(&[0xfc878fc8, 3, 65, 92]),
        vector(&[text("5.0.0"), text("7.0.0")]),
    ]
    .concat()
}

fn phone_connection() -> Vec<u8> {
    [
        words(&[0x9cc123c7, 0]),
        long(1),
        text("127.0.0.1"),
        text("::1"),
        words(&[1234]),
        tl_bytes(&[1u8; 16]),
    ]
    .concat()
}

fn active_phone_call(id: i64, ga: &[u8]) -> Vec<u8> {
    [
        words(&[0x30535af5, 0]),
        long(id),
        long(6001),
        words(&[100]),
        long(21),
        long(1000),
        tl_bytes(ga),
        long(-6113554788775389024),
        phone_protocol(),
        vector(&[phone_connection()]),
        words(&[150]),
    ]
    .concat()
}

fn phone_call_wrapper(call: Vec<u8>) -> Vec<u8> {
    [words(&[0xec82e140]), call, vector(&[])].concat()
}

fn updates_empty() -> Vec<u8> {
    [
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[100, 0]),
    ]
    .concat()
}

fn create_conference_reply() -> Vec<u8> {
    let call = [
        words(&[0xefb2b617, 0]),
        long(900),
        long(901),
        words(&[1, 30, 1]),
    ]
    .concat();
    let upd = [words(&[0x9d2216e0, 0]), call].concat();
    [
        words(&[0x74ae4240]),
        vector(&[upd]),
        vector(&[]),
        vector(&[]),
        words(&[100, 0]),
    ]
    .concat()
}

fn export_invite_reply() -> Vec<u8> {
    [words(&[0x204bd158]), text("https://t.me/call/abc")].concat()
}

fn diff_empty() -> Vec<u8> {
    words(&[0x5d75a138, 2, 0])
}

#[test]
fn call_session_manager_filters_non_video_versions_dedups_incoming_and_clears_conference_drop() {
    super::require_linked_backend();
    let ga = vec![0x52u8; 256];
    let gb = vec![0x41u8; 256];
    let shared = vec![9u8; 256];
    let peer_hash_hex = "1a1ab528466e36d92ab1d52aa56515c027612c9b1ac6b6f40007d0b9f78fd397";
    let sha: Vec<u8> = (0..peer_hash_hex.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&peer_hash_hex[i..i + 2], 16).unwrap())
        .collect();
    let _ = (sha256_of_fixed_ga(), fixed_256(0));
    let inputs = vec![json!({
        "kind": "callManagerEdges",
        "gb": gb,
        "shared": shared,
        "gAHash": sha,
        "replies": {
            "messages.getDhConfig": [dh_config(), dh_config()],
            "phone.requestCall": [phone_call_wrapper(active_phone_call(5000, &ga))],
            "phone.receivedCall": [words(&[0x997275b5])],
            "phone.acceptCall": [phone_call_wrapper(active_phone_call(5001, &ga))],
            "phone.createConferenceCall": [create_conference_reply()],
            "phone.exportGroupCallInvite": [export_invite_reply()],
            "phone.discardCall": [updates_empty()]
        }
    })];
    let expected = vec![json!({
        "firstIncoming": true,
        "secondIncoming": false,
        "requestCallCount": 1,
        "discardCallCount": 1
    })];
    assert_eq!(
        crate::common::batch("linked-z3a_calls_contacts", &inputs),
        expected
    );
}

#[test]
fn contact_sync_deduplicates_queued_operations_handles_nil_and_debug_uuid() {
    super::require_linked_backend();
    let empty_import = [
        words(&[0x77d01c3b]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let inputs = vec![
        json!({
            "kind": "contactSyncDedupAndNil",
            "replies": {
                "updates.getDifference": [diff_empty()],
                "contacts.getStatuses": [vector(&[])],
                "contacts.getContacts": [words(&[0xb74ba9d2])]
            }
        }),
        json!({
            "kind": "contactSyncDebugUuid",
            "replies": {
                "updates.getDifference": [diff_empty()],
                "contacts.getStatuses": [vector(&[])],
                "contacts.getContacts": [words(&[0xb74ba9d2])],
                "contacts.importContacts": [empty_import]
            }
        }),
    ];
    let expected = vec![
        json!({
            "statuses": 1,
            "contacts": 1,
            "imports": 0
        }),
        json!({
            "importRequests": 1,
            "storedCount": 2
        }),
    ];
    assert_eq!(
        crate::common::batch("linked-z3a_calls_contacts", &inputs),
        expected
    );
}
