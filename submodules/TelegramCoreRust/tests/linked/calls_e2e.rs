use serde_json::{json, Value};

const POLL: &str = "phone.getGroupCallChainBlocks";
const SEND: &str = "phone.sendConferenceCallBroadcast";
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

fn blob(value: &[u8]) -> Vec<u8> {
    let mut bytes = vec![value.len() as u8];
    bytes.extend_from_slice(value);
    bytes.resize((bytes.len() + 3) & !3, 0);
    bytes
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, records.len() as u32]);
    records
        .iter()
        .for_each(|record| bytes.extend_from_slice(record));
    bytes
}

fn call() -> Vec<u8> {
    [words(&[0xd8aa840f]), long(900), long(901)].concat()
}

fn updates(records: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x74ae4240]),
        vector(records),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ]
    .concat()
}

fn chain(sub: u32, blocks: &[u8], next: u32) -> Vec<u8> {
    let blocks: Vec<_> = blocks.iter().map(|block| blob(&[*block])).collect();
    updates(&[[
        words(&[0xa477288f]),
        call(),
        words(&[sub]),
        vector(&blocks),
        words(&[next]),
    ]
    .concat()])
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

fn send(block: &[u8]) -> Vec<u8> {
    [words(&[0xc6701900]), call(), blob(block)].concat()
}

fn delete(flags: u32, ids: &[i64], block: &[u8]) -> Vec<u8> {
    let ids: Vec<_> = ids.iter().map(|id| long(*id)).collect();
    [
        words(&[0x8ca60525, flags]),
        call(),
        vector(&ids),
        blob(block),
    ]
    .concat()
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

fn held(tag: &str, value: Vec<u8>) -> Value {
    json!({"hold":tag,"value":value})
}

fn release(tag: &str) -> Value {
    json!({"op":"release","tag":tag})
}

fn script(values: Value) -> Value {
    json!({"op":"script","values":values})
}

fn begin(sub0: (u32, &[u8]), sub1: (u32, &[u8])) -> Value {
    let row = |(offset, blocks): (u32, &[u8])| {
        json!([
            offset,
            blocks.iter().map(|block| [*block]).collect::<Vec<_>>()
        ])
    };
    json!({"op":"begin","chains":[row(sub0),row(sub1)]})
}

fn chain_update(sub: u32, blocks: &[u8], next: u32) -> Value {
    let blocks: Vec<_> = blocks.iter().map(|block| [*block]).collect();
    json!({"op":"update","sub":sub,"blocks":blocks,"next":next})
}

fn logged(count: usize) -> Value {
    json!({"op":"log","count":count})
}

fn requests(method: &str, count: usize) -> Value {
    json!({"op":"requests","method":method,"count":count})
}

fn settle(ms: u32) -> Value {
    json!({"op":"settle","ms":ms})
}

fn sync() -> Value {
    json!({"op":"sync"})
}

fn kick(id: i64) -> Value {
    json!({"op":"kick","id":id})
}

fn scenario(replies: Value, chains: Value, actions: Vec<Value>, methods: &[&str]) -> Value {
    json!({"users":[42,43],"replies":replies,"chains":chains,"actions":actions,"methods":methods})
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-calls_e2e", &[input]).remove(0)
}

fn init(block: u8) -> Value {
    json!(["init", 1000, [block], (0..32).collect::<Vec<u8>>()])
}

fn applied(block: u8) -> Value {
    json!(["apply", [block]])
}

fn broadcast(block: u8) -> Value {
    json!(["broadcast", [block]])
}

fn removal(ids: &[i64]) -> Value {
    json!(["remove", ids])
}

#[test]
fn without_a_join_state_blocks_are_polled_from_zero_and_pushed_updates_are_ignored() {
    let actions = vec![
        script(json!({"emoji":[1,2],"participants":[[1000,"a"],[42,"b"]],"outgoing":[[7,7]]})),
        json!({"op":"begin"}),
        requests(POLL, 3),
        release("zero"),
        logged(2),
        requests(SEND, 2),
        requests(POLL, 4),
        chain_update(0, &[30], 1),
        chain_update(1, &[31], 1),
        settle(100),
    ];
    let result = run(scenario(
        json!({(SEND):["BROADCAST_ERROR", updates(&[])]}),
        json!([[held("zero", chain(0, &[20, 21], 2))], [chain(1, &[10], 1)]]),
        actions,
        &[POLL, SEND],
    ));
    assert_eq!(result["log"], json!([init(21), broadcast(10)]));
    assert_eq!(result["hashes"], json!([null, null, [1, 2]]));
    assert_eq!(
        result["participants"],
        json!([[], [], [[1000, "a"], [42, "b"]]])
    );
    assert_eq!(result["failed"], json!([false]));
    assert_eq!(
        result["payloads"][POLL],
        json!([poll(0, 0), poll(1, 0), poll(1, 0), poll(0, 0)])
    );
    assert_eq!(
        result["payloads"][SEND],
        json!([send(&[7, 7]), send(&[7, 7])])
    );
}

#[test]
fn polled_blocks_advance_the_offset_and_a_rejected_block_marks_the_failure() {
    let actions = vec![
        script(json!({"emoji":[9],"rejectApply":[[41]]})),
        begin((2, &[20, 21]), (5, &[10])),
        requests(POLL, 3),
        logged(5),
        requests(POLL, 4),
        chain_update(0, &[43], 5),
        logged(6),
        requests(POLL, 5),
        settle(100),
        release("one"),
        logged(7),
        requests(POLL, 8),
        settle(100),
    ];
    let result = run(scenario(
        json!({}),
        json!([
            [
                chain(0, &[40, 41], 4),
                chain(0, &[42], 4),
                "CHAIN_ERROR",
                chain(1, &[99], 9)
            ],
            [held("one", chain(1, &[11], 6)), chain(1, &[], 6)]
        ]),
        actions,
        &[POLL],
    ));
    assert_eq!(
        result["log"],
        json!([
            init(21),
            broadcast(10),
            applied(40),
            applied(41),
            applied(42),
            applied(43),
            broadcast(11)
        ])
    );
    assert_eq!(result["failed"], json!([false, true]));
    assert_eq!(
        result["hashes"],
        json!([null, [9], [9], [9], [9], [9], [9], [9]])
    );
    assert_eq!(
        result["payloads"][POLL],
        json!([
            poll(0, 2),
            poll(1, 5),
            poll(0, 4),
            poll(0, 4),
            poll(0, 5),
            poll(1, 6),
            poll(0, 5),
            poll(1, 6)
        ])
    );
}

#[test]
fn pushed_blocks_apply_in_order_and_gaps_trigger_a_new_poll() {
    let actions = vec![
        begin((2, &[20]), (5, &[])),
        requests(POLL, 2),
        chain_update(0, &[40, 41], 4),
        requests(POLL, 3),
        chain_update(0, &[40], 3),
        chain_update(0, &[60], 7),
        requests(POLL, 4),
        chain_update(1, &[50], 6),
        requests(POLL, 5),
        chain_update(1, &[61], 9),
        requests(POLL, 6),
        chain_update(1, &[50], 6),
        chain_update(7, &[62], 1),
        chain_update(0, &[40, 41, 42], 5),
        requests(POLL, 7),
        settle(100),
    ];
    let result = run(scenario(json!({}), json!([[], []]), actions, &[POLL]));
    assert_eq!(
        result["log"],
        json!([
            init(20),
            applied(40),
            applied(41),
            broadcast(50),
            applied(42)
        ])
    );
    assert_eq!(
        result["payloads"][POLL],
        json!([
            poll(0, 2),
            poll(1, 5),
            poll(0, 4),
            poll(0, 4),
            poll(1, 6),
            poll(1, 6),
            poll(0, 5)
        ])
    );
    assert_eq!(result["failed"], json!([false]));
}

#[test]
fn the_state_is_created_from_the_first_accepted_key_block() {
    let actions = vec![
        script(json!({"rejectInit":[[20]],"emoji":[3],"participants":[[42,"b"]]})),
        begin((0, &[]), (0, &[10])),
        requests(POLL, 2),
        release("zero"),
        logged(1),
        requests(POLL, 3),
        release("next"),
        logged(3),
        settle(100),
    ];
    let result = run(scenario(
        json!({}),
        json!([
            [
                held("zero", chain(0, &[20], 1)),
                held("next", chain(0, &[21], 2))
            ],
            []
        ]),
        actions,
        &[POLL],
    ));
    assert_eq!(result["log"], json!([init(20), init(21), broadcast(10)]));
    assert_eq!(result["hashes"], json!([null, null, null, null, [3]]));
    assert_eq!(result["participants"], json!([[], [], [], [], [[42, "b"]]]));
    assert_eq!(
        result["payloads"][POLL],
        json!([poll(0, 0), poll(1, 0), poll(0, 1), poll(0, 2)])
    );
}

#[test]
fn members_missing_from_the_server_list_are_removed_again_after_every_success() {
    let actions = vec![
        script(json!({"ids":[42,43,1000],"removeBlock":[8]})),
        begin((1, &[20]), (0, &[])),
        requests(DELETE, 2),
        requests(MEMBERS, 3),
        settle(150),
    ];
    let result = run(scenario(
        json!({
            (GET_CALL):[group_call(), group_call(), group_call()],
            (MEMBERS):[members(&[42]), members(&[42]), members(&[42, 43])],
            (DELETE):[updates(&[]), updates(&[])]
        }),
        json!([
            [
                chain(0, &[], 2),
                held("never", chain(0, &[], 2)),
                chain(0, &[], 2),
                chain(0, &[], 2)
            ],
            []
        ]),
        actions,
        &[GET_CALL, MEMBERS, DELETE],
    ));
    assert_eq!(
        result["log"],
        json!([init(20), removal(&[43]), removal(&[43])])
    );
    assert_eq!(result["payloads"][GET_CALL], json!(vec![get_call(); 3]));
    assert_eq!(result["payloads"][MEMBERS], json!(vec![get_members(); 3]));
    assert_eq!(
        result["payloads"][DELETE],
        json!(vec![delete(1, &[43], &[8]); 2])
    );
}

#[test]
fn failed_cleanups_are_not_repeated_and_requests_while_one_runs_are_merged() {
    let actions = vec![
        script(json!({"ids":[42,43,1000],"removeBlock":null})),
        sync(),
        requests(MEMBERS, 1),
        settle(150),
        begin((1, &[20]), (0, &[])),
        sync(),
        requests(MEMBERS, 2),
        settle(150),
        sync(),
        requests(MEMBERS, 3),
        settle(150),
        sync(),
        requests(MEMBERS, 4),
        settle(150),
        script(json!({"removeBlock":[8]})),
        sync(),
        requests(DELETE, 1),
        settle(150),
        json!({"op":"sync","times":3}),
        requests(MEMBERS, 7),
        settle(150),
    ];
    let result = run(scenario(
        json!({
            (GET_CALL):[group_call(), group_call(), "GROUPCALL_INVALID", group_call(), group_call(), group_call(), group_call()],
            (MEMBERS):[members(&[42]), "GROUPCALL_FORBIDDEN", members(&[42]), members(&[42]), members(&[42]), members(&[42, 43]), members(&[42, 43])],
            (DELETE):["CHAIN_OUTDATED"]
        }),
        json!([[], []]),
        actions,
        &[POLL, GET_CALL, MEMBERS, DELETE],
    ));
    assert_eq!(
        result["log"],
        json!([init(20), removal(&[43]), removal(&[43])])
    );
    assert_eq!(result["payloads"][POLL], json!([poll(0, 1), poll(1, 0)]));
    assert_eq!(result["payloads"][GET_CALL], json!(vec![get_call(); 7]));
    assert_eq!(result["payloads"][MEMBERS], json!(vec![get_members(); 7]));
    assert_eq!(result["payloads"][DELETE], json!([delete(1, &[43], &[8])]));
}

#[test]
fn a_successful_kick_is_sent_again_while_a_failed_one_is_forgotten() {
    let actions = vec![
        kick(43),
        script(json!({"ids":[42,43],"removeBlock":[8]})),
        begin((1, &[20]), (0, &[])),
        kick(77),
        script(json!({"removeBlock":null})),
        kick(43),
        script(json!({"removeBlock":[8]})),
        kick(43),
        requests(DELETE, 1),
        settle(150),
        sync(),
        requests(MEMBERS, 1),
        settle(150),
        kick(43),
        requests(DELETE, 2),
        kick(42),
        kick(42),
        release("kick"),
        requests(DELETE, 3),
        settle(150),
        release("first"),
        requests(MEMBERS, 2),
        settle(150),
        kick(43),
        requests(DELETE, 5),
        settle(150),
    ];
    let result = run(scenario(
        json!({
            (GET_CALL):[group_call(), group_call()],
            (MEMBERS):[members(&[42, 43]), members(&[42, 43])],
            (DELETE):["CHAIN_OUTDATED", held("kick", updates(&[])), "CHAIN_OUTDATED", updates(&[]), "CHAIN_OUTDATED"]
        }),
        json!([[held("first", chain(0, &[], 1)), chain(0, &[], 1)], []]),
        actions,
        &[POLL, GET_CALL, DELETE],
    ));
    assert_eq!(
        result["log"],
        json!([
            init(20),
            removal(&[43]),
            removal(&[43]),
            removal(&[43]),
            removal(&[42, 43]),
            removal(&[43]),
            removal(&[43])
        ])
    );
    assert_eq!(
        result["payloads"][DELETE],
        json!([
            delete(2, &[43], &[8]),
            delete(2, &[43], &[8]),
            delete(2, &[42, 43], &[8]),
            delete(2, &[43], &[8]),
            delete(2, &[43], &[8])
        ])
    );
    assert_eq!(result["payloads"][GET_CALL], json!(vec![get_call(); 2]));
    assert_eq!(
        result["payloads"][POLL],
        json!([poll(0, 1), poll(1, 0), poll(0, 1)])
    );
}

#[test]
fn the_member_list_is_checked_every_ten_seconds_until_the_context_is_released() {
    let actions = vec![
        begin((1, &[20]), (0, &[])),
        requests(POLL, 2),
        json!({"op":"requests","method":GET_CALL,"count":1,"seconds":12}),
        requests(MEMBERS, 1),
        json!({"op":"drop"}),
        settle(200),
    ];
    let released = vec![
        begin((1, &[20]), (0, &[])),
        requests(POLL, 2),
        settle(200),
        json!({"op":"drop"}),
        settle(1400),
    ];
    let inputs = [
        scenario(
            json!({}),
            json!([[], []]),
            actions,
            &[POLL, GET_CALL, MEMBERS],
        ),
        scenario(
            json!({}),
            json!([[chain(0, &[], 1)], [chain(1, &[], 0)]]),
            released,
            &[POLL],
        ),
    ];
    super::require_linked_backend();
    let results = crate::common::batch("linked-calls_e2e", &inputs);
    assert_eq!(results[0]["payloads"][GET_CALL], json!([get_call()]));
    assert_eq!(results[0]["payloads"][MEMBERS], json!([get_members()]));
    assert_eq!(
        results[0]["payloads"][POLL],
        json!([poll(0, 1), poll(1, 0)])
    );
    assert_eq!(
        results[1]["payloads"][POLL],
        json!([poll(0, 1), poll(1, 0)])
    );
}
