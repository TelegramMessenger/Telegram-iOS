use crate::common::{batch, invoke};
use serde_json::{json, Value};

const UPDATE: &str = "messages.updatePinnedMessage";
const ALL: &str = "messages.unpinAllMessages";
const VECTOR: u32 = 0x1cb5c415;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn empty_updates() -> Vec<u8> {
    words(&[0x74ae4240, VECTOR, 0, VECTOR, 0, VECTOR, 0, 100, 0])
}

fn row(id: u32, thread: u32, pinned: bool) -> Value {
    json!([pinned, true, thread, "Body", 100 + id, [19]])
}

fn assert_nonempty_pin_reply(pinned: bool, action: Value, request_flags: u32) {
    super::require_linked_backend();
    let update = words(&[
        0x74ae4240, VECTOR, 1, 0xed85eab5, u32::from(pinned), 0x59511722, 41, 0, VECTOR, 1, 17,
        11, 1, VECTOR, 0, VECTOR, 0, 7200, 0,
    ]);
    let input = json!({
        "kind":"user","peer":41,"allowed":true,"initialPts":10,
        "rows":[{"id":17,"thread":5,"pinned":!pinned},{"id":18,"thread":5,"pinned":!pinned}],
        "replies":{
            (UPDATE):[update],
            "updates.getDifference":[words(&[0x5d75a138,7200,0])],
            "help.test":[words(&[0x997275b5])]
        },
        "actions":[action]
    });
    let result = invoke("linked-pins", input);
    let before = [row(17, 5, !pinned), row(18, 5, !pinned)];
    let after = [row(17, 5, pinned), row(18, 5, !pinned)];
    let request = words(&[0xd2aaf7ec, request_flags, 0xdde8a54c, 41, 0, 1041, 0, 17]);
    assert_eq!(
        result,
        json!({"trace":[[true,after]],"view":[before,after],"update":[request],"all":[]})
    );
}

#[test]
fn nonempty_pin_reply_pins_target_in_public_message_view() {
    assert_nonempty_pin_reply(
        true,
        json!({"op":"pin","id":17,"silent":true,"local":true}),
        5,
    );
}

#[test]
fn nonempty_unpin_reply_clears_target_in_public_message_view() {
    assert_nonempty_pin_reply(false, json!({"op":"clear","id":17}), 2);
}

#[test]
fn empty_updates_toggle_only_the_pin_tag_and_combined_updates_leave_the_row_intact() {
    super::require_linked_backend();
    let updates = empty_updates();
    let combined = words(&[0x725b04c3, VECTOR, 0, VECTOR, 0, VECTOR, 0, 200, 0, 0]);
    let pin = json!({"op":"pin","id":17,"silent":true,"local":true});
    let clear = json!({"op":"clear","id":17});
    let input = json!({"kind":"channel","peer":63,"allowed":true,
        "rows":[{"id":17,"thread":5,"pinned":false}],
        "replies":{(UPDATE):[updates,updates,"MESSAGE_ID_INVALID",combined,updates]},
        "actions":[pin,pin,clear,clear,clear]});
    let result = invoke("linked-pins", input);
    let requests =
        [5, 5, 2, 2, 2].map(|flags| words(&[0xd2aaf7ec, flags, 0x27bcbbfc, 63, 0, 2063, 0, 17]));
    let pinned = row(17, 5, true);
    assert_eq!(
        result,
        json!({"trace":[[true,[pinned]],[true,[pinned]],[false,[pinned]],[true,[pinned]],[true,[row(17,5,false)]]],"update":requests,"all":[]})
    );
}

#[test]
fn unpin_waits_for_the_final_page_and_clears_other_cloud_threads_but_not_scheduled_rows() {
    super::require_linked_backend();
    let more = words(&[0xb45c69d1, 19, 1, 6]);
    let done = words(&[0xb45c69d1, 20, 1, 0]);
    let action = json!({"op":"all","thread":30});
    let input = json!({"kind":"channel","peer":63,"allowed":true,
        "rows":[{"id":7,"thread":30,"pinned":true},{"id":8,"thread":31,"pinned":true},{"id":10,"thread":30,"pinned":true,"scheduled":true}],
        "replies":{(ALL):[more,"CHAT_ADMIN_REQUIRED",more,more,done]},
        "actions":[action,action]});
    let result = invoke("linked-pins", input);
    let request = words(&[0x062dd747, 1, 0x27bcbbfc, 63, 0, 2063, 0, 30]);
    assert_eq!(
        result,
        json!({"trace":[
        [false,[row(7,30,true),row(8,31,true),row(10,30,true)]],
        [true,[row(7,30,false),row(8,31,false),row(10,30,true)]]],
        "update":[],"all":vec![request;5]})
    );
}

#[test]
fn restricted_or_missing_peers_reject_both_operations_before_transport() {
    super::require_linked_backend();
    let inputs = ["user", "group", "channel", "absent"].map(|kind| {
        json!({
        "kind":kind,"peer":31,"allowed":false,"rows":[],"replies":{},
        "actions":[{"op":"pin","id":7,"silent":false,"local":false},{"op":"all"}]})
    });
    let results = batch("linked-pins", &inputs);
    assert_eq!(
        results,
        vec![json!({"trace":[[false,[]],[false,[]]],"update":[],"all":[]}); 4]
    );
}

#[test]
fn group_admins_override_default_bans_and_non_channels_keep_their_tags() {
    super::require_linked_backend();
    let cases = [
        ("user", 41, true, 4),
        ("creator", 12, false, 1),
        ("admin", 13, false, 0),
        ("group", 14, true, 5),
    ];
    let inputs = cases.map(|(kind, peer, allowed, flags)| {
        json!({
        "kind":kind,"peer":peer,"allowed":allowed,"rows":[{"id":7,"thread":4,"pinned":false}],
        "replies":{(UPDATE):[empty_updates()]},
        "actions":[{"op":"pin","id":7,"silent":flags&1!=0,"local":flags&4!=0}]})
    });
    let results = batch("linked-pins", &inputs);
    let expected = [
        words(&[0xd2aaf7ec, 4, 0xdde8a54c, 41, 0, 1041, 0, 7]),
        words(&[0xd2aaf7ec, 1, 0x35a95cb9, 12, 0, 7]),
        words(&[0xd2aaf7ec, 0, 0x35a95cb9, 13, 0, 7]),
        words(&[0xd2aaf7ec, 5, 0x35a95cb9, 14, 0, 7]),
    ];
    for (actual, payload) in results.iter().zip(expected) {
        assert_eq!(
            actual,
            &json!({"trace":[[true,[row(7,4,false)]]],"update":[payload],"all":[]})
        );
    }
}

#[test]
fn missing_cloud_target_keeps_the_scheduled_twin_and_unpin_all_omits_thread_bytes() {
    super::require_linked_backend();
    let input = json!({
        "kind":"channel","peer":63,"allowed":true,
        "rows":[{"id":42,"thread":6,"pinned":false,"scheduled":true},
                {"id":43,"thread":6,"pinned":true}],
        "replies":{(UPDATE):[empty_updates()],(ALL):[words(&[0xb45c69d1,20,1,0])]},
        "actions":[{"op":"pin","id":42,"silent":false,"local":false},{"op":"all"}]
    });
    let result = invoke("linked-pins", input);
    assert_eq!(
        result,
        json!({
            "trace":[[true,[row(42,6,false),row(43,6,true)]],[true,[row(42,6,false),row(43,6,false)]]],
            "update":[words(&[0xd2aaf7ec,0,0x27bcbbfc,63,0,2063,0,42])],
            "all":[words(&[0x062dd747,0,0x27bcbbfc,63,0,2063,0])]
        })
    );
}
