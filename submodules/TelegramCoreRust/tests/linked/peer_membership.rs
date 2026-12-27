use crate::common::batch;
use serde_json::{json, Value};

const GROUP: u64 = 1 << 32;
const CHANNEL: u64 = 2 << 32;
const ADD_GROUP: &str = "messages.addChatUser";
const GET_PARTICIPANT: &str = "channels.getParticipant";
const INVITE_CHANNEL: &str = "channels.inviteToChannel";
const EDIT_GROUP_TITLE: &str = "messages.editChatTitle";
const EDIT_CHANNEL_TITLE: &str = "channels.editTitle";
const EDIT_ABOUT: &str = "messages.editChatAbout";
const COLOR: &str = "channels.updateColor";
const EMOJI: &str = "channels.updateEmojiStatus";
const REQUESTED_PEER: &str = "messages.sendBotRequestedPeer";
const CREATE_BOT: &str = "bots.createBot";
const BUTTON: &str = "bots.getRequestedWebViewButton";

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
    let mut data = vec![length as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    wire(std::iter::once(words(&[0x1cb5c415, items.len() as u32])).chain(items.iter().cloned()))
}

fn updates(rows: &[Vec<u8>], chats: &[Vec<u8>], combined: bool) -> Vec<u8> {
    let (constructor, trailer) = if combined {
        (0x725b04c3, words(&[7200, 0, 0]))
    } else {
        (0x74ae4240, words(&[7200, 0]))
    };
    wire([
        words(&[constructor]),
        vector(rows),
        vector(&[]),
        vector(chats),
        trailer,
    ])
}

fn empty_updates() -> Vec<u8> {
    updates(&[], &[], false)
}

fn invited(updates: Vec<u8>, missing: &[Vec<u8>]) -> Vec<u8> {
    wire([words(&[0x7f5defa6]), updates, vector(missing)])
}

fn missing_invitee(id: u64, flags: u32) -> Vec<u8> {
    wire([words(&[0x628c9224, flags]), long(id)])
}

fn participant_reply(participant: Vec<u8>) -> Vec<u8> {
    wire([words(&[0xdfb80317]), participant, vector(&[]), vector(&[])])
}

fn input_channel(id: u64) -> Vec<u8> {
    wire([words(&[0xf35aec28]), long(id), long(id + 1000)])
}

fn input_peer_channel(id: u64) -> Vec<u8> {
    wire([words(&[0x27bcbbfc]), long(id), long(id + 1000)])
}

fn input_peer_user(id: u64) -> Vec<u8> {
    wire([words(&[0xdde8a54c]), long(id), long(id + 1000)])
}

fn input_peer_group(id: u64) -> Vec<u8> {
    wire([words(&[0x35a95cb9]), long(id)])
}

fn input_user(id: u64) -> Vec<u8> {
    wire([words(&[0xf21158c6]), long(id), long(id + 1000)])
}

fn add_group_request(group: u64, user: u64) -> Vec<u8> {
    wire([
        words(&[0xcbc6d107]),
        long(group),
        input_user(user),
        words(&[100]),
    ])
}

fn participant_request(channel: u64, user: u64) -> Vec<u8> {
    wire([
        words(&[0xa0ab6cc6]),
        input_channel(channel),
        input_peer_user(user),
    ])
}

fn invite_channel_request(channel: u64, users: &[u64]) -> Vec<u8> {
    wire([
        words(&[0xc9e33d54]),
        input_channel(channel),
        vector(&users.iter().copied().map(input_user).collect::<Vec<_>>()),
    ])
}

fn channel_wire(id: u64, title: &str, flags2: u32) -> Vec<u8> {
    wire([
        words(&[0x7ad15240, 0x2100, flags2]),
        long(id),
        long(id + 1000),
        text(title),
        words(&[0x37c1011c, 19]),
    ])
}

fn group(id: u64, cache: Value) -> Value {
    json!({"kind":"group","id":GROUP+id,"title":"Original group","count":7,"date":12,"version":1,"cache":cache})
}

fn channel(id: u64, cache: Value) -> Value {
    json!({"kind":"channel","id":CHANNEL+id,"hash":1000+id,"title":"Original channel","date":19,"version":0,"cache":cache})
}

fn action(op: &str, peer: u64, mut fields: Value) -> Value {
    fields["op"] = json!(op);
    fields["peer"] = json!(peer);
    fields
}

fn read(peer: u64, view: &str) -> Value {
    action("read", peer, json!({"view":view}))
}

fn value(result: Value) -> Value {
    json!({"value":result})
}

fn success() -> Value {
    value(json!(true))
}

fn error(result: &str) -> Value {
    json!({"error":result})
}

fn setup(users: &[u64], peers: Vec<Value>) -> Value {
    json!({"users":users,"peers":peers,"presences":[]})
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

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    for (index, (actual, expected)) in batch("linked-peer_membership", &inputs)
        .into_iter()
        .zip(expected)
        .enumerate()
    {
        assert_eq!(actual, expected, "peer membership input {index}");
    }
}

#[test]
fn group_invitation_uses_the_service_message_date_and_deduplicates_the_cached_roster() {
    let peer = GROUP + 101;
    let owner = json!({"kind":"creator","id":1000,"rank":"Owner"});
    let input = setup(
        &[102],
        vec![group(101, json!({"version":9,"roster":[owner]}))],
    );
    let service = wire([
        words(&[0x1f2b0afd, 0x7a800e0a, 0, 51, 0x36c6019a]),
        long(101),
        words(&[7654, 0x15cefd00]),
        vector(&[long(102)]),
        words(&[21, 1]),
    ]);
    let reply = invited(updates(&[service], &[], false), &[]);
    let invite = action("groupInvite", peer, json!({"member":102}));
    let snapshot = read(peer, "roster");
    let roster = json!([
        9,
        [
            ["creator", 1000, "Owner"],
            ["member", 102, 1000, 7654, null]
        ]
    ]);
    check([contract(
        input,
        json!({(ADD_GROUP):[reply,reply]}),
        vec![invite.clone(), snapshot.clone(), invite, snapshot],
        vec![success(), roster.clone(), success(), roster],
        json!({(ADD_GROUP):vec![add_group_request(101,102);2]}),
    )]);
}

#[test]
fn group_invite_errors_preserve_the_roster_and_return_only_known_privacy_details() {
    let peer = GROUP + 111;
    let input = setup(&[112], vec![group(111, json!({"version":3,"roster":[]}))]);
    let add = |peer, member| action("groupInvite", peer, json!({"member":member}));
    let privacy = invited(
        empty_updates(),
        &[missing_invitee(112, 3), missing_invitee(999, 1)],
    );
    let mut actions = vec![add(peer, 112); 6];
    actions.extend([add(peer, 999), add(112, 112), read(peer, "roster")]);
    check([contract(
        input,
        json!({(ADD_GROUP):["USERS_TOO_MUCH","USER_CHANNELS_TOO_MUCH","USER_PRIVACY_RESTRICTED",
            "USER_NOT_MUTUAL_CONTACT","CHAT_ADMIN_REQUIRED",privacy]}),
        actions,
        vec![
            error("groupFull"),
            error("tooManyChannels"),
            json!({"error":["privacy",null]}),
            json!({"error":["privacy",null]}),
            error("generic"),
            json!({"error":["privacy",[[112,true,true]]]}),
            error("generic"),
            error("generic"),
            json!([3, []]),
        ],
        json!({(ADD_GROUP):vec![add_group_request(111,112);6]}),
    )]);
}

#[test]
fn channel_reinvite_clears_the_ban_and_retains_rank_presence_and_subscription() {
    let peer = CHANNEL + 121;
    let initial = channel(121, json!({"members":14,"admins":2,"banned":5,"kicked":1}));
    let mut input = setup(&[122], vec![initial]);
    input["presences"] = json!([{"id":122,"hidden":false,"activity":3600}]);
    let banned = wire([
        words(&[0xd5f0ad91, 5, 0x59511722]),
        long(122),
        long(1000),
        words(&[3550, 0x9f120418, 1, 9000]),
        text("Guide"),
    ]);
    let member = wire([
        words(&[0x1bd54456, 5]),
        long(122),
        words(&[3550, 9800]),
        text("Guide"),
    ]);
    let add = action("channelInvite", peer, json!({"member":122}));
    let observe = |previous: Value, current: Value| {
        value(json!({"previous":previous,"participant":current,
        "peer":122,"peers":[122],"activity":3600}))
    };
    let active = json!(["member", 122, 3550, null, null, "Guide", 9800]);
    check([contract(
        input,
        json!({(GET_PARTICIPANT):[participant_reply(banned),participant_reply(member)],
            (INVITE_CHANNEL):vec![invited(empty_updates(),&[]);2]}),
        vec![add.clone(), read(peer, "counts"), add, read(peer, "counts")],
        vec![
            observe(
                json!([
                    "member",
                    122,
                    3550,
                    null,
                    [1, 9000, 1000, 3550, false],
                    "Guide",
                    null
                ]),
                json!(["member", 122, 3550, null, null, "Guide", null]),
            ),
            json!([15, 2, 5, 0]),
            observe(active.clone(), active),
            json!([15, 2, 5, 0]),
        ],
        json!({
            (GET_PARTICIPANT):vec![participant_request(121,122);2],
            (INVITE_CHANNEL):vec![invite_channel_request(121,&[122]);2],
        }),
    )]);
}

#[test]
fn channel_invitation_maps_single_and_batch_failures_and_filters_non_users() {
    let peer = CHANNEL + 131;
    let group_peer = GROUP + 132;
    let mut input = setup(
        &[133, 134],
        vec![channel(131, Value::Null), group(132, Value::Null)],
    );
    input["awaitDispatch"] = json!({"method":GET_PARTICIPANT,"error":"USER_NOT_PARTICIPANT"});
    let add = action("channelInvite", peer, json!({"member":133}));
    let add_batch = |peer, members: &[u64]| action("batchInvite", peer, json!({"members":members}));
    let single_failures = [
        "USER_CHANNELS_TOO_MUCH",
        "USERS_TOO_MUCH",
        "USER_NOT_MUTUAL_CONTACT",
        "USER_KICKED",
        "BOT_GROUPS_BLOCKED",
        "BOTS_TOO_MUCH",
        "USER_BOT",
        "USER_PRIVACY_RESTRICTED",
        "CHANNEL_PRIVATE",
    ];
    let mut replies = single_failures.map(|failure| json!(failure)).to_vec();
    replies.push(json!(invited(empty_updates(), &[missing_invitee(133, 2)])));
    replies.push(json!(invited(
        empty_updates(),
        &[
            missing_invitee(134, 1),
            missing_invitee(999, 3),
            missing_invitee(133, 2)
        ]
    )));
    replies.extend(
        [
            "CHANNELS_TOO_MUCH",
            "USER_PRIVACY_RESTRICTED",
            "USER_NOT_MUTUAL_CONTACT",
            "USERS_TOO_MUCH",
            "USER_KICKED",
            "BOT_GROUPS_BLOCKED",
        ]
        .map(|failure| json!(failure)),
    );
    let mut actions = vec![add; 10];
    actions.extend(vec![add_batch(peer, &[134, group_peer, 999, 133]); 7]);
    actions.push(add_batch(group_peer, &[133]));
    let mut trace = [
        "tooMuchJoined",
        "limitExceeded",
        "notMutualContact",
        "kicked",
        "botDoesntSupportGroups",
        "tooMuchBots",
    ]
    .map(error)
    .to_vec();
    trace.extend([
        json!({"error":["bot",133]}),
        json!({"error":["restricted",null]}),
        error("generic"),
        json!({"error":["restricted",[133,false,true]]}),
        value(json!([[134, true, false], [133, false, true]])),
        error("tooMuchJoined"),
        json!({"error":["restricted",null]}),
        error("notMutualContact"),
        error("limitExceeded"),
        error("kicked"),
        error("generic"),
        error("generic"),
    ]);
    let mut lookups = vec![participant_request(131, 133); 10];
    lookups.push(wire([
        words(&[0xa0ab6cc6]),
        input_channel(131),
        words(&[0x7da07ec9]),
    ]));
    let mut requests = vec![invite_channel_request(131, &[133]); 10];
    requests.extend(vec![invite_channel_request(131, &[134, 133]); 7]);
    check([contract(
        input,
        json!({(GET_PARTICIPANT):vec!["USER_NOT_PARTICIPANT";10],(INVITE_CHANNEL):replies}),
        actions,
        trace,
        json!({(GET_PARTICIPANT):lookups,(INVITE_CHANNEL):requests}),
    )]);
}

#[test]
fn title_edits_route_by_peer_type_and_persist_the_returned_titles() {
    let group_peer = GROUP + 141;
    let channel_peer = CHANNEL + 142;
    let title = |peer, title| action("title", peer, json!({"title":title}));
    let group_wire = wire([
        words(&[0x41cbf256, 0]),
        long(141),
        text("Saved group"),
        words(&[0x37c1011c, 9, 12, 3]),
    ]);
    check([contract(
        setup(
            &[143],
            vec![group(141, Value::Null), channel(142, Value::Null)],
        ),
        json!({
            (EDIT_GROUP_TITLE):[updates(&[],&[group_wire],false),"CHAT_ADMIN_REQUIRED"],
            (EDIT_CHANNEL_TITLE):[updates(&[],&[channel_wire(142,"Saved channel",0)],false),empty_updates()]
        }),
        vec![
            title(group_peer, "Requested group"),
            title(channel_peer, "Requested channel"),
            title(group_peer, "Denied"),
            title(channel_peer, "No returned chat"),
            title(143, "Wrong kind"),
            title(999, "Unknown"),
            read(group_peer, "title"),
            read(channel_peer, "title"),
        ],
        vec![
            success(),
            success(),
            error("generic"),
            success(),
            error("generic"),
            error("generic"),
            json!(["Saved group", 9, 3]),
            json!("Saved channel"),
        ],
        json!({
            (EDIT_GROUP_TITLE):[wire([words(&[0x73783ffd]),long(141),text("Requested group")]),
                wire([words(&[0x73783ffd]),long(141),text("Denied")])],
            (EDIT_CHANNEL_TITLE):[wire([words(&[0x566decd0]),input_channel(142),text("Requested channel")]),
                wire([words(&[0x566decd0]),input_channel(142),text("No returned chat")])],
        }),
    )]);
}

#[test]
fn description_updates_require_true_and_use_an_empty_wire_string_to_clear_the_value() {
    let group_peer = GROUP + 151;
    let channel_peer = CHANNEL + 152;
    let missing_cache = GROUP + 153;
    let input = setup(
        &[154],
        vec![
            group(151, json!({"about":"Group before"})),
            channel(152, json!({"about":"Channel before"})),
            group(153, Value::Null),
        ],
    );
    let edit = |peer, about: Option<&str>| action("about", peer, json!({"about":about}));
    let payload = |peer, about| wire([words(&[0xdef60797]), peer, text(about)]);
    check([contract(
        input,
        json!({(EDIT_ABOUT):[words(&[0xbc799737]),words(&[0x997275b5]),words(&[0x997275b5]),
            "CHAT_ADMIN_REQUIRED",words(&[0x997275b5])]}),
        vec![
            edit(group_peer, Some("Rejected value")),
            read(group_peer, "about"),
            edit(group_peer, Some("Accepted group")),
            edit(channel_peer, None),
            edit(channel_peer, Some("Denied")),
            edit(missing_cache, Some("No cache")),
            edit(154, None),
            edit(999, None),
            read(group_peer, "about"),
            read(channel_peer, "about"),
            read(missing_cache, "about"),
        ],
        vec![
            success(),
            json!({"about":"Group before"}),
            success(),
            success(),
            error("generic"),
            success(),
            error("generic"),
            error("generic"),
            json!({"about":"Accepted group"}),
            json!({"about":null}),
            Value::Null,
        ],
        json!({(EDIT_ABOUT):[
            payload(input_peer_group(151),"Rejected value"),payload(input_peer_group(151),"Accepted group"),
            payload(input_peer_channel(152),""),payload(input_peer_channel(152),"Denied"),
            payload(input_peer_group(153),"No cache"),
        ]}),
    )]);
}

fn color_request(flags: u32, color: Option<u32>, emoji: Option<u64>) -> Vec<u8> {
    wire([
        words(&[0xd8aa3671, flags]),
        input_channel(161),
        color.map_or_else(Vec::new, |value| words(&[value])),
        emoji.map_or_else(Vec::new, long),
    ])
}

fn sort_color_pairs(result: &mut Value) {
    let payloads = result["payloads"][COLOR].as_array_mut().unwrap();
    assert_eq!(payloads.len(), 9);
    for pair in payloads[3..].as_chunks_mut::<2>().0 {
        pair.sort_by_cached_key(Value::to_string);
    }
}

#[test]
fn name_and_profile_colors_persist_server_updates_and_prioritize_boost_errors() {
    super::require_linked_backend();
    let peer = CHANNEL + 161;
    let input = setup(
        &[],
        vec![channel(161, Value::Null), group(162, Value::Null)],
    );
    let name = wire([words(&[0xb54b5acf, 3, 5]), long(7001)]);
    let profile = wire([words(&[0xb54b5acf, 3, 3]), long(7002)]);
    let name_update = updates(
        &[],
        &[wire([
            channel_wire(161, "Name color applied", 128),
            name.clone(),
        ])],
        false,
    );
    let profile_update = updates(
        &[],
        &[wire([
            channel_wire(161, "Profile color applied", 384),
            name,
            profile,
        ])],
        true,
    );
    let combined = |name_color, profile_color: Option<u32>, profile_background: Option<u64>| {
        action(
            "colors",
            peer,
            json!({"nameColor":name_color,"profileColor":profile_color,"profileBackground":profile_background}),
        )
    };
    let (input, mut expected) = contract(
        input,
        json!({(COLOR):[name_update,profile_update,"CHAT_NOT_MODIFIED","INTERNAL","BOOSTS_REQUIRED_2",
                        "CHAT_NOT_MODIFIED","CHAT_NOT_MODIFIED","INTERNAL","CHAT_NOT_MODIFIED"]}),
        vec![
            action("nameColor", peer, json!({"nameColor":5,"background":7001})),
            read(peer, "colors"),
            action(
                "profileColor",
                peer,
                json!({"profileColor":3,"profileBackground":7002}),
            ),
            read(peer, "colors"),
            action("profileColor", peer, json!({})),
            combined(0, None, Some(7003)),
            combined(6, Some(1), None),
            combined(4, Some(2), None),
            action("nameColor", GROUP + 162, json!({"nameColor":0})),
            read(peer, "colors"),
        ],
        vec![
            success(),
            json!(["Name color applied", 5, 7001, null, null]),
            success(),
            json!(["Profile color applied", 5, 7001, 3, 7002]),
            success(),
            error("channelBoostRequired"),
            success(),
            error("generic"),
            error("generic"),
            json!(["Profile color applied", 5, 7001, 3, 7002]),
        ],
        json!({(COLOR):[
            color_request(5,Some(5),Some(7001)),color_request(7,Some(3),Some(7002)),color_request(2,None,None),
            color_request(4,Some(0),None),color_request(3,None,Some(7003)),
            color_request(4,Some(6),None),color_request(6,Some(1),None),
            color_request(4,Some(4),None),color_request(6,Some(2),None),
        ]}),
    );
    let mut actual = batch("linked-peer_membership", &[input]).remove(0);
    sort_color_pairs(&mut actual);
    sort_color_pairs(&mut expected);
    assert_eq!(actual, expected);
}

fn emoji_request(channel: u64, status: Vec<u8>) -> Vec<u8> {
    wire([words(&[0xf0d3e6a8]), input_channel(channel), status])
}

#[test]
fn emoji_status_persists_optional_expiry_and_treats_not_modified_as_success() {
    let peer = CHANNEL + 171;
    let set = |peer, file: Option<u64>, expires: Option<u32>| {
        action("status", peer, json!({"file":file,"expires":expires}))
    };
    check([contract(
        setup(
            &[],
            vec![channel(171, Value::Null), group(172, Value::Null)],
        ),
        json!({(EMOJI):[empty_updates(),"CHAT_NOT_MODIFIED","EMOJI_STATUS_INVALID",empty_updates()]}),
        vec![
            set(peer, Some(8123), Some(9876)),
            read(peer, "status"),
            set(peer, Some(8124), None),
            set(peer, Some(8999), None),
            read(peer, "status"),
            set(peer, None, None),
            set(GROUP + 172, None, None),
            read(peer, "status"),
        ],
        vec![
            json!(true),
            json!(["emoji", 8123, 9876]),
            json!(true),
            json!(false),
            json!(["emoji", 8124, null]),
            json!(true),
            json!(false),
            Value::Null,
        ],
        json!({(EMOJI):[
            emoji_request(171,wire([words(&[0xe7ff068a,1]),long(8123),words(&[9876])])),
            emoji_request(171,wire([words(&[0xe7ff068a,0]),long(8124)])),
            emoji_request(171,wire([words(&[0xe7ff068a,0]),long(8999)])),
            emoji_request(171,words(&[0x2de11aae])),
        ]}),
    )]);
}

#[test]
fn bot_requested_peers_distinguish_message_and_web_view_flags_and_filter_missing_peers() {
    let group_peer = GROUP + 183;
    let from_message = |ids: &[u64]| {
        action(
            "requestedMessage",
            181,
            json!({"message":25,"namespace":0,"button":4,"requested":ids}),
        )
    };
    let web_view = |peer, request, ids: &[u64]| {
        action(
            "requestedWebView",
            peer,
            json!({"request":request,"button":8,"requested":ids}),
        )
    };
    check([contract(
        setup(&[181, 182], vec![group(183, Value::Null)]),
        json!({(REQUESTED_PEER):[empty_updates(),"BUTTON_ID_INVALID"]}),
        vec![
            from_message(&[182, 999, group_peer]),
            web_view(181, "request-7", &[group_peer]),
            from_message(&[999]),
            web_view(999, "missing", &[182]),
        ],
        vec![success(), error("generic"), success(), success()],
        json!({(REQUESTED_PEER):[
            wire([words(&[0x6c5cf2a7,1]),input_peer_user(181),words(&[25,4]),vector(&[input_peer_user(182),input_peer_group(183)])]),
            wire([words(&[0x6c5cf2a7,2]),input_peer_user(181),text("request-7"),words(&[8]),vector(&[input_peer_group(183)])]),
        ]}),
    )]);
}

#[test]
fn bot_creation_persists_the_server_user_and_maps_username_errors() {
    let bot = wire([
        words(&[0xb1b8cc83, 0x400b, 0]),
        long(192),
        long(6192),
        text("Server Helper"),
        text("server_helper_bot"),
        words(&[7]),
    ]);
    let create = |peer, name, username, deeplink| {
        action(
            "bot",
            peer,
            json!({"name":name,"username":username,"deeplink":deeplink}),
        )
    };
    let mut actions = vec![create(191, "Helper", "helper_bot", true), read(192, "bot")];
    actions.extend(vec![create(191, "Helper", "helper_bot", false); 6]);
    actions.push(create(999, "Missing", "missing_bot", false));
    let request = |flags| {
        wire([
            words(&[0xe5b17f2b, flags]),
            text("Helper"),
            text("helper_bot"),
            input_user(191),
        ])
    };
    let mut requests = vec![request(1)];
    requests.extend(vec![request(0); 6]);
    check([contract(
        setup(&[191], vec![]),
        json!({(CREATE_BOT):[
            bot,"BOT_CREATE_LIMIT_EXCEEDED","USERNAME_OCCUPIED","USERNAME_SUFFIX_MISSING","USERNAME_PREMIUM_REQUIRED",
            "USERNAME_PREMIUM_SUFFIX_LIMIT_2","USERNAME_PURCHASE_AVAILABLE",
        ]}),
        actions,
        vec![
            value(json!(192)),
            json!(["Server Helper", "server_helper_bot", true]),
            error("limitExceeded"),
            error("occupied"),
            error("suffixNotAllowed"),
            error("premiumRequired"),
            json!({"error":["suffixLimitExceeded",2]}),
            error("generic"),
            error("generic"),
        ],
        json!({(CREATE_BOT):requests}),
    )]);
}

#[test]
fn a_web_view_button_preserves_contact_action_style_and_icon() {
    let button = wire([
        words(&[0x2f67a72f, 0x400, 0x4fdd3430, 12]),
        long(4901),
        text("Send contact"),
        words(&[0xdf3d36f9]),
    ]);
    let get = |peer, request| action("button", peer, json!({"request":request}));
    let request = |id| wire([words(&[0xbf25b7f3]), input_user(201), text(id)]);
    check([contract(
        setup(&[201], vec![]),
        json!({(BUTTON):[button,"WEBAPP_REQUEST_ID_INVALID"]}),
        vec![get(201, "web-4"), get(201, "expired"), get(999, "missing")],
        vec![
            value(json!(["Send contact", "requestPhone", null, 2, 4901])),
            error("generic"),
            error("generic"),
        ],
        json!({(BUTTON):[request("web-4"),request("expired")]}),
    )]);
}

#[test]
fn collectible_status_requires_complete_artwork_and_persists_both_media_files() {
    let peer = CHANNEL + 211;
    let model = json!({"kind":"model","name":"Start","file":9101,"namespace":5,
        "mime":"image/png","size":24,"rarity":"rare","crafted":false});
    let pattern = json!({"kind":"pattern","name":"Dots","file":9102,"namespace":5,
        "mime":"image/png","size":24,"rarity":"uncommon"});
    let backdrop = json!({"kind":"backdrop","name":"Ink","id":6,"inner":11,"outer":12,"pattern":13,"text":14,"rarity":"rare"});
    let gift = |attributes: Vec<Value>| {
        json!({"id":9001,"giftId":8,"title":"Paper Star","number":4,"slug":"paper-4",
        "issued":4,"total":10,"attributes":attributes})
    };
    let files = action("media", peer, json!({"namespace":5,"files":[9101,9102]}));
    check([contract(
        setup(&[], vec![channel(211, Value::Null)]),
        json!({(EMOJI):["CHAT_NOT_MODIFIED"]}),
        vec![
            action(
                "gift",
                peer,
                json!({"gift":gift(vec![model.clone(),pattern.clone()])}),
            ),
            read(peer, "status"),
            files.clone(),
            action(
                "gift",
                peer,
                json!({"gift":gift(vec![model,pattern,backdrop]),"expires":9900}),
            ),
            read(peer, "status"),
            files,
        ],
        vec![
            json!(false),
            Value::Null,
            json!([null, null]),
            json!(true),
            json!([
                "gift",
                9001,
                9101,
                "Paper Star",
                "paper-4",
                9102,
                11,
                12,
                13,
                14,
                9900
            ]),
            json!([9101, 9102]),
        ],
        json!({(EMOJI):[emoji_request(211,wire([words(&[0x07141dbf,1]),long(9001),words(&[9900])]))]}),
    )]);
}
