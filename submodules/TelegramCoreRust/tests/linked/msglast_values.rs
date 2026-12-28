use serde_json::{json, Value};

type Bytes = Vec<u8>;

const AREA: i32 = -585853114;
const COORDINATES: i32 = -2144204649;
const VENUE: i32 = 698241376;
const REACTION: i32 = 895494853;
const MESSAGE_ID: i32 = 1972328745;
const PEER_ID: i32 = -1678405400;
const MAP_VENUE: i32 = 597738840;
const MAP_ADDRESS: i32 = -1906598749;

fn key(name: &str, kind: u8) -> Bytes {
    let mut out = vec![name.len() as u8];
    out.extend_from_slice(name.as_bytes());
    out.push(kind);
    out
}

fn int(name: &str, value: i32) -> Bytes {
    [key(name, 0), value.to_le_bytes().to_vec()].concat()
}

fn long(name: &str, value: i64) -> Bytes {
    [key(name, 1), value.to_le_bytes().to_vec()].concat()
}

fn double(name: &str, value: f64) -> Bytes {
    [key(name, 3), value.to_le_bytes().to_vec()].concat()
}

fn sized(value: &[u8]) -> Bytes {
    [(value.len() as i32).to_le_bytes().to_vec(), value.to_vec()].concat()
}

fn text(name: &str, value: &str) -> Bytes {
    [key(name, 4), sized(value.as_bytes())].concat()
}

fn data(name: &str, value: &[u8]) -> Bytes {
    [key(name, 10), sized(value)].concat()
}

fn nil(name: &str) -> Bytes {
    key(name, 11)
}

fn object(name: &str, hash: i32, fields: &[Bytes]) -> Bytes {
    [
        key(name, 5),
        hash.to_le_bytes().to_vec(),
        sized(&fields.concat()),
    ]
    .concat()
}

fn coordinates(values: [f64; 5], radius: Option<f64>) -> Bytes {
    let mut fields = ["x", "y", "width", "height", "rotation"]
        .iter()
        .zip(values)
        .map(|(name, value)| double(name, value))
        .collect::<Vec<_>>();
    if let Some(radius) = radius {
        fields.push(double("cornerRadius", radius));
    }
    object("coordinates", COORDINATES, &fields)
}

fn area(kind: i32, rest: &[Bytes]) -> Bytes {
    let mut fields = vec![int("type", kind)];
    fields.extend_from_slice(rest);
    object("a", AREA, &fields)
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-msglast_values", &[input]).remove(0)
}

const PLAIN: [f64; 5] = [1.0, 2.0, 3.0, 4.0, 5.0];

fn plain() -> Bytes {
    coordinates(PLAIN, None)
}

fn at() -> Value {
    json!([1, 2, 3, 4, 5, null])
}

#[test]
fn story_media_areas_keep_their_stored_layout_and_read_back_equal() {
    let rounded = json!([1.5, 2.5, 3.5, 4.5, 90, 0.25]);
    let peer = 8_589_934_597_i64;
    let spec = |kind: &str, extra: Value| {
        let mut value = json!({"kind": kind, "at": at()});
        for (name, field) in extra.as_object().unwrap() {
            value[name] = field.clone();
        }
        value
    };
    let observed = run(json!({"do": "areas", "areas": [
        {"kind": "venue", "at": rounded, "lat": 25.5, "lon": -55.25,
         "venue": ["Cafe", "Main", "foursquare", "v1", "food"],
         "address": ["AE", "DXB", "Dubai", "Road"], "query": 7, "result": "r1"},
        spec("venue", json!({"lat": 0.0, "lon": 1.0, "venue": ["T", null, null, null, null], "address": ["AE", null, null, null], "query": null, "result": null})),
        spec("venue", json!({"lat": 0.0, "lon": 1.0, "venue": null, "address": null, "query": null, "result": null})),
        spec("reaction", json!({"reaction": "ok", "dark": true, "flipped": false})),
        spec("reaction", json!({"reaction": 5_000_000_000_i64, "dark": false, "flipped": true})),
        spec("reaction", json!({"reaction": "stars", "dark": true, "flipped": true})),
        spec("message", json!({"message": [peer, 0, 42]})),
        spec("link", json!({"url": "https://t.me/a"})),
        spec("weather", json!({"emoji": "sun", "temperature": -3.5, "color": -1})),
        spec("gift", json!({"slug": "Gift-1"})),
    ]}));
    let venue_object = |fields: &[Bytes]| object("_", MAP_VENUE, fields);
    let address_object = |fields: &[Bytes]| object("_", MAP_ADDRESS, fields);
    let venue_full = venue_object(&[
        text("ti", "Cafe"),
        text("ad", "Main"),
        text("pr", "foursquare"),
        text("id", "v1"),
        text("ty", "food"),
    ]);
    let address_full = address_object(&[
        text("gp_co", "AE"),
        text("gp_sta", "DXB"),
        text("gp_ci", "Dubai"),
        text("gp_str", "Road"),
    ]);
    let venue_bare = venue_object(&[text("ti", "T"), nil("ad"), nil("pr"), nil("id"), nil("ty")]);
    let address_bare = address_object(&[text("gp_co", "AE")]);
    let venue_area = |coordinates: Bytes, fields: &[Bytes]| {
        area(0, &[coordinates, object("value", VENUE, fields)])
    };
    let reaction = |value: Bytes, flags: i32| {
        area(
            1,
            &[
                plain(),
                object("value", REACTION, &[value]),
                int("flags", flags),
            ],
        )
    };
    let expected = [
        (
            venue_area(
                coordinates([1.5, 2.5, 3.5, 4.5, 90.0], Some(0.25)),
                &[
                    double("latitude", 25.5),
                    double("longitude", -55.25),
                    data("venue", &venue_full),
                    data("address", &address_full),
                    long("queryId", 7),
                    text("resultId", "r1"),
                ],
            ),
            json!([
                "venue",
                rounded,
                25.5,
                -55.25,
                ["Cafe", "Main", "foursquare", "v1", "food"],
                ["AE", "DXB", "Dubai", "Road"],
                7,
                "r1"
            ]),
        ),
        (
            venue_area(
                plain(),
                &[
                    double("latitude", 0.0),
                    double("longitude", 1.0),
                    data("venue", &venue_bare),
                    data("address", &address_bare),
                ],
            ),
            json!([
                "venue",
                at(),
                0,
                1,
                ["T", null, null, null, null],
                ["AE", null, null, null],
                null,
                null
            ]),
        ),
        (
            venue_area(
                plain(),
                &[double("latitude", 0.0), double("longitude", 1.0)],
            ),
            json!(["venue", at(), 0, 1, null, null, null, null]),
        ),
        (
            reaction(text("v", "ok"), 1),
            json!(["reaction", at(), "ok", 1]),
        ),
        (
            reaction(long("cfid", 5_000_000_000), 2),
            json!(["reaction", at(), 5_000_000_000_i64, 2]),
        ),
        (
            reaction(long("star", 0), 3),
            json!(["reaction", at(), "stars", 3]),
        ),
        (
            area(
                2,
                &[
                    plain(),
                    object(
                        "value",
                        MESSAGE_ID,
                        &[
                            object("peerId", PEER_ID, &[long("iv", peer)]),
                            int("namespace", 0),
                            int("id", 42),
                        ],
                    ),
                ],
            ),
            json!(["message", at(), [peer, 0, 42]]),
        ),
        (
            area(3, &[plain(), text("value", "https://t.me/a")]),
            json!(["link", at(), "https://t.me/a"]),
        ),
        (
            area(
                4,
                &[
                    plain(),
                    text("value", "sun"),
                    double("temperature", -3.5),
                    int("color", -1),
                ],
            ),
            json!(["weather", at(), "sun", -3.5, -1]),
        ),
        (
            area(5, &[plain(), text("value", "Gift-1")]),
            json!(["gift", at(), "Gift-1"]),
        ),
    ];
    let expected = expected
        .into_iter()
        .map(|(bytes, shown)| json!([bytes, shown, true]))
        .collect::<Vec<_>>();
    for (index, (seen, wanted)) in observed
        .as_array()
        .unwrap()
        .iter()
        .zip(&expected)
        .enumerate()
    {
        assert_eq!(seen, wanted, "area {index}");
    }
    assert_eq!(observed.as_array().unwrap().len(), expected.len());
}

#[test]
fn older_or_unknown_media_area_records_decode_with_defaults_or_not_at_all() {
    let observed = run(json!({"do": "decode", "records": [
        area(1, &[plain(), object("value", REACTION, &[text("v", "a")])]),
        area(4, &[plain(), text("value", "rain"), double("temperature", 2.0)]),
        area(6, &[plain(), text("value", "x")]),
        area(3, &[plain()]),
        area(3, &[text("value", "u")]),
    ]}));
    assert_eq!(
        observed,
        json!([
            ["reaction", at(), "a", 0],
            ["weather", at(), "rain", 2, 0],
            null,
            null,
            null,
        ])
    );
}

#[test]
fn engine_messages_expose_the_stored_message_and_compare_selected_fields() {
    let unequal = [
        "id",
        "globallyUniqueId",
        "groupingKey",
        "groupInfo",
        "threadId",
        "timestamp",
        "flags",
        "tags",
        "globalTags",
        "localTags",
        "forwardInfo",
        "author",
        "text",
        "media",
        "associatedThreadInfo",
        "attributeCount",
        "stableVersion",
    ];
    let mut variants = unequal.map(|name| json!([name])).to_vec();
    variants.extend([
        json!(["stableId"]),
        json!(["hiddenEdit"]),
        json!(["sourceOutgoing"]),
        json!(["photo"]),
        json!([]),
    ]);
    let observed = run(json!({"do": "message", "variants": variants}));
    let derived = json!([
        false,
        [["builtin(\"y\")", 2]],
        false,
        false,
        1,
        true,
        true,
        true,
        80,
        90,
        3,
        70,
        "s"
    ]);
    assert_eq!(
        observed["base"],
        json!({
            "ids": [11, 2, 10, 5, 100, 200, 7, 40, 1000],
            "flags": [4, 1, 1, 1, [[1, 2]]],
            "content": [50, 20, "text", true, 7, ["TelegramMediaDice"], 1],
            "related": [[20], [20], [1], [1], [4], "t", [2], 1000, 5],
            "derived": derived,
        })
    );
    let mut expected = vec![json!([false, false]); unequal.len()];
    expected.extend(vec![json!([true, true]); 3]);
    expected.push(json!([false, false]));
    expected.push(json!([true, true]));
    assert_eq!(observed["variants"], json!(expected));
    assert_eq!(observed["wrapped"], json!(true));
    assert_eq!(observed["topic"], json!(2_147_483_646));
    let derived_of = |name: &str| {
        let index = variants.iter().position(|x| x == &json!([name])).unwrap();
        observed["derived"][index].clone()
    };
    assert_eq!(derived_of("hiddenEdit")[11], json!(null));
    assert_eq!(derived_of("sourceOutgoing")[7], json!(false));
    assert_eq!(derived_of("photo")[0], json!(true));
}
