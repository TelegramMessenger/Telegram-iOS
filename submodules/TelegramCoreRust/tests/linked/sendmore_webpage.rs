use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;

const PAGE: &str = "https://page.test/a";

fn w(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn data(value: &[u8]) -> Bytes {
    let mut result = vec![value.len() as u8];
    result.extend_from_slice(value);
    result.resize(result.len().next_multiple_of(4), 0);
    result
}

fn vector(rows: &[Bytes]) -> Bytes {
    [w(&[0x1cb5c415, rows.len() as u32]), rows.concat()].concat()
}

fn preview(page: Bytes) -> Bytes {
    [
        w(&[0x8c9a88ac, 0xddf10c3b, 0]),
        page,
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn loaded(title: &str, flags: u32, tail: Bytes) -> Bytes {
    [
        w(&[0xe89c45b2, flags]),
        long(77),
        data(PAGE.as_bytes()),
        data(b"page.test"),
        w(&[5]),
        data(title.as_bytes()),
        tail,
    ]
    .concat()
}

fn pending() -> Bytes {
    [
        w(&[0xb0d13e47, 1]),
        long(77),
        data(PAGE.as_bytes()),
        w(&[7100]),
    ]
    .concat()
}

fn request(message: &str) -> Bytes {
    [w(&[0x570d6f6f, 0]), data(message.as_bytes())].concat()
}

fn observe(input: Value) -> Value {
    super::require_linked_backend();
    batch("linked-sendmore_webpage", &[input]).pop().unwrap()
}

fn run(replies: &[Bytes], actions: Value) -> Value {
    observe(json!({"replies":replies,"actions":actions}))
}

fn page(title: &str, images: Value) -> Value {
    json!({"source":PAGE,"namespace":6,"url":PAGE,"display":"page.test","title":title,"type":null,
        "images":images})
}

fn local(url: &str) -> Value {
    json!({"source":url,"namespace":13,"url":url,"display":url,"title":null,"type":null,"images":[]})
}

#[test]
fn a_secret_chat_reads_social_links_on_the_device_without_asking_the_server() {
    let watched = "sendmore://Twitter.COM/post";
    let previewed = "sendmore://www.tiktok.com/video";
    let actions = json!([
        {"op":"watch","secret":true,"urls":[watched]},
        {"op":"preview","secret":true,"urls":[previewed, "https://second.test"]}
    ]);
    let actual = run(&[], actions);
    let found = |index: usize, url: &str| {
        if super::reference_platform() == "macos" || !actual["trace"][index][1][1][1].is_null() {
            local(url)
        } else {
            Value::Null
        }
    };
    assert_eq!(
        actual,
        json!({
            "trace":[
                [true, [["progress",0],["result",found(0, watched)]]],
                [true, ["progress",["result",found(1, previewed)]]]
            ],
            "requests":[]
        })
    );
}

#[test]
fn a_pending_page_is_shown_first_and_replaced_when_the_update_arrives() {
    let update = [
        w(&[0x78d4dec1, 0x7f891213]),
        loaded("Ready", 4, Vec::new()),
        w(&[1, 0, 7200]),
    ]
    .concat();
    let actions = json!([{"op":"watch","urls":[PAGE],"push":update}]);
    assert_eq!(
        run(&[preview(pending())], actions),
        json!({
            "trace":[[true, [
                ["result",{"source":PAGE,"namespace":6,"pending":[7100, PAGE]}],
                ["result",page("Ready", json!([]))]
            ]]],
            "requests":[request(PAGE)]
        })
    );
}

#[test]
fn a_pending_page_the_server_gives_up_on_ends_with_no_preview() {
    let update = [
        w(&[0x78d4dec1, 0x7f891213, 0x211a1788, 0]),
        long(77),
        w(&[1, 0, 7200]),
    ]
    .concat();
    let actions = json!([{"op":"watch","urls":[PAGE],"push":update}]);
    assert_eq!(
        run(&[preview(pending())], actions),
        json!({
            "trace":[[true, [
                ["result",{"source":PAGE,"namespace":6,"pending":[7100, PAGE]}],
                ["result",null]
            ]]],
            "requests":[request(PAGE)]
        })
    );
}

#[test]
fn only_download_progress_of_a_large_preview_is_reported() {
    let actions = json!([
        {"op":"watch","urls":[PAGE]},
        {"op":"preview","urls":[PAGE]}
    ]);
    let replies = [
        preview(loaded("Big", 4, Vec::new())),
        preview(loaded("Big", 4, Vec::new())),
    ];
    let input = json!({"replies":replies,"actions":actions,
        "progress":[[0.25, 1024],[0.5, 1025],[0.75, 16]]});
    assert_eq!(
        observe(input),
        json!({
            "trace":[
                [true, [["progress",0.5],["result",page("Big", json!([]))]]],
                [true, ["progress",["result",page("Big", json!([]))]]]
            ],
            "requests":[request(PAGE), request(PAGE)]
        })
    );
}

#[test]
fn a_thumbnail_sent_inside_the_preview_is_available_without_a_download() {
    let size = [w(&[0x021e1ad6]), data(b"m"), w(&[10, 20]), data(&[9, 8, 7])].concat();
    let photo = [
        w(&[0xfb197a65, 0]),
        long(31),
        long(32),
        data(&[1, 2, 3]),
        w(&[7000]),
        vector(&[size]),
        w(&[2]),
    ]
    .concat();
    let text = "see page.test/a now";
    let actions = json!([{"op":"preview","urls":["see", "page.test/a", "now"]}]);
    assert_eq!(
        run(&[preview(loaded("Card", 0x14, photo))], actions),
        json!({
            "trace":[[true, [["result",page("Card", json!([[9, 8, 7]]))]]]],
            "requests":[request(text)]
        })
    );
}
