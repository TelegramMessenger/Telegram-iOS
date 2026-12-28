use serde_json::{json, Value};

const PART: &str = "upload.saveFilePart";
const MEDIA: &str = "messages.uploadMedia";
const USER: i64 = 5;

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Vec<u8> {
    let mut bytes = vec![value.len() as u8];
    bytes.extend_from_slice(value);
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn document(id: i64) -> Vec<u8> {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 500),
        blob(&[1, 2, 3]),
        words(&[7200]),
        blob(b"application/octet-stream"),
        long(20),
        words(&[2, 0x1cb5c415, 0]),
    ]
    .concat()
}

fn stored(id: i64) -> Vec<u8> {
    [words(&[0x52d8ccd9, 1]), document(id)].concat()
}

fn upload(file: &[u8]) -> Vec<u8> {
    [
        words(&[0x14967978, 0, 0xdde8a54c]),
        long(USER),
        long(USER + 1000),
        words(&[0x037c9330, 0, 0xf52ff27f]),
        file.to_vec(),
        words(&[1]),
        blob(b"file.jpg"),
        blob(b""),
        blob(b"application/octet-stream"),
        words(&[0x1cb5c415, 1, 0x15590068]),
        blob(b"doc.bin"),
    ]
    .concat()
}

fn run(replies: Value, cases: Vec<(Value, Value)>) -> Value {
    super::require_linked_backend();
    let (steps, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let inputs = [json!({"steps": steps, "replies": replies, "methods": [PART, MEDIA]})];
    let actual = crate::common::batch("linked-lasta_preupload", &inputs)
        .pop()
        .unwrap();
    let trace = actual["trace"].as_array().unwrap();
    assert_eq!(trace.len(), expected.len());
    for ((step, expected), actual) in steps.iter().zip(expected).zip(trace) {
        assert_eq!(actual, &expected, "{step}");
    }
    actual["requests"].clone()
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}

fn file(name: &str, id: i64) -> (Value, Value) {
    done(json!({"op":"file","name":name,"id":id,"size":20}))
}

fn update(media: &[&str]) -> (Value, Value) {
    done(json!({"op":"update","name":"n","peer":USER,"media":media}))
}

fn state(id: i64, until: &str) -> (Value, Value) {
    (json!({"op":"state","id":id,"until":until}), json!(until))
}

fn idle(seconds: f64, method: &str, count: usize) -> (Value, Value) {
    (
        json!({"op":"idle","seconds":seconds,"method":method}),
        json!(count),
    )
}

#[test]
fn a_need_set_uploads_each_medium_once_and_reports_the_cloud_copy() {
    let requests = run(
        json!({PART: [words(&[0x997275b5])], MEDIA: [stored(901)]}),
        vec![
            done(json!({"op":"peer","id":USER})),
            file("a", 11),
            done(json!({"op":"place","name":"p"})),
            state(11, "nil"),
            done(json!({"op":"needs","name":"n"})),
            update(&["a", "p", "a"]),
            state(11, "done 5 901"),
            update(&["a"]),
            idle(0.8, MEDIA, 1),
            state(11, "done 5 901"),
            done(json!({"op":"release","name":"n"})),
        ],
    );
    let part = requests[PART][0].clone();
    let part: Vec<u8> = serde_json::from_value(part).unwrap();
    assert_eq!(requests[PART].as_array().unwrap().len(), 1);
    assert_eq!(requests[MEDIA], json!([upload(&part[4..12])]));
}

#[test]
fn a_rejected_upload_is_reported_as_failed() {
    let requests = run(
        json!({PART: [words(&[0x997275b5])], MEDIA: ["MEDIA_INVALID"]}),
        vec![
            done(json!({"op":"peer","id":USER})),
            file("a", 12),
            done(json!({"op":"needs","name":"n"})),
            update(&["a"]),
            state(12, "failed"),
            idle(0.8, MEDIA, 1),
        ],
    );
    assert_eq!(requests[PART].as_array().unwrap().len(), 1);
}
