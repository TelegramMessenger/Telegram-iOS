use serde_json::{json, Value};

const MAX: i64 = i32::MAX as i64;

fn evict(story: bool, eager: Value) -> Value {
    super::require_linked_backend();
    let input = json!({
        "idle": {"privateChats": MAX, "groups": MAX, "channels": MAX, "stories": MAX},
        "eager": eager,
        "story": story,
        "peer": 77,
        "count": 150,
        "age": 10000
    });
    crate::common::batch("linked-z5t_eviction", &[input])
        .pop()
        .unwrap()
}

fn expected() -> Value {
    json!({
        "cancelled": {"indexed": 150, "stored": 150, "lines": []},
        "cleaned": {
            "indexed": 0,
            "stored": 0,
            "lines": ["peer 0:Id(rawValue: 77): cleaning 150 resources"]
        }
    })
}

#[test]
fn a_superseded_media_cleanup_stops_at_the_hundredth_resource_and_removes_nothing() {
    let eager = json!({"privateChats": 100, "groups": MAX, "channels": MAX, "stories": MAX});
    assert_eq!(evict(false, eager), expected());
}

#[test]
fn a_superseded_story_cleanup_stops_at_the_hundredth_story_and_removes_nothing() {
    let eager = json!({"privateChats": MAX, "groups": MAX, "channels": MAX, "stories": 100});
    assert_eq!(evict(true, eager), expected());
}
