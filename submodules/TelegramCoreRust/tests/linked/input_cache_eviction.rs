use serde_json::{json, Value};

const DAY: i64 = 86400;
const NEVER: i64 = 2147483647;
const OLD: i64 = 400 * DAY;

fn peer(namespace: i64, id: i64) -> i64 {
    (namespace << 32) | id
}
fn batch(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let results = crate::common::batch("linked-input_cache_eviction", &inputs);
    assert_eq!(results.len(), inputs.len());
    results
}
fn resource(name: &str, peer: i64, age: i64) -> Value {
    json!({"name":name,"peer":peer,"age":age})
}
fn story(name: &str, peer: i64, age: i64) -> Value {
    json!({"name":name,"peer":peer,"age":age,"story":true})
}

#[test]
fn stored_timeouts_and_peer_exceptions_decide_what_is_evicted() {
    let user = peer(0, 2);
    let kept_user = peer(0, 3);
    let group = peer(1, 4);
    let supergroup = peer(2, 5);
    let broadcast = peer(2, 6);
    let secret = peer(3, 7);
    let excepted = peer(2, 8);
    let unknown = peer(2, 9);
    let resources = vec![
        resource("user-old", user, OLD),
        resource("user-new", user, 0),
        resource("excepted-user", kept_user, OLD),
        resource("group-old", group, OLD),
        resource("supergroup-old", supergroup, OLD),
        resource("broadcast-old", broadcast, OLD),
        story("broadcast-story-old", broadcast, OLD),
        story("broadcast-story-new", broadcast, 0),
        resource("secret-old", secret, OLD),
        resource("channel-exception", excepted, OLD),
        resource("unseeded-channel", unknown, OLD),
        json!({"name":"no-file","peer":user}),
    ];
    let removed = [
        "broadcast-story-old",
        "channel-exception",
        "group-old",
        "secret-old",
        "supergroup-old",
        "user-old",
    ];
    let results = batch(vec![json!({
        "settings":{"privateChats":DAY,"groups":DAY,"channels":NEVER,"stories":DAY},
        "exceptions":[[kept_user, NEVER],[excepted, DAY]],
        "channels":[[supergroup, false],[broadcast, true],[excepted, true]],
        "resources":resources,
        "removed":removed,
    })]);

    assert_eq!(
        results[0],
        json!({
            "index":["broadcast-old","broadcast-story-new","excepted-user","no-file","unseeded-channel","user-new"],
            "disk":["broadcast-old","broadcast-story-new","excepted-user","unseeded-channel","user-new"],
        })
    );
}

#[test]
fn default_timeouts_keep_private_chats_and_expire_groups_channels_and_stories() {
    let user = peer(0, 2);
    let group = peer(1, 4);
    let channel = peer(2, 6);
    let resources = vec![
        resource("user-old", user, OLD),
        story("user-story-old", user, 3 * DAY),
        story("user-story-new", user, DAY),
        resource("group-20", group, 20 * DAY),
        resource("group-40", group, 40 * DAY),
        resource("channel-3", channel, 3 * DAY),
        resource("channel-10", channel, 10 * DAY),
    ];
    let removed = ["channel-10", "group-40", "user-story-old"];
    let results = batch(vec![json!({
        "channels":[[channel, true]],
        "resources":resources,
        "removed":removed,
    })]);

    let kept = json!(["channel-3", "group-20", "user-old", "user-story-new"]);
    assert_eq!(results[0], json!({"index":kept.clone(),"disk":kept}));
}

#[test]
fn categories_missing_from_stored_settings_fall_back_to_defaults() {
    let user = peer(0, 2);
    let group = peer(1, 4);
    let channel = peer(2, 6);
    let resources = vec![
        resource("user", user, OLD),
        resource("group", group, OLD),
        resource("channel", channel, OLD),
        story("story-3", group, 3 * DAY),
        story("story-1", group, DAY),
    ];
    let results = batch(vec![json!({
        "settings":{},
        "channels":[[channel, true]],
        "resources":resources,
        "removed":["story-3","group","channel"],
    })]);

    let kept = json!(["story-1", "user"]);
    assert_eq!(results[0], json!({"index":kept.clone(),"disk":kept}));
}

#[test]
fn fresh_group_media_does_not_block_expiration_of_its_old_story() {
    let group = peer(1, 4);
    let actual = batch(vec![json!({
        "settings":{"groups": 7 * DAY, "stories": DAY},
        "channels":[],
        "resources":[
            resource("fresh", group, DAY),
            story("expired", group, 2 * DAY),
            story("current", group, 0)
        ],
        "removed":["expired"]
    })]);
    let kept = json!(["current", "fresh"]);
    assert_eq!(actual, vec![json!({"index": kept, "disk": kept})]);
}
