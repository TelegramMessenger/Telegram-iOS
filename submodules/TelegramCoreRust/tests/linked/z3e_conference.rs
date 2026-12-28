use serde_json::{json, Value};

const POLL: &str = "phone.getGroupCallChainBlocks";
const DELETE: &str = "phone.deleteConferenceCallParticipants";
const GET_CALL: &str = "phone.getGroupCall";
const MEMBERS: &str = "phone.getGroupParticipants";

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, records.len() as u32]), records.concat()].concat()
}

fn call() -> Vec<u8> {
    [words(&[0xd8aa840f]), long(900), long(901)].concat()
}

fn group_call() -> Vec<u8> {
    [
        words(&[0x9e727aad, 0xefb2b617, 0]),
        long(900),
        long(901),
        words(&[1, 30, 1]),
        vector(&[]),
        words(&[0]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn members(ids: &[i64]) -> Vec<u8> {
    let records: Vec<_> = ids
        .iter()
        .map(|id| {
            [
                words(&[0x2a3dc7ac, 0, 0x59511722]),
                long(*id),
                words(&[10, *id as u32]),
            ]
            .concat()
        })
        .collect();
    [
        words(&[0xf47751b6, ids.len() as u32]),
        vector(&records),
        words(&[0]),
        vector(&[]),
        vector(&[]),
        words(&[1]),
    ]
    .concat()
}

fn poll(sub: u32, offset: u32) -> Vec<u8> {
    [words(&[0xee9f88a6]), call(), words(&[sub, offset, 10])].concat()
}

fn get_call() -> Vec<u8> {
    [words(&[0x41845db]), call(), words(&[4])].concat()
}

fn get_members() -> Vec<u8> {
    [
        words(&[0xc558d8ab]),
        call(),
        vector(&[]),
        vector(&[]),
        words(&[0, 100]),
    ]
    .concat()
}

fn step(op: &str) -> Value {
    json!({ "op": op })
}

fn requests(method: &str, count: usize) -> Value {
    json!({"op":"requests","method":method,"count":count})
}

fn state(ids: &[i64], block: Value) -> Value {
    json!({"op":"state","ids":ids,"block":block})
}

fn scenario(replies: Value, actions: Vec<Value>) -> Value {
    json!({"replies":replies,"actions":actions,"methods":[POLL,GET_CALL,MEMBERS,DELETE]})
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z3e_conference", &[input]).remove(0)
}

#[test]
fn a_member_check_requested_during_a_kick_without_a_removal_block_runs_right_after_it() {
    let result = run(scenario(
        json!({(GET_CALL):[group_call()],(MEMBERS):[members(&[42, 43])]}),
        vec![
            state(&[43], Value::Null),
            step("begin"),
            requests(POLL, 2),
            step("syncOnNextIds"),
            json!({"op":"kick","id":43}),
            requests(MEMBERS, 1),
            step("drain"),
        ],
    ));
    assert_eq!(result["log"], json!([["ids"], ["remove", [43]], ["ids"]]));
    assert_eq!(result["payloads"][GET_CALL], json!([get_call()]));
    assert_eq!(result["payloads"][MEMBERS], json!([get_members()]));
    assert_eq!(result["payloads"][DELETE], json!([]));
}

#[test]
fn a_cleanup_whose_chain_state_disappears_midway_removes_nobody() {
    let result = run(scenario(
        json!({(GET_CALL):[group_call(), group_call()],(MEMBERS):[members(&[42]), members(&[42])]}),
        vec![
            state(&[43], json!([8])),
            step("begin"),
            requests(POLL, 2),
            step("forgetOnNextIds"),
            step("sync"),
            requests(MEMBERS, 1),
            step("drain"),
            step("sync"),
            requests(MEMBERS, 2),
        ],
    ));
    assert_eq!(result["log"], json!([["ids"]]));
    assert_eq!(result["payloads"][MEMBERS], json!(vec![get_members(); 2]));
    assert_eq!(result["payloads"][DELETE], json!([]));
}

#[test]
fn starting_twice_leaves_a_member_check_timer_that_does_nothing_after_release() {
    let result = run(scenario(
        json!({}),
        vec![
            step("begin"),
            requests(POLL, 2),
            step("drain"),
            step("begin"),
            requests(POLL, 4),
            step("drain"),
            step("drop"),
            json!({"op":"settle","ms":10_600}),
        ],
    ));
    assert_eq!(
        result["payloads"][POLL],
        json!([poll(0, 1), poll(1, 0), poll(0, 1), poll(1, 0)])
    );
    assert_eq!(result["log"], json!([]));
    assert_eq!(result["payloads"][GET_CALL], json!([]));
    assert_eq!(result["payloads"][MEMBERS], json!([]));
}
