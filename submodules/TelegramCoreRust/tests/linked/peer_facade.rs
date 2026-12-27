use crate::common::batch;
use serde_json::{json, Value};

const GROUP: u64 = 1 << 32;
const CHANNEL: u64 = 2 << 32;
const VALIDATE_ACCOUNT: &str = "account.checkUsername";
const VALIDATE_CHANNEL: &str = "channels.checkUsername";
const REPORT: &str = "channels.reportAntiSpamFalsePositive";
const ANTI_SPAM: &str = "channels.toggleAntiSpam";
const TRANSLATION: &str = "channels.toggleAutotranslation";
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;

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

fn empty_updates() -> Vec<u8> {
    words(&[
        0x74ae4240, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 7200, 0,
    ])
}

fn input_channel(id: u64, hash: u64) -> Vec<u8> {
    wire([words(&[0xf35aec28]), long(id), long(hash)])
}

fn channel(id: u64, hash: u64, title: &str) -> Value {
    json!({"kind":"channel","id":CHANNEL+id,"hash":hash,"title":title,"date":1,"version":0})
}

fn group(id: u64, title: &str, migration: Value) -> Value {
    json!({"kind":"group","id":GROUP+id,"title":title,"count":4,"date":1,"version":0,"migration":migration})
}

fn setup(users: &[u64], peers: Vec<Value>) -> Value {
    json!({"users":users,"peers":peers,"cachedChannels":[],"presences":[],"settings":[]})
}

fn peer_action(op: &str, peer: u64) -> Value {
    json!({"op":op,"peer":peer})
}

fn pending(ids: &[u64]) -> Value {
    json!({"op":"pending","ids":ids})
}

fn notification(mute: Value, sound: Value, previews: &str, story: Value) -> Value {
    json!({"mute":mute,"sound":sound,"previews":previews,"story":story})
}

fn recent(id: u64, name: &str, presence: Value, settings: Value, members: Option<u64>) -> Value {
    json!([id, name, presence, settings, 0, members])
}

fn recent_users(ids: impl IntoIterator<Item = u64>) -> Value {
    Value::Array(
        ids.into_iter()
            .map(|id| recent(id, &format!("Fixture {id}"), Value::Null, Value::Null, None))
            .collect(),
    )
}

fn emitted(values: Value) -> Value {
    json!({"completed":true,"values":values})
}

fn contract(
    mut input: Value,
    replies: Value,
    actions: Vec<Value>,
    trace: Vec<Value>,
    payloads: Value,
) -> (Value, Value) {
    input["actions"] = json!(actions);
    input["replies"] = replies;
    input["methods"] = json!(payloads.as_object().unwrap().keys().collect::<Vec<_>>());
    (input, json!({"trace":trace,"payloads":payloads}))
}

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    for (index, (actual, expected)) in batch("linked-peer_facade", &inputs)
        .into_iter()
        .zip(expected)
        .enumerate()
    {
        assert_eq!(actual, expected, "peer facade input {index}");
    }
}

#[test]
fn recent_searches_keep_twenty_rows_and_move_existing_peers_to_the_front() {
    let users: Vec<_> = (1..=22).collect();
    let snapshot = json!({"op":"recent"});
    let mut actions = vec![snapshot.clone()];
    actions.extend(users.iter().map(|id| peer_action("recentAdd", *id)));
    actions.extend([
        snapshot.clone(),
        peer_action("recentAdd", 9),
        peer_action("recentRemove", 22),
        peer_action("recentRemove", 2),
        snapshot.clone(),
        json!({"op":"recentClear"}),
        snapshot,
    ]);
    let mut trace = vec![json!([])];
    trace.extend(vec![json!(true); 22]);
    trace.extend([
        recent_users((3..=22).rev()),
        json!(true),
        json!(true),
        json!(true),
        recent_users([
            9, 21, 20, 19, 18, 17, 16, 15, 14, 13, 12, 11, 10, 8, 7, 6, 5, 4, 3,
        ]),
        json!(true),
        json!([]),
    ]);
    check([contract(
        setup(&users, vec![]),
        json!({}),
        actions,
        trace,
        json!({}),
    )]);
}

#[test]
fn recent_searches_replace_migrated_groups_and_render_cached_peer_metadata() {
    let channel_peer = CHANNEL + 31;
    let old_peer = GROUP + 35;
    let mut input = setup(
        &[33],
        vec![
            channel(31, 1031, "Channel 31"),
            group(35, "Old group", json!({"peer":channel_peer,"hash":1031})),
        ],
    );
    input["cachedChannels"] = json!([{"id":channel_peer,"members":42,"admins":2}]);
    input["presences"] = json!([{"id":33,"until":9900,"activity":7200}]);
    input["settings"] = json!([{"id":33,"mute":"unmuted","sound":{"kind":"none"},"previews":"hide",
        "storyMute":0,"storyHide":0,"storySound":{"kind":"default"}}]);
    let migrated = recent(
        channel_peer,
        "Channel 31",
        Value::Null,
        Value::Null,
        Some(42),
    );
    let person = recent(
        33,
        "Fixture 33",
        json!([["present", 9900], 7200]),
        notification(
            json!(["unmuted"]),
            json!(["none"]),
            "hide",
            json!([0, 0, ["default"]]),
        ),
        None,
    );
    let snapshot = json!({"op":"recent"});
    check([contract(
        input,
        json!({}),
        vec![
            peer_action("recentAdd", 33),
            peer_action("recentAdd", old_peer),
            snapshot.clone(),
            peer_action("recentRemove", channel_peer),
            snapshot,
        ],
        vec![
            json!(true),
            json!(true),
            json!([migrated, person]),
            json!(true),
            json!([person]),
        ],
        json!({}),
    )]);
}

#[test]
fn batch_and_individual_mute_writes_preserve_each_peers_other_notification_fields() {
    let one = 41;
    let two = 42;
    let unrelated = 43;
    let missing = 44;
    let muted = json!(["muted", i32::MAX]);
    let unmuted = json!(["unmuted"]);
    let default = json!(["default"]);
    let one_settings = |mute| {
        notification(
            mute,
            json!(["cloud", 4455]),
            "hide",
            json!([0, 0, ["default"]]),
        )
    };
    let two_settings = |mute| {
        notification(
            mute,
            json!(["default"]),
            "default",
            json!([0, 0, ["default"]]),
        )
    };
    let toggle = peer_action("muteToggle", one);
    check([contract(
        setup(&[one, two, unrelated], vec![]),
        json!({}),
        vec![
            json!({"op":"previews","peer":one,"value":"hide"}),
            json!({"op":"sound","peer":one,"value":{"kind":"cloud","file":4455}}),
            json!({"op":"muteBatch","ids":[one,two,missing,one],"muted":true}),
            pending(&[one, two, unrelated, missing]),
            toggle.clone(),
            pending(&[one]),
            toggle,
            pending(&[one]),
            json!({"op":"mute","peer":one,"interval":0}),
            pending(&[one]),
            json!({"op":"muteBatch","ids":[one,two],"muted":false}),
            pending(&[one, two, unrelated, missing]),
        ],
        vec![
            json!(true),
            json!(true),
            json!(true),
            json!([
                one_settings(muted.clone()),
                two_settings(muted.clone()),
                null,
                null
            ]),
            json!(true),
            json!([one_settings(unmuted.clone())]),
            json!(true),
            json!([one_settings(muted)]),
            json!(true),
            json!([one_settings(unmuted)]),
            json!(true),
            json!([
                one_settings(default.clone()),
                two_settings(default),
                null,
                null
            ]),
        ],
        json!({}),
    )]);
}

#[test]
fn story_settings_and_message_settings_persist_independently() {
    let person = 51;
    let other = 52;
    let mute = json!(["muted", i32::MAX]);
    let settings = |message_mute, story_mute| {
        notification(
            message_mute,
            json!(["default"]),
            "default",
            json!([story_mute, 1, ["cloud", 7788]]),
        )
    };
    let toggle = peer_action("storyToggle", person);
    check([contract(
        setup(&[person, other], vec![]),
        json!({}),
        vec![
            json!({"op":"mute","peer":person,"interval":i32::MAX}),
            json!({"op":"storyMute","peer":person,"value":2}),
            json!({"op":"storyHide","peer":person,"value":1}),
            json!({"op":"storySound","peer":person,"value":{"kind":"cloud","file":7788}}),
            pending(&[person]),
            toggle.clone(),
            pending(&[person]),
            toggle,
            pending(&[person, other]),
            json!({"op":"mute","peer":person,"interval":0}),
            pending(&[person, other]),
        ],
        vec![
            json!(true),
            json!(true),
            json!(true),
            json!(true),
            json!([settings(mute.clone(), 2)]),
            json!(true),
            json!([settings(mute.clone(), 1)]),
            json!(true),
            json!([settings(mute, 2), null]),
            json!(true),
            json!([settings(json!(["unmuted"]), 2), null]),
        ],
        json!({}),
    )]);
}

#[test]
fn interactive_username_validation_only_checks_well_formed_names_and_maps_rpc_results() {
    let validate = |name| json!({"op":"validate","domain":"account","name":name});
    let availability = |name| json!({"op":"availability","domain":"account","name":name});
    let requests = ["Gamma9", "Zeta", "Taken", "Occupied", "Invalid"]
        .map(|name| wire([words(&[0x2714d86c]), text(name)]));
    let invalid = [
        ("a.bcd", "invalidCharacters"),
        ("_valid", "startsWithUnderscore"),
        ("name_", "endsWithUnderscore"),
        ("9name", "startsWithDigit"),
        ("abc", "tooShort"),
    ];
    let mut actions: Vec<_> = invalid.iter().map(|(name, _)| validate(*name)).collect();
    actions.extend([
        validate("Gamma9"),
        availability("Zeta"),
        availability("Taken"),
        availability("Occupied"),
        availability("Invalid"),
    ]);
    let mut trace: Vec<_> = invalid
        .iter()
        .map(|(_, error)| emitted(json!([["invalidFormat", error]])))
        .collect();
    trace.extend([
        emitted(json!([["checking"], ["availability", "purchaseAvailable"]])),
        json!("available"),
        json!("taken"),
        json!("taken"),
        json!("invalid"),
    ]);
    check([contract(
        setup(&[], vec![]),
        json!({(VALIDATE_ACCOUNT):["USERNAME_PURCHASE_AVAILABLE",words(&[TRUE]),words(&[FALSE]),"USERNAME_OCCUPIED","USERNAME_INVALID"]}),
        actions,
        trace,
        json!({(VALIDATE_ACCOUNT):requests}),
    )]);
}

#[test]
fn channel_username_validation_uses_peer_access_and_the_group_fallback() {
    let peer = |id, name| json!({"op":"availability","domain":"peer","peer":id,"name":name});
    let channel_peer = CHANNEL + 56;
    let group_peer = GROUP + 57;
    check([contract(
        setup(
            &[58],
            vec![
                channel(56, 2356, "Channel 56"),
                group(57, "Group 57", Value::Null),
            ],
        ),
        json!({(VALIDATE_CHANNEL):[words(&[TRUE]),words(&[FALSE])]}),
        vec![
            peer(channel_peer, "ChannelName"),
            peer(group_peer, "TakenName"),
            peer(58, "UserName"),
            peer(CHANNEL + 59, "MissingName"),
        ],
        vec![
            json!("available"),
            json!("taken"),
            json!("invalid"),
            json!("invalid"),
        ],
        json!({(VALIDATE_CHANNEL):[
            wire([words(&[0x10e6bd2c]),input_channel(56,2356),text("ChannelName")]),
            wire([words(&[0x10e6bd2c,0xee8c1e86]),text("TakenName")]),
        ]}),
    )]);
}

#[test]
fn anti_spam_uses_the_selected_channel_and_distinguishes_false_from_no_result() {
    let selected = CHANNEL + 61;
    let message_peer = CHANNEL + 63;
    let user = 62;
    let report = |peer| json!({"op":"antiSpamReport","peer":peer,"messagePeer":message_peer,"namespace":0,"message":17});
    let toggle = |peer, enabled| json!({"op":"antiSpam","peer":peer,"enabled":enabled});
    let input = setup(
        &[user],
        vec![
            channel(61, 1061, "Channel 61"),
            channel(63, 1963, "Channel 63"),
        ],
    );
    let channel_input = input_channel(61, 1061);
    check([contract(
        input,
        json!({(REPORT):[words(&[TRUE]),words(&[FALSE]),"CHAT_ADMIN_REQUIRED"],
            (ANTI_SPAM):[empty_updates(),"CHAT_ADMIN_REQUIRED"]}),
        vec![
            report(selected),
            report(selected),
            report(selected),
            report(user),
            toggle(selected, true),
            toggle(selected, false),
            toggle(user, false),
        ],
        vec![
            emitted(json!([true])),
            emitted(json!([false])),
            emitted(json!([false])),
            emitted(json!([])),
            emitted(json!([null])),
            emitted(json!([])),
            emitted(json!([])),
        ],
        json!({
            (REPORT):vec![wire([words(&[0xa850a693]),channel_input.clone(),words(&[17])]);3],
            (ANTI_SPAM):[wire([words(&[0x68f3e4eb]),channel_input.clone(),words(&[TRUE])]),
                wire([words(&[0x68f3e4eb]),channel_input,words(&[FALSE])])],
        }),
    )]);
}

#[test]
fn auto_translation_uses_the_channel_hash_and_ignores_unsupported_peers() {
    let channel_peer = CHANNEL + 71;
    let toggle = |peer, enabled| json!({"op":"autoTranslation","peer":peer,"enabled":enabled});
    check([contract(
        setup(&[72], vec![channel(71, 1071, "Channel 71")]),
        json!({(TRANSLATION):[empty_updates(),"CHANNEL_PRIVATE"]}),
        vec![
            toggle(channel_peer, true),
            toggle(channel_peer, false),
            toggle(72, true),
            toggle(CHANNEL + 73, true),
        ],
        vec![json!(true); 4],
        json!({(TRANSLATION):[
            wire([words(&[0x167fc0a1]),input_channel(71,1071),words(&[TRUE])]),
            wire([words(&[0x167fc0a1]),input_channel(71,1071),words(&[FALSE])]),
        ]}),
    )]);
}

#[test]
fn bot_username_checks_omit_peer_ids_and_classify_all_server_outcomes() {
    let method = "bots.checkUsername";
    let names = ["FirstBot", "SecondBot", "ThirdBot", "FourthBot", "FifthBot"];
    let requests = names.map(|name| wire([words(&[0xe3ac4c61, 0]), text(name)]));
    let actions = names
        .iter()
        .enumerate()
        .map(|(i, name)| json!({"op":"availability","domain":"bot","peer":900+i,"name":name}))
        .collect();
    check([contract(
        setup(&[], vec![]),
        json!({(method):[words(&[TRUE]),words(&[FALSE]),"USERNAME_OCCUPIED","USERNAME_PURCHASE_AVAILABLE","USERNAME_INVALID"]}),
        actions,
        vec![
            json!("available"),
            json!("taken"),
            json!("taken"),
            json!("purchaseAvailable"),
            json!("invalid"),
        ],
        json!({(method):requests}),
    )]);
}

#[test]
fn missing_groups_use_empty_channel_and_share_channel_error_mapping() {
    let mut actions = Vec::new();
    let mut requests = Vec::new();
    let mut replies = Vec::new();
    let mut trace = Vec::new();
    for (peer, input) in [
        (GROUP + 84, words(&[0xee8c1e86])),
        (CHANNEL + 85, input_channel(85, 2385)),
    ] {
        for (name, error, result) in [
            ("TakenName", "USERNAME_OCCUPIED", "taken"),
            (
                "BuyName",
                "USERNAME_PURCHASE_AVAILABLE",
                "purchaseAvailable",
            ),
            ("OtherName", "CHANNEL_PRIVATE", "invalid"),
        ] {
            actions.push(json!({"op":"availability","domain":"peer","peer":peer,"name":name}));
            requests.push(wire([words(&[0x10e6bd2c]), input.clone(), text(name)]));
            replies.push(error);
            trace.push(json!(result));
        }
    }
    check([contract(
        setup(&[], vec![channel(85, 2385, "Channel 85")]),
        json!({(VALIDATE_CHANNEL):replies}),
        actions,
        trace,
        json!({(VALIDATE_CHANNEL):requests}),
    )]);
}
