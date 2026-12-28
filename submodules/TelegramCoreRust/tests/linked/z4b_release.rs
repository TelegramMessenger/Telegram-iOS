use serde_json::{json, Value};

const VECTOR: u32 = 0x1cb5c415;
type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|p| p.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn empty_vector() -> Bytes {
    words(&[VECTOR, 0])
}

fn all_stories(state: &str, more: bool) -> Bytes {
    [
        words(&[0x6efc5e81, u32::from(more), 0]),
        text(state),
        empty_vector(),
        empty_vector(),
        empty_vector(),
        words(&[0x712e27fd, 0]),
    ]
    .concat()
}

fn album(id: u32, title: &str) -> Bytes {
    [words(&[0x9325705a, 0, id]), text(title)].concat()
}

fn create_album(title: &str) -> Bytes {
    [
        words(&[0xa36396e5, 0xdde8a54c]),
        long(41),
        long(1041),
        text(title),
        empty_vector(),
    ]
    .concat()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z4b_release", &[input]).remove(0)
}

#[test]
fn subscriptions_released_while_saving_still_keep_the_saved_state() {
    let out = run(json!({
        "op": "subscriptions",
        "replies": {"stories.getAllStories": [all_stories("s1", false)]},
        "rpc": ["stories.getAllStories"]
    }));
    assert_eq!(out["saved"], json!("s1"));
    assert_eq!(out["retained"], json!(false));
    assert_eq!(
        out["rpc"],
        json!({"stories.getAllStories": [words(&[0xeeb0d625, 0])]})
    );
}

#[test]
fn releasing_during_the_feed_commit_cancels_only_the_queued_page() {
    let rpc = "stories.getAllStories";
    for release in [false, true] {
        let out = run(json!({
            "op":"subscriptions", "release":release, "page":true,
            "replies":{(rpc):[all_stories("first", true), all_stories("next", false)]},
            "rpc":[rpc]
        }));
        let mut requests = vec![words(&[0xeeb0d625, 0])];
        if !release {
            requests.push([words(&[0xeeb0d625, 3]), text("first")].concat());
        }
        let states = if release {
            vec!["first"]
        } else {
            vec!["first", "next"]
        };
        assert_eq!(
            out,
            json!({
                "rpc":{(rpc):requests}, "retained":!release, "saved":"first",
                "states":states, "final":states.last().unwrap()
            }),
            "release={release}"
        );
    }
}

#[test]
fn released_story_list_caches_the_new_folder_without_calling_back() {
    let out = run(json!({
        "op": "folders",
        "titles": ["First", "Second"],
        "replies": {"stories.createAlbum": [album(1, "First"), album(2, "Second")]},
        "rpc": ["stories.createAlbum"]
    }));
    assert_eq!(out["released"], json!(true));
    assert_eq!(out["releasedCalls"], json!([]));
    assert_eq!(out["releasedFolders"], json!([[1, "First"]]));
    assert_eq!(out["retainedCalls"], json!([2]));
    assert_eq!(out["retainedFolders"], json!([[1, "First"], [2, "Second"]]));
    assert_eq!(
        out["rpc"],
        json!({"stories.createAlbum": [create_album("First"), create_album("Second")]})
    );
}

#[test]
fn released_bot_preview_list_never_requests_its_language() {
    let out = run(json!({
        "op": "botPreview",
        "language": "es",
        "replies": {},
        "rpc": ["bots.getPreviewInfo"]
    }));
    assert_eq!(out["released"], json!(true));
    assert_eq!(out["requests"], json!(1));
    let request = [
        words(&[0x423ab3ad, 0xf21158c6]),
        long(41),
        long(1041),
        text("es"),
    ]
    .concat();
    assert_eq!(out["rpc"], json!({"bots.getPreviewInfo": [request]}));
}

#[test]
fn reaction_accepted_before_account_release_is_finished_once_the_state_queue_frees() {
    let empty_updates = [
        words(&[0x74ae4240]),
        empty_vector(),
        empty_vector(),
        empty_vector(),
        words(&[7200, 0]),
    ]
    .concat();
    let out = run(json!({
        "op": "reaction",
        "story": 5,
        "emoji": "ok",
        "replies": {
            "stories.sendReaction": [empty_updates],
            "help.test": [words(&[0x997275b5])]
        },
        "rpc": ["stories.sendReaction"]
    }));
    let request = [
        words(&[0x7fd736b2, 0, 0xdde8a54c]),
        long(41),
        long(1041),
        words(&[5, 0x1b2286b8]),
        text("ok"),
    ]
    .concat();
    assert_eq!(out["rpc"], json!({"stories.sendReaction": [request]}));
    assert_eq!(out["pendingBefore"], json!(true));
    assert_eq!(out["pendingWhileUpdating"], json!(true));
    assert_eq!(out["pendingAfter"], json!(false));
}
