use serde_json::{json, Value};

fn run(steps: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = steps.into_iter().unzip();
    let observed = crate::common::batch("linked-acct_contacts", &[json!({"steps":inputs})]);
    let observed = observed[0].as_array().expect("step list").clone();
    for (index, (actual, wanted)) in observed.iter().zip(&expected).enumerate() {
        assert_eq!(actual, wanted, "step {index}: {}", inputs[index]);
    }
    assert_eq!(observed.len(), expected.len());
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}

fn word(value: u32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn string(value: &str) -> Vec<u8> {
    let mut result = vec![value.len() as u8];
    result.extend_from_slice(value.as_bytes());
    while result.len() % 4 != 0 {
        result.push(0);
    }
    result
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    let mut result = [word(0x1cb5c415), word(items.len() as u32)].concat();
    for item in items {
        result.extend_from_slice(item);
    }
    result
}

fn reply(method: &str, bytes: Vec<u8>) -> (Value, Value) {
    done(json!({"op":"reply","method":method,"replies":[bytes]}))
}

fn fail(method: &str) -> (Value, Value) {
    done(json!({"op":"reply","method":method,"replies":["400: FIXTURE"]}))
}

fn difference() -> (Value, Value) {
    reply(
        "updates.getDifference",
        [word(0x5d75a138), word(2), word(0)].concat(),
    )
}

fn get_difference(date: u32) -> Vec<u8> {
    [
        word(0x19c2f763),
        word(1),
        word(1),
        word(10_000),
        word(date),
        word(0),
    ]
    .concat()
}

fn user(id: i64, name: &str) -> Vec<u8> {
    [
        word(0xb1b8cc83),
        word(3),
        word(0),
        long(id),
        long(9),
        string(name),
    ]
    .concat()
}

fn statuses(items: &[Vec<u8>]) -> (Value, Value) {
    reply("contacts.getStatuses", vector(items))
}

fn status(id: i64, constructor: u32, date: u32) -> Vec<u8> {
    [word(0x16d9703b), long(id), word(constructor), word(date)].concat()
}

fn not_modified() -> (Value, Value) {
    reply("contacts.getContacts", word(0xb74ba9d2))
}

fn contacts(ids: &[i64], saved: u32) -> (Value, Value) {
    let listed: Vec<_> = ids
        .iter()
        .map(|id| [word(0x145ade0b), long(*id), word(0xbc799737)].concat())
        .collect();
    let users: Vec<_> = ids.iter().map(|id| user(*id, "Remote")).collect();
    reply(
        "contacts.getContacts",
        [
            word(0xeae87e42),
            vector(&listed),
            word(saved),
            vector(&users),
        ]
        .concat(),
    )
}

fn imported(
    pairs: &[(i64, i64)],
    popular: &[(i64, u32)],
    retry: &[i64],
    users: &[Vec<u8>],
) -> (Value, Value) {
    let pairs: Vec<_> = pairs
        .iter()
        .map(|(id, client)| [word(0xc13e3c50), long(*id), long(*client)].concat())
        .collect();
    let popular: Vec<_> = popular
        .iter()
        .map(|(client, importers)| [word(0x5ce14175), long(*client), word(*importers)].concat())
        .collect();
    let retry: Vec<_> = retry.iter().map(|client| long(*client)).collect();
    reply(
        "contacts.importContacts",
        [
            word(0x77d01c3b),
            vector(&pairs),
            vector(&popular),
            vector(&retry),
            vector(users),
        ]
        .concat(),
    )
}

fn import_request(entries: &[(&str, &str, &str)]) -> Vec<u8> {
    let items: Vec<_> = entries
        .iter()
        .enumerate()
        .map(|(index, (phone, first, last))| {
            [
                word(0x6a1dc4be),
                word(0),
                long(index as i64),
                string(phone),
                string(first),
                string(last),
            ]
            .concat()
        })
        .collect();
    [word(0x2c800be5), vector(&items)].concat()
}

fn hash_request(hash: [u8; 8]) -> Vec<u8> {
    [word(0x5dd69e12), hash.to_vec()].concat()
}

fn device(contacts: Value) -> (Value, Value) {
    done(json!({"op":"device","contacts":contacts}))
}

fn synced(count: u32) -> (Value, Value) {
    (json!({"op":"synced","count":count}), json!(count))
}

fn request_count(method: &str, count: u32) -> (Value, Value) {
    (json!({"op":"requestCount","method":method}), json!(count))
}

fn requests(method: &str, payloads: &[Vec<u8>]) -> (Value, Value) {
    (
        json!({"op":"requests","method":method,"count":payloads.len()}),
        json!(payloads),
    )
}

fn stored(imports: Value, contacts: Value, presences: Value, saved: i64) -> (Value, Value) {
    (
        json!({"op":"stored"}),
        json!({"imports":imports,"contacts":contacts,"presences":presences,"savedCount":saved,"unstored":[]}),
    )
}

#[test]
fn a_sync_waits_for_the_state_then_refreshes_presences_contacts_and_imports() {
    run(vec![
        done(json!({"op":"authorize"})),
        done(json!({
            "op":"seed",
            "users":[[41,"+1 555-0001","Ann","Lee"]],
            "contacts":[41],
            "savedCount":7
        })),
        statuses(&[status(41, 0x008c703f, 100)]),
        not_modified(),
        imported(&[(42, 0)], &[(1, 9)], &[], &[user(42, "Bob")]),
        done(json!({"op":"start"})),
        device(json!([
            ["15550003", "Cat", "K"],
            ["15550001", "Ann", "Lee"],
            ["15550002", "Bob", ""]
        ])),
        (json!({"op":"quiet"}), json!(0)),
        request_count("contacts.getStatuses", 0),
        difference(),
        done(json!({"op":"reset"})),
        synced(1),
        requests("contacts.getStatuses", &[word(0xc4a353ee)]),
        requests(
            "contacts.getContacts",
            &[hash_request([48, 0, 0, 128, 59, 0, 0, 0])],
        ),
        requests(
            "contacts.importContacts",
            &[import_request(&[
                ("15550002", "Bob", ""),
                ("15550003", "Cat", "K"),
            ])],
        ),
        stored(
            json!([
                ["15550001", "Ann", "Lee", [], 0, 41],
                ["15550002", "Bob", "", [], 0, 42],
                ["15550003", "Cat", "K", [], 9, null]
            ]),
            json!([41, 42]),
            json!([[41, 100], [42, "none"]]),
            7,
        ),
    ]);
}

#[test]
fn a_changed_address_book_imports_new_entries_first_and_holds_back_recent_failures() {
    run(vec![
        done(json!({"op":"authorize"})),
        done(json!({
            "op":"seed",
            "imports":[
                ["15550001"],
                ["15550002","Bob","",[]],
                ["15550003","Cat","",[]],
                ["15550009","Gone","",[]]
            ]
        })),
        statuses(&[]),
        contacts(&[], 0),
        fail("contacts.importContacts"),
        done(json!({"op":"start"})),
        device(json!([
            ["15550001", "Old", ""],
            ["15550002", "Bobby", ""],
            ["15550003", "Cat", ""],
            ["15550004", "Dan", ""]
        ])),
        difference(),
        done(json!({"op":"reset"})),
        synced(1),
        requests(
            "contacts.importContacts",
            &[import_request(&[
                ("15550004", "Dan", ""),
                ("15550002", "Bobby", ""),
                ("15550001", "Old", ""),
            ])],
        ),
        stored(
            json!([
                ["15550001"],
                ["15550002"],
                ["15550003", "Cat", "", [], 3, null],
                ["15550004"]
            ]),
            json!([]),
            json!([]),
            0,
        ),
        statuses(&[]),
        not_modified(),
        imported(&[], &[], &[0], &[]),
        device(json!([
            ["15550001", "Old", ""],
            ["15550002", "Bobby", ""],
            ["15550003", "Cat", "", ["card"]],
            ["15550004", "Dan", ""]
        ])),
        synced(2),
        requests(
            "contacts.importContacts",
            &[
                import_request(&[
                    ("15550004", "Dan", ""),
                    ("15550002", "Bobby", ""),
                    ("15550001", "Old", ""),
                ]),
                import_request(&[("15550003", "Cat", "")]),
            ],
        ),
        statuses(&[]),
        not_modified(),
        device(json!([
            ["15550001", "Old", ""],
            ["15550002", "Bobby", ""],
            ["15550003", "Cat", "", ["card"]],
            ["15550004", "Dan", ""]
        ])),
        synced(3),
        request_count("contacts.importContacts", 2),
        request_count("contacts.getContacts", 3),
        request_count("contacts.getStatuses", 3),
        stored(
            json!([["15550001"], ["15550002"], ["15550003"], ["15550004"]]),
            json!([]),
            json!([]),
            0,
        ),
    ]);
}

#[test]
fn a_full_contact_list_replaces_stored_ids_and_fills_an_empty_one() {
    run(vec![
        done(json!({"op":"authorize"})),
        statuses(&[status(42, 0xedb93949, 2_000_000_000)]),
        contacts(&[42, 43], 5),
        done(json!({"op":"start"})),
        device(json!([])),
        difference(),
        done(json!({"op":"reset"})),
        synced(1),
        requests(
            "contacts.getContacts",
            &[hash_request([0, 0, 0, 0, 0, 0, 0, 0])],
        ),
        stored(
            json!([]),
            json!([42, 43]),
            json!([[42, "none"], [43, "none"]]),
            5,
        ),
        statuses(&[status(42, 0xedb93949, 2_000_000_000)]),
        contacts(&[44], 1),
        device(json!([])),
        synced(2),
        (
            json!({"op":"stored"}),
            json!({"imports":[],"contacts":[44],"presences":[[44, null]],"savedCount":1,"unstored":[44]}),
        ),
        request_count("contacts.importContacts", 0),
    ]);
}

#[test]
fn failed_status_and_contact_requests_still_let_the_import_run() {
    run(vec![
        done(json!({"op":"authorize"})),
        done(json!({"op":"seed","users":[[41,"15550001","Ann","Other"]],"contacts":[41]})),
        fail("contacts.getStatuses"),
        fail("contacts.getContacts"),
        imported(&[(41, 0)], &[], &[], &[]),
        done(json!({"op":"start"})),
        device(json!([["15550001", "Ann", "Lee"]])),
        difference(),
        done(json!({"op":"reset"})),
        synced(1),
        requests(
            "contacts.importContacts",
            &[import_request(&[("15550001", "Ann", "Lee")])],
        ),
        stored(
            json!([["15550001", "Ann", "Lee", [], 0, 41]]),
            json!([41]),
            json!([[41, null]]),
            0,
        ),
    ]);
}

#[test]
fn a_finished_state_update_refreshes_presences_at_most_once_in_two_minutes() {
    run(vec![
        done(json!({"op":"authorize"})),
        done(json!({"op":"start"})),
        statuses(&[]),
        difference(),
        done(json!({"op":"reset"})),
        requests("contacts.getStatuses", &[word(0xc4a353ee)]),
        difference(),
        done(json!({"op":"reset"})),
        (
            json!({"op":"requests","method":"updates.getDifference","count":2}),
            json!([get_difference(1), get_difference(2)]),
        ),
        (json!({"op":"quiet"}), json!(0)),
        request_count("contacts.getStatuses", 1),
        request_count("contacts.getContacts", 0),
    ]);
}

#[test]
fn imports_go_out_in_batches_of_five_hundred() {
    let phones: Vec<String> = (0..501).map(|index| format!("7{index:04}")).collect();
    let entries: Vec<_> = phones.iter().map(|phone| json!([phone, "N", ""])).collect();
    let first: Vec<_> = phones[..500]
        .iter()
        .map(|phone| (phone.as_str(), "N", ""))
        .collect();
    let second = [(phones[500].as_str(), "N", "")];
    let mut records: Vec<_> = phones[..500]
        .iter()
        .map(|phone| json!([phone, "N", "", [], 0, null]))
        .collect();
    records.push(json!([phones[500]]));
    run(vec![
        done(json!({"op":"authorize"})),
        statuses(&[]),
        not_modified(),
        imported(&[], &[], &[], &[]),
        fail("contacts.importContacts"),
        done(json!({"op":"start"})),
        device(json!(entries)),
        difference(),
        done(json!({"op":"reset"})),
        synced(1),
        requests(
            "contacts.importContacts",
            &[import_request(&first), import_request(&second)],
        ),
        stored(json!(records), json!([]), json!([]), 0),
    ]);
}
