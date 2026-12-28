use serde_json::{json, Value};

type Bytes = Vec<u8>;
const GET: &str = "account.getNotifySettings";
const SIGNUP: &str = "account.getContactSignUpNotification";
const REACTIONS: &str = "account.getReactionsNotifySettings";
const UPDATE: &str = "account.updateNotifySettings";
const SET_SIGNUP: &str = "account.setContactSignUpNotification";
const SET_REACTIONS: &str = "account.setReactionsNotifySettings";
const RESET: &str = "account.resetNotifySettings";
const CHATS: u32 = 0x4a95e84e;
const USERS: u32 = 0x193b4417;
const BROADCASTS: u32 = 0xb1db7c7e;
const CLOUD: i64 = 5032932652722685163;
const FOREVER: u32 = 0x7fffffff;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn yes() -> Bytes {
    words(&[0x997275b5])
}
fn boolean(value: bool) -> Bytes {
    words(&[if value { 0x997275b5 } else { 0xbc799737 }])
}
fn sound_default() -> Bytes {
    words(&[0x97e8bebe])
}
fn sound_none() -> Bytes {
    words(&[0x6f0c34df])
}
fn sound_local(value: &str) -> Bytes {
    [words(&[0x830b9ae4]), text(value), text(value)].concat()
}
fn sound_ringtone(id: i64) -> Bytes {
    [words(&[0xff6c8049]), long(id)].concat()
}
fn settings(fields: &[(u32, Bytes)]) -> Bytes {
    let flags = fields.iter().fold(0, |acc, (bit, _)| acc | 1 << bit);
    let mut data = words(&[0x99622c0c, flags]);
    for (_, value) in fields {
        data.extend_from_slice(value);
    }
    data
}
fn from(value: Option<bool>) -> Bytes {
    value
        .map(|all| words(&[if all { 0x4b9e22a0 } else { 0xbac3a61a }]))
        .unwrap_or_default()
}
fn reaction_answer(
    messages: Option<bool>,
    stories: Option<bool>,
    sound: Bytes,
    previews: bool,
) -> Bytes {
    let flags = messages.is_some() as u32 | (stories.is_some() as u32) << 1;
    [
        words(&[0x71e4ea58, flags]),
        from(messages),
        from(stories),
        sound,
        boolean(previews),
    ]
    .concat()
}
fn notify_routes(chats: Value, users: Value, channels: Value) -> Value {
    json!({
        CHATS.to_string(): chats,
        USERS.to_string(): users,
        BROADCASTS.to_string(): channels
    })
}
fn get_requests() -> Value {
    json!([
        words(&[0x12b3ad31, CHATS]),
        words(&[0x12b3ad31, USERS]),
        words(&[0x12b3ad31, BROADCASTS])
    ])
}
fn cloud(id: i64) -> Value {
    json!(["cloud", id])
}
fn modern(id: i32) -> Value {
    json!(["modern", id])
}
fn classic(id: i32) -> Value {
    json!(["classic", id])
}
const MODERN: i64 = 5078299559046677208;
const CLASSIC: i64 = 5078299559046677200;
fn message(enabled: bool, previews: bool, sound: Value, stories: Value) -> Value {
    json!([enabled, previews, sound, stories])
}
fn stories(mute: i32, hide: i32, sound: Value) -> Value {
    json!([mute, hide, sound])
}
fn set(private: Value, group: Value, channels: Value, reactions: Value, joined: bool) -> Value {
    json!({"private":private,"group":group,"channels":channels,"reactions":reactions,"joined":joined})
}
fn stored(pending: Value, remote: Value) -> Value {
    json!({"pending":pending,"remote":remote})
}
fn defaults() -> Value {
    let one = message(true, true, cloud(CLOUD), stories(0, 0, json!("default")));
    set(
        one.clone(),
        one.clone(),
        one,
        json!([1, 1, 2, "default"]),
        true,
    )
}
fn check(mut input: Value, trace: Value, requests: Value) {
    super::require_linked_backend();
    for key in ["replies", "routes"] {
        if input.get(key).is_none() {
            input[key] = json!({});
        }
    }
    if input.get("peers").is_none() {
        input["peers"] = json!([]);
    }
    let methods: Vec<_> = requests.as_object().unwrap().keys().cloned().collect();
    input["methods"] = json!(methods);
    let actual = crate::common::batch("linked-managed_notification_settings", &[input]);
    assert_eq!(actual[0], json!({"trace":trace,"requests":requests}));
}

fn platform_sound(macos: Value) -> Value {
    if super::reference_platform() == "macos" {
        macos
    } else {
        json!("default")
    }
}

fn first_answers() -> (Value, Value, Bytes, Bytes, Value) {
    let group = settings(&[
        (0, boolean(false)),
        (2, words(&[100])),
        (5, sound_local("101.aiff")),
        (6, boolean(true)),
        (7, boolean(false)),
        (10, sound_ringtone(5)),
    ]);
    let private = settings(&[
        (2, words(&[0])),
        (3, sound_none()),
        (5, sound_ringtone(77)),
        (6, boolean(false)),
        (7, boolean(true)),
    ]);
    let routes = notify_routes(json!(group), json!(private), json!(settings(&[])));
    let private_sound = if super::reference_platform() == "macos" {
        cloud(77)
    } else {
        json!("none")
    };
    let group_sound = platform_sound(cloud(MODERN + 1));
    let expected = set(
        message(
            true,
            true,
            private_sound.clone(),
            stories(1, 1, private_sound),
        ),
        message(
            false,
            false,
            group_sound.clone(),
            stories(2, 2, group_sound),
        ),
        message(
            true,
            true,
            json!("default"),
            stories(0, 0, json!("default")),
        ),
        json!([2, 0, 1, "none"]),
        false,
    );
    (
        routes,
        json!(yes()),
        reaction_answer(Some(true), None, sound_none(), false),
        yes(),
        expected,
    )
}

#[test]
fn an_account_without_global_settings_fetches_and_stores_them() {
    let (routes, signup, reactions, _, expected) = first_answers();
    check(
        json!({
            "routes":{GET:routes},
            "replies":{SIGNUP:[signup], REACTIONS:[reactions]},
            "actions":[
                ["global"],
                ["manageGlobal", true],
                ["waitFetched"],
                ["global"],
                ["stop"]
            ]
        }),
        json!([null, stored(json!(null), expected)]),
        json!({GET:get_requests(), SIGNUP:[words(&[0x9f07c728])], REACTIONS:[words(&[0x06dd654c])]}),
    );
    let answers = notify_routes(
        json!(settings(&[(0, boolean(true)), (5, sound_local("3"))])),
        json!(settings(&[
            (0, boolean(false)),
            (2, words(&[1])),
            (5, sound_local("50"))
        ])),
        json!(settings(&[
            (0, boolean(false)),
            (2, words(&[5])),
            (5, sound_local("")),
            (6, boolean(false)),
            (7, boolean(false))
        ])),
    );
    let private_sound = platform_sound(cloud(CLOUD));
    let group_sound = platform_sound(cloud(CLASSIC + 1));
    let channel_sound = platform_sound(json!("none"));
    let expected = set(
        message(
            false,
            false,
            private_sound.clone(),
            stories(0, 0, private_sound),
        ),
        message(true, true, group_sound.clone(), stories(0, 0, group_sound)),
        message(
            false,
            false,
            channel_sound.clone(),
            stories(1, 2, channel_sound),
        ),
        json!([1, 2, 2, ["cloud", 9]]),
        true,
    );
    check(
        json!({
            "routes":{GET:answers},
            "replies":{
                SIGNUP:[boolean(false)],
                REACTIONS:[reaction_answer(Some(false), Some(true), sound_ringtone(9), true)]
            },
            "actions":[["manageGlobal", true], ["waitFetched"], ["global"], ["stop"]]
        }),
        json!([stored(json!(null), expected)]),
        json!({GET:get_requests()}),
    );
    check(
        json!({
            "routes":{GET:notify_routes(json!(settings(&[])), json!(settings(&[])), json!(settings(&[])))},
            "replies":{
                SIGNUP:[boolean(false)],
                REACTIONS:[reaction_answer(None, Some(false), sound_default(), true)]
            },
            "actions":[["manageGlobal", true], ["waitFetched"], ["global"], ["stop"]]
        }),
        json!([stored(
            json!(null),
            set(
                message(
                    true,
                    true,
                    json!("default"),
                    stories(0, 0, json!("default"))
                ),
                message(
                    true,
                    true,
                    json!("default"),
                    stories(0, 0, json!("default"))
                ),
                message(
                    true,
                    true,
                    json!("default"),
                    stories(0, 0, json!("default"))
                ),
                json!([0, 1, 2, "default"]),
                true
            )
        )]),
        json!({GET:get_requests()}),
    );
}

#[test]
fn a_frozen_fetch_stores_nothing_and_the_core_path_never_fetches() {
    check(
        json!({
            "routes":{GET:{"*":"FROZEN_METHOD_INVALID"}},
            "actions":[["manageGlobal", true], ["requests", GET, 3], ["sleep", 100], ["global"], ["stop"]]
        }),
        json!([null]),
        json!({GET:get_requests()}),
    );
    check(
        json!({
            "actions":[["manageGlobal", false], ["sleep", 100], ["global"], ["stop"]]
        }),
        json!([null]),
        json!({GET:[], SIGNUP:[], REACTIONS:[]}),
    );
}

#[test]
fn one_refresh_stores_the_answers_only_when_nothing_is_stored_yet() {
    let (routes, signup, reactions, _, expected) = first_answers();
    check(
        json!({
            "routes":{GET:routes},
            "replies":{SIGNUP:[signup], REACTIONS:[reactions]},
            "actions":[["once"], ["global"], ["once"], ["count", GET]]
        }),
        json!(["answered", stored(json!(null), expected), "answered", 3]),
        json!({GET:get_requests()}),
    );
    for (error, outcome) in [("PEER_ID_INVALID", "refused"), ("FLOOD_WAIT_3", "failed")] {
        check(
            json!({
                "routes":{GET:{"*":error}},
                "actions":[["once"], ["global"]]
            }),
            json!([outcome, null]),
            json!({GET:get_requests()}),
        );
    }
}

fn edit_with(private_sound: Value, private_story_sound: Value) -> Value {
    set(
        message(
            false,
            false,
            private_sound,
            stories(2, 1, private_story_sound),
        ),
        message(true, true, json!("none"), stories(1, 2, json!("none"))),
        message(true, false, json!("default"), stories(0, 0, cloud(12))),
        json!([2, 0, 1, "none"]),
        false,
    )
}
fn edited() -> Value {
    edit_with(modern(1), classic(0))
}
fn edited_read_back() -> Value {
    edit_with(cloud(MODERN + 1), cloud(CLASSIC))
}

#[test]
fn a_refresh_that_lands_after_an_edit_keeps_the_edit_queued() {
    let (routes, _, reactions, _, expected) = first_answers();
    check(
        json!({
            "routes":{GET:routes},
            "replies":{SIGNUP:[{"held":yes()}], REACTIONS:[reactions]},
            "actions":[
                ["beginOnce"],
                ["requests", SIGNUP, 1],
                ["sleep", 100],
                ["interactive", edited()],
                ["release"],
                ["finishOnce"],
                ["global"]
            ]
        }),
        json!([defaults(), "answered", stored(edited_read_back(), expected)]),
        json!({GET:get_requests(), UPDATE:[]}),
    );
}

fn input_settings(
    previews: Option<bool>,
    mute: Option<u32>,
    sound: Bytes,
    muted: Option<bool>,
    hide: Option<bool>,
    story_sound: Bytes,
) -> Bytes {
    let flags = previews.is_some() as u32
        | (mute.is_some() as u32) << 2
        | 1 << 3
        | (muted.is_some() as u32) << 6
        | (hide.is_some() as u32) << 7
        | 1 << 8;
    [
        words(&[0xcacb6ae2, flags]),
        previews.map(boolean).unwrap_or_default(),
        mute.map(|value| words(&[value])).unwrap_or_default(),
        sound,
        muted.map(boolean).unwrap_or_default(),
        hide.map(boolean).unwrap_or_default(),
        story_sound,
    ]
    .concat()
}
fn update(peer: Bytes, settings: Bytes) -> Bytes {
    [words(&[0x84be5b93]), peer, settings].concat()
}
fn push_edited() -> Value {
    json!([
        update(
            words(&[CHATS]),
            input_settings(
                Some(true),
                Some(0),
                sound_none(),
                Some(false),
                Some(false),
                sound_none()
            )
        ),
        update(
            words(&[USERS]),
            input_settings(
                Some(false),
                Some(FOREVER),
                sound_ringtone(MODERN + 1),
                Some(true),
                Some(true),
                sound_ringtone(CLASSIC)
            )
        ),
        update(
            words(&[BROADCASTS]),
            input_settings(
                Some(false),
                Some(0),
                sound_default(),
                None,
                None,
                sound_ringtone(12)
            )
        )
    ])
}
fn set_reactions(flags: u32, sources: &[bool], sound: Bytes, previews: bool) -> Bytes {
    let sources: Vec<_> = sources.iter().map(|all| from(Some(*all))).collect();
    [
        words(&[0x316ce548, 0x71e4ea58, flags]),
        sources.concat(),
        sound,
        boolean(previews),
    ]
    .concat()
}
fn set_signup(silent: bool) -> Bytes {
    [words(&[0xcff43f61]), boolean(silent)].concat()
}

#[test]
fn a_legacy_sound_edit_is_read_back_as_cloud_sounds_and_pushed_with_five_requests() {
    let answer = reaction_answer(None, None, sound_default(), true);
    check(
        json!({
            "routes":{UPDATE:{USERS.to_string(): "PEER_ID_INVALID", "*": yes()}},
            "replies":{SET_SIGNUP:[yes()], SET_REACTIONS:[answer]},
            "actions":[
                ["interactive", edited()],
                ["global"],
                ["manageGlobal", true],
                ["waitPushed"],
                ["global"],
                ["stop"]
            ]
        }),
        json!([
            defaults(),
            stored(edited_read_back(), edited_read_back()),
            stored(json!(null), edited_read_back())
        ]),
        json!({
            UPDATE:push_edited(),
            SET_SIGNUP:[set_signup(true)],
            SET_REACTIONS:[set_reactions(1, &[true], sound_none(), false)],
            GET:[]
        }),
    );
}

#[test]
fn refused_pushes_still_clear_the_pending_edit() {
    let mut other = edited();
    other["reactions"] = json!([1, 2, 2, ["cloud", 9]]);
    other["joined"] = json!(true);
    let mut read_back = edited_read_back();
    read_back["reactions"] = other["reactions"].clone();
    read_back["joined"] = json!(true);
    check(
        json!({
            "routes":{UPDATE:{"*": "PEER_ID_INVALID"}},
            "replies":{SET_SIGNUP:["PEER_ID_INVALID"], SET_REACTIONS:["PEER_ID_INVALID"]},
            "actions":[
                ["interactive", other],
                ["manageGlobal", true],
                ["waitPushed"],
                ["global"],
                ["stop"]
            ]
        }),
        json!([defaults(), stored(json!(null), read_back)]),
        json!({
            SET_SIGNUP:[set_signup(false)],
            SET_REACTIONS:[set_reactions(3, &[false, true], sound_ringtone(9), true)]
        }),
    );
    let mut contacts = edited();
    contacts["reactions"] = json!([0, 1, 0, "default"]);
    check(
        json!({
            "routes":{UPDATE:{"*": yes()}},
            "replies":{SET_SIGNUP:[yes()], SET_REACTIONS:["PEER_ID_INVALID"]},
            "actions":[
                ["interactive", contacts],
                ["manageGlobal", true],
                ["waitPushed"],
                ["stop"]
            ]
        }),
        json!([defaults()]),
        json!({SET_REACTIONS:[set_reactions(2, &[false], sound_default(), true)]}),
    );
}

#[test]
fn a_newer_edit_replaces_the_push_in_flight_and_keeps_the_server_copy_until_it_lands() {
    let mut second = edited();
    second["joined"] = json!(true);
    let mut read_back = edited_read_back();
    read_back["joined"] = json!(true);
    let answer = reaction_answer(None, None, sound_default(), true);
    check(
        json!({
            "routes":{UPDATE:{"*": yes()}},
            "replies":{
                SET_SIGNUP:[{"held":yes()}, yes()],
                SET_REACTIONS:[answer, answer]
            },
            "actions":[
                ["interactive", edited()],
                ["manageGlobal", true],
                ["requests", SET_SIGNUP, 1],
                ["sleep", 100],
                ["global"],
                ["interactive", second],
                ["waitPushed"],
                ["global"],
                ["release"],
                ["sleep", 100],
                ["global"],
                ["count", UPDATE],
                ["count", SET_SIGNUP],
                ["stop"]
            ]
        }),
        json!([
            defaults(),
            stored(edited_read_back(), edited_read_back()),
            edited_read_back(),
            stored(json!(null), read_back.clone()),
            stored(json!(null), read_back),
            6,
            2
        ]),
        json!({SET_SIGNUP:[set_signup(true), set_signup(false)]}),
    );
}

#[test]
fn a_server_change_during_a_push_or_between_pushes_sends_nothing_again() {
    let (_, _, _, _, server) = first_answers();
    let answer = reaction_answer(None, None, sound_default(), true);
    check(
        json!({
            "routes":{UPDATE:{"*": yes()}},
            "replies":{
                SET_SIGNUP:[{"held":yes()}, yes()],
                SET_REACTIONS:[answer, answer]
            },
            "actions":[
                ["interactive", edited()],
                ["manageGlobal", true],
                ["requests", SET_SIGNUP, 1],
                ["remote", server],
                ["sleep", 100],
                ["count", UPDATE],
                ["global"],
                ["release"],
                ["waitPushed"],
                ["global"],
                ["remote", server],
                ["sleep", 100],
                ["count", UPDATE],
                ["global"],
                ["interactive", edited()],
                ["requests", SET_SIGNUP, 2],
                ["waitPushed"],
                ["count", UPDATE],
                ["stop"]
            ]
        }),
        json!([
            defaults(),
            3,
            stored(edited_read_back(), server.clone()),
            stored(json!(null), edited_read_back()),
            3,
            stored(json!(null), server.clone()),
            server,
            6
        ]),
        json!({GET:[]}),
    );
}

#[test]
fn settings_removed_again_while_being_fetched_are_not_fetched_twice() {
    let (routes, _, reactions, _, expected) = first_answers();
    check(
        json!({
            "routes":{GET:routes},
            "replies":{SIGNUP:[{"held":yes()}], REACTIONS:[reactions]},
            "actions":[
                ["manageGlobal", true],
                ["requests", SIGNUP, 1],
                ["remote", null],
                ["sleep", 100],
                ["release"],
                ["waitFetched"],
                ["global"],
                ["count", SIGNUP],
                ["stop"]
            ]
        }),
        json!([stored(json!(null), expected), 1]),
        json!({GET:get_requests()}),
    );
}

#[test]
fn resetting_every_peer_setting_sends_one_request() {
    check(
        json!({
            "replies":{RESET:["FLOOD_WAIT_1", yes()]},
            "actions":[["reset"]]
        }),
        json!([true]),
        json!({RESET:[words(&[0xdb7e1747]), words(&[0xdb7e1747])]}),
    );
}

fn input_user(id: i64) -> Bytes {
    [words(&[0xb8bc5b0c, 0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn input_group(id: i64) -> Bytes {
    [words(&[0xb8bc5b0c, 0x35a95cb9]), long(id)].concat()
}
fn input_channel(id: i64) -> Bytes {
    [words(&[0xb8bc5b0c, 0x27bcbbfc]), long(id), long(id + 2000)].concat()
}
fn peer_settings(mute: Value, sound: Value, previews: &str, story: Value) -> Value {
    json!([mute, sound, previews, story])
}
fn muted_settings() -> Value {
    peer_settings(json!(500), cloud(77), "hide", stories(2, 1, cloud(78)))
}
fn open_settings() -> Value {
    peer_settings(
        json!("unmuted"),
        json!("none"),
        "show",
        stories(1, 2, cloud(8)),
    )
}
fn plain_settings() -> Value {
    peer_settings(
        json!("default"),
        json!("default"),
        "default",
        stories(0, 0, json!("default")),
    )
}
fn muted_input() -> Bytes {
    input_settings(
        Some(false),
        Some(500),
        sound_ringtone(77),
        Some(true),
        Some(true),
        sound_ringtone(78),
    )
}
fn open_input() -> Bytes {
    input_settings(
        Some(true),
        Some(0),
        sound_none(),
        Some(false),
        Some(false),
        sound_ringtone(8),
    )
}
fn plain_input() -> Bytes {
    input_settings(None, None, sound_default(), None, None, sound_default())
}
fn pending(peer: Value, settings: Value) -> Value {
    json!(["pending", [peer, settings]])
}
fn peer(id: Value) -> Value {
    json!(["peer", id])
}

#[test]
fn pending_peer_settings_are_pushed_then_become_current() {
    let user = json!(["user", 2001]);
    let group = json!(["group", 3001]);
    let channel = json!(["channel", 4001]);
    let secret = json!(["secret", 5]);
    let unknown = json!(["user", 2002]);
    let mut actions = vec![json!(["managePending"])];
    for (id, value) in [
        (&user, muted_settings()),
        (&group, open_settings()),
        (&channel, plain_settings()),
        (&secret, muted_settings()),
        (&unknown, muted_settings()),
    ] {
        actions.push(pending(id.clone(), value));
        actions.push(json!(["waitPeer", id]));
        actions.push(peer(id.clone()));
    }
    actions.push(json!(["stop"]));
    check(
        json!({
            "peers":[user, group, channel, secret],
            "replies":{UPDATE:[yes(), "PEER_ID_INVALID", yes()]},
            "actions":actions
        }),
        json!([
            [muted_settings(), null],
            [open_settings(), null],
            [plain_settings(), null],
            [null, null],
            [null, null]
        ]),
        json!({UPDATE:[
            update(input_user(2001), muted_input()),
            update(input_group(3001), open_input()),
            update(input_channel(4001), plain_input())
        ]}),
    );
}

#[test]
fn a_pending_legacy_sound_is_sent_as_a_local_sound_and_never_cleared() {
    let user = json!(["user", 2001]);
    let legacy = peer_settings(json!(500), modern(2), "hide", stories(2, 1, classic(1)));
    let read_back = peer_settings(
        json!(500),
        cloud(MODERN + 2),
        "hide",
        stories(2, 1, cloud(CLASSIC + 1)),
    );
    check(
        json!({
            "peers":[user],
            "replies":{UPDATE:[yes()]},
            "actions":[
                ["managePending"],
                pending(user.clone(), legacy),
                ["requests", UPDATE, 1],
                ["sleep", 700],
                peer(user.clone()),
                pending(user.clone(), json!(null)),
                peer(user.clone()),
                ["count", UPDATE],
                ["stop"]
            ]
        }),
        json!([[read_back, read_back], [read_back, null], 1]),
        json!({UPDATE:[update(
            input_user(2001),
            input_settings(
                Some(false),
                Some(500),
                sound_local("102"),
                Some(true),
                Some(true),
                sound_local("3")
            )
        )]}),
    );
}

#[test]
fn changing_pending_settings_restarts_the_push_and_other_peers_keep_theirs() {
    let first = json!(["user", 2001]);
    let second = json!(["user", 2004]);
    let third = json!(["user", 2006]);
    check(
        json!({
            "peers":[first, second, third],
            "replies":{UPDATE:[{"held":yes()}, {"held":yes()}, yes(), {"held":yes()}]},
            "actions":[
                ["managePending"],
                pending(first.clone(), muted_settings()),
                ["requests", UPDATE, 1],
                pending(second.clone(), muted_settings()),
                ["requests", UPDATE, 2],
                pending(first.clone(), open_settings()),
                ["waitPeer", first],
                peer(first.clone()),
                pending(second.clone(), json!(null)),
                pending(third.clone(), plain_settings()),
                ["requests", UPDATE, 4],
                ["stop"],
                ["release"],
                ["sleep", 200],
                peer(first.clone()),
                peer(second.clone()),
                peer(third.clone()),
                ["count", UPDATE]
            ]
        }),
        json!([
            [open_settings(), null],
            [open_settings(), null],
            [null, null],
            [plain_settings(), plain_settings()],
            4
        ]),
        json!({UPDATE:[
            update(input_user(2001), muted_input()),
            update(input_user(2004), muted_input()),
            update(input_user(2001), open_input()),
            update(input_user(2006), plain_input())
        ]}),
    );
}

#[test]
fn topic_settings_are_pushed_from_the_stored_thread_and_missing_topics_send_nothing() {
    let channel = json!(["channel", 4001]);
    let topic = |thread: u32, settings: Bytes| {
        update(
            [
                words(&[0x5c467992, 0x27bcbbfc]),
                long(4001),
                long(6001),
                words(&[thread]),
            ]
            .concat(),
            settings,
        )
    };
    check(
        json!({
            "peers":[channel],
            "replies":{UPDATE:[yes(), "TOPIC_ID_INVALID", yes()]},
            "actions":[
                ["thread", channel, 30, muted_settings()],
                ["thread", channel, 31, open_settings()],
                ["thread", channel, 32, plain_settings()],
                ["pushThread", channel, 30],
                ["pushThread", channel, 31],
                ["pushThread", channel, 32],
                ["pushThread", channel, 33],
                ["pushThread", ["user", 2002], 30],
                ["count", UPDATE]
            ]
        }),
        json!([true, true, true, true, true, 3]),
        json!({UPDATE:[topic(30, muted_input()), topic(31, open_input()), topic(32, plain_input())]}),
    );
}

#[test]
fn an_elapsed_mute_is_lifted_and_a_future_one_stays() {
    let past = json!(["user", 2001]);
    let later = json!(["user", 2004]);
    let newer = json!(["user", 2006]);
    let muted = |until: i64| {
        peer_settings(
            json!(until),
            json!("none"),
            "hide",
            stories(0, 0, json!("default")),
        )
    };
    let lifted = peer_settings(
        json!("unmuted"),
        json!("none"),
        "hide",
        stories(0, 0, json!("default")),
    );
    check(
        json!({
            "actions":[
                ["behaviors"],
                ["sleep", 50],
                ["current", [past, muted(100)], [later, muted(2_100_000_000)]],
                ["waitUnmuted", past],
                peer(past.clone()),
                peer(later.clone()),
                ["current", [newer, muted(200)]],
                ["waitUnmuted", newer],
                peer(newer.clone()),
                peer(later.clone()),
                ["stop"]
            ]
        }),
        json!([
            [lifted, null],
            [muted(2_100_000_000), null],
            [lifted, null],
            [muted(2_100_000_000), null]
        ]),
        json!({UPDATE:[]}),
    );
}
