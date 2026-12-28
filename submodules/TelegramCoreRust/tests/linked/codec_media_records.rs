use super::wire::*;
use super::SUITE;
use serde_json::{json, Value};

pub fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

pub fn made(input: Value) -> Value {
    super::super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

pub fn kept(kind: &str, records: &[Rec]) -> Vec<Value> {
    let out = run(kind, records, &["bytes", "probe"]);
    assert_eq!(out["bytes"], hexes(records), "{kind}");
    out["probe"].as_array().unwrap().clone()
}

pub fn recoded(kind: &str, cases: &[(Rec, Rec)]) {
    let inputs: Vec<Rec> = cases.iter().map(|x| x.0.clone()).collect();
    let expected: Vec<Rec> = cases.iter().map(|x| x.1.clone()).collect();
    let out = run(kind, &inputs, &["bytes"]);
    assert_eq!(out["bytes"], hexes(&expected), "{kind}");
}

pub fn equality(kind: &str, base: &Rec, changes: &[(&'static str, V)], equal: &[&str]) {
    let mut records = vec![base.clone(), base.clone()];
    records.extend(
        changes
            .iter()
            .map(|(key, value)| with(base, key, value.clone())),
    );
    let out = run(kind, &records, &["same"]);
    let expected: Vec<Value> = [true, true]
        .into_iter()
        .chain(changes.iter().map(|x| equal.contains(&x.0)))
        .map(|x| match out["same"][0] {
            Value::Array(_) => json!([x, x]),
            _ => json!(x),
        })
        .collect();
    assert_eq!(out["same"], json!(expected), "{kind}");
}

pub fn facts(id: Value, peers: Value, updates: bool) -> Value {
    json!({
        "id": id, "peerIds": peers, "foreign": false, "self": [true, true], "updates": updates
    })
}

pub fn picked(probe: &Value) -> Value {
    facts(
        probe["id"].clone(),
        probe["peerIds"].clone(),
        probe["updates"].as_bool().unwrap(),
    )
}

pub fn image(id: i64) -> V {
    o("TelegramMediaImage", image_record(id))
}

pub fn full(media: V) -> Rec {
    vec![("t", i(1)), ("media", media)]
}

pub fn web_file(resource: &str, mime: &str, size: i32, attributes: Vec<Rec>) -> Rec {
    vec![
        (
            "r",
            o(
                "LocalFileMediaResource",
                vec![
                    ("f", l(resource.len() as i64)),
                    ("sr", b(false)),
                    ("s64", V::Nil),
                ],
            ),
        ),
        ("mt", s(mime)),
        ("s", i(size)),
        (
            "at",
            oa(attributes
                .into_iter()
                .map(|x| ("TelegramMediaFileAttribute", x))
                .collect()),
        ),
    ]
}

pub fn video() -> Rec {
    vec![
        ("t", i(4)),
        ("dur", real(1.5)),
        ("w", i(3)),
        ("h", i(4)),
        ("f", i(1)),
        ("prs", V::Nil),
        ("ct", V::Nil),
        ("vc", V::Nil),
        ("dm", V::Nil),
    ]
}

pub fn rebuilt(kind: &str, record: Rec, other: Rec, same: bool) -> Value {
    let out = made(json!({
        "made": "rebuilt",
        "type": kind,
        "records": [hex(&record), hex(&other)]
    }));
    assert_eq!(out[0], json!(hex(&record)), "{kind}");
    assert_eq!(out[1], json!(true), "{kind}");
    assert_eq!(out[2], json!(same), "{kind}");
    out
}
