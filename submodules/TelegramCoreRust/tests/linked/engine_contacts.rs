use serde_json::{json, Value};

type Bytes = Vec<u8>;
const IMPORT: &str = "contacts.importContacts";
const ADD: &str = "contacts.addContact";
const ACCEPT: &str = "contacts.acceptContact";
const NOTE: &str = "contacts.updateContactNote";
const RESET: &str = "contacts.resetSaved";
const SEARCH: &str = "contacts.search";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn yes() -> Bytes {
    words(&[0x997275b5])
}
fn updates() -> Bytes {
    [
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ]
    .concat()
}
fn user_wire(id: i64, name: &str) -> Bytes {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ]
    .concat()
}
fn imported(ids: &[i64], users: &[Bytes]) -> Bytes {
    let rows: Vec<_> = ids
        .iter()
        .map(|id| [words(&[0xc13e3c50]), long(*id), long(1)].concat())
        .collect();
    [
        words(&[0x77d01c3b]),
        vector(&rows),
        vector(&[]),
        vector(&[]),
        vector(users),
    ]
    .concat()
}
fn input_user(id: i64) -> Bytes {
    [words(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}
fn bold_note(note: &str) -> Bytes {
    [
        words(&[0x751f3146]),
        text(note),
        vector(&if note.is_empty() {
            vec![]
        } else {
            vec![words(&[0xbd610bc9, 0, 2])]
        }),
    ]
    .concat()
}
fn import_request(phone: &str, first: &str, last: &str) -> Bytes {
    let contact = [
        words(&[0x6a1dc4be, 0]),
        long(1),
        text(phone),
        text(first),
        text(last),
    ]
    .concat();
    [words(&[0x2c800be5]), vector(&[contact])].concat()
}
fn add_request(flags: u32, id: i64, first: &str, last: &str, phone: &str, note: &str) -> Bytes {
    let mut data = [
        words(&[0xd9ba2e54, flags]),
        input_user(id),
        text(first),
        text(last),
        text(phone),
    ]
    .concat();
    if !note.is_empty() {
        data.extend(bold_note(note));
    }
    data
}

fn user(id: i64, name: &str) -> Value {
    json!(["user", [0, id], {"name": name, "hash": id + 1000}])
}

fn run(replies: Value, actions: Value, trace: Value, requests: Value) {
    super::require_linked_backend();
    let methods: Vec<_> = requests.as_object().unwrap().keys().collect();
    let input = json!({"replies": replies, "actions": actions, "methods": methods});
    assert_eq!(
        crate::common::batch("linked-engine_contacts", &[input])[0],
        json!({"trace": trace, "requests": requests})
    );
}

#[test]
fn importing_a_phone_contact_stores_the_match_and_keeps_the_note_locally() {
    run(
        json!({IMPORT: [
            imported(&[5], &[user_wire(5, "Ann")]),
            imported(&[], &[]),
            "PHONE_INVALID"
        ]}),
        json!([
            ["cache", [0, 5]],
            ["import", "Ann", "Lee", "+100", "ab"],
            ["state", [[0, 5]]],
            ["import", "Bo", "", "+200", ""],
            ["import", "Cy", "", "+300", ""],
            ["state", [[0, 5]]]
        ]),
        json!([
            null,
            [0, 5],
            [[[0, 5]], [["Ann", ["ab", [[0, 2]]]]]],
            null,
            null,
            [[[0, 5]], [["Ann", ["ab", [[0, 2]]]]]]
        ]),
        json!({IMPORT: [
            import_request("+100", "Ann", "Lee"),
            import_request("+200", "Bo", ""),
            import_request("+300", "Cy", "")
        ]}),
    );
}

#[test]
fn adding_a_known_user_sends_the_phone_only_when_the_user_has_none() {
    run(
        json!({ADD: [updates(), updates(), "CONTACT_ID_INVALID"]}),
        json!([
            user(5, "Ann"),
            ["user", [0, 6], {"name": "Bob", "hash": 1006, "phone": "600"}],
            ["cache", [0, 5]],
            ["add", [0, 5], "A", "One", "+5", "no", true],
            ["add", [0, 6], "B", "Two", "+6", "", false],
            ["add", [0, 7], "C", "Three", "+7", "", false],
            ["add", [0, 5], "D", "Four", "+8", "", false],
            ["state", [[0, 5], [0, 6]]]
        ]),
        json!([
            null,
            null,
            null,
            true,
            true,
            false,
            false,
            [[[0, 5], [0, 6]], [["Ann", ["no", [[0, 2]]]], ["Bob", null]]]
        ]),
        json!({ADD: [
            add_request(3, 5, "A", "One", "+5", "no"),
            add_request(0, 6, "B", "Two", "", ""),
            add_request(0, 5, "D", "Four", "+8", "")
        ]}),
    );
}

#[test]
fn accepting_renaming_and_noting_contacts_fail_without_a_user_or_on_rpc_errors() {
    run(
        json!({
            ACCEPT: [updates(), "CONTACT_REQ_MISSING"],
            ADD: [updates(), "CONTACT_NAME_EMPTY"],
            NOTE: [yes(), yes(), "CONTACT_MISSING"]
        }),
        json!([
            user(5, "Ann"),
            ["accept", [0, 5]],
            ["accept", [0, 5]],
            ["accept", [0, 7]],
            ["updateName", [0, 5], "New", "Name"],
            ["updateName", [0, 5], "", ""],
            ["updateName", [0, 7], "X", "Y"],
            ["updateNote", [0, 5], "hi"],
            ["state", [[0, 5]]],
            ["updateNote", [0, 5], ""],
            ["updateNote", [0, 5], "no"],
            ["updateNote", [0, 7], "no"],
            ["state", [[0, 5]]]
        ]),
        json!([
            null,
            true,
            false,
            false,
            true,
            false,
            false,
            true,
            [[], [["Ann", ["hi", [[0, 2]]]]]],
            true,
            false,
            false,
            [[], [["Ann", null]]]
        ]),
        json!({
            ACCEPT: [
                ([words(&[0xf831a20f]), input_user(5)].concat()),
                ([words(&[0xf831a20f]), input_user(5)].concat())
            ],
            ADD: [
                add_request(0, 5, "New", "Name", "", ""),
                add_request(0, 5, "", "", "", "")
            ],
            NOTE: [
                ([words(&[0x139f63fb]), input_user(5), bold_note("hi")].concat()),
                ([words(&[0x139f63fb]), input_user(5), bold_note("")].concat()),
                ([words(&[0x139f63fb]), input_user(5), bold_note("no")].concat())
            ]
        }),
    );
}

#[test]
fn local_searches_filter_by_peer_kind() {
    run(
        json!({SEARCH: ["SEARCH_QUERY_EMPTY"], RESET: [yes(), "RESET_FAILED"]}),
        json!([
            user(5, "Alice"),
            ["user", [0, 6], {"name": "Alibot", "hash": 1006, "bot": true}],
            ["channel", [2, 7], "Alpha", true],
            ["channel", [2, 8], "Alps", false],
            ["group", [1, 9], "Alto"],
            ["chatList", [[0, 5], [0, 6], [2, 7], [2, 8], [1, 9]]],
            ["contacts", [[0, 5]]],
            ["searchLocal", "al", "everywhere"],
            ["searchLocal", "al", "channels"],
            ["searchLocal", "al", "groups"],
            ["searchLocal", "al", "privateChats"],
            ["searchLocal", "al", "bots"],
            ["searchLocal", "al", "globalPosts"],
            ["searchContacts", "al"],
            ["searchRemote", "al"],
            ["resetSaved"],
            ["resetSaved"],
            ["syncEnabled", false],
            ["syncEnabled", true]
        ]),
        json!([
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            [[0, 5], [0, 6], [1, 9], [2, 7], [2, 8]],
            [[2, 7]],
            [[1, 9], [2, 8]],
            [[0, 5], [0, 6]],
            [[0, 6]],
            [],
            [[[0, 5]], []],
            [[], []],
            true,
            true,
            false,
            true
        ]),
        json!({
            SEARCH: [([words(&[0x05f58d0f, 0]), text("al"), words(&[20])].concat())],
            RESET: [words(&[0x879537f1]), words(&[0x879537f1])]
        }),
    );
}

#[test]
fn device_contact_import_records_map_numbers_and_local_identifiers_to_users() {
    let updates = json!([[[0, 5], ["a", "b", "c"]], [[0, 6], ["e"]]]);
    run(
        json!({}),
        json!([
            user(5, "Ann"),
            [
                "records",
                [
                    ["+1", ["b", "a"], 3, [0, 5]],
                    ["+2", ["c", "a"], 5, [0, 5]],
                    ["+3", ["d"], 2, null],
                    ["+4", "retry"],
                    ["+5", ["e"], 0, [0, 6]]
                ]
            ],
            [
                "importedBy",
                [
                    ["x", ["+1", "+2"]],
                    ["y", ["+3"]],
                    ["z", ["+4", "+5", "+9"]]
                ]
            ],
            ["findByLocal", "c"],
            ["findByLocal", "d"],
            ["findByLocal", "e"],
            ["findByLocal", "zz"],
            ["findLocal", [[0, 7], [0, 6], [0, 5]]],
            ["findLocal", []],
            ["localUpdates"]
        ]),
        json!([
            null,
            null,
            [
                [["x", 5], ["y", 2]],
                [[0, 5], [0, 5], null, null, [0, 6], null]
            ],
            [0, 5],
            null,
            null,
            null,
            [[[0, 5], "a"], [[0, 6], "e"]],
            [],
            updates
        ]),
        json!({}),
    );
}
