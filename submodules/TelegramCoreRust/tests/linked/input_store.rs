use crate::common::batch;
use serde_json::{json, Value};

const PHOTO_TAGS: u32 = 1 | 1 << 8;
const PINNED: u32 = 1 << 10;
const MUSIC: u32 = 1 << 2;
const FILE: u32 = 1 << 1;
const WEB_PAGE: u32 = 1 << 3;
const VOICE: u32 = 1 << 4;

fn check(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    let results = batch("linked-input_store", &inputs);
    assert_eq!(results, expected);
}

fn user(id: i64) -> Value {
    json!([0, id])
}

fn group(id: i64) -> Value {
    json!([1, id])
}

fn channel(id: i64) -> Value {
    json!([2, id])
}

fn peer(id: Value, name: &str) -> Value {
    json!({"id":id,"name":name})
}

fn described(id: Value, name: &str) -> Value {
    json!([id, name])
}

#[test]
fn a_peer_found_by_search_is_stored_once_and_migrated_groups_resolve_to_their_channel() {
    let migrated = json!({"id":group(5),"name":"old group","migratedTo":channel(6)});
    let search = |seed: Value, found: Value| json!({"op":"searchPeer","seed":seed,"peer":found});
    check(
        vec![
            search(json!([]), peer(user(7), "new")),
            search(json!([peer(user(7), "kept")]), peer(user(7), "new")),
            search(json!([peer(channel(6), "channel")]), migrated.clone()),
            search(json!([]), migrated.clone()),
            search(
                json!([migrated, peer(channel(6), "channel")]),
                peer(group(5), "bare"),
            ),
            json!({"op":"searchPeers","seed":[peer(user(7), "kept")],
                "peers":[peer(user(7), "new"),peer(user(8), "other")]}),
        ],
        vec![
            json!({"returned":described(user(7), "new"),"stored":described(user(7), "new")}),
            json!({"returned":described(user(7), "new"),"stored":described(user(7), "kept")}),
            json!({"returned":described(channel(6), "channel"),"stored":described(group(5), "old group")}),
            json!({"returned":described(group(5), "old group"),"stored":described(group(5), "old group")}),
            json!({"returned":described(channel(6), "channel"),"stored":described(group(5), "old group")}),
            json!({"completed":true,"stored":[described(user(7), "kept"),described(user(8), "other")]}),
        ],
    );
}

#[test]
fn a_message_found_by_search_is_stored_with_its_peers_and_never_overwritten() {
    let message = |text: &str, timestamp: i32, signature: &str, name: &str| {
        json!({"id":3,"text":text,"timestamp":timestamp,"signature":signature,
            "peers":[peer(channel(9), "chat"),peer(user(7), name)]})
    };
    let stored = json!({"text":"first","timestamp":100,"unique":77,"tags":1 << 8,"incoming":true,
        "signature":"one","author":described(user(7), "kept"),
        "peers":[described(channel(9), "chat"),described(user(7), "kept")]});
    check(
        vec![json!({"op":"searchMessage","seed":[peer(user(7), "kept")],
            "messages":[message("first", 100, "one", "new"),message("second", 200, "two", "newer")]})],
        vec![json!([stored, stored])],
    );
}

#[test]
fn replacing_media_recomputes_the_tags_of_the_messages_that_reference_it() {
    let image = |id: i64| json!({"kind":"image","id":[0,id]});
    let file = |kind: &str| json!({"kind":kind,"id":[5,200]});
    let update = |fields: Value, target: i64, replacement: Value| {
        let mut message = json!({"peer":user(7),"id":1,"media":[{"kind":"image","id":[0,100]}],"tags":PHOTO_TAGS});
        for (key, value) in fields.as_object().unwrap() {
            message[key] = value.clone();
        }
        json!({"op":"updateMedia","seed":[peer(user(7), "a")],"message":message,
            "target":[0,target],"replacement":replacement})
    };
    let result = |tags: u32, media: Value, forward: Value| json!({"tags":tags,"media":media,"forward":forward});
    let replaced = json!([["file", 5, 200]]);
    check(
        vec![
            update(json!({}), 100, file("music")),
            update(json!({"tags":PHOTO_TAGS | PINNED}), 100, file("voice")),
            update(json!({"link":true,"forwarded":true}), 100, file("plain")),
            update(json!({"tags":PHOTO_TAGS}), 100, image(101)),
            update(json!({}), 100, Value::Null),
            update(json!({}), 999, file("music")),
        ],
        vec![
            result(MUSIC, replaced.clone(), Value::Null),
            result(VOICE | PINNED, replaced.clone(), Value::Null),
            result(FILE | WEB_PAGE, replaced, json!("sig")),
            result(PHOTO_TAGS, json!([["image", 0, 101]]), Value::Null),
            result(0, json!([]), Value::Null),
            result(PHOTO_TAGS, json!([["image", 0, 100]]), Value::Null),
        ],
    );
}

fn thread(count: i32, users: &[Value], max: Value, read: Value) -> Value {
    json!({"count":count,"users":users,"max":max,"read":read})
}

fn added(id: i32, sender: i64, outgoing: bool) -> Value {
    json!({"id":id,"user":user(sender),"outgoing":outgoing})
}

fn stats(peer_id: Value, messages: Value, added: Value, removed: i32, thread_id: i64) -> Value {
    json!({"op":"threadStats",
        "seed":[peer(user(7), "u"),peer(channel(6), "group"),{"id":channel(9),"name":"news","broadcast":true}],
        "peer":peer_id,"threadId":thread_id,"messages":messages,"added":added,"removed":removed})
}

#[test]
fn group_thread_statistics_count_new_replies_and_advance_read_and_top_ids() {
    let root = |attribute: Value| json!([{"peer":channel(6),"id":5,"thread":attribute}]);
    let users = [user(1), user(2)];
    let full = thread(2, &users, json!(10), json!(5));
    let empty_ids = thread(1, &users, Value::Null, Value::Null);
    check(
        vec![
            stats(
                channel(6),
                root(full.clone()),
                json!([added(12, 3, false), added(9, 4, true)]),
                0,
                5,
            ),
            stats(
                channel(6),
                root(empty_ids.clone()),
                json!([added(3, 3, true), added(4, 4, false)]),
                0,
                5,
            ),
            stats(channel(6), root(full.clone()), json!([]), 9, 5),
            stats(
                channel(6),
                root(full.clone()),
                json!([added(11, 3, true)]),
                2,
                5,
            ),
            stats(
                channel(6),
                root(full.clone()),
                json!([added(12, 3, false)]),
                0,
                i64::MAX,
            ),
        ],
        vec![
            json!([thread(3, &users, json!(12), json!(9))]),
            json!([thread(3, &users, json!(4), json!(3))]),
            json!([thread(0, &[], json!(10), json!(5))]),
            json!([thread(1, &users, json!(11), json!(11))]),
            json!([full]),
        ],
    );
}

#[test]
fn channel_post_statistics_change_only_through_the_linked_discussion_root() {
    let users = [user(1), user(2), user(3)];
    let post = thread(3, &users, json!(10), Value::Null);
    let post_message = json!({"peer":channel(9),"id":100,"thread":post});
    let linked = json!({"peer":channel(6),"id":5,"thread":thread(3, &users, json!(10), Value::Null),
        "source":{"peer":channel(9),"id":100}});
    check(
        vec![
            stats(
                channel(9),
                json!([post_message.clone()]),
                json!([added(12, 4, false)]),
                0,
                100,
            ),
            stats(
                user(7),
                json!([{"peer":user(7),"id":5,"thread":post}]),
                json!([added(12, 4, false)]),
                0,
                5,
            ),
            stats(
                channel(6),
                json!([linked.clone(), post_message.clone()]),
                json!([added(11, 4, false), added(12, 2, false)]),
                0,
                5,
            ),
            stats(
                channel(6),
                json!([linked, post_message]),
                json!([
                    added(11, 5, false),
                    added(12, 6, false),
                    added(13, 7, false),
                    added(14, 8, false)
                ]),
                0,
                5,
            ),
        ],
        vec![
            json!([post]),
            json!([post]),
            json!([
                thread(5, &users, json!(12), Value::Null),
                thread(5, &[user(4), user(2), user(1)], json!(12), Value::Null),
            ]),
            json!([
                thread(7, &users, json!(14), Value::Null),
                thread(7, &[user(6), user(7), user(8)], json!(14), Value::Null),
            ]),
        ],
    );
}
