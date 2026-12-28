use serde_json::{json, Value};

type Bytes = Vec<u8>;
const SETTINGS: &str = "agent.getSettings";
const PROVIDERS: &str = "agent.getProviders";
const MODELS: &str = "agent.getModels";
const CONNECT: &str = "agent.connect";
const DISCONNECT: &str = "agent.disconnect";
const ACTIVE: &str = "agent.setActiveProvider";
const MODEL: &str = "agent.setModel";
const EFFORT: &str = "agent.setEffort";

fn run(steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs = [json!({ "steps": steps })];
    let mut outputs = crate::common::batch("linked-resources_agent", &inputs);
    outputs.remove(0).as_array().unwrap().clone()
}
fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    let data = value.as_bytes();
    assert!(data.len() < 254);
    let mut result = vec![data.len() as u8];
    result.extend_from_slice(data);
    result.resize((result.len() + 3) & !3, 0);
    result
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn hex(data: &[u8]) -> String {
    data.iter().map(|byte| format!("{byte:02x}")).collect()
}
fn reply(data: Bytes) -> Value {
    json!({ "value": data })
}
fn failure(message: &str) -> Value {
    json!({ "error": message })
}
fn enqueue(method: &str, replies: &[Value]) -> Value {
    json!({"op":"enqueue","method":method,"replies":replies})
}
fn requests(method: &str) -> Value {
    json!({"op":"requests","method":method})
}
fn sent(method: &str, count: u32) -> Value {
    json!({"op":"awaitRequests","method":method,"count":count})
}
fn states(count: u32) -> Value {
    json!({"op":"states","count":count})
}
fn call(name: &str, value: &str) -> Value {
    json!({"op":"call","name":name,"value":value})
}
fn op(name: &str) -> Value {
    json!({ "op": name })
}
fn key_bytes(provider: &str, last: &str, date: u32) -> Bytes {
    [
        words(&[0x784d7e10]),
        text(provider),
        text(last),
        words(&[date]),
    ]
    .concat()
}
fn settings_bytes(
    keys: &[Bytes],
    active: Option<&str>,
    model: Option<&str>,
    name: Option<&str>,
    effort: Option<&str>,
    supported: bool,
) -> Bytes {
    let optional = [active, model, name, effort];
    let mut flags = (supported as u32) << 4;
    for (index, value) in optional.iter().enumerate() {
        if value.is_some() {
            flags |= 1 << index;
        }
    }
    let mut data = [words(&[0x41ff3dd7, flags]), vector(keys)].concat();
    for value in optional.into_iter().flatten() {
        data.extend(text(value));
    }
    data
}
fn chosen(model: &str) -> Bytes {
    settings_bytes(&[], None, Some(model), None, None, false)
}
fn chosen_value(model: &str) -> Value {
    json!([[], null, model, null, null, false])
}
fn full_settings() -> Bytes {
    settings_bytes(
        &[
            key_bytes("openai", "ab12", 100),
            key_bytes("acme", "zz99", 200),
        ],
        Some("openai"),
        Some("m-1"),
        Some("Model One"),
        Some("expert"),
        true,
    )
}
fn full_value() -> Value {
    json!([
        [["openai", "ab12", 100], ["acme", "zz99", 200]],
        "openai",
        "m-1",
        "Model One",
        "expert",
        true
    ])
}
fn empty_value() -> Value {
    json!([[], null, null, null, null, false])
}
fn empty_settings() -> Bytes {
    settings_bytes(&[], None, None, None, None, false)
}
fn provider_bytes(id: &str, searchable: bool, icon: Option<i64>) -> Bytes {
    let flags = searchable as u32 | ((icon.is_some() as u32) << 1);
    let mut data = [
        words(&[0x47327c87, flags]),
        text(id),
        text(&format!("{id} title")),
        text(&format!("{id} vendor")),
        text(&format!("https://{id}.example")),
    ]
    .concat();
    if let Some(icon) = icon {
        data.extend(long(icon));
    }
    data
}
fn provider_value(id: &str, searchable: bool, icon: Option<i64>) -> Value {
    json!([
        id,
        format!("{id} title"),
        format!("{id} vendor"),
        format!("https://{id}.example"),
        searchable,
        icon
    ])
}
fn providers_bytes(hash: i64, providers: &[Bytes]) -> Bytes {
    [words(&[0x872297f2]), long(hash), vector(providers)].concat()
}
fn not_modified() -> Bytes {
    words(&[0x43f756ad])
}
fn providers_request(hash: i64) -> String {
    hex(&[words(&[0xce0e7413]), long(hash)].concat())
}

fn key_name(key: &str) -> Bytes {
    let mut data = vec![key.len() as u8];
    data.extend_from_slice(key.as_bytes());
    data
}
fn stored_int(key: &str, value: i32) -> Bytes {
    [key_name(key), vec![0], value.to_le_bytes().to_vec()].concat()
}
fn stored_long(key: &str, value: i64) -> Bytes {
    [key_name(key), vec![1], long(value)].concat()
}
fn stored_bool(key: &str, value: bool) -> Bytes {
    [key_name(key), vec![2, value as u8]].concat()
}
fn stored_text(key: &str, value: &str) -> Bytes {
    [
        key_name(key),
        vec![4],
        words(&[value.len() as u32]),
        value.as_bytes().to_vec(),
    ]
    .concat()
}
fn type_hash(name: &str) -> u32 {
    let data = name.as_bytes();
    let mix = |word: u32| {
        word.wrapping_mul(0xcc9e2d51)
            .rotate_left(15)
            .wrapping_mul(0x1b873593)
    };
    let mut hash = (-137723950i32) as u32;
    let mut chunks = data.chunks_exact(4);
    for chunk in &mut chunks {
        hash ^= mix(u32::from_le_bytes(chunk.try_into().unwrap()));
        hash = hash
            .rotate_left(13)
            .wrapping_mul(5)
            .wrapping_add(0xe6546b64);
    }
    let tail = chunks.remainder();
    if !tail.is_empty() {
        let mut word = [0u8; 4];
        word[..tail.len()].copy_from_slice(tail);
        hash ^= mix(u32::from_le_bytes(word));
    }
    hash ^= data.len() as u32;
    hash ^= hash >> 16;
    hash = hash.wrapping_mul(0x85ebca6b);
    hash ^= hash >> 13;
    hash = hash.wrapping_mul(0xc2b2ae35);
    hash ^ (hash >> 16)
}
fn stored_body(name: &str, object: &[u8]) -> Bytes {
    [
        words(&[type_hash(name), object.len() as u32]),
        object.to_vec(),
    ]
    .concat()
}
fn stored_objects(key: &str, name: &str, objects: &[Bytes]) -> Bytes {
    let mut data = [key_name(key), vec![8], words(&[objects.len() as u32])].concat();
    for object in objects {
        data.extend(stored_body(name, object));
    }
    data
}
fn stored_root(name: &str, object: &[u8]) -> String {
    hex(&[key_name("_"), vec![5], stored_body(name, object)].concat())
}
fn stored_full_settings() -> String {
    let keys = [("openai", "ab12", 100), ("acme", "zz99", 200)].map(|(provider, last, date)| {
        [
            stored_text("provider", provider),
            stored_text("keyLast4", last),
            stored_int("dateConnected", date),
        ]
        .concat()
    });
    let fields = [
        stored_objects("keys", "EngineAgentProviderKey", &keys),
        stored_text("activeProvider", "openai"),
        stored_text("model", "m-1"),
        stored_text("modelName", "Model One"),
        stored_text("effortValue", "expert"),
        stored_bool("supportsEffort", true),
    ]
    .concat();
    stored_root("EngineAgentSettings", &fields)
}
fn stored_providers(hash: i64) -> String {
    let first = [
        stored_text("id", "openai"),
        stored_text("title", "openai title"),
        stored_text("vendor", "openai vendor"),
        stored_text("keyUrl", "https://openai.example"),
        stored_bool("modelsSearchable", true),
        stored_long("iconEmojiId", 5_000_000_001),
    ]
    .concat();
    let second = [
        stored_text("id", "acme"),
        stored_text("title", "acme title"),
        stored_text("vendor", "acme vendor"),
        stored_text("keyUrl", "https://acme.example"),
        stored_bool("modelsSearchable", false),
    ]
    .concat();
    let fields = [
        stored_long("hash", hash),
        stored_objects("providers", "EngineAgentProvider", &[first, second]),
    ]
    .concat();
    stored_root("CachedAgentProviders", &fields)
}
fn two_providers(hash: i64) -> Bytes {
    providers_bytes(
        hash,
        &[
            provider_bytes("openai", true, Some(5_000_000_001)),
            provider_bytes("acme", false, None),
        ],
    )
}
fn two_provider_values() -> Value {
    json!([
        provider_value("openai", true, Some(5_000_000_001)),
        provider_value("acme", false, None)
    ])
}

#[test]
fn settings_requests_send_their_arguments_and_store_the_reply() {
    let output = run(vec![
        op("availability"),
        op("context"),
        sent(SETTINGS, 1),
        enqueue(SETTINGS, &[reply(full_settings())]),
        call("settings", ""),
        op("stored"),
        enqueue(CONNECT, &[reply(empty_settings())]),
        json!({"op":"call","name":"connect","value":"openai","key":"sk-secret"}),
        enqueue(CONNECT, &[reply(chosen("c2"))]),
        json!({"op":"call","name":"connect","value":"acme","key":"k2","direct":true}),
        enqueue(DISCONNECT, &[reply(chosen("d1")), reply(chosen("d2"))]),
        call("disconnect", "openai"),
        json!({"op":"call","name":"disconnect","value":"acme","direct":true}),
        enqueue(ACTIVE, &[reply(chosen("a1")), reply(chosen("a2"))]),
        call("active", "openai"),
        json!({"op":"call","name":"active","value":"acme","direct":true}),
        enqueue(MODEL, &[reply(chosen("m-2"))]),
        call("model", "m-2"),
        enqueue(EFFORT, &[reply(full_settings())]),
        call("effort", "ultra"),
        op("stored"),
        requests(SETTINGS),
        requests(CONNECT),
        requests(DISCONNECT),
        requests(ACTIVE),
        requests(MODEL),
        requests(EFFORT),
    ]);
    let get = hex(&words(&[0xfb0f9757]));
    let connect = |provider: &str, key: &str| {
        hex(&[words(&[0xff2471ec]), text(provider), text(key)].concat())
    };
    let one = |id: u32, value: &str| hex(&[words(&[id]), text(value)].concat());
    let expected = vec![
        json!([true, ["fast", "medium", "expert", "ultra"]]),
        json!(1),
        json!([full_value(), "completed"]),
        json!([stored_full_settings(), null]),
        json!([empty_value(), "completed"]),
        json!([chosen_value("c2"), "completed"]),
        json!([chosen_value("d1"), "completed"]),
        json!([chosen_value("d2"), "completed"]),
        json!([chosen_value("a1"), "completed"]),
        json!([chosen_value("a2"), "completed"]),
        json!([chosen_value("m-2"), "completed"]),
        json!([full_value(), "completed"]),
        json!([stored_full_settings(), null]),
        json!([get.clone(), get]),
        json!([connect("openai", "sk-secret"), connect("acme", "k2")]),
        json!([one(0x9abcf719, "openai"), one(0x9abcf719, "acme")]),
        json!([one(0xbcb25188, "openai"), one(0xbcb25188, "acme")]),
        json!([one(0x217e5447, "m-2")]),
        json!([one(0x78f1d2c7, "ultra")]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn server_errors_map_to_agent_errors_and_leave_the_cache_alone() {
    let names = [
        ("AGENT_NOT_AVAILABLE", "notAvailable"),
        ("AGENT_KEY_INVALID", "keyInvalid"),
        ("AGENT_KEY_MISSING", "keyMissing"),
        ("AGENT_PROVIDER_UNAVAILABLE", "providerUnavailable"),
        ("AGENT_PROVIDER_INVALID", "providerInvalid"),
        ("AGENT_MODEL_INVALID", "modelInvalid"),
        ("AGENT_EFFORT_INVALID", "effortInvalid"),
        ("SOMETHING_ELSE", "generic"),
        ("FLOOD_WAIT_3", "generic"),
    ];
    let mut steps = vec![op("context"), sent(SETTINGS, 1)];
    for (error, _) in names {
        steps.push(enqueue(MODEL, &[failure(error)]));
        steps.push(call("model", "m"));
    }
    steps.push(op("stored"));
    let mut expected = vec![json!(1)];
    expected.extend(names.map(|(_, name)| json!([name])));
    expected.push(json!([null, null]));
    assert_eq!(run(steps), expected);
}

#[test]
fn a_refresh_that_lost_the_race_returns_the_newer_cached_settings() {
    let output = run(vec![
        op("context"),
        sent(SETTINGS, 1),
        enqueue(SETTINGS, &[json!({"gate":"late","value":chosen("stale")})]),
        json!({"op":"begin","id":"first","name":"settings"}),
        sent(SETTINGS, 2),
        enqueue(MODEL, &[reply(chosen("newer"))]),
        call("model", "newer"),
        json!({"op":"release","gate":"late"}),
        json!({"op":"finish","id":"first"}),
        enqueue(SETTINGS, &[reply(chosen("fresh"))]),
        call("settings", ""),
        enqueue(
            MODEL,
            &[json!({"gate":"model","value":chosen("late-change")})],
        ),
        json!({"op":"begin","id":"second","name":"model","value":"x"}),
        sent(MODEL, 2),
        enqueue(EFFORT, &[reply(chosen("between"))]),
        call("effort", "fast"),
        json!({"op":"release","gate":"model"}),
        json!({"op":"finish","id":"second"}),
        states(5),
    ]);
    let state = |model: &str| json!([chosen_value(model), null, false]);
    let expected = vec![
        json!(1),
        json!(2),
        json!([chosen_value("newer"), "completed"]),
        json!([chosen_value("newer"), "completed"]),
        json!([chosen_value("fresh"), "completed"]),
        json!(2),
        json!([chosen_value("between"), "completed"]),
        json!([chosen_value("late-change"), "completed"]),
        json!([
            [null, null, false],
            state("newer"),
            state("fresh"),
            state("between"),
            state("late-change")
        ]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn the_context_loads_settings_and_providers_and_reports_a_failed_load() {
    let output = run(vec![
        op("context"),
        sent(SETTINGS, 1),
        sent(PROVIDERS, 1),
        states(1),
        enqueue(SETTINGS, &[failure("AGENT_NOT_AVAILABLE")]),
        op("reload"),
        states(2),
        sent(PROVIDERS, 2),
        enqueue(SETTINGS, &[reply(full_settings())]),
        op("reload"),
        states(4),
        sent(PROVIDERS, 3),
        enqueue(PROVIDERS, &[reply(two_providers(77))]),
        op("reload"),
        states(5),
        op("stored"),
        sent(SETTINGS, 4),
        enqueue(PROVIDERS, &[reply(not_modified())]),
        op("reload"),
        sent(PROVIDERS, 5),
        sent(SETTINGS, 5),
        enqueue(PROVIDERS, &[failure("INTERNAL")]),
        op("reload"),
        sent(PROVIDERS, 6),
        sent(SETTINGS, 6),
        enqueue(PROVIDERS, &[reply(providers_bytes(78, &[]))]),
        op("reload"),
        states(6),
        requests(PROVIDERS),
    ]);
    let none = json!([null, null, false]);
    let failed = json!([null, null, true]);
    let retried = json!([null, null, false]);
    let loaded = json!([full_value(), null, false]);
    let complete = json!([full_value(), two_provider_values(), false]);
    let cleared = json!([full_value(), [], false]);
    let expected = vec![
        json!(1),
        json!(1),
        json!([none.clone()]),
        json!([none.clone(), failed.clone()]),
        json!(2),
        json!([
            none.clone(),
            failed.clone(),
            retried.clone(),
            loaded.clone()
        ]),
        json!(3),
        json!([
            none.clone(),
            failed.clone(),
            retried.clone(),
            loaded.clone(),
            complete.clone()
        ]),
        json!([stored_full_settings(), stored_providers(77)]),
        json!(4),
        json!(5),
        json!(5),
        json!(6),
        json!(6),
        json!([none, failed, retried, loaded, complete, cleared]),
        json!([
            providers_request(0),
            providers_request(0),
            providers_request(0),
            providers_request(0),
            providers_request(77),
            providers_request(77),
            providers_request(77)
        ]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn the_engine_provider_list_is_remembered_by_hash() {
    let output = run(vec![
        enqueue(
            PROVIDERS,
            &[
                reply(not_modified()),
                reply(two_providers(-5)),
                reply(not_modified()),
                failure("AGENT_PROVIDER_UNAVAILABLE"),
                reply(providers_bytes(9, &[provider_bytes("solo", false, None)])),
                reply(not_modified()),
            ],
        ),
        op("providers"),
        op("providers"),
        op("providers"),
        op("providers"),
        op("providers"),
        op("providers"),
        op("stored"),
        requests(PROVIDERS),
    ]);
    let solo = json!([provider_value("solo", false, None)]);
    let expected = vec![
        json!([[], "completed"]),
        json!([two_provider_values(), "completed"]),
        json!([two_provider_values(), "completed"]),
        json!(["providerUnavailable"]),
        json!([solo.clone(), "completed"]),
        json!([solo, "completed"]),
        json!([null, null]),
        json!([
            providers_request(0),
            providers_request(0),
            providers_request(-5),
            providers_request(-5),
            providers_request(-5),
            providers_request(9)
        ]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn model_pages_trim_the_query_and_clamp_the_limit() {
    let model = |id: &str, flags: u32, description: Option<&str>, icon: Option<i64>| {
        let mut data = [
            words(&[0xd5d43c2a, flags]),
            text(id),
            text(&format!("{id} name")),
        ]
        .concat();
        if let Some(description) = description {
            data.extend(text(description));
        }
        if let Some(icon) = icon {
            data.extend(long(icon));
        }
        data
    };
    let page = |models: &[Bytes], next: Option<&str>| {
        let mut data = [words(&[0x32d50b38, next.is_some() as u32]), vector(models)].concat();
        if let Some(next) = next {
            data.extend(text(next));
        }
        data
    };
    let ask = |query: Option<&str>, offset: Option<&str>, limit: i32| json!({"op":"models","provider":"openai","query":query,"offset":offset,"limit":limit});
    let output = run(vec![
        op("context"),
        enqueue(
            MODELS,
            &[
                reply(page(
                    &[
                        model("big", 0b111, Some("Large"), Some(42)),
                        model("small", 0, None, None),
                    ],
                    Some("page-2"),
                )),
                reply(page(&[], Some(""))),
                reply(page(&[], None)),
                reply(page(&[], None)),
                reply(page(&[], None)),
                failure("AGENT_KEY_MISSING"),
            ],
        ),
        json!({"op":"models","provider":"openai"}),
        ask(Some("  gpt \n"), Some("page-2"), 0),
        ask(Some(" \t "), Some(""), 100),
        ask(Some("a"), None, -3),
        ask(None, Some("z"), 7),
        ask(None, None, 50),
        requests(MODELS),
    ]);
    let request = |query: Option<&str>, offset: Option<&str>, limit: u32| {
        let flags = query.is_some() as u32 | ((offset.is_some() as u32) << 1);
        let mut data = [words(&[0xe8d52912, flags]), text("openai")].concat();
        for value in [query, offset].into_iter().flatten() {
            data.extend(text(value));
        }
        data.extend(words(&[limit]));
        hex(&data)
    };
    let empty = json!([[[], null], "completed"]);
    let expected = vec![
        json!([
            [
                [
                    ["big", "big name", "Large", 42, true],
                    ["small", "small name", null, null, false]
                ],
                "page-2"
            ],
            "completed"
        ]),
        empty.clone(),
        empty.clone(),
        empty.clone(),
        empty,
        json!(["keyMissing"]),
        json!([
            request(None, None, 20),
            request(Some("gpt"), Some("page-2"), 20),
            request(None, None, 50),
            request(Some("a"), None, 20),
            request(None, Some("z"), 7),
            request(None, None, 50)
        ]),
    ];
    assert_eq!(output, expected);
}

#[test]
fn settings_updates_are_cached_while_a_context_is_alive() {
    let update = |settings: Bytes| {
        let data = [words(&[0x78d4dec1, 0xba97db77]), settings, words(&[7200])].concat();
        json!({"op":"update","bytes":data})
    };
    let unknown_effort = settings_bytes(&[], Some("acme"), None, None, Some("turbo"), false);
    let unknown_value = json!([[], "acme", null, null, null, false]);
    let output = run(vec![
        enqueue(
            "updates.getDifference",
            &[reply(words(&[0x5d75a138, 7200, 0]))],
        ),
        op("watchCached"),
        json!({"op":"cached","count":1}),
        op("context"),
        sent(SETTINGS, 1),
        states(1),
        op("online"),
        update(full_settings()),
        states(2),
        update(full_settings()),
        json!({"op":"updates","count":2}),
        update(unknown_effort),
        states(3),
        json!({"op":"updates","count":3}),
        json!({"op":"cached","count":3}),
        op("drop"),
        update(chosen("after")),
        json!({"op":"updates","count":4}),
        json!({"op":"cached","count":3}),
    ]);
    let none = json!([null, null, false]);
    let full = json!([full_value(), null, false]);
    let unknown = json!([unknown_value, null, false]);
    let expected = vec![
        json!([null]),
        json!(1),
        json!([none.clone()]),
        json!([none.clone(), full.clone()]),
        json!([full_value(), full_value()]),
        json!([none, full, unknown]),
        json!([full_value(), full_value(), unknown_value]),
        json!([null, full_value(), unknown_value]),
        json!([
            full_value(),
            full_value(),
            unknown_value,
            chosen_value("after")
        ]),
        json!([null, full_value(), unknown_value]),
    ];
    assert_eq!(output, expected);
}
