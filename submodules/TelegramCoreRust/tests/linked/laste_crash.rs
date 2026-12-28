use serde_json::{json, Value};

const SUITE: &str = "linked-laste_crash";
const ALBUM: &str = "messages.sendMultiMedia";
const FORWARD: &str = "messages.forwardMessages";
const EXPIRED: &str = "FILE_REFERENCE_EXPIRED";
const INVALID: &str = "FILE_REFERENCE_INVALID";

fn album_row(id: i32) -> Value {
    json!({"id":[1301, 1, id],"random":800 + id,"text":"p","group":5,
        "media":[{"kind":"photo","id":200 + id}]})
}
fn album(error: &str) -> Value {
    json!({
        "users":[1000, 1301],
        "replies":{(ALBUM):[error, error]},
        "record":[ALBUM],
        "actions":[
            {"op":"store","rows":[album_row(21), album_row(22)]},
            {"op":"waitRow","id":[1301, 1, 21],"flags":2},
            {"op":"waitRow","id":[1301, 1, 22],"flags":2}
        ]
    })
}
fn forward(error: &str) -> Value {
    json!({
        "users":[1000, 1301, 1302],
        "replies":{(FORWARD):[error, error]},
        "record":[FORWARD],
        "actions":[
            {"op":"store","rows":[{"id":[1301, 1, 90],"random":890,"text":"f",
                "attributes":[{"kind":"forward","message":[1302, 0, 7]}]}]},
            {"op":"waitRow","id":[1301, 1, 90],"flags":2},
            {"op":"rows","ids":[[1301, 1, 90]]}
        ]
    })
}
fn traps(input: Value) {
    super::require_linked_backend();
    let outcome =
        std::panic::catch_unwind(|| crate::common::batch(SUITE, std::slice::from_ref(&input)));
    if std::env::var_os("TELEGRAM_CORE_CANDIDATE").is_some() {
        assert_eq!(outcome.unwrap(), [json!({"failure":"rangeTrap"})]);
    } else {
        let panic = outcome.unwrap_err();
        let message = panic.downcast_ref::<String>().unwrap();
        assert!(
            message.contains("Fatal error: Range requires lowerBound <= upperBound"),
            "{message}"
        );
    }
}
fn completes(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(SUITE, &[input]).remove(0)
}

#[test]
fn an_album_refused_with_an_unindexed_expired_file_reference_traps() {
    traps(album(EXPIRED));
}

#[test]
fn a_single_forward_refused_with_an_unindexed_expired_file_reference_traps() {
    traps(forward(EXPIRED));
}

#[test]
fn the_same_album_and_forward_retry_once_and_fail_for_an_invalid_file_reference() {
    let album = completes(album(INVALID));
    assert_eq!(album["requests"][ALBUM].as_array().unwrap().len(), 2);

    let forward = completes(forward(INVALID));
    assert_eq!(forward["requests"][FORWARD].as_array().unwrap().len(), 2);
    let row = &forward["trace"][0][0];
    assert_eq!(row["flags"], json!(2));
    assert_eq!(row["error"], json!(INVALID));
}
