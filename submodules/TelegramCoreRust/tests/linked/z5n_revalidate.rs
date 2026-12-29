use serde_json::{json, Value};

const STORIES: &str = "stories.getStoriesByID";
const PHOTOS: &str = "photos.getUserPhotos";

fn run(cases: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z5n_revalidate", &[json!({"cases": cases})])[0].clone()
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Vec<u8> {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn stories(items: &[Vec<u8>], users: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x63c3dd0a, 0, items.len() as u32]),
        vector(items),
        vector(&[]),
        vector(users),
    ]
    .concat()
}

fn story(id: u32, media: Vec<u8>) -> Vec<u8> {
    [
        words(&[0x53a1f8f1, 0, id, 100]),
        words(&[2_000_000_000]),
        media,
    ]
    .concat()
}

fn document_media(id: i64, reference: u8) -> Vec<u8> {
    [
        words(&[0x52d8ccd9, 1, 0x8fd4c4d8, 0]),
        long(id),
        long(5),
        blob(&[reference]),
        words(&[1000]),
        blob(b"video/mp4"),
        long(10),
        words(&[2]),
        vector(&[]),
    ]
    .concat()
}

fn user(id: i64) -> Vec<u8> {
    [words(&[0xb1b8cc83, 3, 0]), long(id), long(77), blob(b"Ann")].concat()
}

fn photos(id: i64, reference: u8) -> Vec<u8> {
    let size = [words(&[0x75c78e60]), blob(b"x"), words(&[800, 600, 1234])].concat();
    let photo = [
        words(&[0xfb197a65, 0]),
        long(id),
        long(6),
        blob(&[reference]),
        words(&[1000]),
        vector(&[size]),
        words(&[2]),
    ]
    .concat();
    [words(&[0x8dca6aa5]), vector(&[photo]), vector(&[])].concat()
}

fn story_case(id: u32, reply: Vec<u8>, wait: u32) -> Value {
    json!({"method": STORIES, "story": id, "reply": reply, "release": false, "wait": wait})
}

#[test]
fn a_story_the_server_no_longer_returns_leaves_revalidation_waiting_forever() {
    let deleted = stories(&[[words(&[0x51e6ee4f, 11])].concat()], &[]);
    let empty = stories(&[story(12, words(&[0x3ded6320]))], &[]);
    let trace = run(vec![
        story_case(11, deleted, 2000),
        story_case(12, empty, 2000),
    ]);
    assert_eq!(trace, json!([[true, ["pending"]], [true, ["pending"]]]));
}

#[test]
fn releasing_the_context_drops_the_answer_of_a_request_in_flight() {
    let kept = stories(&[story(13, document_media(91, 7))], &[]);
    let dropped = stories(&[story(14, document_media(91, 8))], &[user(901)]);
    let trace = run(vec![
        story_case(13, kept, 20000),
        json!({"method": STORIES, "story": 14, "reply": dropped, "release": true, "stores": 901, "wait": 2000}),
    ]);
    assert_eq!(
        trace,
        json!([
            [
                true,
                [
                    "ok",
                    "CloudDocumentMediaResource",
                    "telegram-cloud-document-2-91",
                    [7],
                    true
                ]
            ],
            [true, true, true, ["pending"]]
        ])
    );
}

#[test]
fn an_avatar_list_resource_of_another_class_is_matched_by_its_id() {
    let id = "telegram-cloud-photo-size-2-4100-x";
    let case = |reply: Vec<u8>, wait: u32| json!({"method": PHOTOS, "photo": id, "reply": reply, "release": false, "wait": wait});
    let trace = run(vec![
        case(photos(4100, 9), 20000),
        case(photos(4101, 9), 20000),
    ]);
    assert_eq!(
        trace,
        json!([
            [true, ["ok", "CloudPhotoSizeMediaResource", id, [9], true]],
            [true, ["failed"]]
        ])
    );
}
