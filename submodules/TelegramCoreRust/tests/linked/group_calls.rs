use crate::common::batch;
use serde_json::{json, Value};

const GROUP: u64 = 1 << 32;
const CHANNEL: u64 = 2 << 32;
const GET: &str = "phone.getGroupCall";
const PARTICIPANTS: &str = "phone.getGroupParticipants";
const ROSTER: &str = "phone.getGroupCallJoinAs";
const CREATE: &str = "phone.createGroupCall";
const SUBSCRIBE: &str = "phone.toggleGroupCallStartSubscription";
const START: &str = "phone.startScheduledGroupCall";
const SAVE: &str = "phone.saveDefaultGroupCallJoinAs";
const DISCARD: &str = "phone.discardGroupCall";
const JOIN: &str = "phone.joinGroupCall";
const CONFERENCE: &str = "phone.createConferenceCall";
const EXPORT: &str = "phone.exportGroupCallInvite";
const SETTINGS: &str = "phone.toggleGroupCallSettings";
const INVITE_CONFERENCE: &str = "phone.inviteConferenceCallParticipant";
const INVITE: &str = "phone.inviteToGroupCall";
const SHARE: &str = "phone.joinGroupCallPresentation";
const STOP_SHARE: &str = "phone.leaveGroupCallPresentation";
const LEAVE: &str = "phone.leaveGroupCall";
const TITLE: &str = "phone.editGroupCallTitle";
const CREDENTIALS: &str = "phone.getGroupCallStreamRtmpUrl";
const CHECK: &str = "phone.checkGroupCall";
const POLL: &str = "phone.getGroupCallChainBlocks";
const REMOVE: &str = "phone.deleteConferenceCallParticipants";
const BROADCAST: &str = "phone.sendConferenceCallBroadcast";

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

fn bytes(value: &[u8]) -> Vec<u8> {
    let length = value.len();
    assert!(length < 254);
    let mut data = Vec::with_capacity((length + 1).next_multiple_of(4));
    data.push(length as u8);
    data.extend_from_slice(value);
    data.resize(data.len().next_multiple_of(4), 0);
    data
}

fn text(value: &str) -> Vec<u8> {
    bytes(value.as_bytes())
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    wire(std::iter::once(words(&[0x1cb5c415, records.len() as u32])).chain(records.iter().cloned()))
}

fn call(id: u64) -> Vec<u8> {
    wire([words(&[0xd8aa840f]), long(id), long(72)])
}

fn slug(value: &str) -> Vec<u8> {
    wire([words(&[0xfe06823f]), text(value)])
}

fn message_ref(id: u32) -> Vec<u8> {
    words(&[0x8c10603f, id])
}

fn user_input(id: u64) -> Vec<u8> {
    wire([words(&[0xdde8a54c]), long(id), long(id + 1000)])
}

fn channel_input(id: u64) -> Vec<u8> {
    wire([words(&[0x27bcbbfc]), long(id), long(id + 1000)])
}

fn get(reference: Vec<u8>) -> Vec<u8> {
    wire([words(&[0x041845db]), reference, words(&[4])])
}

fn group_call_participants(offset: &str, sources: &[u32], limit: u32) -> Vec<u8> {
    wire([
        words(&[0xc558d8ab]),
        call(41),
        vector(&[]),
        vector(
            &sources
                .iter()
                .map(|source| words(&[*source]))
                .collect::<Vec<_>>(),
        ),
        text(offset),
        words(&[limit]),
    ])
}

fn join_request(id: u64, flags: u32, join_as: Vec<u8>, invite: Option<&str>) -> Vec<u8> {
    wire([
        words(&[0x8fb53057, flags]),
        call(id),
        join_as,
        invite.map_or_else(Vec::new, text),
        words(&[0x7d748d04]),
        text("{}"),
    ])
}

fn active() -> Vec<u8> {
    wire([
        words(&[0xefb2b617, 0x3693fe]),
        long(41),
        long(72),
        words(&[8]),
        text("Town Hall"),
        words(&[2, 80, 90, 6, 10]),
        long(57),
        words(&[0x59511722]),
        long(7),
    ])
}

fn discarded() -> Vec<u8> {
    wire([words(&[0x7780bcb4]), long(41), long(72), words(&[93])])
}

fn participant(id: u64, muted_by_you: bool) -> Vec<u8> {
    let sources = wire([
        words(&[0xdcb118b7]),
        text("SIM"),
        vector(&[words(&[11]), words(&[12])]),
    ]);
    let video = wire([
        words(&[0x67753ac8, 3]),
        text("cam"),
        vector(&[sources]),
        words(&[u32::MAX - 1]),
    ]);
    wire([
        words(&[
            0x2a3dc7ac,
            if muted_by_you { 0x8240 } else { 0x8045 },
            0x59511722,
        ]),
        long(id),
        words(&[7000, u32::MAX]),
        video,
    ])
}

fn call_page(value: Vec<u8>, participants: &[Vec<u8>]) -> Vec<u8> {
    wire([
        words(&[0x9e727aad]),
        value,
        vector(participants),
        text(""),
        vector(&[]),
        vector(&[]),
    ])
}

fn participant_page(participants: &[Vec<u8>]) -> Vec<u8> {
    wire([
        words(&[0xf47751b6, 9]),
        vector(participants),
        text("next"),
        vector(&[]),
        vector(&[]),
        words(&[20]),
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

fn call_update(value: Vec<u8>) -> Vec<u8> {
    wire([words(&[0x9d2216e0, 0]), value])
}

fn connection(params: &str) -> Vec<u8> {
    wire([words(&[0x0b783982, 0, 0x7d748d04]), text(params)])
}

fn chain(id: u32, block: &[u8], offset: u32) -> Vec<u8> {
    wire([
        words(&[0xa477288f]),
        call(41),
        words(&[id]),
        vector(&[bytes(block)]),
        words(&[offset]),
    ])
}

fn invite_link(link: &str) -> Vec<u8> {
    wire([words(&[0x204bd158]), text(link)])
}

fn invite_request(flags: u32, reference: Vec<u8>) -> Vec<u8> {
    wire([words(&[0xe6aa647f, flags]), reference])
}

fn active_info() -> Value {
    json!({"id":41,"hash":72,"count":8,"dc":2,"title":"Town Hall","schedule":90,"recording":80,
        "videoLimit":6,"sendAs":7,"messages":[true,true,57],"muted":[true,true],"ascending":true,
        "creator":true,"stream":true,"video":true,"subscribed":true})
}

fn value(value: Value) -> Value {
    json!({"value": value})
}

fn error(name: &str) -> Value {
    json!({"error": name})
}

fn action(op: &str, mut fields: Value) -> Value {
    fields["op"] = json!(op);
    fields
}

fn ref_id(id: u64) -> Value {
    json!({"kind": "id", "id": id, "hash": 72})
}

fn ref_link(slug: &str) -> Value {
    json!({"kind": "link", "slug": slug})
}

fn ref_message(peer: u64, namespace: u32, message: u32) -> Value {
    json!({"kind": "message", "peer": peer, "namespace": namespace, "message": message})
}

fn call_action(op: &str, mut fields: Value) -> Value {
    fields["call"] = json!(41);
    fields["hash"] = json!(72);
    fields["ref"] = ref_id(41);
    action(op, fields)
}

fn cache(peer: u64) -> Value {
    action("cache", json!({"peer": peer}))
}

fn cached_call(
    id: u64,
    hash: u64,
    title: Option<&str>,
    schedule: Option<u32>,
    subscribed: bool,
    stream: bool,
) -> Value {
    json!({"id":id,"hash":hash,"title":title,"schedule":schedule,"subscribed":subscribed,"stream":stream})
}

fn cached(call: Value, join_as: Option<u64>, about: Option<&str>, flags: u32) -> Value {
    let call = if call.is_null() {
        call
    } else {
        json!([
            call["id"],
            call["hash"],
            call["title"],
            call["schedule"],
            call["subscribed"],
            call["stream"]
        ])
    };
    json!({"call":call,"joinAs":join_as,"about":about,"flags":flags})
}

fn channel(
    id: u64,
    flags: u32,
    active: Value,
    join_as: Option<u64>,
    members: Option<u32>,
) -> Value {
    json!({"kind":"channel","peer":CHANNEL+id,"hash":1000+id,"title":"Call channel",
        "date":50,"version":0,"flags":flags,"about":"Channel about","active":active,"joinAs":join_as,"members":members})
}

fn joined(params: &str, mode: Value, admins: &[u64], participants: &[u64], chains: Value) -> Value {
    value(
        json!({"params":params,"mode":mode,"info":active_info(),"admins":admins,"creator":true,
        "title":"Town Hall","recording":80,"stars":57,"participants":participants,"chains":chains}),
    )
}

fn setup(users: &[u64], peers: Vec<Value>) -> Value {
    json!({"users": users, "peers": peers, "rows": [], "rosters": []})
}

fn contract(
    mut input: Value,
    replies: Value,
    actions: Vec<Value>,
    trace: Vec<Value>,
    payloads: Value,
) -> (Value, Value) {
    input["methods"] = json!(payloads.as_object().unwrap().keys().collect::<Vec<_>>());
    input["replies"] = replies;
    input["actions"] = json!(actions);
    (input, json!({"trace": trace, "payloads": payloads}))
}

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    check_with_random_id(cases, None);
}

fn check_with_random_id(
    cases: impl IntoIterator<Item = (Value, Value)>,
    random_id: Option<(&str, usize)>,
) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    for (index, (mut actual, expected)) in batch("linked-group_calls", &inputs)
        .into_iter()
        .zip(expected)
        .enumerate()
    {
        if let Some((method, offset)) = random_id {
            for request in actual["payloads"][method].as_array_mut().unwrap() {
                request.as_array_mut().unwrap()[offset..offset + 4].fill(json!(0));
            }
        }
        assert_eq!(actual, expected, "group-call input {index}");
    }
}

#[test]
fn summaries_validate_message_locations_and_distinguish_active_discarded_and_missing_calls() {
    let local = ref_message(7, 1, 42);
    let group = ref_message(GROUP + 3, 0, 42);
    let by_id = ref_id(41);
    let by_link = ref_link("room");
    let by_message = ref_message(7, 0, 42);
    let summary = |reference| action("summary", json!({"ref": reference}));
    let info = |reference| action("info", json!({"ref": reference}));
    let page = call_page(active(), &[participant(7, false), participant(8, false)]);
    let ended = call_page(discarded(), &[]);
    let requests = [
        call(41),
        slug("room"),
        message_ref(42),
        message_ref(42),
        slug("room"),
        call(41),
        call(41),
        call(41),
    ]
    .map(get);
    check([contract(
        setup(&[7], vec![]),
        json!({(GET): [page, ended, "INVALID", page, ended, "INVALID", ended, "INVALID"]}),
        vec![
            summary(local.clone()),
            info(local),
            summary(group.clone()),
            info(group),
            summary(by_id.clone()),
            summary(by_link.clone()),
            summary(by_message.clone()),
            info(by_message),
            info(by_link),
            info(by_id),
            call_action("audioSource", json!({})),
            call_action("audioSource", json!({})),
        ],
        vec![
            error("generic"),
            Value::Null,
            error("generic"),
            Value::Null,
            value(json!({"info":active_info(),"peers":[7]})),
            value(Value::Null),
            error("generic"),
            json!({"participants":[7],"duration":null}),
            json!({"participants":[],"duration":93}),
            Value::Null,
            json!(false),
            json!(false),
        ],
        json!({(GET):requests}),
    )]);
}

#[test]
fn participants_preserve_unsigned_sources_and_fall_back_to_top_participants_for_streams() {
    let fetch = |stream| {
        call_action(
            "participants",
            json!({"offset":"abc","sources":[u32::MAX],"limit":30,
        "ascending":false,"stream":stream}),
        )
    };
    let first = json!({"peer":7,"ssrc":u32::MAX,"mute":[true,false],"joinedVideo":true,
        "video":["cam",u32::MAX-1,true,[["SIM",[11,12]]]]});
    let second =
        json!({"peer":8,"ssrc":u32::MAX,"mute":[false,true],"joinedVideo":true,"video":null});
    let state = |next: Option<&str>, count, version, participants: Vec<Value>| {
        value(
            json!({"next":next,"count":count,"version":version,"ascending":false,"schedule":90,"participants":participants}),
        )
    };
    let page = call_page(active(), &[participant(7, false)]);
    check([contract(
        setup(&[7, 8], vec![]),
        json!({(GET):vec![page;4], (PARTICIPANTS):[
            participant_page(&[participant(7,false),participant(8,true)]), participant_page(&[]), "FAILED","FAILED"]}),
        vec![fetch(false), fetch(false), fetch(true), fetch(false)],
        vec![
            state(Some("next"), 9, 20, vec![first.clone(), second]),
            state(None, 9, 20, vec![]),
            state(None, 0, 0, vec![first]),
            error("generic"),
        ],
        json!({(GET):vec![get(call(41));4],(PARTICIPANTS):vec![group_call_participants("abc",&[u32::MAX],30);4]}),
    )]);
}

#[test]
fn group_creation_maps_errors_and_scheduled_activation_and_discard_update_the_cache() {
    let group = GROUP + 51;
    let peer = json!({"kind":"group","peer":group,"title":"Team","date":100,"version":1,"members":32,"flags":12});
    let create = |peer| {
        action(
            "create",
            json!({"peer":peer,"title":"Town Hall","schedule":90,"stream":true}),
        )
    };
    let subscribe =
        |subscribed| call_action("subscribe", json!({"peer":group,"subscribe":subscribed}));
    let activate = call_action("activate", json!({"peer":group}));
    let save = |id| action("saveIdentity", json!({"peer":group,"joinAs":id}));
    let discard = call_action("discard", json!({"peer":group}));
    let success = updates(&[connection("{}"), call_update(active())]);
    let no_call = updates(&[connection("{}")]);
    let initial = cached(Value::Null, None, None, 12);
    let scheduled = cached(
        cached_call(41, 72, Some("Town Hall"), Some(90), true, true),
        None,
        None,
        12,
    );
    let active_call = cached_call(41, 72, Some("Town Hall"), None, false, true);
    let live = cached(active_call.clone(), None, None, 12);
    let selected = cached(active_call, Some(7), None, 12);
    let wire_peer = wire([words(&[0x35a95cb9]), long(51)]);
    let request = wire([
        words(&[0x48cdc6d8, 7]),
        wire_peer.clone(),
        words(&[0]),
        text("Town Hall"),
        words(&[90]),
    ]);
    check_with_random_id(
        [contract(
            setup(&[7], vec![peer]),
            json!({
                (CREATE):["ANONYMOUS_CALLS_DISABLED","SCHEDULE_DATE_TOO_LATE","INVALID",no_call,success],
                (SUBSCRIBE):["INVALID",no_call,success],(START):["INVALID",no_call,success],
                (SAVE):["INVALID",words(&[0x997275b5])],(DISCARD):["INVALID",updates(&[])]
            }),
            vec![
                create(999),
                create(group),
                create(group),
                create(group),
                create(group),
                cache(group),
                create(group),
                cache(group),
                subscribe(false),
                activate.clone(),
                subscribe(false),
                activate.clone(),
                subscribe(true),
                activate,
                cache(group),
                save(999),
                save(7),
                cache(group),
                save(7),
                cache(group),
                discard.clone(),
                cache(group),
                discard,
                cache(group),
            ],
            vec![
                error("generic"),
                error("anonymousNotAllowed"),
                error("scheduledTooLate"),
                error("generic"),
                error("generic"),
                initial,
                value(active_info()),
                scheduled,
                json!(false),
                error("generic"),
                json!(false),
                error("generic"),
                json!(true),
                value(active_info()),
                live.clone(),
                json!(false),
                json!(false),
                live,
                json!(true),
                selected.clone(),
                json!(false),
                selected,
                json!(true),
                cached(Value::Null, None, None, 0),
            ],
            json!({
                (CREATE):vec![request;5],
                (SUBSCRIBE):([0xbc799737,0xbc799737,0x997275b5].map(|flag|wire([words(&[0x219c34e6]),call(41),words(&[flag])]))),
                (START):vec![wire([words(&[0x5680e342]),call(41)]);3],
                (SAVE):vec![wire([words(&[0x575e1f8c]),wire_peer,user_input(7)]);2],
                (DISCARD):vec![wire([words(&[0x7a777135]),call(41)]);2]
            }),
        )],
        Some((CREATE, 20)),
    );
}

fn user_join(join_as: Option<u64>) -> Value {
    call_action(
        "join",
        json!({"peer":7,"joinAs":join_as,"stream":false,"muted":true,
        "params":"{}","admins":[7],"invite":"pass"}),
    )
}

#[test]
fn join_maps_errors_and_retries_chain_conflicts_without_fetching_participants() {
    let normal = join_request(41, 7, words(&[0x7da07ec9]), Some("pass"));
    let selected = join_request(41, 7, user_input(7), Some("pass"));
    check([contract(
        setup(&[7], vec![]),
        json!({(JOIN):["GROUPCALL_ANONYMOUS_FORBIDDEN","GROUPCALL_PARTICIPANTS_TOO_MUCH","JOIN_AS_PEER_INVALID",
            "GROUPCALL_INVALID","CONF_WRITE_CHAIN_INVALID_1","OTHER"]}),
        [Some(999), None, None, Some(7), None, None]
            .map(user_join)
            .to_vec(),
        [
            "generic",
            "anonymousNotAllowed",
            "tooManyParticipants",
            "invalidJoinAsPeer",
            "generic",
            "generic",
        ]
        .map(error)
        .to_vec(),
        json!({(JOIN):[normal,normal,selected,normal,normal,normal],(PARTICIPANTS):[],(GET):[]}),
    )]);
}

#[test]
fn successful_join_uses_connection_parameters_and_merges_only_known_participants() {
    let additional = wire([
        words(&[0xf2ebdb4e]),
        call(41),
        vector(&[
            participant(7, false),
            participant(8, true),
            participant(9, false),
        ]),
        words(&[21]),
    ]);
    let modes = ["{}", "{\"stream\":true,\"rtmp\":true}", "bad"];
    let mut replies = vec![updates(&[call_update(active())])];
    replies.extend(modes.map(|params| {
        updates(&[
            call_update(active()),
            connection(params),
            additional.clone(),
            chain(0, b"A", 5),
            chain(1, b"B", 9),
        ])
    }));
    let chain_payloads = json!([[5, [[65]]], [9, [[66]]]]);
    let mut trace = vec![error("generic")];
    trace.extend(
        modes
            .into_iter()
            .zip([
                json!(["rtc"]),
                json!(["broadcast", true]),
                json!(["broadcast", false]),
            ])
            .map(|(params, mode)| joined(params, mode, &[7], &[7, 8], chain_payloads.clone())),
    );
    check([contract(
        setup(&[7, 8], vec![]),
        json!({(JOIN):replies,(GET):vec![call_page(active(),&[]);4],
            (PARTICIPANTS):vec![participant_page(&[participant(7,false)]);4]}),
        vec![user_join(None); 4],
        trace,
        json!({(JOIN):vec![join_request(41,7,words(&[0x7da07ec9]),Some("pass"));4],
            (GET):vec![get(call(41));4],(PARTICIPANTS):vec![group_call_participants("",&[],100);4]}),
    )]);
}

#[test]
fn conference_creation_and_revocation_require_a_speaker_invite() {
    let link = "https://t.me/call/room";
    let created = updates(&[call_update(active())]);
    let create = action("createConference", json!({}));
    let revoke = call_action("revoke", json!({"link":link}));
    let actions = [vec![create; 5], vec![revoke; 3]].concat();
    check_with_random_id(
        [contract(
            setup(&[], vec![]),
            json!({
                (CONFERENCE):["INVALID",updates(&[]),updates(&[call_update(discarded())]),created,created],
                (EXPORT):["INVALID",invite_link(link),"INVALID",invite_link("replaced")],
                (SETTINGS):["INVALID",updates(&[]),updates(&[])]
            }),
            actions,
            vec![
                error("generic"),
                error("generic"),
                error("generic"),
                error("generic"),
                value(json!({"slug":"room","link":link,"info":active_info()})),
                error("generic"),
                error("generic"),
                value(json!(["replaced", "replaced"])),
            ],
            json!({
                (CONFERENCE):vec![words(&[0x7d0444bb,0,0]);5],
                (EXPORT):vec![invite_request(1,call(41));4],
                (SETTINGS):vec![wire([words(&[0x974392f2,2]),call(41)]);3]
            }),
        )],
        Some((CONFERENCE, 8)),
    );
}

#[test]
fn listener_and_speaker_invites_distinguish_permission_and_missing_peer_failures() {
    let links = action(
        "links",
        json!({"ref":ref_link("public"),"conference":false}),
    );
    let invite = |peer| call_action("invite", json!({"peer":peer}));
    let conference_invite = |peer, video| {
        action(
            "inviteConference",
            json!({"peer":peer,"ref":ref_message(7,0,91),"video":video}),
        )
    };
    let user = wire([words(&[0xf21158c6]), long(7), long(1007)]);
    check([
        contract(
            setup(&[7], vec![]),
            json!({
                (EXPORT):[invite_link("listen"),invite_link("speak"),invite_link("restricted"),"INVALID","INVALID",invite_link("unused")],
                (INVITE_CONFERENCE):["USER_PRIVACY_RESTRICTED","INVALID",updates(&[])],
                (INVITE):["INVALID",updates(&[])]
            }),
            vec![
                links.clone(),
                links.clone(),
                links,
                conference_invite(7, true),
                conference_invite(7, true),
                conference_invite(7, true),
                conference_invite(8, false),
                invite(8),
                invite(7),
                invite(7),
            ],
            vec![
                json!(["listen", "speak"]),
                json!(["restricted", null]),
                Value::Null,
                json!({"error":["privacy",7]}),
                error("generic"),
                error("generic"),
                error("generic"),
                json!(false),
                json!(false),
                json!(true),
            ],
            json!({
                (EXPORT):([0,1,0,1,0,1].map(|flags|invite_request(flags,slug("public")))),
                (INVITE_CONFERENCE):vec![wire([words(&[0xbcf22685,1]),message_ref(91),user.clone()]);3],
                (INVITE):vec![wire([words(&[0x7b393160]),call(41),vector(&[user])]);2]
            }),
        ),
        contract(
            setup(&[], vec![]),
            json!({(EXPORT):["GROUPCALL_INVALID",invite_link("https://t.me/call/room")]}),
            vec![action("links", json!({"ref":ref_link("room"),"conference":true})); 2],
            vec![
                Value::Null,
                json!(["https://t.me/call/room", "https://t.me/call/room"]),
            ],
            json!({(EXPORT):vec![invite_request(1,slug("room"));2]}),
        ),
    ]);
}

#[test]
fn presentation_requires_an_endpoint_and_leave_and_title_propagate_errors() {
    let params = "{\"video\":{\"endpoint\":\"desk\"}}";
    let share = call_action("share", json!({"params":"{}"}));
    let stop = call_action("stopShare", json!({}));
    let leave = call_action("leave", json!({"source":u32::MAX}));
    let title = call_action("editTitle", json!({"title":"新"}));
    let ok = updates(&[]);
    check([contract(
        setup(&[], vec![]),
        json!({(SHARE):["INVALID", updates(&[call_update(active())]), updates(&[connection("bad")]),
                updates(&[connection("{\"video\":{}}")]),updates(&[connection(params)])],
            (STOP_SHARE):["INVALID",ok],(LEAVE):["INVALID",ok],(TITLE):["INVALID",ok]}),
        [
            vec![share; 5],
            vec![
                stop.clone(),
                leave.clone(),
                title.clone(),
                stop,
                leave,
                title,
            ],
        ]
        .concat(),
        [
            vec![error("generic"); 4],
            vec![
                value(json!(["desk", params])),
                json!(false),
                json!(false),
                json!(false),
                json!(true),
                json!(true),
                json!(true),
            ],
        ]
        .concat(),
        json!({
            (SHARE):vec![wire([words(&[0xcbea6bc4]),call(41),words(&[0x7d748d04]),text("{}")]);5],
            (STOP_SHARE):vec![wire([words(&[0x1c50d144]),call(41)]);2],
            (LEAVE):vec![wire([words(&[0x500377f9]),call(41),words(&[u32::MAX])]);2],
            (TITLE):vec![wire([words(&[0x1ca6ac0a]),call(41),text("新")]);2]
        }),
    )]);
}

#[test]
fn stream_credentials_carry_revoke_and_live_flags_and_source_checks_keep_unsigned_values() {
    let credentials = |peer, stream, revoke| {
        action(
            "credentials",
            json!({"peer":peer,"stream":stream,"revoke":revoke}),
        )
    };
    let sources = [u32::MAX, 0x80000000, 0];
    let check_sources = call_action("checkSources", json!({"sources":sources}));
    let response = wire([words(&[0x2dbf3432]), text("rtmp://fixture"), text("key")]);
    let source_vector = vector(&sources.map(|source| words(&[source])));
    check([contract(
        setup(&[7], vec![]),
        json!({(CREDENTIALS):["INVALID",response],(CHECK):[source_vector,"INVALID"]}),
        vec![
            credentials(8, false, false),
            credentials(7, false, false),
            credentials(7, true, true),
            check_sources.clone(),
            check_sources,
        ],
        vec![
            error("generic"),
            error("generic"),
            value(json!(["rtmp://fixture", "key"])),
            json!(sources),
            json!([]),
        ],
        json!({
            (CREDENTIALS): [wire([words(&[0x5af4c73a,0]),user_input(7),words(&[0xbc799737])]),
                wire([words(&[0x5af4c73a,1]),user_input(7),words(&[0x997275b5])])],
            (CHECK):vec![wire([words(&[0xb59cf977]),call(41),source_vector]);2]
        }),
    )]);
}

#[test]
fn conference_block_polling_filters_subchains_and_retries_opaque_broadcasts() {
    let poll = call_action("poll", json!({"chain":1,"offset":-1,"limit":20}));
    let remove = |mode| call_action("remove", json!({"mode":mode,"ids":[8,7],"block":[65]}));
    let broadcast = call_action("broadcast", json!({"block":[65]}));
    let suffix = wire([call(41), vector(&[long(8), long(7)]), bytes(b"A")]);
    let mixed = updates(&[
        chain(1, b"a", 4),
        call_update(active()),
        chain(0, b"x", 5),
        chain(1, b"b", 9),
    ]);
    check([contract(
        setup(&[], vec![]),
        json!({(POLL):["INVALID",updates(&[chain(0,b"x",5)]),mixed],(REMOVE):[updates(&[]),"INVALID"],
               (BROADCAST):["INVALID",updates(&[])]}),
        vec![
            poll.clone(),
            poll.clone(),
            poll,
            remove("kick"),
            remove("cleanup"),
            broadcast,
        ],
        vec![
            Value::Null,
            Value::Null,
            json!({"blocks":[[97],[98]],"offset":9}),
            json!("success"),
            json!("pollBlocksAndRetry"),
            json!(true),
        ],
        json!({
            (POLL):vec![wire([words(&[0xee9f88a6]),call(41),words(&[1,u32::MAX,20])]);3],
            (REMOVE):([2,1].map(|flag|wire([words(&[0x8ca60525,flag]),suffix.clone()]))),
            (BROADCAST):vec![wire([words(&[0xc6701900]),call(41),bytes(b"A")]);2]
        }),
    )]);
}

#[test]
fn inline_refresh_changes_each_conference_duration_and_leaves_stored_message_fields_intact() {
    let mut input = setup(&[7, 8, 9], vec![]);
    input["rows"] = json!([{"peer":7,"namespace":0,"message":601,"date":7050,"author":8,"text":"Meeting record",
    "bold":[[0,7]],"media":[
        {"kind":"conference","id":41,"duration":38,"flags":3,"participants":[8,9]},
        {"kind":"historyCleared"},
        {"kind":"conference","id":42,"duration":16,"flags":4,"participants":[9]}
    ]}]);
    let fields = json!({"peer":7,"namespace":0,"message":601});
    let refresh = action("refreshRow", fields.clone());
    let row = action("row", fields);
    let actions = (0..4)
        .flat_map(|_| [refresh.clone(), row.clone()])
        .collect();
    let trace = [Some(93),None,Some(93),None].into_iter().flat_map(|duration| [
        json!(true),
        json!({"media":[["conference",41,duration,3,[8,9]],["historyCleared"],["conference",42,duration,4,[9]]],
            "text":"Meeting record","date":7050,"author":8,"bold":[[0,7]]}),
    ]).collect();
    check([contract(
        input,
        json!({(GET):[call_page(discarded(),&[]),call_page(active(),&[]),call_page(discarded(),&[]),"GROUPCALL_INVALID"]}),
        actions,
        trace,
        json!({(GET):vec![get(message_ref(601));4]}),
    )]);
}

#[test]
fn channel_summary_updates_the_cached_call_and_discard_clears_only_call_fields_and_flags() {
    let peer = CHANNEL + 61;
    let initial = channel(
        61,
        49,
        cached_call(65, 75, Some("Cached"), Some(75), true, false),
        Some(7),
        None,
    );
    let summary = call_action("summary", json!({"peer":peer}));
    let scheduled_off = wire([
        words(&[0xefb2b617, 0x80]),
        long(41),
        long(72),
        words(&[2, 90, 4, 10]),
    ]);
    let expected = |call, join_as, flags| cached(call, join_as, Some("Channel about"), flags);
    let scheduled = expected(
        cached_call(41, 72, Some("Town Hall"), Some(90), true, true),
        Some(7),
        49,
    );
    check([contract(
        setup(&[], vec![initial]),
        json!({
            (GET):[call_page(active(),&[]),call_page(discarded(),&[])],
            (SUBSCRIBE):[updates(&[call_update(scheduled_off)])],
            (START):[updates(&[call_update(active())])],
            (DISCARD):[updates(&[])]
        }),
        vec![
            summary.clone(),
            cache(peer),
            summary,
            cache(peer),
            call_action("subscribe", json!({"peer":peer,"subscribe":false})),
            cache(peer),
            call_action("activate", json!({"peer":peer})),
            cache(peer),
            call_action("discard", json!({"peer":peer})),
            cache(peer),
        ],
        vec![
            value(json!({"info":active_info(),"peers":[]})),
            scheduled.clone(),
            value(Value::Null),
            scheduled,
            json!(true),
            expected(
                cached_call(41, 72, None, Some(90), false, false),
                Some(7),
                49,
            ),
            value(active_info()),
            expected(
                cached_call(41, 72, Some("Town Hall"), None, false, true),
                Some(7),
                49,
            ),
            json!(true),
            expected(Value::Null, None, 1),
        ],
        json!({
            (GET):vec![get(call(41));2],(SUBSCRIBE):[wire([words(&[0x219c34e6]),call(41),words(&[0xbc799737])])],
            (START):[wire([words(&[0x5680e342]),call(41)])],(DISCARD):[wire([words(&[0x7a777135]),call(41)])]
        }),
    )]);
}

#[test]
fn channel_join_errors_clear_only_the_relevant_cache_and_stream_join_adds_creator_permissions() {
    let peer = CHANNEL + 71;
    let initially_active = cached_call(41, 72, Some("Cached"), Some(80), false, false);
    let channel = channel(71, 2, initially_active.clone(), Some(7), None);
    let join = |id, join_as, peer_id: Option<u64>, stream_peer: Option<u64>| {
        action(
            "join",
            json!({"call":id,"ref":ref_id(id),"peer":peer_id,"joinAs":join_as,
            "stream":stream_peer.is_some(),"streamPeer":stream_peer,"muted":false,"params":"{}","admins":[8]}),
        )
    };
    let cached_call_only = cached(initially_active, None, Some("Channel about"), 2);
    let cache_empty = cached(Value::Null, None, Some("Channel about"), 2);
    let params = "{\"stream\":true}";
    let own = words(&[0x7da07ec9]);
    check([contract(
        setup(&[7, 8], vec![channel]),
        json!({(JOIN):["JOIN_AS_PEER_INVALID","GROUPCALL_INVALID","GROUPCALL_INVALID",updates(&[call_update(active()),connection(params)])],
               (GET):[call_page(active(),&[])],(PARTICIPANTS):[participant_page(&[participant(8,false)])]}),
        vec![
            join(41, Some(7), Some(peer), None),
            cache(peer),
            join(99, None, Some(peer), None),
            cache(peer),
            join(41, None, Some(peer), None),
            cache(peer),
            join(41, None, None, Some(peer)),
            cache(peer),
        ],
        vec![
            error("invalidJoinAsPeer"),
            cached_call_only.clone(),
            error("generic"),
            cached_call_only,
            error("generic"),
            cache_empty.clone(),
            joined(
                params,
                json!(["broadcast", false]),
                &[8, 1000],
                &[8],
                Value::Null,
            ),
            cache_empty,
        ],
        json!({
            (JOIN):[join_request(41,4,user_input(7),None),join_request(99,4,own.clone(),None),
                    join_request(41,4,own.clone(),None),join_request(41,4,own,None)],
            (GET):[get(call(41))],(PARTICIPANTS):[group_call_participants("",&[],100)]
        }),
    )]);
}

#[test]
fn saving_channel_identity_preserves_cache_on_rpc_error_and_accepts_a_false_reply() {
    let peer = CHANNEL + 81;
    let identity = CHANNEL + 82;
    let save = |join_as| action("saveIdentity", json!({"peer":peer,"joinAs":join_as}));
    let target = channel(81, 0, Value::Null, None, None);
    let other = channel(82, 0, Value::Null, None, None);
    let chosen = cached(Value::Null, Some(identity), Some("Channel about"), 0);
    let request = |selected| wire([words(&[0x575e1f8c]), channel_input(81), selected]);
    check([contract(
        setup(&[7], vec![target, other]),
        json!({(SAVE):[words(&[0xbc799737]),"JOIN_AS_PEER_INVALID",words(&[0x997275b5])]}),
        vec![
            save(identity),
            cache(peer),
            save(7),
            cache(peer),
            save(7),
            cache(peer),
        ],
        vec![
            json!(true),
            chosen.clone(),
            json!(false),
            chosen,
            json!(true),
            cached(Value::Null, Some(7), Some("Channel about"), 0),
        ],
        json!({(SAVE):[request(channel_input(82)),request(user_input(7)),request(user_input(7))]}),
    )]);
}

#[test]
fn display_as_refreshes_expired_rosters_and_reads_subscriber_counts_from_the_local_summary() {
    let id = CHANNEL + 91;
    let mut input = setup(&[7], vec![channel(91, 0, Value::Null, None, Some(73))]);
    input["rosters"] = json!([{"peer":7,"peers":[7],"timestamp":1}]);
    let counted = wire([
        words(&[0x7ad15240, 0x22100, 0]),
        long(91),
        long(1091),
        text("Counted channel"),
        words(&[0x37c1011c, 50, 74]),
    ]);
    let no_count = wire([
        words(&[0x7ad15240, 0x2100, 0]),
        long(92),
        long(1092),
        text("No count"),
        words(&[0x37c1011c, 50]),
    ]);
    let response = wire([
        words(&[0xafe5623f]),
        vector(&[]),
        vector(&[counted, no_count]),
        vector(&[]),
    ]);
    let available = action("roster", json!({"peer":7,"cached":true}));
    check([contract(
        input,
        json!({(ROSTER):[response]}),
        vec![
            available.clone(),
            available,
            action("roster", json!({"peer":999,"cached":false,"terminal":true})),
        ],
        vec![
            json!([[id, 74], [CHANNEL + 92, null]]),
            json!([[id, 73], [CHANNEL + 92, null]]),
            json!({"completed":true,"values":[]}),
        ],
        json!({(ROSTER):[wire([words(&[0xef7c213a]),user_input(7)])]}),
    )]);
}

#[test]
fn uncached_join_as_roster_stores_returned_groups_and_uses_the_rpc_count() {
    let chat = wire([
        words(&[0x41cbf256, 0x01800001]),
        long(51),
        text("Team"),
        words(&[0x37c1011c, 32, 100, 1]),
    ]);
    let response = wire([
        words(&[0xafe5623f]),
        vector(&[]),
        vector(&[chat]),
        vector(&[]),
    ]);
    let query = action("roster", json!({"peer":7,"cached":false}));
    let group = GROUP + 51;
    let create = action(
        "create",
        json!({"peer":group,"title":null,"schedule":null,"stream":false}),
    );
    check_with_random_id(
        [contract(
            setup(&[7], vec![]),
            json!({(ROSTER):[response,"INVALID"],(CREATE):["INVALID"]}),
            vec![query.clone(), query, create],
            vec![json!([[group, 32]]), json!([]), error("generic")],
            json!({
                (ROSTER):vec![wire([words(&[0xef7c213a]),user_input(7)]);2],
                (CREATE):[wire([words(&[0x48cdc6d8,0,0x35a95cb9]),long(51),words(&[0])])]
            }),
        )],
        Some((CREATE, 20)),
    );
}
