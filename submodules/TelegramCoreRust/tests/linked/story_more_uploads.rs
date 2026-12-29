use serde_json::{json, Value};

type Bytes = Vec<u8>;
const SEND: &str = "stories.sendStory";
const EDIT: &str = "stories.editStory";
const PART: &str = "upload.saveFilePart";
const UPLOAD: &str = "messages.uploadMedia";
const PREVIEW: &str = "bots.addPreviewMedia";
const DELETE: &str = "bots.deletePreviewMedia";
const GIFS: &str = "messages.getSavedGifs";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn double(value: f64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn bytes(value: &[u8]) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn text(value: &str) -> Bytes {
    bytes(value.as_bytes())
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn truth() -> Bytes {
    words(&[0x997275b5])
}

fn input_self() -> Bytes {
    [words(&[0xdde8a54c]), long(1000), long(2000)].concat()
}

fn input_user(id: i64) -> Bytes {
    [words(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}

fn geo_media() -> Bytes {
    [
        words(&[0xf9c44144, 0x48222faf, 0]),
        double(1.0),
        double(2.0),
    ]
    .concat()
}

fn photo(id: i64) -> Bytes {
    let size = [words(&[0x75c78e60]), text("x"), words(&[640, 480, 5])].concat();
    [
        words(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(id),
        long(id + 1),
        words(&[0, 123]),
        vector(&[size]),
        words(&[2]),
    ]
    .concat()
}

fn updates(update: Option<Bytes>) -> Bytes {
    let list: Vec<Bytes> = update.into_iter().collect();
    [
        words(&[0x74ae4240]),
        vector(&list),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ]
    .concat()
}

fn story_update(item: Bytes) -> Bytes {
    [words(&[0x75b3b798, 0x59511722]), long(1000), item].concat()
}

fn skipped(id: u32) -> Bytes {
    words(&[0xffadc913, 0, id, 7000, 2_100_000_000])
}

fn story_photo(id: u32, media: i64) -> Bytes {
    [
        words(&[0x53a1f8f1, 0, id, 7000, 2_100_000_000]),
        photo(media),
    ]
    .concat()
}

fn mention(offset: u32, length: u32, user: i64) -> Bytes {
    [words(&[0x208e68c9, offset, length]), input_user(user)].concat()
}

fn everyone() -> Bytes {
    vector(&[words(&[0x184b35ce])])
}

fn send_geo_with_mention(caption: &str) -> Bytes {
    [
        words(&[0x8f9e6898, (1 << 0) | (1 << 1) | (1 << 3)]),
        input_self(),
        geo_media(),
        text(caption),
        vector(&[mention(0, 2, 41)]),
        everyone(),
        long(5),
        words(&[86400]),
    ]
    .concat()
}

fn geo() -> Value {
    json!({"kind": "geo"})
}

fn image(id: i64) -> Value {
    json!({"kind": "image", "id": id, "bytes": [1, 2, 3, 4, 5]})
}

fn video(id: i64, data: Option<Vec<u8>>) -> Value {
    json!({"kind": "video", "id": id, "bytes": data, "duration": 2.5, "cover": 1.5})
}

fn me() -> Value {
    json!(["user", 1000])
}

fn bot() -> Value {
    json!(["user", 70])
}

fn check(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs = [json!({"actions": actions})];
    let output = crate::common::batch("linked-story_more_uploads", &inputs);
    output[0].as_array().unwrap().clone()
}

fn part_id(payload: &Value) -> i64 {
    let data: Vec<u8> = serde_json::from_value(payload.clone()).unwrap();
    assert_eq!(data[0..4], words(&[0xb304a621])[..]);
    i64::from_le_bytes(data[4..12].try_into().unwrap())
}

fn part(id: i64, data: &[u8]) -> Bytes {
    [words(&[0xb304a621]), long(id), words(&[0]), bytes(data)].concat()
}

fn input_file(id: i64) -> Bytes {
    [
        words(&[0xf52ff27f]),
        long(id),
        words(&[1]),
        text("file.jpg"),
        text(""),
    ]
    .concat()
}

fn uploaded_photo(id: i64) -> Bytes {
    [words(&[0x7d8375da, 0]), input_file(id)].concat()
}

fn input_photo(id: i64) -> Bytes {
    [
        words(&[0xe3af4434, 0, 0x3bb3b94a]),
        long(id),
        long(id + 1),
        words(&[0]),
    ]
    .concat()
}

#[test]
fn observers_of_one_upload_share_it_and_may_be_dropped_after_the_manager() {
    let trace = check(vec![
        json!(["peers", [me()]]),
        json!(["items", [{"stableId": 1, "media": geo()}]]),
        json!(["manager"]),
        json!(["observe", "first", 1]),
        json!(["observe", "second", 1]),
        json!(["progress", "first", 1]),
        json!(["progress", "second", 1]),
        json!(["releaseManager"]),
        json!(["unobserve", "first"]),
        json!(["unobserve", "second"]),
        json!(["local"]),
    ]);
    assert_eq!(trace, vec![json!([0]), json!([0]), json!([1])]);
}

#[test]
fn a_video_whose_bytes_are_not_there_yet_is_reported_as_processing() {
    let trace = check(vec![
        json!(["peers", [me()]]),
        json!(["items", [{"stableId": 2, "media": video(701, None)}]]),
        json!(["manager"]),
        json!([
            "statuses",
            [[], [[2, 0, "uploading"]], [[2, 0, "processing"]]]
        ]),
    ]);
    assert_eq!(
        trace,
        vec![json!([[], [[2, 0, "uploading"]], [[2, 0, "processing"]]])]
    );
    let trace = check(vec![
        json!(["peers", [me(), bot()]]),
        json!(["items", [{"stableId": 3, "bot": bot(), "media": video(702, None)}]]),
        json!(["manager"]),
        json!([
            "statuses",
            [[], [[3, 0, "uploading"]], [[3, 0, "processing"]]]
        ]),
    ]);
    assert_eq!(
        trace,
        vec![json!([[], [[3, 0, "uploading"]], [[3, 0, "processing"]]])]
    );
}

#[test]
fn an_ungrouped_image_story_and_a_bot_preview_report_whole_upload_progress() {
    let trace = check(vec![
        json!(["peers", [me()]]),
        json!(["route", PART, truth()]),
        json!(["enqueue", UPLOAD, [photo(999)]]),
        json!(["items", [{"stableId": 4, "media": image(800)}]]),
        json!(["manager"]),
        json!(["observe", "story", 4]),
        json!(["progress", "story", 2]),
    ]);
    assert_eq!(trace, vec![json!([0, 100])]);
    let preview = [words(&[0x23e91ba3, 1234]), photo(998)].concat();
    let trace = check(vec![
        json!(["peers", [me(), bot()]]),
        json!(["route", PART, truth()]),
        json!(["enqueue", UPLOAD, [photo(999)]]),
        json!(["enqueue", PREVIEW, [preview]]),
        json!(["items", [{"stableId": 5, "bot": bot(), "media": image(801)}]]),
        json!(["manager"]),
        json!(["observe", "preview", 5]),
        json!([
            "statuses",
            [[], [[5, 0, "uploading"]], [[5, 100, "uploading"]], []]
        ]),
        json!(["progress", "preview", 2]),
        json!(["local"]),
        json!(["payloads", PART]),
        json!(["payloads", PREVIEW]),
    ]);
    assert_eq!(
        trace[0],
        json!([[], [[5, 0, "uploading"]], [[5, 100, "uploading"]], []])
    );
    assert_eq!(trace[1], json!([0, 100]));
    assert_eq!(trace[2], json!([]));
    let file = part_id(&trace[3][0]);
    assert_eq!(trace[3], json!([part(file, &[1, 2, 3, 4, 5])]));
    let request = [
        words(&[0x17aeb75a]),
        input_user(70),
        text(""),
        input_photo(999),
    ]
    .concat();
    assert_eq!(trace[4], json!([request]));
}

#[test]
fn media_that_yields_no_upload_ends_without_a_result() {
    let actions = |name: &str, target: Value, media: Value| json!([name, {"to": target, "stableId": 6, "media": media}]);
    let trace = check(vec![
        json!(["peers", [me(), bot()]]),
        actions("uploadImpl", me(), json!({"kind": "screenshot"})),
        actions("botImpl", bot(), json!({"kind": "screenshot"})),
        json!(["route", PART, truth()]),
        json!(["enqueue", UPLOAD, ["MEDIA_INVALID", "MEDIA_INVALID"]]),
        actions("uploadImpl", me(), image(802)),
        actions("botImpl", bot(), image(803)),
        json!(["payloads", SEND]),
        json!(["payloads", PREVIEW]),
    ]);
    assert_eq!(trace[0], json!([[], true]));
    assert_eq!(trace[1], json!([[], true]));
    let progress = json!([[["progress", 100, "uploading"]], true]);
    assert_eq!(trace[2], progress);
    assert_eq!(trace[3], progress);
    assert_eq!(trace[4], json!([]));
    assert_eq!(trace[5], json!([]));
}

#[test]
fn a_direct_upload_without_a_queue_names_mentioned_users_and_ignores_skipped_stories() {
    let trace = check(vec![
        json!(["peers", [me(), ["user", 41]]]),
        json!(["enqueue", SEND, [updates(Some(story_update(skipped(9))))]]),
        json!(["uploadImpl", {"to": me(), "stableId": 7, "media": geo(), "text": "hi there",
            "entities": [[0, 2, ["user", 41]]]}]),
        json!(["local"]),
        json!(["payloads", SEND]),
    ]);
    assert_eq!(
        trace,
        vec![
            json!([[["completed", null]], true]),
            json!(null),
            json!([send_geo_with_mention("hi there")]),
        ]
    );
}

#[test]
fn a_video_story_is_queued_with_its_first_frame_and_cancelling_without_a_queue_does_nothing() {
    let trace = check(vec![
        json!(["cancel", 77]),
        json!(["local"]),
        json!(["video", {"id": 703, "bytes": [1], "duration": 2.5, "cover": 1.5,
            "frame": [9, 8, 7]}]),
    ]);
    assert_eq!(
        trace,
        vec![
            json!(null),
            json!([
                "video/mp4",
                null,
                [2.5, 4, 6, 2, 1.5],
                [[4, 6, [9, 8, 7]]],
                false
            ]),
            json!(0),
        ]
    );
}

#[test]
fn bot_preview_changes_leave_peers_without_a_preview_list_alone() {
    let preview = [words(&[0x23e91ba3, 1234]), photo(998)].concat();
    let done = json!([[["completed", null]], true]);
    let trace = check(vec![
        json!(["peers", [me(), bot()]]),
        json!(["route", PART, truth()]),
        json!(["enqueue", UPLOAD, [photo(999), photo(999)]]),
        json!(["enqueue", PREVIEW, [preview, preview]]),
        json!(["botData", bot(), "channel"]),
        json!(["botImpl", {"to": bot(), "stableId": 8, "media": geo()}]),
        json!(["preview", bot()]),
        json!(["botData", bot(), "bare"]),
        json!(["botImpl", {"to": bot(), "stableId": 8, "media": geo()}]),
        json!(["preview", bot()]),
        json!(["enqueue", DELETE, [truth(), truth()]]),
        json!(["delete", bot()]),
        json!(["deleteLanguage", bot()]),
        json!(["preview", bot()]),
        json!(["payloads", DELETE]),
    ]);
    let delete = |language: &str| {
        [
            words(&[0x2d0135b3]),
            input_user(70),
            text(language),
            vector(&[]),
        ]
        .concat()
    };
    assert_eq!(
        trace,
        vec![
            done.clone(),
            json!("other"),
            done,
            json!(["user", null]),
            json!(true),
            json!(true),
            json!(["user", null]),
            json!([delete(""), delete("es")]),
        ]
    );
}

#[test]
fn editing_a_story_with_a_new_picture_moves_the_uploaded_bytes_to_the_server_photo() {
    let trace = check(vec![
        json!(["peers", [me(), ["user", 41]]]),
        json!(["route", PART, truth()]),
        json!(["enqueue", UPLOAD, [photo(999), photo(997)]]),
        json!([
            "enqueue",
            EDIT,
            [
                updates(Some(story_update(story_photo(7, 999)))),
                updates(Some(story_update(skipped(7))))
            ]
        ]),
        json!(["edit", {"peer": me(), "id": 7, "media": {"kind": "image", "bytes": [1, 2, 3, 4, 5]},
            "text": "hi", "entities": [[0, 2, ["user", 41]]]}]),
        json!(["cached", 999, 2]),
        json!(["edit", {"peer": me(), "id": 7, "media": {"kind": "image", "bytes": [6]}}]),
        json!(["payloads", PART]),
        json!(["payloads", UPLOAD]),
        json!(["payloads", EDIT]),
    ]);
    let done = json!([[["progress", 100], ["completed", 7]], true]);
    assert_eq!(trace[0], done);
    assert_eq!(trace[1], json!([1, 2, 3, 4, 5]));
    assert_eq!(trace[2], done);
    let first = part_id(&trace[3][0]);
    let second = part_id(&trace[3][1]);
    assert_eq!(
        trace[3],
        json!([part(first, &[1, 2, 3, 4, 5]), part(second, &[6])])
    );
    let upload = |file: i64| [words(&[0x14967978, 0]), input_self(), uploaded_photo(file)].concat();
    assert_eq!(trace[4], json!([upload(first), upload(second)]));
    let captioned = [
        words(&[0x2c63a72b, 3]),
        input_self(),
        words(&[7]),
        input_photo(999),
        text("hi"),
        vector(&[mention(0, 2, 41)]),
    ]
    .concat();
    let plain = [
        words(&[0x2c63a72b, 1]),
        input_self(),
        words(&[7]),
        input_photo(997),
    ]
    .concat();
    assert_eq!(trace[5], json!([captioned, plain]));
}

#[test]
fn editing_a_story_with_a_video_sends_the_uploaded_document_with_its_cover_time() {
    let trace = check(vec![
        json!(["peers", [me()]]),
        json!(["route", PART, truth()]),
        json!(["enqueue", EDIT, [updates(None)]]),
        json!(["edit", {"peer": me(), "id": 7, "media": video(704, Some(vec![4, 4]))}]),
        json!(["payloads", PART]),
        json!(["payloads", EDIT]),
    ]);
    assert_eq!(
        trace[0],
        json!([[["progress", 100], ["completed", 7]], true])
    );
    let file = part_id(&trace[1][0]);
    assert_eq!(trace[1], json!([part(file, &[4, 4])]));
    let attribute = [
        words(&[0x34b22519, 2 | 16]),
        double(2.5),
        words(&[4, 6]),
        double(1.5),
    ]
    .concat();
    let media = [
        words(&[0x037c9330, 8]),
        input_file(file),
        text("video/mp4"),
        vector(&[attribute]),
    ]
    .concat();
    let request = [words(&[0x2c63a72b, 1]), input_self(), words(&[7]), media].concat();
    assert_eq!(trace[2], json!([request]));
}

#[test]
fn an_existing_video_whose_reference_cannot_be_refreshed_is_sent_as_a_story_document() {
    let saved = [words(&[0x84a02a0d]), long(0), vector(&[])].concat();
    let trace = check(vec![
        json!(["peers", [me()]]),
        json!(["enqueue", GIFS, [saved]]),
        json!(["enqueue", EDIT, ["STORY_NOT_MODIFIED"]]),
        json!(["edit", {"peer": me(), "id": 7, "media": {"kind": "cloud", "id": 900,
            "reference": [1, 2], "duration": 2.5, "cover": 1.5}}]),
        json!(["payloads", GIFS]),
        json!(["payloads", EDIT]),
    ]);
    assert_eq!(trace[0], json!([[["completed", 7]], true]));
    let gifs = [words(&[0x5cf09635]), long(0)].concat();
    assert_eq!(trace[1], json!([gifs]));
    let attribute = [
        words(&[0x34b22519, 2 | 16]),
        double(2.5),
        words(&[4, 6]),
        double(1.5),
    ]
    .concat();
    let story_file = [
        words(&[0x62dc8b48, 0x1abfb575]),
        long(900),
        long(901),
        bytes(&[1, 2]),
    ]
    .concat();
    let media = [
        words(&[0x037c9330, 0]),
        story_file,
        text("video/mp4"),
        vector(&[attribute]),
    ]
    .concat();
    let request = [words(&[0x2c63a72b, 1]), input_self(), words(&[7]), media].concat();
    assert_eq!(trace[2], json!([request]));
}
