use serde_json::{json, Value};

const PNG: [u8; 70] = [
    137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 2, 0, 0, 0, 3, 8, 0, 0,
    0, 0, 156, 129, 129, 93, 0, 0, 0, 13, 73, 68, 65, 84, 120, 156, 99, 96, 248, 207, 0, 70, 0, 11,
    253, 2, 254, 134, 131, 221, 180, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130,
];

fn page(url: &str, metadata: Value) -> Value {
    json!({"urls": [url, "https://second.test/x"], "metadata": metadata})
}

fn loaded(source: &str, display: &str, image: Option<Value>, title: Value, text: Value) -> Value {
    let (namespace, kind, images) = match image {
        Some(image) => (7, json!("photo"), json!([image])),
        None => (-1, Value::Null, json!([])),
    };
    json!({
        "source": source,
        "namespaces": [13, namespace],
        "url": source,
        "display": display,
        "type": kind,
        "title": title,
        "text": text,
        "large": true,
        "images": images
    })
}

fn expected(url: &str, result: Value) -> Value {
    json!({
        "events": [["progress", 0], ["result", result], true],
        "fetched": [[url, true]],
        "cancels": 1,
        "requests": 0
    })
}

#[test]
fn a_secret_chat_builds_the_preview_from_the_metadata_the_device_fetched() {
    super::require_linked_backend();
    let first = "https://Instagram.com/p/1";
    let second = "https://www.instagram.com/p/2";
    let third = "https://twitter.com/p/3";
    let fourth = "https://www.tiktok.com/p/4";
    let fifth = "https://tiktok.com/p/5";
    let inputs = vec![
        page(
            first,
            json!({"url": "https://shown.test/1", "title": "Title", "summary": "Summary", "image": PNG.to_vec()}),
        ),
        page(second, json!({"image": null})),
        page(third, json!({"title": "Broken", "image": [1, 2, 3]})),
        page(fourth, json!({})),
        page(fifth, Value::Null),
    ];
    let out = crate::common::batch("linked-z8_device_preview", &inputs);
    assert_eq!(
        out,
        vec![
            expected(
                first,
                loaded(
                    first,
                    "https://shown.test/1",
                    Some(json!([2, 3, PNG.to_vec()])),
                    json!("Title"),
                    json!("Summary")
                )
            ),
            expected(
                second,
                loaded(second, second, None, Value::Null, Value::Null)
            ),
            expected(
                third,
                loaded(third, third, None, json!("Broken"), Value::Null)
            ),
            expected(
                fourth,
                loaded(fourth, fourth, None, Value::Null, Value::Null)
            ),
            expected(fifth, Value::Null),
        ]
    );
}
