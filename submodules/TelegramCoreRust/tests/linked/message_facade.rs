use crate::common::batch;
use serde_json::{json, Value};

const CHANNEL: u64 = (2 << 32) + 301;
const CLOUD: u32 = 0;
const LOCAL: u32 = 1;
const SCHEDULED: u32 = 3;
const INCOMING: u32 = 4;
const VOICE: u32 = 16;
const GET_DRAFTS: &str = "messages.getAllDrafts";
const SAVE_DRAFT: &str = "messages.saveDraft";
const LOAD: &str = "messages.getMessages";
const LOAD_CHANNEL: &str = "channels.getMessages";
const AUTHOR: &str = "channels.getMessageAuthor";
const METRICS: &str = "messages.reportReadMetrics";
const SUGGESTED: &str = "messages.toggleSuggestedPostApproval";
const BUTTON: &str = "bots.getRequestedWebViewButton";
const RICH: &str = "messages.getRichMessage";
const STORY_VIEWS: &str = "stories.getStoriesViews";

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
    assert!(value.len() < 254);
    let mut payload = vec![value.len() as u8];
    payload.extend_from_slice(value.as_bytes());
    payload.resize(payload.len().next_multiple_of(4), 0);
    payload
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    wire(std::iter::once(words(&[0x1cb5c415, records.len() as u32])).chain(records.iter().cloned()))
}

fn updates(records: &[Vec<u8>], date: u32) -> Vec<u8> {
    wire([
        words(&[0x74ae4240]),
        vector(records),
        vector(&[]),
        vector(&[]),
        words(&[date, 0]),
    ])
}

fn input_peer(id: u64) -> Vec<u8> {
    wire([words(&[0xdde8a54c]), long(id), long(id + 1000)])
}

fn input_channel(id: u64) -> Vec<u8> {
    wire([words(&[0xf35aec28]), long(id), long(id + 2000)])
}

fn message_response(records: &[Vec<u8>]) -> Vec<u8> {
    wire([
        words(&[0x1d73e7ea]),
        vector(records),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}

fn channel() -> Value {
    json!({"peer":CHANNEL,"hash":2301,"title":"Channel","date":1,"version":1})
}

fn id(peer: u64, id: u32, namespace: u32) -> Value {
    json!({"peer":peer,"id":id,"namespace":namespace})
}

fn key(peer: u64, id: u32, namespace: u32) -> Value {
    json!([peer, namespace, id])
}

fn action(op: &str, mut fields: Value) -> Value {
    fields["op"] = json!(op);
    fields
}

fn row(peer: u64, number: u32, namespace: u32, author: u64) -> Value {
    json!({"peer":peer,"id":number,"namespace":namespace,"author":author,"date":7000,"flags":0,
        "tags":0,"localTags":0,"text":"stored","attributes":[],"media":[]})
}

fn view(peer: u64, number: u32, namespace: u32, view: &str) -> Value {
    let mut fields = id(peer, number, namespace);
    fields["view"] = json!(view);
    action("row", fields)
}

fn setup(users: &[u64], rows: Vec<Value>) -> Value {
    json!({"users":users,"channels":[],"drafts":[],"rows":rows,"stories":[],"chatList":[]})
}

fn contract(
    mut input: Value,
    replies: Value,
    actions: Vec<Value>,
    trace: Vec<Value>,
    payloads: Value,
) -> (Value, Value) {
    input["replies"] = replies;
    input["actions"] = json!(actions);
    input["methods"] = json!(payloads.as_object().unwrap().keys().collect::<Vec<_>>());
    (input, json!({"trace":trace,"payloads":payloads}))
}

fn check_with(
    cases: impl IntoIterator<Item = (Value, Value)>,
    update: impl Fn(&Value, &mut Value),
) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    for (index, (actual, mut expected)) in batch("linked-message_facade", &inputs)
        .into_iter()
        .zip(expected)
        .enumerate()
    {
        update(&actual, &mut expected);
        assert_eq!(actual, expected, "message facade input {index}");
    }
}

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    check_with(cases, |_, _| {});
}

fn stored_ids(ids: &[Value]) -> Value {
    action("storedIds", json!({"ids":ids}))
}

fn deleted(ids: &[Value]) -> Value {
    action("deletionState", json!({"ids":ids}))
}

fn load_events(completed: bool, events: Value, error: Option<&str>) -> Value {
    json!({"completed":completed,"events":events,"error":error})
}

#[test]
fn clearing_cloud_drafts_deduplicates_the_remote_request_and_preserves_unlisted_local_drafts() {
    let mut input = setup(&[1301, 1302], vec![]);
    input["drafts"] =
        json!([{"peer":1301,"text":"draft","date":7000},{"peer":1302,"text":"draft","date":7000}]);
    let update = wire([
        words(&[0xedfc111e, 0, 0x59511722]),
        long(1301),
        words(&[0x22c44bc8, 0]),
    ]);
    check([contract(
        input,
        json!({(GET_DRAFTS):[updates(&[update.clone(),update],7200)],(SAVE_DRAFT):["PEER_ID_INVALID"]}),
        vec![
            action("clearDrafts", json!({})),
            action("drafts", json!({"peers":[1301,1302]})),
        ],
        vec![json!(true), json!([null, ["draft", 7000]])],
        json!({(GET_DRAFTS):[words(&[0x6a3f8d65])],
            (SAVE_DRAFT):[wire([words(&[0xad0fa15c,0]),input_peer(1301),words(&[0])])]}),
    )]);
}

#[test]
fn consuming_incoming_content_starts_both_timers_and_queues_one_receipt() {
    let attributes = json!([
        {"kind":"consumable","consumed":false},{"kind":"mention","consumed":false,"pending":false},
        {"kind":"autoremove","timeout":400},{"kind":"autoclear","timeout":500}
    ]);
    let mut incoming = row(1301, 31, CLOUD, 1301);
    incoming["flags"] = json!(INCOMING);
    incoming["attributes"] = attributes.clone();
    let mut outgoing = row(1301, 32, CLOUD, 1000);
    outgoing["attributes"] = attributes;
    let mut already_started = row(1301, 33, CLOUD, 1301);
    already_started["flags"] = json!(INCOMING);
    already_started["attributes"] = json!([{"kind":"autoclear","timeout":600,"beginOffset":-5}]);
    let mut input = setup(&[1000, 1301], vec![incoming, outgoing, already_started]);
    input["clock"] = json!(true);
    let clock = action("clock", json!({}));
    let mut actions = vec![clock.clone()];
    actions.extend([31, 31, 32, 33, 99].map(|number| action("consume", id(1301, number, CLOUD))));
    actions.extend([
        clock,
        view(1301, 31, CLOUD, "consumption"),
        view(1301, 32, CLOUD, "consumption"),
        view(1301, 33, CLOUD, "consumption"),
        action("receipts", id(1301, 31, CLOUD)),
    ]);
    check_with(
        [contract(
            input,
            json!({}),
            actions,
            vec![
                Value::Null,
                json!(true),
                json!(true),
                json!(true),
                json!(true),
                json!(true),
                Value::Null,
                json!({"content":true,"mention":[false,true],"remove":[400,null],"clear":[500,null]}),
                json!({"content":false,"mention":[false,false],"remove":[400,null],"clear":[500,null]}),
                json!({"content":null,"mention":null,"remove":null,"clear":[600,null]}),
                json!({"operations":[[key(1301,31,CLOUD)]],"pending":true}),
            ],
            json!({}),
        )],
        |actual, expected| {
            let base = actual["base"].as_i64().unwrap();
            let before = actual["trace"][0].as_i64().unwrap();
            let after = actual["trace"][6].as_i64().unwrap();
            let opened = actual["trace"][7]["remove"][1].as_i64().unwrap();
            assert!((before..=after).contains(&opened));
            expected["base"] = json!(base);
            expected["trace"][0] = json!(before);
            expected["trace"][6] = json!(after);
            expected["trace"][7]["remove"][1] = json!(opened);
            expected["trace"][7]["clear"][1] = json!(opened);
            expected["trace"][9]["clear"][1] = json!(base - 5);
        },
    );
}

#[test]
fn author_and_forward_author_deletions_are_scoped_to_the_requested_chat_and_namespace() {
    let direct = row(1301, 41, CLOUD, 1302);
    let mut forwarded = row(1301, 42, CLOUD, 1303);
    let regular = row(1301, 43, CLOUD, 1303);
    let mut scheduled = row(1301, 44, SCHEDULED, 1302);
    let mut other = row(1303, 45, CLOUD, 1302);
    for row in [&mut forwarded, &mut scheduled, &mut other] {
        row["forward"] = json!({"author":1302,"date":6900});
    }
    let tracked = [
        id(1301, 41, CLOUD),
        id(1301, 42, CLOUD),
        id(1301, 43, CLOUD),
        id(1301, 44, SCHEDULED),
        id(1303, 45, CLOUD),
    ];
    check([contract(
        setup(
            &[1301, 1302, 1303],
            vec![direct, forwarded, regular, scheduled, other],
        ),
        json!({}),
        vec![
            action(
                "deleteAuthor",
                json!({"peer":1301,"author":1302,"namespace":CLOUD}),
            ),
            stored_ids(&tracked),
            action(
                "deleteForwardAuthor",
                json!({"peer":1301,"author":1302,"namespace":CLOUD}),
            ),
            stored_ids(&tracked),
            action("delete", json!({"ids":[id(1301,44,SCHEDULED)]})),
            stored_ids(&tracked),
        ],
        vec![
            json!(true),
            json!([
                key(1301, 42, CLOUD),
                key(1301, 43, CLOUD),
                key(1301, 44, SCHEDULED),
                key(1303, 45, CLOUD)
            ]),
            json!(true),
            json!([
                key(1301, 43, CLOUD),
                key(1301, 44, SCHEDULED),
                key(1303, 45, CLOUD)
            ]),
            json!(true),
            json!([key(1301, 43, CLOUD), key(1303, 45, CLOUD)]),
        ],
        json!({}),
    )]);
}

#[test]
fn interactive_deletion_tracks_cloud_ids_globally_and_channel_ids_by_peer() {
    let mut input = setup(
        &[1301, 1302],
        vec![
            row(1301, 51, CLOUD, 1301),
            row(CHANNEL, 52, CLOUD, 1301),
            row(1301, 53, CLOUD, 1301),
        ],
    );
    input["channels"] = json!([channel()]);
    let tracked = [
        id(1302, 51, CLOUD),
        id(1301, 51, CLOUD),
        id(CHANNEL + 1, 52, CLOUD),
        id(CHANNEL, 52, CLOUD),
        id(1301, 53, CLOUD),
    ];
    check([contract(
        input,
        json!({}),
        vec![
            deleted(&tracked),
            action(
                "deleteInteractive",
                json!({"ids":[id(1301,51,CLOUD),id(CHANNEL,52,CLOUD)],"type":1}),
            ),
            deleted(&tracked),
            stored_ids(&tracked),
        ],
        vec![
            json!({"interactive":[],"remote":[]}),
            json!(true),
            json!({"interactive":[key(1302,51,CLOUD),key(1301,51,CLOUD),key(CHANNEL,52,CLOUD)],"remote":[]}),
            json!([key(1301, 53, CLOUD)]),
        ],
        json!({}),
    )]);
}

#[test]
fn loading_from_the_cloud_stores_missing_messages_and_surfaces_private_channel_failures() {
    let mut input = setup(&[1301], vec![row(1301, 61, CLOUD, 1301)]);
    input["channels"] = json!([channel()]);
    let known = [id(1301, 61, CLOUD), id(1301, 62, CLOUD)];
    let remote = wire([
        words(&[0xf901a47e, 0, 0, 62, 0x59511722]),
        long(1301),
        words(&[7001]),
        text("from cloud"),
    ]);
    let request = |number| vector(&[words(&[0xa676a322, number])]);
    check([contract(
        input,
        json!({(LOAD):[message_response(&[remote])],(LOAD_CHANNEL):["CHANNEL_PRIVATE"]}),
        vec![
            action("load", json!({"ids":known,"strategy":"local"})),
            action(
                "load",
                json!({"ids":known,"strategy":"cloud","skipLocal":false}),
            ),
            stored_ids(&known),
            action(
                "load",
                json!({"ids":[id(CHANNEL,63,CLOUD)],"strategy":"cloud","skipLocal":false}),
            ),
        ],
        vec![
            load_events(
                true,
                json!([["result", [[key(1301, 61, CLOUD), "stored"]]]]),
                None,
            ),
            load_events(
                true,
                json!([
                    ["progress"],
                    [
                        "result",
                        [
                            [key(1301, 61, CLOUD), "stored"],
                            [key(1301, 62, CLOUD), "from cloud"]
                        ]
                    ]
                ]),
                None,
            ),
            json!([key(1301, 61, CLOUD), key(1301, 62, CLOUD)]),
            load_events(false, json!([["progress"]]), Some("privateChannel")),
        ],
        json!({(LOAD):[wire([words(&[0x63c66506]),request(62)])],
            (LOAD_CHANNEL):[wire([words(&[0xad8c9a23]),input_channel(301),request(63)])]}),
    )]);
}

#[test]
fn message_author_lookup_persists_the_returned_user_and_skips_unsupported_ids() {
    let mut input = setup(&[], vec![]);
    input["channels"] = json!([channel()]);
    let author = wire([
        words(&[0xb1b8cc83, 3, 0]),
        long(1450),
        long(2450),
        text("Author"),
    ]);
    let ask = action("author", id(CHANNEL, 71, CLOUD));
    let payload = wire([words(&[0xece2a0e6]), input_channel(301), words(&[71])]);
    check([contract(
        input,
        json!({(AUTHOR):[author,"MESSAGE_ID_INVALID"]}),
        vec![
            ask.clone(),
            action("user", json!({"peer":1450})),
            ask,
            action("author", id(CHANNEL, 72, LOCAL)),
            action("author", id(CHANNEL + 2, 72, CLOUD)),
        ],
        vec![
            json!(1450),
            json!({"name":"Author","personalHash":2450}),
            Value::Null,
            Value::Null,
            Value::Null,
        ],
        json!({(AUTHOR):vec![payload;2]}),
    )]);
}

#[test]
fn cancelling_live_location_expires_the_broadcast_and_preserves_other_map_fields() {
    let static_map = json!({"kind":"map","latitude":1,"longitude":2});
    let live_map = json!({"kind":"map","latitude":4,"longitude":5,"heading":60,
        "radius":7,"timeout":600,"proximity":80});
    let mut outgoing = row(1301, 81, CLOUD, 1000);
    outgoing["dateOffset"] = json!(-20);
    outgoing["localTags"] = json!(1);
    outgoing["media"] = json!([live_map, static_map]);
    let mut unrelated = row(1301, 82, CLOUD, 1000);
    unrelated["dateOffset"] = json!(-20);
    unrelated["media"] = json!([static_map]);
    let mut input = setup(&[1301], vec![outgoing, unrelated]);
    input["clock"] = json!(true);
    let active = action("activeLocations", json!({}));
    let clock = action("clock", json!({}));
    let expected_active = json!([key(1301, 81, CLOUD)]);
    let bits = |value: f64| value.to_bits().to_string();
    check_with(
        [contract(
            input,
            json!({}),
            vec![
                active.clone(),
                clock.clone(),
                action(
                    "cancelLocation",
                    json!({"ids":[id(1301,81,CLOUD),id(1301,99,CLOUD)]}),
                ),
                clock,
                view(1301, 81, CLOUD, "maps"),
                active,
            ],
            vec![
                expected_active.clone(),
                Value::Null,
                json!(true),
                Value::Null,
                json!({"date":null,"maps":[[bits(4.0),bits(5.0),60,bits(7.0),null,null],[bits(1.0),bits(2.0),null,null,null,null]]}),
                expected_active,
            ],
            json!({"messages.editMessage":[]}),
        )],
        |actual, expected| {
            let base = actual["base"].as_i64().unwrap();
            let before = actual["trace"][1].as_i64().unwrap();
            let after = actual["trace"][3].as_i64().unwrap();
            let expiry = actual["trace"][4]["maps"][0][4].as_i64().unwrap();
            let date = base - 20;
            assert!((before..=after).contains(&(expiry + date + 1)));
            expected["base"] = json!(base);
            expected["trace"][1] = json!(before);
            expected["trace"][3] = json!(after);
            expected["trace"][4]["date"] = json!(date);
            expected["trace"][4]["maps"][0][4] = json!(expiry);
        },
    );
}

#[test]
fn unsent_resources_include_nested_paid_images_and_update_after_local_deletion() {
    let image = |number| json!({"kind":"image","id":number,"namespace":7,"resource":number,"width":10,"height":10});
    let mut pending = row(1301, 91, LOCAL, 1000);
    pending["flags"] = json!(1);
    pending["media"] = json!([image(801)]);
    let mut failed = row(1302, 92, LOCAL, 1000);
    failed["flags"] = json!(3);
    failed["media"] = json!([{"kind":"paid","amount":10,"media":[image(802)]}]);
    let mut sent = row(1302, 93, CLOUD, 1000);
    sent["media"] = json!([image(803)]);
    let resources = action("resources", json!({}));
    check([contract(
        setup(&[1301, 1302], vec![pending, failed, sent]),
        json!({}),
        vec![
            resources.clone(),
            action(
                "deleteInteractive",
                json!({"ids":[id(1301,91,LOCAL)],"type":0}),
            ),
            resources,
        ],
        vec![
            json!(["telegram-local-file-801", "telegram-local-file-802"]),
            json!(true),
            json!(["telegram-local-file-802"]),
        ],
        json!({}),
    )]);
}

#[test]
fn story_bootstrap_distinguishes_a_missing_account_from_an_uninitialized_cursor() {
    let subscriptions = action("storySubscriptions", json!({"hidden":false}));
    check([contract(
        setup(&[], vec![]),
        json!({}),
        vec![
            subscriptions.clone(),
            action("storyPreloadCount", json!({"hidden":false,"high":true})),
            action("seedUsers", json!({"ids":[1000]})),
            subscriptions,
            action("storiesReady", json!({"peer":1000,"min":0})),
        ],
        vec![
            json!({"owner":null,"token":null,"peers":[]}),
            json!(0),
            json!(true),
            json!({"owner":[1000,false,false,0,0],"token":"","peers":[]}),
            json!(false),
        ],
        json!({}),
    )]);
}

#[test]
fn refreshing_story_views_filters_ids_and_updates_both_stores_in_request_order() {
    let story = |number, resource| {
        json!({"id":number,"date":100+number,"expires":2100000000,
        "text":"Story","mine":true,"image":{"id":resource,"namespace":0}})
    };
    let mut input = setup(&[1000, 41], vec![]);
    input["stories"] = json!([{"peer":1000,"items":[story(4,404),story(7,407)]}]);
    let refresh = action("refreshStoryViews", json!({"peer":1000,"ids":[0,7,-2,4,7]}));
    let counts = action("storyCounts", json!({"peer":1000,"ids":[4,7]}));
    let stored = json!({"items":[44,33],"direct":[44,33]});
    let reply = wire([
        words(&[0xde9eed1d]),
        vector(&[words(&[0x1f68f201, 0, 33]), words(&[0x1f68f201, 0, 44])]),
        vector(&[]),
    ]);
    let request = wire([
        words(&[0x28e16cc8]),
        input_peer(1000),
        vector(&[words(&[7]), words(&[4])]),
    ]);
    check([contract(
        input,
        json!({(STORY_VIEWS):[reply,"DENIED"]}),
        vec![
            action("refreshStoryViews", json!({"peer":41,"ids":[7]})),
            action("refreshStoryViews", json!({"peer":1000,"ids":[0,-2]})),
            refresh.clone(),
            counts.clone(),
            refresh,
            counts,
        ],
        vec![
            json!(true),
            json!(true),
            json!(true),
            stored.clone(),
            json!(true),
            stored,
        ],
        json!({(STORY_VIEWS):vec![request;2]}),
    )]);
}

fn edge_row(peer: u64, number: u32, namespace: u32, attributes: Value, voice: bool) -> Value {
    let mut entry = row(peer, number, namespace, peer);
    entry["date"] = json!(700);
    entry["flags"] = json!(INCOMING);
    entry["tags"] = json!(if voice { VOICE } else { 0 });
    entry["text"] = json!("Body");
    entry["attributes"] = attributes;
    entry
}

fn derived_row(data: Value, transcription: Value, invert: bool, tags: u32) -> Value {
    json!({"data":data,"transcription":transcription,"invert":invert,"tags":tags,"date":700,"text":"Body"})
}

#[test]
fn local_derived_data_updates_keys_and_transcription_replacement_preserves_rating() {
    let prior = json!({"kind":"transcription","id":17,"text":"Prior","pending":false,"rated":true});
    let record = edge_row(41, 7, CLOUD, json!([prior,{"kind":"transpose"}]), true);
    let mut input = setup(&[41], vec![record]);
    input["upper"] = json!(true);
    let update = |op, key: Option<&str>, data: Value| {
        let mut fields = id(41, 7, CLOUD);
        fields["data"] = data;
        if let Some(key) = key {
            fields["key"] = json!(key);
        }
        action(op, fields)
    };
    let transcribe = |text, final_value, error: Option<u32>| {
        let mut fields = id(41, 7, CLOUD);
        fields["text"] = json!(text);
        fields["final"] = json!(final_value);
        fields["error"] = json!(error);
        action("transcribe", fields)
    };
    let observed = view(41, 7, CLOUD, "derived");
    let old = json!([[17, "Prior", false, true, null]]);
    check([contract(
        input,
        json!({}),
        vec![
            update("derivedUpdate", None, json!({"x":[1]})),
            update("derivedKey", Some("y"), json!([2, 3])),
            observed.clone(),
            update("derivedReplace", None, json!({"z":[2,3]})),
            update("derivedUpdate", None, json!({"z":[1]})),
            observed.clone(),
            update("derivedKey", Some("z"), Value::Null),
            observed.clone(),
            transcribe("Draft", false, None),
            observed.clone(),
            transcribe("Final", true, Some(1)),
            observed,
        ],
        vec![
            json!({"completed":true,"previous":{}}),
            json!(true),
            derived_row(json!({"x":[1],"y":[2,3]}), old.clone(), true, VOICE),
            json!(true),
            json!({"completed":true,"previous":{"z":[2,3]}}),
            derived_row(json!({"z":[1]}), old.clone(), true, VOICE),
            json!(true),
            derived_row(json!({}), old, true, VOICE),
            json!(true),
            derived_row(
                json!({}),
                json!([[0, "Draft", true, true, null]]),
                true,
                VOICE,
            ),
            json!(true),
            derived_row(
                json!({}),
                json!([[0, "Final", false, true, 1]]),
                true,
                VOICE,
            ),
        ],
        json!({}),
    )]);
}

#[test]
fn device_transcription_cleanup_clears_included_voice_markers_and_preserves_stored_transcripts() {
    let local =
        json!({"kind":"transcription","id":0,"text":"Device","pending":false,"rated":false});
    let server =
        json!({"kind":"transcription","id":81,"text":"Server","pending":false,"rated":false});
    let keys = json!({"device":[7],"other":[7]});
    let data = json!({"kind":"derived","data":keys});
    let mut input = setup(
        &[41, 42, 43],
        vec![
            edge_row(41, 1, CLOUD, json!([local, data]), true),
            edge_row(41, 2, CLOUD, json!([local, data]), false),
            edge_row(42, 3, CLOUD, json!([server, data]), true),
            edge_row(43, 4, CLOUD, json!([local, data]), true),
        ],
    );
    input["upper"] = json!(true);
    input["chatList"] =
        json!([{"peer":41,"group":0},{"peer":42,"group":1},{"peer":43,"group":null}]);
    let local_result = json!([[0, "Device", false, false, null]]);
    let cleaned = json!({"other":[7]});
    check([contract(
        input,
        json!({}),
        vec![
            action("cleanup", json!({"keys":["device","device"]})),
            action("cleanup", json!({"keys":["device"]})),
            view(41, 1, CLOUD, "derived"),
            view(41, 2, CLOUD, "derived"),
            view(42, 3, CLOUD, "derived"),
            view(43, 4, CLOUD, "derived"),
        ],
        vec![
            json!(2),
            json!(0),
            derived_row(cleaned.clone(), local_result.clone(), false, VOICE),
            derived_row(keys.clone(), local_result.clone(), false, 0),
            derived_row(
                cleaned,
                json!([[81, "Server", false, false, null]]),
                false,
                VOICE,
            ),
            derived_row(keys, local_result, false, VOICE),
        ],
        json!({}),
    )]);
}

#[test]
fn read_metrics_split_at_one_hundred_and_continue_after_rejected_batches() {
    let metrics: Vec<_> = (1..=201)
        .map(|number| {
            json!({"peer":41,"id":number,"namespace":CLOUD,"metric":9000+number,"time":900,
            "active":700,"height":1.25,"seen":0.8127})
        })
        .collect();
    let requests = [1..=100, 101..=200, 201..=201].map(|range| {
        let records: Vec<_> = range
            .map(|number| {
                wire([
                    words(&[0xea8fc40d, number]),
                    long(9000 + u64::from(number)),
                    words(&[900, 700, 1250, 813, 0]),
                ])
            })
            .collect();
        wire([words(&[0x4067c5e6]), input_peer(41), vector(&records)])
    });
    check([contract(
        setup(&[41], vec![]),
        json!({(METRICS):["DENIED",words(&[0xbc799737]),words(&[0x997275b5])]}),
        vec![
            action("readMetrics", json!({"peer":99,"metrics":metrics})),
            action("readMetrics", json!({"peer":41,"metrics":[]})),
            action("readMetrics", json!({"peer":41,"metrics":metrics})),
        ],
        vec![json!(true); 3],
        json!({(METRICS):requests}),
    )]);
}

#[test]
fn suggested_post_flags_and_mini_app_resolution_use_the_expected_rpc_parameters() {
    let updates = updates(&[], 10);
    let button = wire([
        words(&[0x2f67a72f, 0]),
        text("Open"),
        words(&[0xc01a597a]),
        text("https://example.test"),
    ]);
    let suggest = |peer, namespace, kind, date: Option<u32>, comment: Option<&str>| {
        action(
            "suggested",
            json!({"peer":peer,"namespace":namespace,"id":5,"kind":kind,"date":date,"comment":comment}),
        )
    };
    let requested = |flags, suffix| {
        wire([
            words(&[0x8107455c, flags]),
            input_peer(41),
            words(&[5]),
            suffix,
        ])
    };
    let mini_app = |request| {
        wire([
            words(&[0xbf25b7f3, 0xf21158c6]),
            long(41),
            long(1041),
            text(request),
        ])
    };
    check([contract(
        setup(&[41], vec![]),
        json!({(SUGGESTED):[updates,"DENIED",updates,"DENIED"],(BUTTON):[button,"DENIED"]}),
        vec![
            suggest(41, CLOUD, "approve", None, None),
            suggest(41, CLOUD, "approve", Some(800), None),
            suggest(41, CLOUD, "reject", None, None),
            suggest(41, CLOUD, "reject", None, Some("Fix")),
            suggest(99, CLOUD, "approve", None, None),
            suggest(41, LOCAL, "approve", None, None),
            action("button", json!({"peer":41,"request":"req"})),
            action("button", json!({"peer":41,"request":"bad"})),
            action("button", json!({"peer":99,"request":"missing"})),
        ],
        [
            vec![json!(true); 6],
            vec![
                json!(["Open", ["webView", "https://example.test", true]]),
                Value::Null,
                Value::Null,
            ],
        ]
        .concat(),
        json!({(SUGGESTED):[requested(0,vec![]),requested(1,words(&[800])),requested(2,vec![]),requested(6,text("Fix"))],
            (BUTTON):[mini_app("req"),mini_app("bad")]}),
    )]);
}

fn rich_record(id: u32, date: u32, partial: bool) -> Vec<u8> {
    let block = wire([words(&[0x467a0766, 0x744694e0]), text("Full")]);
    wire([
        words(&[0xf901a47e, 0, 8192, id, 0x59511722]),
        long(41),
        words(&[date]),
        text("Remote"),
        words(&[0xbaf39d8b, if partial { 2 } else { 0 }]),
        vector(&[block]),
        vector(&[]),
        vector(&[]),
    ])
}

fn rich_row(id: u32, namespace: u32, invert: bool) -> Value {
    let mut attributes = vec![json!({"kind":"rich","paragraphs":["Preview"],"complete":false})];
    if invert {
        attributes.push(json!({"kind":"transpose"}));
    }
    edge_row(41, id, namespace, json!(attributes), false)
}

fn full_rich() -> Value {
    json!({"preview":{"blocks":[["paragraph","Preview"]],"complete":false},
        "full":{"blocks":[["paragraph","Full"]],"complete":true}})
}

fn stored_full_rich() -> Value {
    json!({"rich":full_rich(),"date":700,"text":"Body","invert":true})
}

fn rich_request(number: u32) -> Vec<u8> {
    wire([words(&[0x501569cf]), input_peer(41), words(&[number])])
}

#[test]
fn full_rich_text_preserves_the_preview_and_persists_a_complete_page() {
    let payload = || {
        wire([
            vector(&[rich_record(18, 700, false)]),
            vector(&[]),
            vector(&[]),
            vector(&[]),
        ])
    };
    let current = action("rich", id(41, 18, CLOUD));
    check([contract(
        setup(&[41], vec![rich_row(18, CLOUD, true)]),
        json!({(RICH):["DENIED",words(&[0x74535f21,1]),wire([words(&[0x1d73e7ea]),payload()]),
            wire([words(&[0xc776ba4e,0,4,1]),payload()])]}),
        vec![
            action("rich", id(99, 18, CLOUD)),
            action("rich", id(41, 18, SCHEDULED)),
            current.clone(),
            current.clone(),
            current.clone(),
            current,
            view(41, 18, CLOUD, "rich"),
        ],
        [
            vec![Value::Null; 4],
            vec![full_rich(), full_rich(), stored_full_rich()],
        ]
        .concat(),
        json!({(RICH):vec![rich_request(18);4]}),
    )]);
}

#[test]
fn scheduled_rich_text_matches_the_current_version_and_complete_timestamp() {
    let records = [
        rich_record(20, 700, false),
        rich_record(19, 699, false),
        rich_record(19, 700, true),
        rich_record(19, 700, false),
    ];
    let response = wire([
        words(&[0x5f206716, 0, 4]),
        vector(&records),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]);
    let remember = |key| {
        action(
            "remember",
            json!({"peer":41,"id":19,"namespace":SCHEDULED,"key":key}),
        )
    };
    let prepare = |key| action("prepareRich", json!({"keys":[key]}));
    check_with(
        [contract(
            setup(&[41], vec![rich_row(19, SCHEDULED, false)]),
            json!({(RICH):[response,response]}),
            vec![
                remember("stale"),
                action("replace", rich_row(19, SCHEDULED, true)),
                remember("current"),
                prepare("stale"),
                view(41, 19, SCHEDULED, "version"),
                prepare("current"),
                view(41, 19, SCHEDULED, "rich"),
                remember("full"),
                prepare("full"),
            ],
            vec![
                Value::Null,
                json!(true),
                Value::Null,
                json!(true),
                Value::Null,
                json!(true),
                stored_full_rich(),
                Value::Null,
                json!(true),
            ],
            json!({(RICH):vec![rich_request(19);2]}),
        )],
        |actual, expected| {
            let stale = actual["trace"][0].as_u64().unwrap();
            let current = actual["trace"][2].as_u64().unwrap();
            let full = actual["trace"][7].as_u64().unwrap();
            assert_ne!(stale, current);
            expected["trace"][0] = json!(stale);
            expected["trace"][2] = json!(current);
            expected["trace"][4] = json!(current);
            expected["trace"][7] = json!(full);
        },
    );
}
