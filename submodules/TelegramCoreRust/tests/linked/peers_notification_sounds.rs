use serde_json::{json, Map, Value};

type Bytes = Vec<u8>;
const GET: &str = "account.getSavedRingtones";
const SAVE: &str = "account.saveRingtone";
const UPLOAD: &str = "account.uploadRingtone";
const GIFS: &str = "messages.getSavedGifs";
const FILE: &str = "upload.getFile";
const PART: &str = "upload.saveFilePart";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn blob(value: &[u8]) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn document(id: i64, reference: u8) -> Bytes {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 2000),
        blob(&[reference]),
        words(&[7200]),
        blob(b"audio/mpeg"),
        long(4),
        words(&[2]),
        vector(&[]),
    ]
    .concat()
}
fn ringtones(hash: i64, documents: &[Bytes]) -> Bytes {
    [words(&[0xc1e92cc5]), long(hash), vector(documents)].concat()
}
fn not_modified() -> Bytes {
    words(&[0xfbf6e8b1])
}
fn save_request(id: i64, reference: u8, unsave: bool) -> Bytes {
    [
        words(&[0x3dea5b03, 0x1abfb575]),
        long(id),
        long(id + 2000),
        blob(&[reference]),
        words(&[if unsave { 0x997275b5 } else { 0xbc799737 }]),
    ]
    .concat()
}
fn list_request(hash: i64) -> Bytes {
    [words(&[0xe1902288]), long(hash)].concat()
}
fn file_reply() -> Bytes {
    [words(&[0x096a18d5, 0x528a0677, 0]), blob(&[1, 2, 3, 4])].concat()
}
fn file_request(id: i64) -> Bytes {
    [
        words(&[0xbe5335be, 0, 0xbad07584]),
        long(id),
        long(id + 2000),
        blob(&[1]),
        blob(b""),
        long(0),
        words(&[4096]),
    ]
    .concat()
}

struct Case {
    actions: Vec<Value>,
    trace: Vec<(usize, Value)>,
}
impl Case {
    fn act(&mut self, action: Value) {
        self.actions.push(action);
    }
    fn see(&mut self, action: Value, expected: Value) {
        self.trace.push((self.actions.len(), expected));
        self.actions.push(action);
    }
    fn run(self, replies: Value, methods: &[&str]) -> Map<String, Value> {
        super::require_linked_backend();
        let input = json!({"replies":replies,"actions":self.actions,"methods":methods});
        let output = crate::common::batch("linked-peers_notification_sounds", &[input]).remove(0);
        let observed = output["trace"].as_array().unwrap();
        for (index, (step, expected)) in self.trace.iter().enumerate() {
            assert_eq!(
                &observed[index], expected,
                "step {step} {}",
                self.actions[*step]
            );
        }
        assert_eq!(observed.len(), self.trace.len());
        output["requests"].as_object().unwrap().clone()
    }
}
fn case() -> Case {
    Case {
        actions: vec![],
        trace: vec![],
    }
}

#[test]
fn notification_sound_limits_and_selection_fall_back_to_defaults() {
    let mut case = case();
    case.see(json!(["settings", null]), json!([5, 102400, 100]));
    case.see(json!(["settings", {}]), json!([5, 102400, 100]));
    case.see(
        json!(["settings", {"ringtone_duration_max":9.7,"ringtone_size_max":2048,"ringtone_saved_count_max":3}]),
        json!([9, 2048, 3]),
    );
    case.see(
        json!(["settings", {"ringtone_duration_max":"long"}]),
        json!([5, 102400, 100]),
    );
    let list = json!([0, [[5, 1, true], [6, 1, false]]]);
    let default = "cloud:5032932652722685163";
    case.see(json!(["resolve", ["cloud", 5], null]), json!("default"));
    case.see(json!(["resolve", ["cloud", 6], list]), json!("cloud:6"));
    case.see(json!(["resolve", ["cloud", 7], list]), json!(default));
    case.see(json!(["resolve", "none", list]), json!("none"));
    case.see(json!(["resolve", "default", null]), json!("default"));
    case.see(
        json!(["resolve", ["modern", 102], null]),
        json!("modern:102"),
    );
    case.see(
        json!(["equal", [1, [[5, 1, true]]], [1, [[5, 1, true]]]]),
        json!(true),
    );
    case.see(
        json!(["equal", [1, [[5, 1, true]]], [2, [[5, 1, true]]]]),
        json!(false),
    );
    case.see(
        json!(["equal", [1, [[5, 1, true]]], [1, [[6, 1, true]]]]),
        json!(false),
    );
    case.see(json!(["equal", [1, [[5, 1, true]]], [1, []]]), json!(false));
    case.run(json!({}), &[]);
}

#[test]
fn saving_a_ringtone_refreshes_the_list_and_retries_an_expired_reference_once() {
    let mut case = case();
    case.see(json!(["upload"]), json!("generic"));
    case.see(json!(["upload"]), json!("generic"));
    case.see(
        json!(["save", 5, "standalone", false, false]),
        json!("generic"),
    );
    case.see(
        json!(["save", 5, "standalone", true, false]),
        json!("generic"),
    );
    case.see(
        json!(["save", 5, "standalone", true, false]),
        json!("generic"),
    );
    case.see(json!(["save", 5, "savedGif", true, false]), json!("done"));
    case.see(json!(["save", 5, "standalone", true, true]), json!("done"));
    case.see(json!(["cached"]), Value::Null);
    let gifs = [words(&[0x84a02a0d]), long(1), vector(&[document(5, 9)])].concat();
    let empty = [words(&[0x36f8c871]), long(1)].concat();
    let gifs_request = [words(&[0x5cf09635]), long(0)].concat();
    let requests = case.run(
        json!({
            (PART): [words(&[0x997275b5]), words(&[0x997275b5])],
            (UPLOAD): ["BAD", empty],
            (SAVE): ["BAD", "FILE_REFERENCE_EXPIRED", "FILE_REFERENCE_EXPIRED", words(&[0xb7263f6d]), words(&[0xb7263f6d])],
            (GIFS): [gifs],
            (GET): [not_modified(), not_modified()]
        }),
        &[SAVE, GIFS, GET],
    );
    assert_eq!(
        requests[SAVE],
        json!([
            save_request(5, 1, false),
            save_request(5, 1, false),
            save_request(5, 1, false),
            save_request(5, 9, false),
            save_request(5, 1, true)
        ])
    );
    assert_eq!(requests[GIFS], json!([gifs_request]));
    assert_eq!(requests[GET], json!([list_request(0), list_request(0)]));
}

#[test]
fn the_saved_list_is_stored_by_hash_and_missing_files_are_downloaded_once() {
    let mut case = case();
    case.see(json!(["ensure"]), json!("done"));
    case.see(json!(["sync", true]), json!(["refused"]));
    case.see(json!(["sync", false]), json!(["answered"]));
    case.see(json!(["cached"]), Value::Null);
    case.act(json!(["seed", 5, [[7, 1, true]]]));
    case.see(json!(["ensure"]), json!("done"));
    case.see(json!(["ensure"]), json!("done"));
    case.see(json!(["sync", true]), json!(["answered"]));
    case.see(json!(["cached"]), json!([8, [[7, 1], [8, 1]]]));
    case.see(json!(["sync", false]), json!(["answered"]));
    case.see(json!(["managed", [9, []]]), json!([9, []]));
    case.see(json!(["request", 4]), Value::Null);
    case.see(json!(["request", 4]), Value::Null);
    case.see(json!(["request", 4]), json!([2, [[3, 6]]]));
    case.see(json!(["cached"]), json!([9, []]));
    let empty = [words(&[0x36f8c871]), long(2)].concat();
    let requests = case.run(
        json!({
            (GET): ["BAD", not_modified(), ringtones(8, &[document(7, 1), document(8, 1), empty]), not_modified(),
                ringtones(9, &[]), not_modified(), "BAD", ringtones(2, &[document(3, 6)])],
            (FILE): [file_reply(), file_reply()]
        }),
        &[GET, FILE],
    );
    assert_eq!(
        requests[GET],
        json!([0, 0, 5, 0, 8, 4, 4, 4]
            .iter()
            .map(|hash| list_request(*hash))
            .collect::<Vec<_>>())
    );
    assert_eq!(requests[FILE], json!([file_request(7), file_request(8)]));
}

#[test]
fn deleting_a_ringtone_removes_it_only_after_the_server_accepts() {
    let mut case = case();
    case.see(json!(["delete", 1]), json!("generic"));
    case.act(json!(["seed", 3, [[1, 1, true], [2, 1, false]]]));
    case.see(json!(["delete", 99]), json!("generic"));
    case.see(json!(["delete", 2]), json!("generic"));
    case.see(json!(["delete", 1]), json!("generic"));
    case.see(json!(["cached"]), json!([3, [[1, 1], [2, null]]]));
    case.see(json!(["delete", 1]), json!("done"));
    case.see(json!(["cached"]), json!([3, [[2, null]]]));
    let requests = case.run(json!({(SAVE): ["BAD", words(&[0xb7263f6d])]}), &[SAVE]);
    assert_eq!(
        requests[SAVE],
        json!([save_request(1, 1, true), save_request(1, 1, true)])
    );
}

fn redirect_reply() -> Bytes {
    [
        words(&[0xf18cda44, 4]),
        blob(&[1]),
        blob(b""),
        blob(b""),
        vector(&[]),
    ]
    .concat()
}

#[test]
fn a_failed_sound_download_ends_quietly_and_is_requested_again() {
    let mut case = case();
    case.act(json!(["seed", 5, [[7, 1, true]]]));
    case.see(json!(["ensure"]), json!("done"));
    case.see(json!(["ensure"]), json!("done"));
    case.see(json!(["sync", true]), json!(["answered"]));
    case.see(json!(["cached"]), json!([5, [[7, 1]]]));
    let requests = case.run(
        json!({
            (GET): [not_modified()],
            (FILE): [redirect_reply(), redirect_reply(), redirect_reply()]
        }),
        &[GET, FILE],
    );
    assert_eq!(requests[GET], json!([list_request(5)]));
    assert_eq!(
        requests[FILE],
        json!([file_request(7), file_request(7), file_request(7)])
    );
}

#[test]
fn an_uploaded_ringtone_goes_first_in_the_list_with_its_data_already_stored() {
    let mut case = case();
    case.see(json!(["upload"]), json!("generic"));
    case.see(json!(["cached"]), Value::Null);
    case.see(json!(["upload"]), json!("12"));
    case.see(json!(["cached"]), json!([0, [[12, 1]]]));
    case.see(json!(["ensure"]), json!("done"));
    case.act(json!(["seed", 3, [[4, 1, false]]]));
    case.see(json!(["upload"]), json!("12"));
    case.see(json!(["cached"]), json!([3, [[12, 1], [4, null]]]));
    let requests = case.run(
        json!({
            (PART): ["BAD", words(&[0x997275b5]), words(&[0x997275b5])],
            (UPLOAD): [document(12, 1), document(12, 1)]
        }),
        &[UPLOAD, FILE],
    );
    let uploads: Vec<Bytes> = serde_json::from_value::<Vec<Bytes>>(requests[UPLOAD].clone())
        .unwrap()
        .into_iter()
        .map(|request| [&request[..8], &request[16..]].concat())
        .collect();
    let expected = [
        words(&[0x831a83a2, 0xf52ff27f, 1]),
        blob(b"file.jpg"),
        blob(b""),
        blob(b"Ring"),
        blob(b"audio/mpeg"),
    ]
    .concat();
    assert_eq!(uploads, vec![expected.clone(), expected]);
    assert_eq!(requests[FILE], json!([]));
}
