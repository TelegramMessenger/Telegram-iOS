use serde_json::{json, Value};

const ROUTES: &str = "01060b10151a1f24292e33383d42474c51565b60656a6f74797e83888d92979c18926730e3e8575492348d88ac59b2ab1b0bc2904dc074f7e628398c4162a7115f75056ec54d0134078f3b0bef7187796876e6ffdda528b7dbc058924e500d86bc8e3f50dfe570edaf6e5b45db7932eb9109cc3aca132f61d3e3bf626f7d8808cbed12439827bb02f35a195518dfa5a717b3f3238487abe4d1c78ab604ee95b32ea18151e2fab0cf75363ac3136581cdafe48d0d8efe445ec7f554cfaa5c12f9f5a01db28ee8bbb978ecc93850aba73ba4b064829dc1e99eaed91cb7dab4aefa362fed9d1c6656b94bdab7bb8e6fe7f72818502b72817ad62915dd38f948cef1";
const SINGLE: &str = "01060b10151a1f24292e33383d42474c51565b60656a6f74797e83888d92979c75ca9d545766cff9c139d29e1caed8fe28731d28c448935efb5f92dae7e6f92cf0fa29a2611355f6dfcbd657bc3989b50b81881c6b3f0e843f43e9a7a4027daeca3a6e8c43a8ad3dc3d91e2d87fd6a57362c5493ecfa89369881c72cf2c9b345d74ba9401ad6a95588dda3551119b58f64cfb091c47f535b69d78b245ec8fc185ebf91df93fc0d82866856608c955082b3046ffaed5dceca6faf3bb7c2f4ef617a5d398cdf1e2e21287b0cdc7e2a404cdc89b3023932c18c0e75bec4ef402877ae845a8597c81733674ab4c7929f40ef431579a39c9a1f75da7aca396cb6ca17";
const EXPIRED: &str = "01060b10151a1f24292e33383d42474c51565b60656a6f74797e83888d92979c4680d8fce48b60a180ce3871e9bd63db798d8b25acf178dba89fcfb603f2e57b214bae83d8d69e03ae90a6f04f2d8a946495755954950b32f1daf20db9dce01fd1c1fcb1b8b03d70dcea3f4861b9e87e19297036b89a40c2d687f1bd670333138111c4ef3cd031b844740644464311499a8d61c4171a5bc4f1f90f43c0bf3e3295b1930e95dda35c293aadcf8d70dc30b26ee40613c786235a9d974a5954be5041401227af4fe3d02060f2111ccccbc4dc978c8cdc085fc100599375768e8a0df0dab9b3b441cbcfa94358eab1c08daf6730fb9a03613ae90e25a80a2eac5667";
const FUTURE: &str = "01060b10151a1f24292e33383d42474c51565b60656a6f74797e83888d92979c996a40282af397289a4166f4762c31ba6c2b103bb116b7a0b9c0c2fcd616988e1103545bc658714c620b0a7dabfa3c562c52f5bc6efde7b1d287c29b7855959d70fc32eb732f0789a640dd21c947bf7b0667c9c17346b7ea616f79de19c3d45f42d6ca8146fd4fe34084423ed50ff6c15717eaf173e9cdfb1a5c72aa3be576ee01058b55bf0c0c23f8acdc2b6fa4b26b9ee9c532047d2999e70d2b7a3d2e109f626907a91331b7ad1c7f42412e4392ce68bf49ebe4cda78fea01589312660c1d7e1c27e77f71f41d29e69d23f6ed9f2d120a5c94655beba68720a3b4f4ccfb7b";
const CORRUPT: &str = "01060b10151a1f24292e33383d42474c51565b60656a6f74797e83888d92979c75ca9d545766cff9c139d29e1caed8fe28731d28c448935efb5f92dae7e6f92cf0fa29a2611355f6dfcbd657bc3989b50b81881c6b3f0e843f43e9a7a4027daeca3a6e8c43a8ad3dc3d91e2d87fd6a57362c5493ecfa89369881c72cf2c9b345d74ba9401ad6a95588dda3551119b58f64cfb091c47f535b69d78b245ec8fc185ebf91df93fc0d82866856608c955082b3046ffaed5dceca6faf3bb7c2f4ef617a5d398cdf1e2e21287b0cdc7e2a404cdc89b3023932c18c0e75bec4ef402877ae845a8597c81733674ab4c7929f40ef431579a39c9a1f75da7aca396cb6ca16";

const PHONE: &str = "79990000000";
const GET_CONFIG: &str = "6b18f9c4";

fn run(steps: Vec<(Vec<Value>, Value)>) {
    super::require_linked_backend();
    let mut actions = vec![json!(["enable", PHONE])];
    let mut expected = Vec::new();
    for (step, row) in steps {
        actions.extend(step);
        actions.push(json!(["take"]));
        expected.push(row);
    }
    let out = crate::common::batch("linked-net_backup", &[json!({"actions": actions})]);
    let trace = out[0].as_array().unwrap();
    assert_eq!(trace.len(), expected.len());
    for (index, (row, expected)) in trace.iter().zip(&expected).enumerate() {
        assert_eq!(row, expected, "step {index}");
    }
}

fn pattern(length: usize) -> Vec<u8> {
    (0..length).map(|n| ((n * 7 + 3) % 256) as u8).collect()
}

fn base64(bytes: &[u8]) -> String {
    let table = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::new();
    for chunk in bytes.chunks(3) {
        let mut value = 0u32;
        for (index, byte) in chunk.iter().enumerate() {
            value |= u32::from(*byte) << (16 - 8 * index);
        }
        for index in 0..4 {
            if index <= chunk.len() {
                out.push(table[((value >> (18 - 6 * index)) & 63) as usize] as char);
            } else {
                out.push('=');
            }
        }
    }
    out
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn answers(parts: &[String]) -> String {
    json!({"Answer": parts.iter().map(|part| json!({"data": part})).collect::<Vec<_>>()})
        .to_string()
}

fn split_answer() -> String {
    let encoded = base64(&pattern(256));
    let (long, short) = encoded.split_at(250);
    answers(&[format!("\"{short}\""), format!("\"{long}\"")])
}

fn dns() -> Value {
    json!([
        "dns",
        "https",
        "dns.google.com",
        "/resolve",
        "tapv3.stel.com",
        "16",
        36,
        3
    ])
}

fn x() -> Value {
    json!(["x", hex(&pattern(256))])
}

fn start(name: &str, value: &str) -> Vec<Value> {
    vec![
        json!(["value", value]),
        json!(["serve", split_answer()]),
        json!(["discover", name]),
    ]
}

fn engine(index: i64, ip: &str, port: i64, secret: &str, dc: i64) -> Vec<Value> {
    vec![
        json!([
            "engine",
            index,
            true,
            false,
            true,
            [[dc.to_string(), ip, port, secret, false, false, false, false]]
        ]),
        json!(["activate", index]),
        json!(["session", index, dc, [dc, false, false], false, false]),
        json!(["add", index, GET_CONFIG]),
        json!(["paused", index, false]),
    ]
}

fn teardown(index: i64) -> Vec<Value> {
    vec![json!(["stop", index]), json!(["deactivate", index])]
}

fn int(value: u32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn string(value: &[u8]) -> Vec<u8> {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value);
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn config(options: &[(u32, u32, &str, u32)]) -> String {
    let mut out = int(0xcc1a241e);
    out.extend(int(0));
    out.extend(int(1));
    out.extend(int(2));
    out.extend(int(0xbc799737));
    out.extend(int(2));
    out.extend(int(0x1cb5c415));
    out.extend(int(options.len() as u32));
    for (flags, id, ip, port) in options {
        out.extend(int(0x18b7a10d));
        out.extend(int(*flags));
        out.extend(int(*id));
        out.extend(string(ip.as_bytes()));
        out.extend(int(*port));
        if flags & (1 << 10) != 0 {
            out.extend(string(&[0xdd, 5, 6]));
        }
    }
    out.extend(string(b"txt.example"));
    for _ in 0..17 {
        out.extend(int(1));
    }
    for _ in 0..4 {
        out.extend(int(1));
    }
    out.extend(string(b"https://t.me/"));
    for _ in 0..3 {
        out.extend(int(1));
    }
    hex(&out)
}

fn joined(parts: Vec<Vec<Value>>) -> Value {
    Value::Array(parts.into_iter().flatten().collect())
}

#[test]
fn a_backup_record_is_reassembled_and_its_routes_are_tried_two_seconds_apart() {
    let mut first = start("a", ROUTES);
    first.push(json!(["await", 7]));
    run(vec![
        (
            first,
            joined(vec![
                vec![dns(), x()],
                engine(0, "149.154.167.91", 8443, "ee010203", 4),
            ]),
        ),
        (
            vec![json!(["fail", 0]), json!(["await", 8])],
            joined(vec![
                vec![json!(["retry", false])],
                teardown(0),
                engine(1, "149.154.167.92", 443, "-", 4),
            ]),
        ),
        (
            vec![
                json!([
                    "succeed",
                    1,
                    config(&[
                        (2, 2, "149.154.167.51", 443),
                        (1 << 2 | 1 << 3 | 1 << 4, 2, "149.154.167.52", 80),
                        (1 << 10, 5, "91.108.56.100", 5222),
                    ])
                ]),
                json!(["addresses", 2]),
                json!(["addresses", 5]),
                json!(["addresses", 4]),
                json!(["dispose", "a"]),
            ],
            joined(vec![
                teardown(1),
                vec![
                    json!([
                        "addresses",
                        2,
                        [
                            ["149.154.167.51", 443, "-", true, false, false, false],
                            ["149.154.167.52", 80, "-", false, true, true, true]
                        ]
                    ]),
                    json!([
                        "addresses",
                        5,
                        [["91.108.56.100", 5222, "dd0506", false, false, false, false]]
                    ]),
                    json!(["addresses", 4, []]),
                ],
            ]),
        ),
    ]);
}

#[test]
fn an_empty_config_changes_nothing_and_disposing_stops_the_route() {
    let mut first = start("a", SINGLE);
    first.push(json!(["await", 7]));
    run(vec![
        (
            first,
            joined(vec![
                vec![dns(), x()],
                engine(0, "149.154.167.40", 443, "-", 2),
            ]),
        ),
        (
            vec![
                json!(["succeed", 0, config(&[])]),
                json!(["addresses", 2]),
                json!(["dispose", "a"]),
                json!(["await", 3]),
            ],
            joined(vec![teardown(0), vec![json!(["addresses", 2, []])]]),
        ),
        (
            {
                let mut actions = start("b", SINGLE);
                actions.push(json!(["await", 7]));
                actions.push(json!(["dispose", "b"]));
                actions
            },
            joined(vec![
                vec![dns(), x()],
                engine(1, "149.154.167.40", 443, "-", 2),
                vec![json!(["cancel", 1])],
                teardown(1),
            ]),
        ),
    ]);
}

#[test]
fn expired_future_and_unreadable_answers_contact_no_route() {
    let quiet = |name: &str, value: &str, body: String, events: Vec<Value>| {
        let count = events.len();
        (
            vec![
                json!(["value", value]),
                json!(["serve", body]),
                json!(["discover", name]),
                json!(["await", count]),
                json!(["settle", 0.3]),
                json!(["dispose", name]),
            ],
            Value::Array(events),
        )
    };
    run(vec![
        quiet("expired", EXPIRED, split_answer(), vec![dns(), x()]),
        quiet("future", FUTURE, split_answer(), vec![dns(), x()]),
        quiet("corrupt", CORRUPT, split_answer(), vec![dns(), x()]),
        quiet(
            "short",
            SINGLE,
            answers(&[base64(&pattern(255))]),
            vec![dns()],
        ),
        quiet(
            "oversized",
            SINGLE,
            format!("{}{}", split_answer(), " ".repeat(65536)),
            vec![dns()],
        ),
        quiet(
            "unanswered",
            SINGLE,
            "{\"Status\":0}".to_string(),
            vec![dns()],
        ),
        quiet("offline", SINGLE, "error".to_string(), vec![dns()]),
    ]);
}

#[test]
fn disposing_discovery_cancels_the_pending_lookup() {
    run(vec![(
        vec![
            json!(["serve", "hold"]),
            json!(["discover", "a"]),
            json!(["await", 1]),
            json!(["dispose", "a"]),
            json!(["await", 2]),
        ],
        json!([dns(), ["stopped"]]),
    )]);
}
