use serde_json::{json, Value};

const CALL: i64 = 900;
const HASH: i64 = 901;
const CHANNEL: i64 = 10;
const CHANNEL_HASH: i64 = 77;
const LOG: &str = "call log line one\nline two\n";

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Vec<u8> {
    assert!(value.len() < 254);
    let mut bytes = vec![value.len() as u8];
    bytes.extend_from_slice(value);
    bytes.resize((bytes.len() + 3) & !3, 0);
    bytes
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, records.len() as u32]);
    records
        .iter()
        .for_each(|record| bytes.extend_from_slice(record));
    bytes
}

fn joined(parts: &[Vec<u8>]) -> Vec<u8> {
    parts.concat()
}

fn call() -> Vec<u8> {
    joined(&[words(&[0xd8aa840f]), long(CALL), long(HASH)])
}

fn phone_call() -> Vec<u8> {
    joined(&[words(&[0x1e36fded]), long(CALL), long(HASH)])
}

fn input_channel() -> Vec<u8> {
    joined(&[words(&[0x27bcbbfc]), long(CHANNEL), long(CHANNEL_HASH)])
}

fn input_user(id: i64) -> Vec<u8> {
    joined(&[words(&[0xf21158c6]), long(id), long(id + 1000)])
}

fn input_user_peer(id: i64) -> Vec<u8> {
    joined(&[words(&[0xdde8a54c]), long(id), long(id + 1000)])
}

fn channel() -> Vec<u8> {
    joined(&[
        words(&[0x7ad15240, 1 << 8 | 1 << 13, 0]),
        long(CHANNEL),
        long(CHANNEL_HASH),
        blob(b"C"),
        words(&[0x37c1011c, 5]),
    ])
}

fn channel_peer_id() -> i64 {
    (2 << 32) | CHANNEL
}

fn updates(records: &[Vec<u8>]) -> Vec<u8> {
    joined(&[
        words(&[0x74ae4240]),
        vector(records),
        vector(&[]),
        vector(&[]),
        words(&[100, 0]),
    ])
}

fn group_call() -> Vec<u8> {
    joined(&[
        words(&[0xefb2b617, 1 << 4]),
        long(CALL),
        long(HASH),
        words(&[0, 2, 3, 1]),
    ])
}

fn phone_group_call() -> Vec<u8> {
    joined(&[
        words(&[0x9e727aad]),
        group_call(),
        vector(&[]),
        blob(b""),
        vector(&[]),
        vector(&[]),
    ])
}

fn group_participants() -> Vec<u8> {
    joined(&[
        words(&[0xf47751b6, 0]),
        vector(&[]),
        blob(b""),
        vector(&[]),
        vector(&[]),
        words(&[1]),
    ])
}

fn document(id: i64) -> Vec<u8> {
    joined(&[
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 1),
        blob(&[7]),
        words(&[20]),
        blob(b"application/octet-stream"),
        long(3),
        words(&[2]),
        vector(&[]),
    ])
}

fn model(document: Vec<u8>, version: u32) -> Vec<u8> {
    joined(&[words(&[0x1736aece]), document, words(&[version])])
}

fn exported(link: &str) -> Vec<u8> {
    joined(&[words(&[0x204bd158]), blob(link.as_bytes())])
}

fn truth() -> Vec<u8> {
    words(&[0x997275b5])
}

fn falsity() -> Vec<u8> {
    words(&[0xbc799737])
}

fn step(name: &str, fields: Value) -> Value {
    let mut op = json!({"do":name,"id":CALL,"hash":HASH,"channel":CHANNEL});
    for (key, value) in fields.as_object().unwrap() {
        op[key] = value.clone();
    }
    op
}

fn asking(name: &str, method: &str, reply: Value, fields: Value) -> Value {
    let mut op = step(name, fields);
    op["replies"] = json!([[method, reply]]);
    op["watch"] = json!([method]);
    op
}

fn failing(name: &str, method: &str, fields: Value) -> Value {
    asking(name, method, json!("CALL_REFUSED"), fields)
}

fn sent(events: Value, method: &str, payload: Vec<u8>) -> Value {
    json!([events, [[method, payload]]])
}

fn refused(method: &str, payload: Vec<u8>) -> Value {
    sent(json!([["error", "generic"]]), method, payload)
}

fn silent(events: Value) -> Value {
    json!([events, []])
}

fn payload(trace: &Value, index: usize) -> Vec<u8> {
    trace[1][index][1]
        .as_array()
        .unwrap()
        .iter()
        .map(|byte| byte.as_u64().unwrap() as u8)
        .collect()
}

fn observe(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-calls_engine", inputs)
}

fn run(ops: Vec<Value>) -> Value {
    observe(&[json!({"users":[1],"chats":[channel()],"ops":ops})]).remove(0)
}

#[test]
fn voip_models_ratings_and_debug_logs_use_their_own_methods() {
    let models = vector(&[
        model(document(5), 3),
        model(joined(&[words(&[0x36f8c871]), long(6)]), 4),
        model(document(8), 9),
    ]);
    let voip = "messages.getVoipModels";
    let rating = "phone.setCallRating";
    let debug = "phone.saveCallDebug";
    let trace = run(vec![
        asking("voipModels", voip, json!(models), json!({"number":2})),
        asking(
            "voipModels",
            voip,
            json!("FLOOD_WAIT_3"),
            json!({"number":2}),
        ),
        asking(
            "rate",
            rating,
            json!(updates(&[])),
            json!({"number":4,"text":"ok","flag":true}),
        ),
        asking(
            "rate",
            rating,
            json!(updates(&[])),
            json!({"number":1,"text":"","flag":false}),
        ),
        asking(
            "debugLog",
            debug,
            json!(truth()),
            json!({"text":"a","number":3}),
        ),
        asking(
            "debugLog",
            debug,
            json!(falsity()),
            json!({"text":"b","number":1}),
        ),
        failing("debugLog", debug, json!({"text":"c","number":1})),
        step(
            "debugLog",
            json!({"text":"d","number":16385,"watch":[debug]}),
        ),
    ]);
    let asked = joined(&[words(&[0x208de40b, 2])]);
    let rated = |flags: u32, stars: u32, comment: &[u8]| {
        joined(&[
            words(&[0x59ead627, flags]),
            phone_call(),
            words(&[stars]),
            blob(comment),
        ])
    };
    let saved = |log: &[u8]| {
        joined(&[
            words(&[0x277add7e]),
            phone_call(),
            words(&[0x7d748d04]),
            blob(log),
        ])
    };
    assert_eq!(
        trace,
        json!([
            sent(json!([[[5, 3], [8, 9]], "completed"]), voip, asked.clone()),
            sent(json!([["error", 400, "FLOOD_WAIT_3"]]), voip, asked),
            sent(json!(["value", "completed"]), rating, rated(1, 4, b"ok")),
            sent(json!(["value", "completed"]), rating, rated(0, 1, b"")),
            sent(json!(["done", "completed"]), debug, saved(b"aaa")),
            sent(json!(["sendFullLog", "completed"]), debug, saved(b"b")),
            sent(json!(["done", "completed"]), debug, saved(b"c")),
            silent(json!(["completed"]))
        ])
    );
}

#[test]
fn a_complete_debug_log_is_gzipped_uploaded_and_attached_to_the_call() {
    let part = "upload.saveFilePart";
    let save = "phone.saveCallLog";
    let upload = |reply: Value| {
        step(
            "completeLog",
            json!({"flag":true,"text":LOG,"replies":[[part, truth()], [save, reply]],"watch":[part, save]}),
        )
    };
    let trace = run(vec![
        step(
            "completeLog",
            json!({"flag":false,"text":LOG,"watch":[part, save]}),
        ),
        upload(json!(truth())),
        upload(json!("CALL_REFUSED")),
    ]);
    assert_eq!(trace[0], silent(json!(["completed"])));
    let gzipped = [
        31, 139, 8, 0, 0, 0, 0, 0, 2, 19, 75, 78, 204, 201, 81, 200, 201, 79, 87, 200, 201, 204,
        75, 85, 200, 207, 75, 229, 2, 51, 74, 202, 243, 185, 0, 74, 142, 195, 212, 27, 0, 0, 0,
    ];
    for index in [1, 2] {
        assert_eq!(trace[index][0], json!(["completed"]));
        assert_eq!(trace[index][1][0][0], json!(part));
        assert_eq!(trace[index][1][1][0], json!(save));
        let uploaded = payload(&trace[index], 0);
        let file = uploaded[4..12].to_vec();
        assert_eq!(
            uploaded,
            joined(&[
                words(&[0xb304a621]),
                file.clone(),
                words(&[0]),
                blob(&gzipped)
            ])
        );
        assert_eq!(
            payload(&trace[index], 1),
            joined(&[
                words(&[0x41248786]),
                phone_call(),
                words(&[0xf52ff27f]),
                file,
                words(&[1]),
                blob(b"file.jpg"),
                blob(b""),
            ])
        );
    }
}

#[test]
fn the_call_configuration_poll_stores_the_server_data() {
    let method = "phone.getCallConfig";
    let config = joined(&[words(&[0x7d748d04]), blob(br#"{"a":1}"#)]);
    let trace = run(vec![
        step("voipConfig", json!({})),
        asking(
            "voipConfigUpdates",
            method,
            json!(config),
            json!({"wait":method}),
        ),
        step("settle", json!({})),
        step("voipConfig", json!({})),
    ]);
    assert_eq!(
        trace,
        json!([
            silent(json!([null, "completed"])),
            sent(json!([]), method, words(&[0x55451fa9])),
            silent(json!(["completed"])),
            silent(json!([r#"{"a":1}"#, "completed"]))
        ])
    );
}

#[test]
fn group_call_management_forwards_its_arguments_and_reports_refusals() {
    let get = "phone.getGroupCall";
    let create = "phone.createGroupCall";
    let start = "phone.startScheduledGroupCall";
    let subscribe = "phone.toggleGroupCallStartSubscription";
    let join_as = "phone.saveDefaultGroupCallJoinAs";
    let join = "phone.joinGroupCall";
    let screen = "phone.joinGroupCallPresentation";
    let unscreen = "phone.leaveGroupCallPresentation";
    let leave = "phone.leaveGroupCall";
    let discard = "phone.discardGroupCall";
    let check = "phone.checkGroupCall";
    let invite = "phone.inviteToGroupCall";
    let title = "phone.editGroupCallTitle";
    let trace = run(vec![
        failing("current", get, json!({})),
        failing(
            "create",
            create,
            json!({"text":"T","number":55,"flag":true}),
        ),
        failing("startScheduled", start, json!({})),
        failing("subscribe", subscribe, json!({"flag":true})),
        asking("joinAs", join_as, json!(truth()), json!({"user":1})),
        failing("join", join, json!({"flag":true,"text":"{}"})),
        failing("screencast", screen, json!({"text":"{}"})),
        failing("leaveScreencast", unscreen, json!({})),
        failing("leave", leave, json!({"number":4294967295u32})),
        failing("stop", discard, json!({})),
        asking(
            "check",
            check,
            json!(joined(&[words(&[0x1cb5c415, 1, 4294967295])])),
            json!({"number":5}),
        ),
        asking("invite", invite, json!(updates(&[])), json!({"user":1})),
        failing("title", title, json!({"text":"New"})),
    ]);
    let created = payload(&trace[1], 0);
    let random = 8 + input_channel().len();
    assert_eq!(
        trace[1],
        refused(
            create,
            joined(&[
                words(&[0x48cdc6d8, 7]),
                input_channel(),
                created[random..random + 4].to_vec(),
                blob(b"T"),
                words(&[55]),
            ])
        )
    );
    let simple = |constructor: u32| joined(&[words(&[constructor]), call()]);
    let expected = [
        refused(get, joined(&[simple(0x041845db), words(&[4])])),
        trace[1].clone(),
        refused(start, simple(0x5680e342)),
        refused(subscribe, joined(&[simple(0x219c34e6), truth()])),
        sent(
            json!(["completed"]),
            join_as,
            joined(&[words(&[0x575e1f8c]), input_channel(), input_user_peer(1)]),
        ),
        refused(
            join,
            joined(&[
                words(&[0x8fb53057, 5]),
                call(),
                words(&[0x7da07ec9, 0x7d748d04]),
                blob(b"{}"),
            ]),
        ),
        refused(
            screen,
            joined(&[simple(0xcbea6bc4), words(&[0x7d748d04]), blob(b"{}")]),
        ),
        refused(unscreen, simple(0x1c50d144)),
        refused(leave, joined(&[simple(0x500377f9), words(&[4294967295])])),
        refused(discard, simple(0x7a777135)),
        sent(
            json!([[4294967295u32], "completed"]),
            check,
            joined(&[simple(0xb59cf977), words(&[0x1cb5c415, 1, 5])]),
        ),
        sent(
            json!(["completed"]),
            invite,
            joined(&[simple(0x7b393160), vector(&[input_user(1)])]),
        ),
        refused(title, joined(&[simple(0x1ca6ac0a), blob(b"New")])),
    ];
    assert_eq!(trace, json!(expected));
}

#[test]
fn conference_requests_forward_their_arguments() {
    let export = "phone.exportGroupCallInvite";
    let create = "phone.createConferenceCall";
    let toggle = "phone.toggleGroupCallSettings";
    let chain = "phone.getGroupCallChainBlocks";
    let broadcast = "phone.sendConferenceCallBroadcast";
    let invite = "phone.inviteConferenceCallParticipant";
    let remove = "phone.deleteConferenceCallParticipants";
    let blocks = joined(&[
        words(&[0xa477288f]),
        call(),
        words(&[1]),
        vector(&[blob(&[8, 9])]),
        words(&[4]),
    ]);
    let trace = run(vec![
        step(
            "links",
            json!({"flag":true,"replies":[[export, exported("speak")]],"watch":[export]}),
        ),
        step(
            "links",
            json!({"flag":false,"replies":[[export, exported("listen")], [export, exported("speak")]],"watch":[export]}),
        ),
        failing("createConference", create, json!({})),
        failing("revoke", toggle, json!({"text":"old"})),
        asking(
            "poll",
            chain,
            json!(updates(&[blocks])),
            json!({"number":1}),
        ),
        step(
            "broadcast",
            json!({"text":"blk","replies":vec![json!([broadcast, "CALL_REFUSED"]); 5],"watch":[broadcast]}),
        ),
        failing("conferenceInvite", invite, json!({"user":1,"flag":true})),
        failing("remove", remove, json!({"number":42,"text":"rm"})),
    ]);
    let exporting = |flags: u32| joined(&[words(&[0xe6aa647f, flags]), call()]);
    assert_eq!(
        trace[0],
        sent(
            json!([["speak", "speak"], "completed"]),
            export,
            exporting(1)
        )
    );
    assert_eq!(
        trace[1],
        json!([
            [["listen", "speak"], "completed"],
            [[export, exporting(0)], [export, exporting(1)]]
        ])
    );
    let created = payload(&trace[2], 0);
    assert_eq!(
        trace[2],
        refused(
            create,
            joined(&[words(&[0x7d0444bb, 0]), created[8..12].to_vec()])
        )
    );
    assert_eq!(
        trace[3],
        refused(toggle, joined(&[words(&[0x974392f2, 2]), call()]))
    );
    assert_eq!(
        trace[4],
        sent(
            json!([[[[8, 9]], 4], "completed"]),
            chain,
            joined(&[words(&[0xee9f88a6]), call(), words(&[1, 3, 9])])
        )
    );
    let broadcasted = joined(&[words(&[0xc6701900]), call(), blob(b"blk")]);
    assert_eq!(
        trace[5],
        json!([["completed"], vec![json!([broadcast, broadcasted]); 5]])
    );
    assert_eq!(
        trace[6],
        refused(
            invite,
            joined(&[words(&[0xbcf22685, 1]), call(), input_user(1)])
        )
    );
    assert_eq!(
        trace[7],
        sent(
            json!(["pollBlocksAndRetry", "completed"]),
            remove,
            joined(&[
                words(&[0x8ca60525, 2]),
                call(),
                words(&[0x1cb5c415, 1]),
                long(42),
                blob(b"rm"),
            ])
        )
    );
}

#[test]
fn participants_feed_a_context_and_join_as_peers_are_cached() {
    let get = "phone.getGroupCall";
    let list = "phone.getGroupParticipants";
    let peers = "phone.getGroupCallJoinAs";
    let listed = joined(&[
        words(&[0x7ad15240, 1 << 8 | 1 << 13 | 1 << 17, 0]),
        long(11),
        long(78),
        blob(b"J"),
        words(&[0x37c1011c, 5, 42]),
    ]);
    let answer = joined(&[
        words(&[0xafe5623f]),
        vector(&[joined(&[words(&[0xa2a5371e]), long(11)])]),
        vector(&[listed]),
        vector(&[]),
    ]);
    let trace = run(vec![
        step(
            "participants",
            json!({"text":"next","number":7,"flag":true,
                "replies":[[get, phone_group_call()], [list, group_participants()]],"watch":[get, list]}),
        ),
        step("context", json!({})),
        asking("peers", peers, json!(answer), json!({})),
        step("peers", json!({"watch":[peers]})),
        step("clearPeers", json!({"watch":[peers]})),
        asking("peers", peers, json!(answer), json!({})),
        step("setSettings", json!({"text":"kept"})),
        step("getSettings", json!({})),
        step("getSettings", json!({"id":1})),
        step("serverTime", json!({})),
        step(
            "currentPeerCall",
            json!({"replies":[["channels.getFullChannel", "CHANNEL_PRIVATE"],
                ["channels.getParticipant", "USER_NOT_PARTICIPANT"]],"watch":["channels.getFullChannel"]}),
        ),
    ]);
    let requested = joined(&[words(&[0xef7c213a]), input_channel()]);
    let fetched = json!([[[(2i64 << 32) | 11, 42]], "completed"]);
    let cached = json!([[[(2i64 << 32) | 11, null]], "completed"]);
    assert_eq!(
        trace[0],
        json!([
            [["state", 0, 0, 1], "completed"],
            [
                [get, joined(&[words(&[0x041845db]), call(), words(&[4])])],
                [
                    list,
                    joined(&[
                        words(&[0xc558d8ab]),
                        call(),
                        vector(&[]),
                        words(&[0x1cb5c415, 1, 7]),
                        blob(b"next"),
                        words(&[30]),
                    ])
                ]
            ]
        ])
    );
    assert_eq!(
        trace[1],
        silent(json!([["context", CALL, 1000, 0, 1], "completed"]))
    );
    assert_eq!(channel_peer_id(), 8589934602);
    assert_eq!(trace[2], sent(fetched.clone(), peers, requested.clone()));
    assert_eq!(trace[3], silent(cached));
    assert_eq!(trace[4], silent(json!(["completed"])));
    assert_eq!(trace[5], sent(fetched, peers, requested));
    assert_eq!(trace[6], silent(json!(["value", "completed"])));
    assert_eq!(trace[7], silent(json!(["kept", "completed"])));
    assert_eq!(trace[8], silent(json!([null, "completed"])));
    assert_eq!(
        trace[10],
        sent(
            json!([null, "completed"]),
            "channels.getFullChannel",
            joined(&[
                words(&[0x08736a09, 0xf35aec28]),
                long(CHANNEL),
                long(CHANNEL_HASH)
            ])
        )
    );
    let time = trace[9][0][0].as_i64().unwrap();
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_millis() as i64;
    assert!((time - now).abs() < 60_000);
}

#[test]
fn broadcast_and_stream_requests_go_through_the_call_datacenter() {
    let get = "phone.getGroupCall";
    let file = "upload.getFile";
    let channels = "phone.getGroupCallStreamChannels";
    let rtmp = "phone.getGroupCallStreamRtmpUrl";
    let part = |bytes: &[u8]| joined(&[words(&[0x096a18d5, 0xaa963b05, 1]), blob(bytes)]);
    let listed = joined(&[
        words(&[0xd0e482b2]),
        vector(&[joined(&[words(&[0x80eb48af, 2, 1]), long(5000)])]),
    ]);
    let url = joined(&[words(&[0x2dbf3432]), blob(b"rtmp://h/"), blob(b"key")]);
    let trace = run(vec![
        asking("dataSource", get, json!(phone_group_call()), json!({})),
        asking(
            "audioPart",
            file,
            json!(part(&[1, 2])),
            json!({"number":3000}),
        ),
        asking("videoPart", file, json!(part(&[3])), json!({"number":3500})),
        asking("streamState", channels, json!(listed), json!({})),
        failing("streamState", channels, json!({})),
        asking("credentials", rtmp, json!(url), json!({"flag":true})),
        failing("credentials", rtmp, json!({"flag":false})),
    ]);
    let location = |time: i64, scale: u32, video: &[u32], limit: u32| {
        let flags = if video.is_empty() { 0 } else { 1 };
        joined(&[
            words(&[0xbe5335be, 0, 0x0598a92a, flags]),
            call(),
            long(time),
            words(&[scale]),
            words(video),
            long(0),
            words(&[limit]),
        ])
    };
    assert_eq!(
        trace,
        json!([
            sent(
                json!([true, "completed"]),
                get,
                joined(&[words(&[0x041845db]), call(), words(&[4])])
            ),
            sent(
                json!([[1, 2], "completed"]),
                file,
                location(3000, 0, &[], 131072)
            ),
            sent(
                json!([[3], "completed"]),
                file,
                location(3500, 1, &[2, 1], 524288)
            ),
            sent(
                json!([[[2, 1, 5000]], "completed"]),
                channels,
                joined(&[words(&[0x1ab21940]), call()])
            ),
            sent(
                json!([null, "completed"]),
                channels,
                joined(&[words(&[0x1ab21940]), call()])
            ),
            sent(
                json!([["rtmp://h/", "key"], "completed"]),
                rtmp,
                joined(&[words(&[0x5af4c73a, 1]), input_channel(), truth()])
            ),
            sent(
                json!([["error", "generic"]]),
                rtmp,
                joined(&[words(&[0x5af4c73a, 0]), input_channel(), falsity()])
            )
        ])
    );
}
