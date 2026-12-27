use serde_json::{json, Value};

const GET: &str = "account.getWebBrowserSettings";
const UPDATE: &str = "account.updateWebBrowserSettings";
const DELETE: &str = "account.deleteWebBrowserSettingsExceptions";
const TOGGLE: &str = "account.toggleWebBrowserSettingsException";
const FROZEN: &str = "FROZEN_METHOD_INVALID";
const ANSWER: &str = "answered(nextMillis: nil)";
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;
const VECTOR: u32 = 0x1cb5c415;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn text(value: &str) -> Vec<u8> {
    let mut data = if value.len() < 254 {
        vec![value.len() as u8]
    } else {
        words(&[254 | ((value.len() as u32) << 8)])
    };
    data.extend_from_slice(value.as_bytes());
    while data.len() % 4 != 0 {
        data.push(0);
    }
    data
}

fn vector(rows: &[Vec<u8>]) -> Vec<u8> {
    [words(&[VECTOR, rows.len() as u32]), rows.concat()].concat()
}

fn entry(domain: &str, url: &str, title: &str, favicon: Option<i64>) -> Vec<u8> {
    let mut data = [
        words(&[0x933ca597, u32::from(favicon.is_some())]),
        text(domain),
        text(url),
        text(title),
    ]
    .concat();
    if let Some(id) = favicon {
        data.extend(id.to_le_bytes());
    }
    data
}

fn link() -> Vec<u8> {
    entry("a.example", "https://a.example/", "Café", Some(i64::MIN))
}

fn other() -> Vec<u8> {
    entry("b.example", "", "", None)
}

fn page(flags: u32, hash: i64) -> Vec<u8> {
    [
        words(&[0x79eb8cb3, flags]),
        vector(&[link()]),
        vector(&[other()]),
        hash.to_le_bytes().to_vec(),
    ]
    .concat()
}

fn unchanged() -> Vec<u8> {
    words(&[0xc31c8f4e])
}

fn get(hash: i64) -> Vec<u8> {
    [words(&[0x56655768]), hash.to_le_bytes().to_vec()].concat()
}

fn updates(rows: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x74ae4240]),
        vector(rows),
        words(&[VECTOR, 0, VECTOR, 0, 11, 12]),
    ]
    .concat()
}

fn toggle_request(header: &[u32], url: &str) -> Vec<u8> {
    [words(&[0x60ed4229]), words(header), text(url)].concat()
}

fn settings(external: bool, hash: i64, outside: Value, inside: Value) -> Value {
    json!({"external":external,"hash":hash,"externalExceptions":outside,"inAppExceptions":inside})
}

fn populated(external: bool, hash: i64) -> Value {
    settings(
        external,
        hash,
        json!([["a.example", "https://a.example/", "Café", i64::MIN]]),
        json!([["b.example", "", "", null]]),
    )
}

fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    assert_eq!(crate::common::batch("linked-browser", &inputs), expected);
}

#[test]
fn refresh_only_forwards_requested_hash_and_keeps_last_success_after_refusal() {
    let send = json!({"op":"refresh","sendHash":true});
    let omit = json!({"op":"refresh","sendHash":false});
    let input = json!({"actions":[send,send,send,omit,send,omit],
        "replies":{(GET):[unchanged(),page(3,i64::MAX),unchanged(),page(3,i64::MAX),"TL_BAD",page(2,-9)]}});
    let old = populated(true, i64::MAX);
    let requests = [0, 0, i64::MAX, 0, i64::MAX, 0].map(get);
    check(vec![(
        input,
        json!({"trace":[[ANSWER,null],[ANSWER,old],[ANSWER,old],[ANSWER,old],["refused",old],[ANSWER,populated(false,-9)]],
        "requests":{(GET):requests}}),
    )]);
}

#[test]
fn fetch_emits_cache_first_and_suppresses_identical_frozen_and_not_modified_replies() {
    let fetch = json!({"op":"fetch","force":false});
    let force = json!({"op":"fetch","force":true});
    let input = json!({"actions":[fetch,fetch,force,fetch,force],"replies":{(GET):[page(1,-8),unchanged(),page(1,-8),FROZEN,page(0,98)]}});
    let default = settings(false, 0, json!([]), json!([]));
    let old = populated(true, -8);
    let new = populated(false, 98);
    let same = json!([[true, [old]], old]);
    let requests = [0, -8, 0, -8, 0].map(get);
    check(vec![(
        input,
        json!({"trace":[[[true,[default,old]],old],same,same,same,[[true,[old,new]],new]],"requests":{(GET):requests}}),
    )]);
}

#[test]
fn remote_choice_overrides_request_and_deletion_waits_for_an_authoritative_page() {
    let enable = json!({"op":"update","external":true});
    let delete = json!({"op":"delete"});
    let empty = [
        words(&[0x79eb8cb3, 1, VECTOR, 0, VECTOR, 0]),
        (-7i64).to_le_bytes().to_vec(),
    ]
    .concat();
    let input = json!({"actions":[{"op":"update","external":false},enable,enable,delete,delete,delete],
        "replies":{(UPDATE):[unchanged(),page(0,31),FROZEN],(DELETE):[unchanged(),FROZEN,empty]}});
    let default = settings(false, 0, json!([]), json!([]));
    let saved = json!([true, populated(false, 31)]);
    let removed = settings(true, -7, json!([]), json!([]));
    let changes = [0, 1, 1].map(|flags| words(&[0x9adf82fe, flags]));
    check(vec![(
        input,
        json!({"trace":[[true,default],saved,saved,saved,saved,[true,removed]],
        "requests":{(UPDATE):changes,(DELETE):vec![words(&[0x86a0765d]);3]}}),
    )]);
}

#[test]
fn toggle_uses_ordered_server_updates_and_ignores_unrelated_events() {
    let add_external = [words(&[0x140502d1, 1, TRUE]), link()].concat();
    let add_internal = [words(&[0x140502d1, 1, FALSE]), other()].concat();
    let remove = [words(&[0x140502d1, 2]), link()].concat();
    let input = json!({"actions":[
        {"op":"toggle","external":null,"delete":false,"url":"é"},
        {"op":"toggle","external":false,"delete":true,"url":"é"},
        {"op":"toggle","external":true,"delete":false,"url":"é"},
        {"op":"toggle","external":null,"delete":true,"url":"é"}],
        "replies":{(TOGGLE):[updates(&[words(&[0xa229dd06])]),FROZEN,
            updates(&[words(&[0xc39a2ade,3]),add_external,add_internal]),updates(&[remove])]}});
    let removed = settings(true, 0, json!([]), json!([["b.example", "", "", null]]));
    let requests = [
        toggle_request(&[0], "é"),
        toggle_request(&[3, FALSE], "é"),
        toggle_request(&[1, TRUE], "é"),
        toggle_request(&[2], "é"),
    ];
    check(vec![(
        input,
        json!({"trace":[[false,null],[false,null],[true,populated(true,0)],[true,removed]],"requests":{(TOGGLE):requests}}),
    )]);
}

#[test]
fn exception_replacement_matches_nonempty_url_or_domain_and_resets_the_refresh_hash() {
    let internal = [words(&[0x140502d1, 1, FALSE]), link()].concat();
    let unrelated = [words(&[0x140502d1, 1, TRUE]), other()].concat();
    let alias = [
        words(&[0x140502d1, 1, TRUE]),
        entry("alias.example", "https://a.example/", "Alias", None),
    ]
    .concat();
    let rename = [
        words(&[0x140502d1, 1, TRUE]),
        entry("alias.example", "", "New", Some(0)),
    ]
    .concat();
    let remove = [words(&[0x140502d1, 3, FALSE]), link()].concat();
    let refresh = json!({"op":"refresh","sendHash":true});
    let toggle = json!({"op":"toggle","external":false,"delete":false,"url":"x"});
    let input = json!({"actions":[refresh,toggle,toggle,toggle,refresh],
        "replies":{(GET):[page(0,44),unchanged()],(TOGGLE):[updates(&[internal,unrelated,alias]),updates(&[rename]),updates(&[remove])]}});
    let b = json!(["b.example", "", "", null]);
    let a = json!(["a.example", "https://a.example/", "Café", i64::MIN]);
    let alias = json!(["alias.example", "https://a.example/", "Alias", null]);
    let renamed = json!(["alias.example", "", "New", 0]);
    let first = settings(false, 0, json!([b, alias]), json!([b, a]));
    let second = settings(false, 0, json!([b, renamed]), json!([b, a]));
    let last = settings(false, 0, json!([b, renamed]), json!([b]));
    check(vec![(
        input,
        json!({"trace":[[ANSWER,populated(false,44)],[true,first],[true,second],[true,last],[ANSWER,last]],
        "requests":{(GET):[get(0),get(0)],(TOGGLE):vec![toggle_request(&[1,FALSE],"x");3]}}),
    )]);
}

#[test]
fn toggle_url_length_switches_to_long_form_at_254_utf8_bytes() {
    let cases = [0, 1, 252, 253, 254, 255, 256].into_iter().map(|len| {
        let url = "é".repeat(len / 2) + &"a".repeat(len % 2);
        let input = json!({"actions":[{"op":"toggle","external":true,"delete":true,"url":url}],"replies":{(TOGGLE):[updates(&[])]}});
        let request = toggle_request(&[3, TRUE], &url);
        (input,json!({"trace":[[false,null]],"requests":{(TOGGLE):[request]}}))
    }).collect();
    check(cases);
}
