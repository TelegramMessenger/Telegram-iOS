use serde_json::{json, Value};

const DIFFERENCE: &str = "updates.getDifference";
const STATUSES: &str = "contacts.getStatuses";
const CONTACTS: &str = "contacts.getContacts";
const IMPORT: &str = "contacts.importContacts";

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, records.len() as u32]), records.concat()].concat()
}

fn difference() -> Vec<u8> {
    words(&[0x5d75a138, 2, 0])
}

fn online_status() -> Vec<u8> {
    [
        words(&[0x16d9703b]),
        41_i64.to_le_bytes().to_vec(),
        words(&[0x008c703f, 100]),
    ]
    .concat()
}

fn not_modified() -> Vec<u8> {
    words(&[0xb74ba9d2])
}

fn nothing_imported() -> Vec<u8> {
    [
        words(&[0x77d01c3b]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn step(op: &str) -> Value {
    json!({ "op": op })
}

fn start(phone: Option<&str>) -> Value {
    json!({"op":"start","phone":phone})
}

fn requests(method: &str, count: usize) -> Value {
    json!({"op":"requests","method":method,"count":count})
}

fn leave(tag: &str) -> Value {
    json!({"op":"leave","tag":tag})
}

fn scenario(replies: Value, actions: Vec<Value>) -> Value {
    json!({"replies":replies,"actions":actions,"methods":[STATUSES,CONTACTS,IMPORT]})
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-z3e_contacts", inputs)
}

fn result(statuses: u32, contacts: u32, imports: u32, stored: Value, presence: Value) -> Value {
    json!({
        "requests":{(STATUSES):statuses,(CONTACTS):contacts,(IMPORT):imports},
        "updates":0,
        "stored":{"imports":stored,"presence":presence}
    })
}

#[test]
fn a_finished_state_update_refreshes_presences_only_while_the_manager_lives() {
    let script = |release: bool| {
        let mut actions = vec![start(None), step("settle")];
        if release {
            actions.push(step("release"));
        }
        actions.extend([step("reset"), requests(DIFFERENCE, 1), step("drain")]);
        if !release {
            actions.push(requests(STATUSES, 1));
        }
        actions.push(step("settle"));
        scenario(
            json!({(DIFFERENCE):[difference()],(STATUSES):[vector(&[])]}),
            actions,
        )
    };
    let observed = run(&[script(false), script(true)]);
    assert_eq!(observed[0], result(1, 0, 0, json!([]), json!(null)));
    assert_eq!(observed[1], result(0, 0, 0, json!([]), json!(null)));
}

#[test]
fn a_manager_released_during_the_presence_refresh_never_starts_the_contact_sync() {
    let observed = run(&[scenario(
        json!({(DIFFERENCE):[difference()],(STATUSES):[{"hold":"presences","value":vector(&[online_status()])}]}),
        vec![
            start(Some("+15550001")),
            step("reset"),
            requests(STATUSES, 1),
            step("release"),
            step("drain"),
            leave("presences"),
            step("presence"),
            step("drain"),
            step("settle"),
        ],
    )]);
    assert_eq!(observed[0], result(1, 0, 0, json!([]), json!(100)));
}

#[test]
fn a_manager_released_during_the_contact_sync_still_imports_but_reports_nothing() {
    let observed = run(&[scenario(
        json!({
            (DIFFERENCE):[difference()],
            (STATUSES):[vector(&[])],
            (CONTACTS):[{"hold":"contacts","value":not_modified()}],
            (IMPORT):[nothing_imported()]
        }),
        vec![
            start(Some("+15550001")),
            step("reset"),
            requests(CONTACTS, 1),
            step("release"),
            step("drain"),
            leave("contacts"),
            step("imports"),
            step("drain"),
            step("settle"),
        ],
    )]);
    assert_eq!(
        observed[0],
        result(1, 1, 1, json!([["+15550001", "Bob"]]), json!(null))
    );
}
