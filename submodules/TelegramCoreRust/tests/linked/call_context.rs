use crate::common::batch;
use serde_json::{json, Value};

const GET: &str = "phone.getGroupCall";
const PAGE: &str = "phone.getGroupParticipants";
const EDIT: &str = "phone.editGroupCallParticipant";
const SETTINGS: &str = "phone.toggleGroupCallSettings";
const RECORD: &str = "phone.toggleGroupCallRecord";
const SUBSCRIBE: &str = "phone.toggleGroupCallStartSubscription";
const CALL_ID: u64 = 83;
const CALL_HASH: u64 = 94;
const ME: u64 = 7;

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: u64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn wire(parts: impl IntoIterator<Item = Vec<u8>>) -> Vec<u8> {
    parts.into_iter().flatten().collect()
}

fn text(value: &str) -> Vec<u8> {
    assert!(value.len() < 254);
    let mut bytes = vec![value.len() as u8];
    bytes.extend_from_slice(value.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    wire(std::iter::once(words(&[0x1cb5c415, records.len() as u32])).chain(records.iter().cloned()))
}

fn boolean(value: bool) -> Vec<u8> {
    words(&[if value { 0x997275b5 } else { 0xbc799737 }])
}

fn input_call(id: u64) -> Vec<u8> {
    wire([words(&[0xd8aa840f]), long(id), long(CALL_HASH)])
}

fn call() -> Vec<u8> {
    input_call(CALL_ID)
}

fn wire_member(peer: u64, source: u32, flags: u32) -> Vec<u8> {
    wire([
        words(&[0x2a3dc7ac, flags, 0x59511722]),
        long(peer),
        words(&[peer as u32 * 10, source]),
    ])
}

fn updated_members(reference: Vec<u8>, version: u32, records: &[Vec<u8>]) -> Vec<u8> {
    wire([
        words(&[0xf2ebdb4e]),
        reference,
        vector(records),
        words(&[version]),
    ])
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

fn edit(peer: u64, flags: u32, fields: impl IntoIterator<Item = Vec<u8>>) -> Vec<u8> {
    wire(
        [
            words(&[0xa5273abf, flags]),
            call(),
            words(&[0xdde8a54c]),
            long(peer),
            long(peer + 1000),
        ]
        .into_iter()
        .chain(fields),
    )
}

fn pages(entries: &[(u32, &str, u32, Vec<Vec<u8>>)]) -> Value {
    let get: Vec<_> = entries
        .iter()
        .map(|(count, _, version, _)| {
            wire([
                words(&[0x9e727aad, 0xefb2b617, 0]),
                long(CALL_ID),
                long(CALL_HASH),
                words(&[*count, 3, *version]),
                vector(&[]),
                text(""),
                vector(&[]),
                vector(&[]),
            ])
        })
        .collect();
    let page: Vec<_> = entries
        .iter()
        .map(|(count, offset, version, rows)| {
            wire([
                words(&[0xf47751b6, *count]),
                vector(rows),
                text(offset),
                vector(&[]),
                vector(&[]),
                words(&[*version]),
            ])
        })
        .collect();
    json!({(GET):get,(PAGE):page})
}

fn roster_requests(requests: Vec<Vec<u8>>) -> Value {
    let get = wire([words(&[0x041845db]), call(), words(&[4])]);
    json!({(GET):vec![get;requests.len()],(PAGE):requests})
}

fn page_request(token: &str, sources: &[u32]) -> Vec<u8> {
    let records: Vec<_> = sources.iter().map(|&value| words(&[value])).collect();
    wire([
        words(&[0xc558d8ab]),
        call(),
        vector(&[]),
        vector(&records),
        text(token),
        words(&[100]),
    ])
}

fn member(peer: u64) -> Value {
    json!({"peer":peer,"source":peer*100,"join":peer*10,"hand":false,"joinedVideo":false})
}

fn mute(can_unmute: bool, muted_by_you: bool) -> Value {
    json!({"canUnmute":can_unmute,"mutedByYou":muted_by_you})
}

fn time_bits(value: f64) -> String {
    value.to_bits().to_string()
}

fn default_mute(muted: bool, can_change: bool) -> Value {
    json!({"muted":muted,"canChange":can_change})
}

fn messages(enabled: bool, can_change: bool, price: Option<u32>) -> Value {
    json!({"enabled":enabled,"canChange":can_change,"price":price})
}

fn setup(users: &[u64], participants: Vec<Value>, creator: bool, peer: Option<u64>) -> Value {
    json!({"users":users,"id":CALL_ID,"hash":CALL_HASH,"myPeer":ME,"peer":peer,
        "state":{"participants":participants,"offset":"p1","admins":[],"creator":creator,
            "defaultMute":default_mute(false,true),"messages":messages(true,true,Some(12)),"ascending":true,
            "recording":34,"title":"Forum","schedule":65,"subscribed":false,"count":participants.len(),
            "video":true,"videoLimit":4,"stream":false,"stars":12,"sendAs":ME,"version":5}})
}

fn action(op: &str, mut details: Value) -> Value {
    details["op"] = json!(op);
    details
}

fn inspect(fields: &[&str], members: &[&str], wait: Value) -> Value {
    action(
        "state",
        json!({"fields":fields,"members":members,"wait":wait}),
    )
}

fn load(token: &str) -> Value {
    action("load", json!({"token":token}))
}

fn ensure(sources: &[u32]) -> Value {
    action("ensure", json!({"sources":sources}))
}

fn change(peer: u64, status: &str, minimal: bool, mute: Value) -> Value {
    json!({"peer":peer,"source":peer*100+1,"join":400,"activity":600,"mute":mute,"status":status,
        "volume":900,"about":"updated","joinedVideo":true,"stars":50,"minimal":minimal})
}

fn participants(version: u32, changes: Vec<Value>) -> Value {
    json!({"kind":"participants","version":version,"changes":changes,"clear":[]})
}

fn update(entries: Vec<Value>) -> Value {
    action("update", json!({"updates":entries}))
}

fn admins(peers: &[u64]) -> Value {
    action("admins", json!({"peers":peers}))
}

fn input(mut setup: Value, replies: Value, actions: Vec<Value>, methods: &Value) -> Value {
    setup["actions"] = json!(actions);
    setup["replies"] = replies;
    setup["methods"] = json!(methods.as_object().unwrap().keys().collect::<Vec<_>>());
    setup
}

fn expected(trace: Vec<Value>, payloads: Value) -> Value {
    json!({"trace":trace,"events":[],"states":[],"payloads":payloads})
}

fn contract(
    setup: Value,
    replies: Value,
    actions: Vec<Value>,
    trace: Vec<Value>,
    payloads: Value,
) -> (Value, Value) {
    (
        input(setup, replies, actions, &payloads),
        expected(trace, payloads),
    )
}

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let result = batch("linked-call_context", &inputs);
    assert_eq!(result, expected);
}

#[test]
fn pagination_rejects_stale_tokens_and_preserves_local_rows_and_version() {
    let fields = ["sources", "offset", "count", "version", "title"];
    check([contract(
        setup(&[7, 8, 9], vec![member(8), member(7)], false, None),
        pages(&[
            (
                15,
                "p2",
                18,
                vec![wire_member(8, 99, 0), wire_member(9, 900, 0)],
            ),
            (2, "ignored", 24, vec![]),
        ]),
        vec![
            load("stale"),
            load("p1"),
            load("p1"),
            inspect(&fields, &[], json!({"offset":"p2"})),
            load("p1"),
            load("p2"),
            inspect(&fields, &[], json!({"offset":null})),
        ],
        vec![
            json!({"sources":[700,800,900],"offset":"p2","count":15,"version":5,"title":"Forum"}),
            json!({"sources":[700,800,900],"offset":null,"count":15,"version":5,"title":"Forum"}),
        ],
        roster_requests(vec![page_request("p1", &[]), page_request("p2", &[])]),
    )]);
}

#[test]
fn missing_audio_sources_queue_without_advancing_the_page() {
    let mut local = member(7);
    local["presentation"] = json!({"endpoint":"desk","groups":[],"audio":701,"paused":false});
    check([contract(
        setup(&[7, 8, 9], vec![local], false, None),
        pages(&[
            (12, "unused", 8, vec![wire_member(8, 800, 0)]),
            (9, "", 9, vec![wire_member(9, 900, 0)]),
        ]),
        vec![
            ensure(&[700, 701]),
            action("requests", json!({"method":PAGE})),
            ensure(&[800]),
            ensure(&[800, 900]),
            inspect(
                &["sources", "offset", "count", "version"],
                &[],
                json!({"memberCount":3}),
            ),
            ensure(&[700, 701, 800, 900]),
        ],
        vec![
            json!([]),
            json!({"sources":[700,800,900],"offset":"p1","count":12,"version":5}),
        ],
        roster_requests(vec![page_request("", &[800]), page_request("", &[900])]),
    )]);
}

#[test]
fn a_version_gap_during_pagination_reloads_the_roster_and_keeps_permissions() {
    let mut local = member(7);
    local["rank"] = json!(5);
    local["activity"] = json!(1234);
    check([contract(
        setup(&[7, 8, 9], vec![local], true, None),
        pages(&[
            (10, "p2", 6, vec![wire_member(8, 800, 0)]),
            (
                2,
                "",
                20,
                vec![wire_member(9, 900, 0), wire_member(7, 777, 0)],
            ),
        ]),
        vec![
            admins(&[8]),
            load("p1"),
            update(vec![participants(
                10,
                vec![change(7, "left", false, Value::Null)],
            )]),
            inspect(
                &[
                    "participants",
                    "version",
                    "admins",
                    "creator",
                    "title",
                    "schedule",
                    "recording",
                    "messages",
                    "defaultMute",
                    "count",
                    "offset",
                ],
                &["source", "rank", "activity"],
                json!({"version":20}),
            ),
            update(vec![participants(
                21,
                vec![change(9, "left", false, Value::Null)],
            )]),
            inspect(&["sources", "version"], &[], json!({"version":21})),
        ],
        vec![
            json!({"participants":[{"source":777,"rank":5,"activity":null},{"source":900,"rank":null,"activity":null}],
            "version":20,"admins":[8],"creator":true,"title":"Forum","schedule":65,"recording":34,"messages":[true,true,12],
            "defaultMute":[false,true],"count":2,"offset":null}),
            json!({"sources":[777],"version":21}),
        ],
        roster_requests(vec![page_request("p1", &[]), page_request("", &[])]),
    )]);
}

#[test]
fn call_updates_restrict_hand_ratings_and_merge_minimal_settings() {
    let mut raised = member(9);
    raised["rating"] = json!(70);
    raised["hand"] = json!(true);
    let mut locked = member(7);
    locked["mute"] = mute(false, false);
    let hands = inspect(
        &["participants"],
        &["source", "hand", "rating"],
        Value::Null,
    );
    let settings = inspect(
        &[
            "defaultMute",
            "messages",
            "video",
            "count",
            "title",
            "schedule",
            "recording",
            "subscribed",
            "sources",
        ],
        &[],
        Value::Null,
    );
    let minimal = json!({"kind":"call","terminated":false,"defaultMute":default_mute(true,false),
        "messages":messages(false,false,None),"title":"Q&A","recording":12,"schedule":null,"video":false,"count":44,"minimal":true});
    let full = json!({"kind":"call","terminated":false,"defaultMute":default_mute(false,false),
        "messages":messages(true,false,Some(6)),"title":null,"recording":null,"schedule":85,"video":false,"count":null,"minimal":false});
    let row =
        |source, hand, rating: Option<u32>| json!({"source":source,"hand":hand,"rating":rating});
    check([contract(
        setup(&[], vec![raised, member(8), locked], false, None),
        json!({}),
        vec![
            hands.clone(),
            admins(&[1000]),
            hands,
            update(vec![minimal]),
            settings.clone(),
            update(vec![full]),
            action("removeLocal", json!({})),
            admins(&[]),
            action("subscribe", json!({"subscribed":true})),
            settings,
        ],
        vec![
            json!({"participants":[row(800,false,None),row(900,true,None),row(700,false,None)]}),
            json!({"participants":[row(900,true,Some(70)),row(800,false,None),row(700,false,None)]}),
            json!({"defaultMute":[true,true],"messages":[false,true,12],"video":true,"count":44,"title":"Q&A",
                "schedule":null,"recording":12,"subscribed":false,"sources":[900,800,700]}),
            json!({"defaultMute":[false,false],"messages":[true,false,6],"video":false,"count":44,"title":null,
                "schedule":85,"recording":null,"subscribed":false,"sources":[800,900]}),
        ],
        json!({(SUBSCRIBE):[]}),
    )]);
}

#[test]
fn membership_events_ignore_stale_updates_and_duplicate_joins() {
    let mut case = contract(
        setup(&[7, 8], vec![member(7)], false, None),
        json!({}),
        vec![
            update(vec![
                participants(4, vec![change(7, "left", false, Value::Null)]),
                participants(6, vec![change(8, "joined", false, mute(false, false))]),
                participants(
                    6,
                    vec![
                        change(8, "joined", false, Value::Null),
                        change(9, "left", false, Value::Null),
                    ],
                ),
                participants(7, vec![change(7, "left", false, Value::Null)]),
            ]),
            inspect(
                &["participants", "count", "version", "sendAs", "stars"],
                &["peer", "source", "activity", "stars", "mute", "joinedVideo"],
                json!({"version":7}),
            ),
        ],
        vec![
            json!({"participants":[{"peer":8,"source":801,"activity":time_bits(600.0),"stars":50,"mute":null,"joinedVideo":true}],
            "count":1,"version":7,"sendAs":7,"stars":12}),
        ],
        json!({}),
    );
    case.0["watchEvents"] = json!(true);
    case.1["events"] = json!([[8, true, false], [7, false, false]]);
    check([case]);
}

#[test]
fn minimal_participant_updates_preserve_personal_mute_volume_and_join_time() {
    let mut old = member(8);
    old["mute"] = mute(true, true);
    old["volume"] = json!(300);
    old["rank"] = json!(4);
    old["activity"] = json!(750);
    let fields = [
        "source", "mute", "volume", "join", "activity", "rank", "about",
    ];
    let local = json!({"source":700,"mute":null,"volume":null,"join":70,"activity":null,"rank":null,"about":null});
    check([contract(
        setup(&[7, 8], vec![member(7), old], false, None),
        json!({}),
        vec![
            update(vec![participants(
                6,
                vec![change(8, "none", true, Value::Null)],
            )]),
            inspect(&["participants"], &fields, json!({"version":6})),
            update(vec![participants(
                7,
                vec![change(8, "none", false, mute(false, false))],
            )]),
            inspect(&["participants"], &fields, json!({"version":7})),
        ],
        vec![
            json!({"participants":[{"source":801,"mute":[true,true],"volume":300,"join":80,"activity":time_bits(750.0),"rank":4,"about":"updated"},local]}),
            json!({"participants":[local,{"source":801,"mute":[false,false],"volume":900,"join":80,"activity":null,"rank":null,"about":"updated"}]}),
        ],
        json!({}),
    )]);
}

#[test]
fn speaker_reports_rank_peers_once_and_do_not_fetch_known_sources() {
    super::require_linked_backend();
    let report = |entries: Vec<Value>| action("speaking", json!({"entries":entries}));
    let guest = report(vec![json!({"peer":8,"source":800})]);
    let fields = ["peer", "rank", "source", "activity"];
    let snapshot = inspect(&["participants"], &fields, Value::Null);
    let payloads = json!({(GET):[],(PAGE):[]});
    let input = input(
        setup(&[], vec![member(7), member(8)], false, None),
        json!({}),
        vec![
            action("failed", json!({})),
            action("speakers", json!({})),
            report(vec![]),
            guest.clone(),
            snapshot.clone(),
            guest,
            report(vec![json!({"peer":7,"source":700})]),
            snapshot,
        ],
        &payloads,
    );
    let mut actual = batch("linked-call_context", &[input]).pop().unwrap();
    let activity = |value: &mut Value| {
        let bits = value.take().as_str().unwrap().parse().unwrap();
        let timestamp = f64::from_bits(bits);
        assert!(timestamp.is_finite() && timestamp > 0.0);
        timestamp
    };
    let first = activity(&mut actual["trace"][2]["participants"][0]["activity"]);
    let latest = activity(&mut actual["trace"][3]["participants"][0]["activity"]);
    activity(&mut actual["trace"][3]["participants"][1]["activity"]);
    assert!(latest >= first);
    assert_eq!(
        actual,
        expected(
            vec![
                json!(false),
                json!([]),
                json!({"participants":[{"peer":8,"rank":0,"source":800,"activity":null},{"peer":7,"rank":null,"source":700,"activity":null}]}),
                json!({"participants":[{"peer":8,"rank":0,"source":800,"activity":null},{"peer":7,"rank":1,"source":700,"activity":null}]})
            ],
            payloads,
        )
    );
}

fn change_mute(peer: u64, mute: Value, volume: u32) -> Value {
    action("mute", json!({"peer":peer,"mute":mute,"volume":volume}))
}

#[test]
fn failed_mute_edit_coalesces_the_overlay_and_restores_the_previous_volume() {
    let mut guest = member(8);
    guest["volume"] = json!(450);
    let row =
        |volume, mute: Value| json!({"participants":[{"source":800,"volume":volume,"mute":mute}]});
    let original = row(450, Value::Null);
    let mut case = contract(
        setup(&[8], vec![guest], false, None),
        json!({(EDIT):["CHAT_ADMIN_REQUIRED"]}),
        vec![
            change_mute(8, Value::Null, 450),
            change_mute(8, mute(false, true), 150),
            change_mute(8, mute(false, true), 333),
            inspect(
                &["participants"],
                &["source", "volume", "mute"],
                json!({"mutes":[null]}),
            ),
        ],
        vec![original.clone()],
        json!({(EDIT):[edit(8,3,[boolean(true),words(&[150])])]}),
    );
    case.0["watchStates"] = json!(["participants"]);
    case.0["watchMembers"] = json!(["source", "volume", "mute"]);
    case.1["states"] = json!([original, row(150, json!([false, true])), original]);
    check([case]);
}

#[test]
fn successful_mute_uses_the_server_volume_and_skips_updates_for_other_calls() {
    let row = wire([wire_member(8, 891, 0x281), words(&[220])]);
    let response = updates(&[
        updated_members(input_call(99), 30, &[]),
        updated_members(words(&[0x8c10603f, 10]), 33, &[]),
        updated_members(call(), 6, &[row]),
    ]);
    check([contract(
        setup(&[8], vec![member(8)], false, None),
        json!({(EDIT):[response]}),
        vec![
            change_mute(8, mute(false, true), 100),
            inspect(
                &["participants", "version"],
                &["source", "volume", "mute"],
                json!({"version":6}),
            ),
        ],
        vec![json!({"participants":[{"source":891,"volume":220,"mute":[false,true]}],"version":6})],
        json!({(EDIT):[edit(8,3,[boolean(true),words(&[100])])],(GET):[],(PAGE):[]}),
    )]);
}

#[test]
fn hand_and_video_edits_apply_server_versions_and_skip_duplicate_intents() {
    let responses = [
        (6, wire([wire_member(7, 700, 0x2000), long(345)])),
        (7, wire_member(7, 700, 0)),
        (8, wire_member(7, 701, 0x8000)),
        (9, wire_member(7, 702, 0x200)),
    ]
    .map(|(version, row)| updates(&[updated_members(call(), version, &[row])]));
    let video = action(
        "video",
        json!({"peer":7,"muted":false,"paused":true,"presentation":false}),
    );
    let raised = action("raise", json!({}));
    let lowered = action("lower", json!({}));
    let fields = ["version", "participants"];
    let member_fields = ["source", "hand", "rating", "mute", "joinedVideo"];
    let observed = |version| inspect(&fields, &member_fields, json!({"version":version}));
    check([contract(
        setup(&[7], vec![member(7)], false, None),
        json!({(EDIT):responses}),
        vec![
            lowered.clone(),
            raised.clone(),
            observed(6),
            raised,
            lowered,
            observed(7),
            video.clone(),
            video,
            observed(8),
            action(
                "video",
                json!({"peer":7,"muted":null,"paused":true,"presentation":true}),
            ),
            observed(9),
        ],
        vec![
            json!({"version":6,"participants":[{"source":700,"hand":true,"rating":345,"mute":null,"joinedVideo":false}]}),
            json!({"version":7,"participants":[{"source":700,"hand":false,"rating":null,"mute":null,"joinedVideo":false}]}),
            json!({"version":8,"participants":[{"source":701,"hand":false,"rating":null,"mute":null,"joinedVideo":true}]}),
            json!({"version":9,"participants":[{"source":702,"hand":false,"rating":null,"mute":[false,true],"joinedVideo":false}]}),
        ],
        json!({(EDIT):[
            edit(7,5,[boolean(false),boolean(true)]),edit(7,5,[boolean(false),boolean(false)]),
            edit(7,56,[boolean(false),boolean(true),boolean(false)]),edit(7,32,[boolean(true)])]}),
    )]);
}

fn setting(flags: u32, fields: impl IntoIterator<Item = Vec<u8>>) -> Vec<u8> {
    wire(
        [words(&[0x974392f2, flags]), call()]
            .into_iter()
            .chain(fields),
    )
}

fn wait_requests(method: &str, count: u32) -> Value {
    action("waitRequests", json!({"method":method,"count":count}))
}

#[test]
fn administrative_changes_encode_only_distinct_settings_and_paid_message_prices() {
    let default = |muted| action("defaultMute", json!({"muted":muted}));
    let message =
        |enabled, price: Option<u32>| action("messages", json!({"enabled":enabled,"price":price}));
    let settings = inspect(&["defaultMute", "messages"], &[], Value::Null);
    check([contract(
        setup(&[], vec![member(7)], true, None),
        json!({(SETTINGS):vec![updates(&[]);5]}),
        vec![
            default(false),
            message(true, Some(12)),
            default(true),
            default(true),
            message(true, Some(55)),
            settings.clone(),
            message(true, Some(55)),
            message(false, None),
            default(false),
            action("resetLinks", json!({})),
            wait_requests(SETTINGS, 5),
            settings,
        ],
        vec![
            json!({"defaultMute":[true,true],"messages":[true,true,55]}),
            json!(true),
            json!({"defaultMute":[false,true],"messages":[false,true,null]}),
        ],
        json!({(SETTINGS):[
            setting(1,[boolean(true)]),setting(12,[boolean(true),long(55)]),
            setting(4,[boolean(false)]),setting(1,[boolean(false)]),setting(2,[])]}),
    )]);
}

fn record(flags: u32, fields: impl IntoIterator<Item = Vec<u8>>) -> Vec<u8> {
    wire(
        [words(&[0xf128c708, flags]), call()]
            .into_iter()
            .chain(fields),
    )
}

#[test]
fn recording_options_and_scheduled_subscription_use_independent_controls() {
    let subscribe = |enabled| action("subscribe", json!({"subscribed":enabled}));
    let recording = |enabled, title: Option<&str>, portrait: Option<bool>| {
        action(
            "record",
            json!({"recording":enabled,"title":title,"portrait":portrait}),
        )
    };
    check([contract(
        setup(&[7], vec![member(7)], true, Some(7)),
        json!({(RECORD):vec![updates(&[]);3],(SUBSCRIBE):["INVALID"]}),
        vec![
            subscribe(false),
            subscribe(true),
            subscribe(true),
            recording(true, Some("Panel"), Some(true)),
            recording(true, Some(""), Some(false)),
            recording(false, None, None),
            wait_requests(RECORD, 3),
            wait_requests(SUBSCRIBE, 1),
            inspect(&["recording", "subscribed"], &[], Value::Null),
        ],
        vec![
            json!(true),
            json!(true),
            json!({"recording":34,"subscribed":true}),
        ],
        json!({(RECORD):[record(7,[text("Panel"),boolean(true)]),record(5,[boolean(false)]),record(0,[])],
            (SUBSCRIBE):[wire([words(&[0x219c34e6]),call(),boolean(true)])]}),
    )]);
}
