use serde_json::{json, Value};

type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-r5_review", inputs)
}

#[test]
fn an_encrypted_pre_upload_of_the_same_file_fails_the_cloud_upload_of_image_and_document() {
    let output = run(&[
        json!({"op":"upload","media":"image","encrypt":true}),
        json!({"op":"upload","media":"file","encrypt":true}),
        json!({"op":"upload","media":"image","encrypt":false}),
        json!({"op":"upload","media":"file","encrypt":false}),
    ]);
    let refused_before_upload_media = json!({"success":false,"parts":1,"uploads":0});
    let refused_by_server = json!({"success":false,"parts":1,"uploads":1});
    assert_eq!(
        output,
        [
            refused_before_upload_media.clone(),
            refused_before_upload_media,
            refused_by_server.clone(),
            refused_by_server,
        ]
    );
}

#[test]
fn editing_a_cloud_message_with_a_secretly_pre_uploaded_document_sends_the_text_without_media() {
    let output = run(&[
        json!({"op":"edit","schedule":"inline"}),
        json!({"op":"edit","schedule":"queued"}),
    ]);
    let edit = [
        words(&[0x56a3_cbbd, 1 << 11, 0xdde8_a54c]),
        long(42),
        long(1042),
        words(&[20]),
        vec![3, b'n', b'e', b'w'],
    ]
    .concat();
    assert_eq!(
        output,
        [
            json!({
                "success": true,
                "values": ["progress 3", "done false"],
                "startedOnUploadQueue": true,
                "beforeReplay": null,
                "parts": 1,
                "uploads": 0,
                "edits": [edit],
            }),
            json!({
                "success": true,
                "values": ["progress 3", "progress 100", "done false"],
                "startedOnUploadQueue": false,
                "beforeReplay": ["progress 3"],
                "parts": 1,
                "uploads": 0,
                "edits": [edit],
            }),
        ]
    );
}

#[test]
fn autoremove_timeout_is_sent_for_a_user_in_another_namespace_but_nothing_is_cached() {
    let output = run(&[
        json!({"op":"autoremove","namespace":"secret"}),
        json!({"op":"autoremove","namespace":"user"}),
    ]);
    let request = [
        words(&[0xb80e_5fe4, 0xdde8_a54c]),
        long(9),
        long(1009),
        words(&[60]),
    ]
    .concat();
    assert_eq!(
        output,
        [
            json!({"success":true,"cached":"none","requests":[request.clone()]}),
            json!({"success":true,"cached":"user 60","requests":[request]}),
        ]
    );
}

#[test]
fn a_promoted_chat_list_entry_that_is_a_hole_is_dropped() {
    let output = run(&[json!({"op":"additional"})]);
    assert_eq!(output, [json!({"message":42,"hole":true})]);
}

#[test]
fn request_events_arriving_while_the_update_manager_is_torn_down_are_ignored() {
    let output = run(&[
        json!({"op":"pendingDeinit","late":"value"}),
        json!({"op":"pendingDeinit","late":"error"}),
    ]);
    let interrupted = json!({
        "alive": true,
        "completions": [[5, "interrupted"], [6, "interrupted"]],
        "lateEvents": 2,
        "errors": 0,
    });
    assert_eq!(output, [interrupted.clone(), interrupted]);
}

#[test]
fn a_thread_revalidation_answered_before_release_does_not_publish_after_it() {
    let output = run(&[
        json!({"op":"replyRelease","release":true}),
        json!({"op":"replyRelease","release":false}),
    ]);
    let steps = json!([true, true, true, true, true]);
    assert_eq!(
        output,
        [
            json!({"steps":steps,"released":true,"unread":[3]}),
            json!({"steps":steps,"released":false,"unread":[3, 7]}),
        ]
    );
}

#[test]
fn a_cloud_resource_without_a_file_location_revalidates_instead_of_downloading() {
    let output = run(&[
        json!({"op":"location","located":false}),
        json!({"op":"location","located":true}),
    ]);
    let file = [
        words(&[0xbe53_35be, 0, 0xf523_5d55]),
        long(5),
        long(6),
        long(0),
        words(&[131_072]),
    ]
    .concat();
    assert_eq!(
        output,
        [
            json!({"requested":true,"files":[],"revalidations":1}),
            json!({"requested":true,"files":[file],"revalidations":0}),
        ]
    );
}
