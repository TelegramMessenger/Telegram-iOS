use crate::common::batch;
use serde_json::{json, Value};

const TARGET: u64 = 1301;
const SECRET: u64 = (3 << 32) + 42;
const CLOUD: u32 = 0;
const SCHEDULED: u32 = 3;
const QUICK_REPLY: u32 = 5;
const WELCOME: u32 = 9;
const LIVE_TAG: u32 = 1;
const SEND: &str = "messages.sendMessage";
const ALBUM: &str = "messages.sendMultiMedia";
const MEDIA: &str = "messages.sendMedia";
const EDIT: &str = "messages.editMessage";
const EPHEMERAL: &str = "ephemeral.editMessage";

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn wire(parts: impl IntoIterator<Item = Vec<u8>>) -> Vec<u8> {
    parts.into_iter().flatten().collect()
}

fn long(value: u64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Vec<u8> {
    let length = value.len();
    assert!(length < 254);
    let mut payload = vec![length as u8];
    payload.extend_from_slice(value.as_bytes());
    payload.resize(payload.len().next_multiple_of(4), 0);
    payload
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    wire(std::iter::once(words(&[0x1cb5c415, records.len() as u32])).chain(records.iter().cloned()))
}

fn updates(records: &[Vec<u8>]) -> Vec<u8> {
    wire([
        words(&[0x74ae4240]),
        vector(records),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ])
}

fn input_peer(id: u64) -> Vec<u8> {
    wire([words(&[0xdde8a54c]), long(id), long(id + 1000)])
}

fn input_photo(id: u64) -> Vec<u8> {
    wire([
        words(&[0xe3af4434, 0, 0x3bb3b94a]),
        long(id),
        long(id + 500),
        vec![3, 1, 2, 3],
    ])
}

fn reply_to(id: u32, thread: Option<u32>) -> Vec<u8> {
    match thread {
        Some(thread) => words(&[0x75c1ad70, 1, id, thread]),
        None => words(&[0x75c1ad70, 0, id]),
    }
}

fn edit_prefix(flags: u32, id: u32) -> Vec<u8> {
    wire([
        words(&[0x56a3cbbd, flags]),
        input_peer(TARGET),
        words(&[id]),
    ])
}

fn geo_point(latitude: f64, longitude: f64, accuracy: Option<u32>) -> Vec<u8> {
    wire([
        words(&[0x48222faf, u32::from(accuracy.is_some())]),
        long(latitude.to_bits()),
        long(longitude.to_bits()),
        accuracy.map_or_else(Vec::new, |value| words(&[value])),
    ])
}

fn bold_entities() -> Value {
    json!([{"kind":"bold","from":0,"through":4}])
}

fn bold_wire() -> Vec<u8> {
    vector(&[words(&[0xbd610bc9, 0, 4])])
}

fn message_id(id: u32, namespace: u32) -> Value {
    json!({"peer":TARGET,"id":id,"namespace":namespace})
}

fn batch_text(value: &str, group: Option<u64>, reply: Value, silent: bool) -> Value {
    json!({"kind":"text","text":value,"group":group,"reply":reply,"silent":silent})
}

fn batch_photo(id: u64, group: u64, reply: Value, silent: bool) -> Value {
    json!({"kind":"photo","text":format!("p{id}"),"group":group,"reply":reply,"silent":silent,
        "photo":{"id":id,"hash":id+500,"namespace":0,"reference":[1,2,3],"dc":2,"sizeSpec":"m","size":40,"width":10,"height":10}})
}

fn row_fixture(id: u32, namespace: u32, thread: Option<u64>, tags: u32, map: Value) -> Value {
    json!({"peer":TARGET,"id":id,"namespace":namespace,"thread":thread,"date":7000,"flags":0,
        "localTags":tags,"author":1000,"text":"original","map":map})
}

fn map_fixture() -> Value {
    json!({"latitude":1.25,"longitude":2.5,"radius":15,"timeout":600})
}

fn cached_row(text: &str, thread: Option<u64>, tags: u32, media: Vec<Value>) -> Value {
    json!({"text":text,"date":7000,"incoming":false,"localTags":tags,"thread":thread,"media":media})
}

fn map_row() -> Value {
    json!(["map", 1.25, 2.5, 15, 600])
}

fn row(id: u32, namespace: u32) -> Value {
    json!({"op":"row","peer":TARGET,"id":id,"namespace":namespace})
}

fn edit(id: u32, namespace: u32, text: &str) -> Value {
    json!({"op":"edit","peer":TARGET,"id":id,"namespace":namespace,"text":text,"invert":false,"disablePreview":false})
}

fn done(values: Value) -> Value {
    json!({"completed":true,"values":values,"error":null})
}

fn failed(values: Value, error: Value) -> Value {
    json!({"completed":false,"values":values,"error":error})
}

fn progress(value: u32) -> Value {
    json!(["progress", value])
}

fn edit_done(sent: bool) -> Value {
    done(json!([progress(0), ["done", sent]]))
}

fn contract(
    users: &[u64],
    rows: Vec<Value>,
    replies: Value,
    actions: Vec<Value>,
    trace: Vec<Value>,
    payloads: Value,
) -> (Value, Value) {
    let methods = payloads.as_object().unwrap().keys().collect::<Vec<_>>();
    (
        json!({"users":users,"rows":rows,"replies":replies,"routes":{},"methods":methods,"actions":actions}),
        json!({"trace":trace,"routeOrder":[],"payloads":payloads}),
    )
}

fn random_tail(mut prefix: Vec<u8>) -> (Vec<u8>, usize) {
    let offset = prefix.len();
    prefix.extend(long(0));
    (prefix, offset)
}

fn check(cases: impl IntoIterator<Item = (Value, Value)>, random_ids: &[(&str, usize, usize)]) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    for (index, (mut actual, expected)) in batch("linked-standalone", &inputs)
        .into_iter()
        .zip(expected)
        .enumerate()
    {
        for &(method, request, offset) in random_ids {
            let bytes = actual["payloads"][method][request].as_array_mut().unwrap();
            bytes[offset..offset + 8].fill(json!(0));
        }
        assert_eq!(actual, expected, "standalone input {index}");
    }
}

#[test]
fn standalone_text_serializes_the_reply_entities_schedule_repeat_and_self_send_as() {
    let request = wire([
        words(&[0xfef48f62, 0x0100248b]),
        input_peer(TARGET),
        reply_to(41, None),
        text("Bold"),
        long(901),
        bold_wire(),
        words(&[8100, 240, 0x7da07ec9]),
    ]);
    check(
        [contract(
            &[1000, TARGET],
            vec![],
            json!({(SEND):[updates(&[])]}),
            vec![
                json!({"op":"sendText","peer":TARGET,"text":"Bold","thread":33,"uniqueId":901,
            "replyAttribute":message_id(41,CLOUD),"entities":bold_entities(),"contentFlags":1,
            "schedule":{"time":8100,"repeat":240},"sendAs":1000}),
            ],
            vec![done(json!([1]))],
            json!({(SEND):[request]}),
        )],
        &[],
    );
}

#[test]
fn standalone_text_surfaces_refusals_and_rejects_missing_or_secret_peers_before_transport() {
    let actions = [TARGET, 1302, SECRET]
        .map(|peer| json!({"op":"sendText","peer":peer,"text":"blocked"}))
        .to_vec();
    let (request, random) = random_tail(wire([
        words(&[0xfef48f62, 128]),
        input_peer(TARGET),
        text("blocked"),
    ]));
    check(
        [contract(
            &[TARGET],
            vec![],
            json!({(SEND):["USER_IS_BLOCKED"]}),
            actions,
            vec![failed(json!([1]), json!("generic")); 3],
            json!({(SEND):[request]}),
        )],
        &[(SEND, 0, random)],
    );
}

#[test]
fn batch_text_preserves_the_send_failure_and_stops_sending_later_items() {
    let (first, first_random) = random_tail(wire([
        words(&[0xfef48f62, 161]),
        input_peer(TARGET),
        reply_to(51, Some(23)),
        text("first"),
    ]));
    let (second, second_random) = random_tail(wire([
        words(&[0xfef48f62, 129]),
        input_peer(TARGET),
        reply_to(23, Some(23)),
        text("second"),
    ]));
    check(
        [contract(
            &[TARGET],
            vec![],
            json!({(SEND):[updates(&[]),"CHAT_SEND_PLAIN_FORBIDDEN"]}),
            vec![
                json!({"op":"sendBatch","peer":TARGET,"thread":23,"messages":[
                    batch_text("first",Some(100),message_id(51,CLOUD),true),
                    batch_text("second",Some(100),Value::Null,false),
                    batch_text("third",None,Value::Null,false),
                ]}),
            ],
            vec![failed(
                json!([]),
                json!({"peer":TARGET,"reason":"mediaRestricted"}),
            )],
            json!({(SEND):[first,second],(ALBUM):[],(MEDIA):[]}),
        )],
        &[(SEND, 0, first_random), (SEND, 1, second_random)],
    );
}

#[test]
fn grouped_cloud_photos_send_ten_as_an_album_and_then_send_the_remaining_photo_and_text() {
    let mut messages = (1..=11)
        .map(|id| {
            let reply = if id == 1 {
                message_id(52, CLOUD)
            } else {
                Value::Null
            };
            batch_photo(id, 51, reply, id == 1)
        })
        .collect::<Vec<_>>();
    messages.push(batch_text("end", None, Value::Null, false));
    let mut album = wire([
        words(&[0x1bf89d74, 161]),
        input_peer(TARGET),
        reply_to(52, Some(20)),
        words(&[0x1cb5c415, 10]),
    ]);
    let mut random = Vec::new();
    for id in 1..=10 {
        album.extend(words(&[0x1cc6e91f, 0]));
        album.extend(input_photo(id));
        random.push((ALBUM, 0, album.len()));
        album.extend(long(0));
        album.extend(text(&format!("p{id}")));
    }
    let (single, single_random) = random_tail(wire([
        words(&[0x57af76ca, 129]),
        input_peer(TARGET),
        reply_to(20, Some(20)),
        input_photo(11),
        text("p11"),
    ]));
    let (ending, ending_random) = random_tail(wire([
        words(&[0xfef48f62, 129]),
        input_peer(TARGET),
        reply_to(20, Some(20)),
        text("end"),
    ]));
    random.extend([(MEDIA, 0, single_random), (SEND, 0, ending_random)]);
    let (mut input, mut expected) = contract(
        &[TARGET],
        vec![],
        json!({}),
        vec![json!({"op":"sendBatch","peer":TARGET,"thread":20,"messages":messages})],
        vec![done(json!([["done"]]))],
        json!({(ALBUM):[album],(MEDIA):[single],(SEND):[ending]}),
    );
    input["routes"] = json!({(ALBUM):updates(&[]),(MEDIA):updates(&[]),(SEND):updates(&[])});
    expected["routeOrder"] = json!([ALBUM, MEDIA, SEND]);
    check([(input, expected)], &random);
}

#[test]
fn edit_applies_the_server_text_and_preserves_local_live_location_flags() {
    let message = wire([
        words(&[0xe40370a3, 0xf901a47e, 1 << 8, 0, 61, 0x59511722]),
        long(TARGET),
        words(&[0x59511722]),
        long(TARGET),
        words(&[7000]),
        text("canonical"),
        words(&[1, 1]),
    ]);
    check(
        [contract(
            &[1000, TARGET],
            vec![row_fixture(61, CLOUD, None, LIVE_TAG, Value::Null)],
            json!({(EDIT):[updates(&[message])]}),
            vec![edit(61, CLOUD, "requested"), row(61, CLOUD)],
            vec![
                edit_done(true),
                cached_row("canonical", None, LIVE_TAG, vec![]),
            ],
            json!({(EDIT):[wire([edit_prefix(2048,61),text("requested")])]}),
        )],
        &[],
    );
}

#[test]
fn scheduled_edits_retain_the_timestamp_or_send_explicit_repeat_and_quick_reply_fields() {
    let mut reschedule = edit(62, SCHEDULED, "rescheduled");
    reschedule["schedule"] = json!({"time":9000,"repeat":null});
    let mut quick = edit(63, QUICK_REPLY, "quick");
    quick["entities"] = bold_entities();
    quick["invert"] = json!(true);
    quick["disablePreview"] = json!(true);
    check(
        [contract(
            &[TARGET],
            vec![
                row_fixture(62, SCHEDULED, None, 0, Value::Null),
                row_fixture(63, QUICK_REPLY, Some(17), 0, Value::Null),
            ],
            json!({(EDIT):vec!["MESSAGE_NOT_MODIFIED";3]}),
            vec![
                edit(62, SCHEDULED, "scheduled"),
                reschedule,
                quick,
                row(62, SCHEDULED),
                row(63, QUICK_REPLY),
            ],
            vec![
                edit_done(false),
                edit_done(false),
                edit_done(false),
                cached_row("original", None, 0, vec![]),
                cached_row("original", Some(17), 0, vec![]),
            ],
            json!({(EDIT):[
                wire([edit_prefix(0x8800,62),text("scheduled"),words(&[7000])]),
                wire([edit_prefix(0x48800,62),text("rescheduled"),words(&[9000,0])]),
                wire([edit_prefix(0x3080a,63),text("quick"),bold_wire(),words(&[17])]),
            ]}),
        )],
        &[],
    );
}

#[test]
fn welcome_message_edits_route_to_the_ephemeral_method_with_welcome_flags() {
    let mut welcome = edit(64, WELCOME, "welcome");
    welcome["entities"] = bold_entities();
    welcome["invert"] = json!(true);
    let request = wire([
        words(&[0x22bae135, 227]),
        input_peer(TARGET),
        words(&[0xb98886cf, 64]),
        text("welcome"),
        bold_wire(),
    ]);
    check(
        [contract(
            &[TARGET],
            vec![row_fixture(64, WELCOME, None, 0, Value::Null)],
            json!({(EPHEMERAL):[updates(&[])]}),
            vec![welcome],
            vec![edit_done(true)],
            json!({(EPHEMERAL):[request],(EDIT):[]}),
        )],
        &[],
    );
}

#[test]
fn edit_maps_rpc_errors_and_retries_expired_references_only_once_per_edit() {
    let failures = ["textTooLong", "invalidGrouping", "restricted", "generic"];
    let mut actions = vec![edit(65, CLOUD, "edit"); 4];
    actions.extend([edit(65, CLOUD, "retry"), edit(65, CLOUD, "recover")]);
    let mut trace = failures
        .map(|error| failed(json!([progress(0)]), json!(error)))
        .to_vec();
    trace.extend([
        failed(json!([progress(0), progress(0)]), json!("generic")),
        done(json!([progress(0), progress(0), ["done", true]])),
    ]);
    let payloads = [
        "edit", "edit", "edit", "edit", "retry", "retry", "recover", "recover",
    ]
    .map(|body| wire([edit_prefix(2048, 65), text(body)]));
    check(
        [contract(
            &[TARGET],
            vec![row_fixture(65, CLOUD, None, 0, Value::Null)],
            json!({(EDIT):["MESSAGE_TOO_LONG","MEDIA_GROUPED_INVALID","CHAT_SEND_PHOTOS_FORBIDDEN","MESSAGE_ID_INVALID",
            "FILE_REFERENCE_EXPIRED","FILEREF_INVALID","FILEREF_INVALID",updates(&[])]}),
            actions,
            trace,
            json!({(EDIT):payloads}),
        )],
        &[],
    );
}

#[test]
fn missing_messages_and_empty_map_captions_finish_without_an_edit_request() {
    check(
        [contract(
            &[TARGET],
            vec![row_fixture(72, CLOUD, None, 0, map_fixture())],
            json!({}),
            vec![
                edit(71, CLOUD, "edit"),
                edit(72, CLOUD, ""),
                row(71, CLOUD),
                row(72, CLOUD),
            ],
            vec![
                edit_done(false),
                edit_done(false),
                Value::Null,
                cached_row("original", None, 0, vec![map_row()]),
            ],
            json!({(EDIT):[]}),
        )],
        &[],
    );
}

#[test]
fn live_location_extends_or_sends_indefinitely_and_clears_the_local_tag_after_a_failed_stop() {
    let live = |parameters: Value| {
        let mut action = parameters;
        action["op"] = json!("liveLocation");
        action["peer"] = json!(TARGET);
        action["namespace"] = json!(CLOUD);
        action["id"] = json!(81);
        action
    };
    let prefix = wire([edit_prefix(1 << 14, 81), words(&[0x971fa843])]);
    let requests = [
        wire([
            prefix.clone(),
            words(&[14]),
            geo_point(3.25, 4.5, Some(25)),
            words(&[140, 720, 44]),
        ]),
        wire([
            prefix.clone(),
            words(&[2]),
            geo_point(1.25, 2.5, Some(15)),
            words(&[0x7fffffff]),
        ]),
        wire([prefix, words(&[1]), geo_point(1.25, 2.5, None)]),
    ];
    check(
        [contract(
            &[TARGET],
            vec![row_fixture(81, CLOUD, None, LIVE_TAG, map_fixture())],
            json!({(EDIT):[updates(&[]),updates(&[]),"MESSAGE_ID_INVALID"]}),
            vec![
                live(
                    json!({"stop":false,"coordinate":{"latitude":3.25,"longitude":4.5,"accuracy":25},"heading":140,
                "proximity":44,"extend":120}),
                ),
                live(json!({"stop":false,"extend":0x7fffffff})),
                row(81, CLOUD),
                live(json!({"stop":true})),
                row(81, CLOUD),
            ],
            vec![
                json!(true),
                json!(true),
                cached_row("original", None, LIVE_TAG, vec![map_row()]),
                json!(true),
                cached_row("original", None, 0, vec![map_row()]),
            ],
            json!({(EDIT):requests}),
        )],
        &[],
    );
}
