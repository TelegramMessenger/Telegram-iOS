use serde_json::{json, Value};

const DECLINE: &str = "phone.declineConferenceCallInvite";
const CALLER: i64 = 42;

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn updates() -> Vec<u8> {
    words(&[
        0x74ae4240, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 7200, 0,
    ])
}

fn decline(message: u32) -> Vec<u8> {
    words(&[0x3c479971, message])
}

fn entry(name: &str, message: i64, video: bool, others: &[i64]) -> Value {
    json!({"id":name,"peer":CALLER,"video":video,"videoPossible":true,"source":[CALLER,message],"others":others})
}

fn named(name: &str, message: u32) -> Value {
    json!({"op":"name","id":name,"peerKey":CALLER,"message":message})
}

fn conference(message: u32, flags: u32, duration: Option<u32>, others: &[i64]) -> Value {
    json!({"op":"addMessage","peer":CALLER,"message":message,"kind":"conference","call":900,
        "flags":flags,"duration":duration,"others":others})
}

fn other_message(message: u32, kind: &str) -> Value {
    json!({"op":"addMessage","peer":CALLER,"message":message,"kind":kind})
}

fn invite(messages: &[u32]) -> Value {
    let rows: Vec<_> = messages
        .iter()
        .map(|message| json!({"peer":CALLER,"message":message}))
        .collect();
    json!({"op":"invite","messages":rows})
}

fn external(message: u32, video: bool) -> Value {
    json!({"op":"invite","messages":[{"peer":CALLER,"message":message,"external":901,"video":video}]})
}

fn drop_call(name: &str) -> Value {
    json!({"op":"drop","id":name,"reason":"hangUp"})
}

fn count(value: usize) -> Value {
    json!({"op":"awaitRinging","count":value})
}

fn settle(ms: u32) -> Value {
    json!({"op":"settle","ms":ms})
}

fn drain() -> Value {
    json!({"op":"drain"})
}

fn op(name: &str) -> Value {
    json!({ "op": name })
}

fn run(replies: Value, actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    let input = json!({"users":[CALLER,43,45],"powers":[],"prime":[],"replies":replies,"maxLayer":92,
        "versions":[["5.0.0",true]],"actions":actions,"methods":[DECLINE]});
    crate::common::batch("linked-calls_invites", &[input]).remove(0)
}

#[test]
fn a_stored_conference_invitation_rings_until_the_message_says_it_is_over() {
    let actions = vec![
        named("a", 10),
        op("watchRinging"),
        conference(10, 1, None, &[45, 44, 43]),
        invite(&[10]),
        count(1),
        invite(&[10]),
        conference(10, 4, None, &[]),
        drain(),
        op("ringing"),
        invite(&[10]),
        drain(),
        op("ringing"),
    ];
    let result = run(json!({}), actions);
    let ring = json!([entry("a", 10, true, &[45, 43])]);
    assert_eq!(result["trace"], json!([ring, [], []]));
    assert_eq!(result["ringing"], json!([[], [], ring, []]));
}

#[test]
fn an_invitation_without_its_message_starts_ringing_when_the_message_arrives() {
    let actions = vec![
        named("a", 11),
        op("watchRinging"),
        invite(&[11]),
        drain(),
        op("ringing"),
        conference(11, 0, None, &[]),
        count(1),
        conference(11, 0, Some(30), &[]),
        drain(),
        op("ringing"),
        op("release_manager"),
    ];
    let result = run(json!({}), actions);
    let ring = json!([entry("a", 11, false, &[])]);
    assert_eq!(result["trace"], json!([[], ring, []]));
    assert_eq!(result["ringing"], json!([[], [], ring]));
}

#[test]
fn finished_missed_and_unrelated_messages_never_ring() {
    let actions = vec![
        op("watchRinging"),
        conference(12, 4, None, &[]),
        conference(13, 1, Some(0), &[]),
        other_message(14, "pin"),
        other_message(15, "text"),
        invite(&[12, 13, 14, 15]),
        drain(),
        op("ringing"),
    ];
    let result = run(json!({}), actions);
    assert_eq!(result["trace"], json!([[]]));
    assert_eq!(result["ringing"], json!([[], []]));
}

#[test]
fn declining_an_invitation_reports_it_and_applies_the_answer() {
    let actions = vec![
        named("a", 16),
        named("b", 17),
        conference(16, 0, None, &[]),
        conference(17, 1, None, &[]),
        op("watchRinging"),
        invite(&[16]),
        count(1),
        drop_call("a"),
        drop_call("a"),
        json!({"op":"requests","method":DECLINE,"count":1}),
        json!({"op":"awaitUpdates","count":1}),
        invite(&[17]),
        count(1),
        drop_call("b"),
        json!({"op":"requests","method":DECLINE,"count":2}),
        drain(),
        json!({"op":"decline","peer":CALLER,"message":18}),
        json!({"op":"awaitUpdates","count":2}),
        json!({"op":"decline","peer":CALLER,"message":19}),
        json!({"op":"requests","method":DECLINE,"count":4}),
        drain(),
        op("release_manager"),
    ];
    let result = run(
        json!({(DECLINE):[updates(),"CALL_GONE",updates(),"CALL_GONE"]}),
        actions,
    );
    let first = json!([entry("a", 16, false, &[])]);
    let second = json!([entry("b", 17, true, &[])]);
    assert_eq!(
        result["ringing"],
        json!([[], [], first, [], [], second, []])
    );
    assert_eq!(result["updates"], json!([updates(), updates()]));
    assert_eq!(
        result["payloads"][DECLINE],
        json!([decline(16), decline(17), decline(18), decline(19)])
    );
}

#[test]
fn a_pushed_invitation_whose_message_is_stored_disappears_without_notice() {
    let actions = vec![
        named("a", 20),
        conference(20, 0, None, &[43]),
        op("watchRinging"),
        external(20, true),
        drain(),
        op("ringing"),
        drop_call("a"),
        drain(),
    ];
    let result = run(json!({}), actions);
    assert_eq!(result["trace"], json!([[]]));
    assert_eq!(result["ringing"], json!([[], [entry("a", 20, true, &[])]]));
    assert_eq!(result["payloads"][DECLINE], json!([]));
}

#[test]
fn a_pushed_invitation_gives_up_silently_five_seconds_after_no_message_arrives() {
    let actions = vec![
        named("a", 21),
        op("watchRinging"),
        external(21, false),
        settle(1000),
        op("ringing"),
        json!({"op":"awaitNoRinging"}),
        op("ringing"),
        conference(21, 0, None, &[]),
        drain(),
        op("ringing"),
    ];
    let result = run(json!({}), actions);
    let ring = json!([entry("a", 21, false, &[])]);
    assert_eq!(result["trace"], json!([ring, [], []]));
    assert_eq!(result["ringing"], json!([[], ring]));
}
