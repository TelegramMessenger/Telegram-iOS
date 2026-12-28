use serde_json::{json, Value};
use std::io::{Read, Write};
use std::net::TcpListener;

type Bytes = Vec<u8>;

fn run_with(replies: Value, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs = [json!({ "replies": replies, "steps": steps })];
    let mut outputs = crate::common::batch("linked-resources_engine", &inputs);
    outputs.remove(0).as_array().unwrap().clone()
}
fn run(steps: Vec<Value>) -> Vec<Value> {
    run_with(json!({}), steps)
}
fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn blob(data: &[u8]) -> Bytes {
    let mut result = if data.len() < 254 {
        vec![data.len() as u8]
    } else {
        let size = (data.len() as u32).to_le_bytes();
        vec![254, size[0], size[1], size[2]]
    };
    result.extend_from_slice(data);
    result.resize((result.len() + 3) & !3, 0);
    result
}
fn hex(data: &[u8]) -> String {
    data.iter().map(|byte| format!("{byte:02x}")).collect()
}
fn web_file(data: &[u8]) -> Value {
    let body = [
        words(&[0x21e753bc, data.len() as u32]),
        blob(b"image/jpeg"),
        words(&[0xaa963b05, 0]),
        blob(data),
    ]
    .concat();
    json!({ "value": body })
}
fn web_request(location: Vec<Bytes>, offset: u32) -> String {
    hex(&[
        words(&[0x24e6818d, 0xf46fe924]),
        location.concat(),
        words(&[offset, 131072]),
    ]
    .concat())
}
fn store(id: &str, data: &str) -> Value {
    json!({"op":"store","id":id,"data":data,"synchronous":true})
}
fn data_of(id: &str) -> Value {
    json!({"op":"data","id":id})
}
fn complete(path: &str, content: &str) -> Value {
    let size = content.len();
    json!({
        "path": path,
        "available": size,
        "complete": true,
        "mapped": [0, size, true],
        "read": content,
        "reader": [size, content],
        "lease": [content, false],
        "export": [true, content]
    })
}
fn missing() -> Value {
    json!({"path":"-","available":0,"complete":false})
}
fn transfer(kind: &str, from: &str, to: &str) -> Value {
    json!({"op":"transfer","kind":kind,"from":from,"to":to})
}

#[test]
fn engine_resource_values_keep_identity_ranges_and_status_kinds() {
    let output = run(vec![
        json!({"op":"identity","file":5}),
        json!({"op":"values"}),
        json!({"op":"statusKinds","kinds":["remote","local","fetching","paused"]}),
    ]);
    assert_eq!(
        output[0],
        json!(["telegram-local-file-5", true, false, true, false, 2])
    );
    assert_eq!(
        output[1],
        json!({
            "range": [3, 9, true],
            "parameters": [9, false],
            "data": ["/fixture", "/fixture", 5, false, "/fixture", 5],
            "copied": ["/copied", 6, true, 0],
            "throughput": [true, true],
            "icons": 0
        })
    );
    assert_eq!(
        output[2],
        json!([
            [["remote", 0.25], true, false],
            [["local"], true, true],
            [["fetching", true, 0.5], true, false],
            [["paused", 0.75], true, false]
        ])
    );
}

#[test]
fn stored_bytes_are_served_under_the_resource_id_with_stable_paths() {
    let paths = json!({"op":"paths","id":"telegram-local-file-1","file":1});
    let output = run(vec![
        data_of("telegram-local-file-1"),
        paths.clone(),
        store("telegram-local-file-1", "alpha"),
        json!({"op":"data","id":"telegram-local-file-1","sync":true}),
        paths,
        json!({"op":"resourceData","file":1,"incremental":false,"wait":false,"sync":true}),
        json!({"op":"resourceData","file":1,"incremental":true,"wait":true,"sync":false,"extension":"txt"}),
        json!({"op":"remove","ids":["telegram-local-file-1"],"force":false,"notify":true}),
        data_of("telegram-local-file-1"),
    ]);
    assert_eq!(output[0], missing());
    assert_eq!(
        output[1],
        json!([
            "media:telegram-local-file-1",
            "media:telegram-local-file-1",
            "media:short-cache/telegram-local-file-1",
            null,
            null,
            null
        ])
    );
    let stored = complete("media:telegram-local-file-1", "alpha");
    assert_eq!(output[2], stored);
    assert_eq!(
        output[3],
        json!([
            "media:telegram-local-file-1",
            "media:telegram-local-file-1",
            "media:short-cache/telegram-local-file-1",
            "media:telegram-local-file-1",
            "media:telegram-local-file-1.txt",
            "media:telegram-local-file-1"
        ])
    );
    assert_eq!(output[4], stored);
    assert_eq!(
        output[5],
        complete("media:telegram-local-file-1.txt", "alpha")
    );
    assert_eq!(output[6], json!([1000, 1000, "completed"]));
    assert_eq!(output[7], json!([1000, "completed"]));
    assert_eq!(output[8], missing());
}

#[test]
fn moving_and_copying_resource_bytes_keeps_or_clears_the_source() {
    let output = run(vec![
        json!({"op":"store","id":"a","data":"alpha","synchronous":false}),
        transfer("moveOut", "a", "out"),
        data_of("a"),
        json!({"op":"temp","name":"in","data":"beta"}),
        transfer("moveIn", "in", "b"),
        data_of("b"),
        json!({"op":"temp","name":"spare","data":"gamma"}),
        transfer("copyIn", "spare", "c"),
        data_of("c"),
        transfer("move", "b", "d"),
        data_of("b"),
        data_of("d"),
        transfer("copy", "c", "e"),
        data_of("c"),
        data_of("e"),
        json!({"op":"scratch"}),
    ]);
    assert_eq!(output[0], missing());
    assert_eq!(output[1], complete("media:b", "beta"));
    assert_eq!(output[2], complete("media:c", "gamma"));
    assert_eq!(output[3], missing());
    assert_eq!(output[4], complete("media:d", "beta"));
    assert_eq!(output[5], complete("media:c", "gamma"));
    assert_eq!(output[6], complete("media:e", "gamma"));
    assert_eq!(
        output[7],
        json!([["exported", "gamma"], ["out", "alpha"], ["spare", "gamma"]])
    );
}

#[test]
fn resource_status_ranges_and_local_fetches_follow_the_stored_bytes() {
    let resource = |op: &str| json!({"op":op,"file":3,"size":8,"approximate":false});
    let output = run(vec![
        resource("status"),
        json!({"op":"status","id":"telegram-local-file-3","size":8}),
        json!({"op":"partial","id":"telegram-local-file-4","data":"ab"}),
        json!({"op":"status","file":4,"size":8,"approximate":true}),
        store("telegram-local-file-3", "abcdefgh"),
        resource("status"),
        json!({"op":"status","id":"telegram-local-file-3","size":8}),
        json!({"op":"range","file":3,"size":8,"from":2,"to":5}),
        resource("ranges"),
        json!({"op":"fetch","file":3,"size":8,"kind":"range"}),
        json!({"op":"fetch","file":3,"size":8,"kind":"ranges"}),
        json!({"op":"fetch","file":3,"size":8,"kind":"whole"}),
    ]);
    assert_eq!(output[0], json!(["remote", 0]));
    assert_eq!(output[1], json!(["remote", 0]));
    assert_eq!(output[2], json!(["remote", 0]));
    assert_eq!(output[3], json!(["local"]));
    assert_eq!(output[4], json!(["local"]));
    assert_eq!(output[5], json!(["cde", true]));
    assert_eq!(output[6], json!([[0, 8]]));
    assert_eq!(output[7], json!(["local", "completed"]));
    assert_eq!(output[8], json!(["local", "completed"]));
    assert_eq!(output[9], json!(["completed"]));
}

#[test]
fn custom_and_derived_representations_live_in_the_cache_folders() {
    let custom = |id: &str, content: Value, short: bool| json!({"op":"custom","id":id,"content":content,"short":short,"sync":true});
    let representation = |name: &str, content: Value, short: bool| json!({"op":"representation","file":6,"name":name,"content":content,"short":short});
    let output = run(vec![
        custom("general-art", json!("made"), false),
        custom("general-art", json!(null), false),
        custom("brief-art", json!("soon"), true),
        custom("absent-art", json!(null), false),
        representation("cover", json!(null), false),
        representation("cover", json!("thumb"), false),
        representation("flash", json!("quick"), true),
    ]);
    assert_eq!(output[0], complete("media:general-art", "made"));
    assert_eq!(output[1], complete("media:general-art", "made"));
    assert_eq!(output[2], complete("media:brief-art", "soon"));
    assert_eq!(output[3], missing());
    let paths = |folder: &str, name: &str| {
        json!([
            format!("media:{folder}/telegram-local-file-6:{name}"),
            format!("media:{folder}/telegram-local-file-6:{name}"),
            format!("media:{folder}/{name}:scaled"),
            format!("media:{folder}/{name}:scaled")
        ])
    };
    assert_eq!(
        output[4],
        json!({"paths":paths("cache", "cover"),"data":missing()})
    );
    assert_eq!(
        output[5],
        json!({"paths":paths("cache", "cover"),"data":complete("media:cache/telegram-local-file-6:cover", "thumb")})
    );
    assert_eq!(
        output[6],
        json!({"paths":paths("short-cache", "flash"),"data":complete("media:short-cache/telegram-local-file-6:flash", "quick")})
    );
}

#[test]
fn resetting_the_storage_index_forgets_the_indexed_size() {
    let output = run(vec![
        json!({"op":"totals"}),
        json!({"op":"index","id":"indexed","size":9}),
        json!({"op":"totals"}),
        json!({"op":"resetIndex"}),
        json!({"op":"totals"}),
    ]);
    assert_eq!(output[0], json!([0, 0]));
    assert_eq!(output[1], json!([9, 0]));
    assert_eq!(output[2], json!([0, 0]));
}

#[test]
fn http_data_returns_only_successful_bodies_and_encodes_the_url_unless_preserved() {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    let server = std::thread::spawn(move || {
        let mut requests = Vec::new();
        for stream in listener.incoming().take(3) {
            let mut stream = stream.unwrap();
            let mut request = Vec::new();
            let mut chunk = [0u8; 1024];
            while !request.windows(4).any(|window| window == b"\r\n\r\n") {
                let count = stream.read(&mut chunk).unwrap();
                assert!(count > 0);
                request.extend_from_slice(&chunk[..count]);
            }
            let line = String::from_utf8(request)
                .unwrap()
                .lines()
                .next()
                .unwrap()
                .to_string();
            let status = if line.contains("missing") {
                "404 Not Found"
            } else {
                "200 OK"
            };
            write!(
                stream,
                "HTTP/1.1 {status}\r\nContent-Length: 5\r\nCache-Control: no-store\r\nConnection: close\r\n\r\nhello"
            )
            .unwrap();
            requests.push(line);
        }
        requests
    });
    let url = |path: &str| format!("http://127.0.0.1:{port}/{path}");
    let output = run(vec![
        json!({"op":"http","url":url("a%20b"),"preserve":false}),
        json!({"op":"http","url":url("a%20b"),"preserve":true}),
        json!({"op":"http","url":url("missing"),"preserve":false}),
    ]);
    assert_eq!(output[0], json!(["hello", "completed"]));
    assert_eq!(output[1], json!(["hello", "completed"]));
    assert_eq!(output[2], json!(["failed"]));
    assert_eq!(
        server.join().unwrap(),
        vec![
            "GET /a%2520b HTTP/1.1",
            "GET /a%20b HTTP/1.1",
            "GET /missing HTTP/1.1"
        ]
    );
}

#[test]
fn album_cover_is_requested_by_title_and_performer_and_joined_from_its_parts() {
    let head = vec![7u8; 131072];
    let output = run_with(
        json!({"upload.getWebFile":[web_file(&head), web_file(b"tail")]}),
        vec![json!({"op":"albumCover","title":"Song","performer":"Band","thumbnail":false})],
    );
    assert_eq!(
        output[0],
        json!([
            ["file", 131076, "0707070707070707..070707077461696c"],
            "completed"
        ])
    );
    let location = || vec![words(&[2]), blob(b"Song"), blob(b"Band")];
    assert_eq!(
        output[1],
        json!([web_request(location(), 0), web_request(location(), 131072)])
    );
}

#[test]
fn unavailable_album_cover_completes_with_an_empty_file_and_other_errors_fail() {
    let request =
        json!({"op":"albumCover","title":"","performer":"","thumbnail":true,"document":true});
    let output = run_with(
        json!({"upload.getWebFile":[{"error":"WEBFILE_NOT_AVAILABLE"},{"error":"LOCATION_INVALID"}]}),
        vec![
            request.clone(),
            json!({"op":"albumCover","title":"Only","performer":"","thumbnail":false}),
        ],
    );
    assert_eq!(output[0], json!([["file", 0, ""], "completed"]));
    let by_document = web_request(
        vec![
            words(&[5, 0x1abfb575]),
            long(71),
            long(72),
            blob(&[1, 2, 3]),
        ],
        0,
    );
    assert_eq!(output[1], json!([by_document]));
    assert_eq!(output[2], json!(["failed"]));
    assert_eq!(
        output[3],
        json!([
            by_document,
            web_request(vec![words(&[2]), blob(b"Only"), blob(b"")], 0)
        ])
    );
}

#[test]
fn pre_upload_sends_the_bytes_and_reports_completion() {
    let output = run_with(
        json!({"upload.saveFilePart":[{"value":words(&[0x997275b5])}]}),
        vec![json!({"op":"preUpload","id":44,"data":"abcdef"})],
    );
    assert_eq!(output[0], json!(true));
    assert_eq!(
        output[1],
        json!([format!(
            "{}|{}",
            hex(&words(&[0xb304a621])),
            hex(&[words(&[0]), blob(b"abcdef")].concat())
        )])
    );
}
