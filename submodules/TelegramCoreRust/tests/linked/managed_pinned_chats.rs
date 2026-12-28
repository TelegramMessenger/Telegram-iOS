use serde_json::{json, Value};

type Bytes = Vec<u8>;
const GET: &str = "messages.getPinnedDialogs";
const REORDER: &str = "messages.reorderPinnedDialogs";
const GET_SAVED: &str = "messages.getPinnedSavedDialogs";
const REORDER_SAVED: &str = "messages.reorderPinnedSavedDialogs";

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
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn yes() -> Bytes {
    words(&[0x997275b5])
}
fn user(id: i64) -> Value {
    json!(["user", id])
}
fn group(id: i64) -> Value {
    json!(["group", id])
}
fn channel(id: i64) -> Value {
    json!(["channel", id])
}
fn secret(id: i64) -> Value {
    json!(["secret", id])
}
fn peer_user(id: i64) -> Bytes {
    [words(&[0x59511722]), long(id)].concat()
}
fn peer_group(id: i64) -> Bytes {
    [words(&[0x36c6019a]), long(id)].concat()
}
fn peer_channel(id: i64) -> Bytes {
    [words(&[0xa2a5371e]), long(id)].concat()
}
fn api_user(id: i64, name: &str) -> Bytes {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ]
    .concat()
}
fn api_group(id: i64, title: &str) -> Bytes {
    [
        words(&[0x41cbf256, 0]),
        long(id),
        text(title),
        words(&[0x37c1011c, 2, 100, 1]),
    ]
    .concat()
}
fn api_channel(id: i64, title: &str) -> Bytes {
    [
        words(&[0x7ad15240, 0x2020, 0]),
        long(id),
        long(id + 2000),
        text(title),
        words(&[0x37c1011c, 100]),
    ]
    .concat()
}
fn settings(mute_until: Option<u32>) -> Bytes {
    match mute_until {
        Some(value) => words(&[0x99622c0c, 4, value]),
        None => words(&[0x99622c0c, 0]),
    }
}
struct Dialog {
    peer: Bytes,
    flags: u32,
    ids: [u32; 4],
    mute: Option<u32>,
    pts: Option<u32>,
    ttl: Option<u32>,
}
impl Dialog {
    fn bytes(&self) -> Bytes {
        let flags = self.flags | self.pts.is_some() as u32 | (self.ttl.is_some() as u32) << 5;
        let mut data = [
            words(&[0xfc89f7f3, flags]),
            self.peer.clone(),
            words(&self.ids),
            words(&[0, 0, 0]),
            settings(self.mute),
        ]
        .concat();
        if let Some(pts) = self.pts {
            data.extend(words(&[pts]));
        }
        if let Some(ttl) = self.ttl {
            data.extend(words(&[ttl]));
        }
        data
    }
}
fn plain_dialog(peer: Bytes) -> Bytes {
    Dialog {
        peer,
        flags: 4,
        ids: [0, 0, 0, 0],
        mute: None,
        pts: None,
        ttl: None,
    }
    .bytes()
}
fn community_dialog(id: i64) -> Bytes {
    [words(&[0xf78a0973, 0]), long(id), settings(Some(900))].concat()
}
fn folder_dialog() -> Bytes {
    [
        words(&[0x71bd134c, 4, 0xff544e65, 0, 1]),
        text("Archive"),
        peer_user(2001),
        words(&[0, 0, 0, 0, 0]),
    ]
    .concat()
}
fn message(peer: Bytes, id: u32, value: &str) -> Bytes {
    [
        words(&[0xf901a47e, 0, 0, id]),
        peer,
        words(&[700]),
        text(value),
    ]
    .concat()
}
fn peer_dialogs(dialogs: &[Bytes], messages: &[Bytes], chats: &[Bytes], users: &[Bytes]) -> Bytes {
    [
        words(&[0xa749f3e5, 0]),
        vector(dialogs),
        vector(messages),
        vector(chats),
        vector(users),
        words(&[0xa56c2a3e, 5, 0, 700, 0, 0]),
    ]
    .concat()
}
fn get_pinned(folder: u32) -> Bytes {
    words(&[0xd6b94df2, folder])
}
fn dialog_peer(input: Bytes) -> Bytes {
    [words(&[0xfcaafeb7]), input].concat()
}
fn input_user(id: i64) -> Bytes {
    dialog_peer([words(&[0xdde8a54c]), long(id), long(id + 1000)].concat())
}
fn input_group(id: i64) -> Bytes {
    dialog_peer([words(&[0x35a95cb9]), long(id)].concat())
}
fn input_channel(id: i64) -> Bytes {
    dialog_peer([words(&[0x27bcbbfc]), long(id), long(id + 2000)].concat())
}
fn reorder(folder: u32, order: &[Bytes]) -> Bytes {
    [words(&[0x3b1adf37, 1, folder]), vector(order)].concat()
}
fn get_saved() -> Bytes {
    words(&[0xd63d94e0])
}
fn saved_dialog(id: i64) -> Bytes {
    [words(&[0xbd87cb6c, 4]), peer_user(id), words(&[0])].concat()
}
fn monoforum_dialog(id: i64) -> Bytes {
    [
        words(&[0x64407ea7, 0]),
        peer_user(id),
        words(&[0, 0, 0, 0, 0]),
    ]
    .concat()
}
fn saved(header: Bytes, dialogs: &[Bytes], users: &[Bytes]) -> Bytes {
    [
        header,
        vector(dialogs),
        vector(&[]),
        vector(&[]),
        vector(users),
    ]
    .concat()
}
fn saved_full(dialogs: &[Bytes], users: &[Bytes]) -> Bytes {
    saved(words(&[0xf83ae221]), dialogs, users)
}
fn saved_slice(dialogs: &[Bytes], users: &[Bytes]) -> Bytes {
    saved(words(&[0x44ba9dd9, 10]), dialogs, users)
}
fn reorder_saved(order: &[Bytes]) -> Bytes {
    [words(&[0x8b716587, 1]), vector(order)].concat()
}

fn pins(folder: i32, items: &[Value]) -> Value {
    json!(["pins", folder, items])
}
fn queue(folder: i32) -> Value {
    json!(["queue", folder])
}
fn saved_pins(items: &[Value]) -> Value {
    json!(["savedPins", items])
}
fn queue_saved() -> Value {
    json!(["queueSaved"])
}
fn start(saved: bool) -> Value {
    json!(["start", saved])
}
fn done(saved: bool) -> Value {
    json!(["done", saved])
}
fn queued(saved: bool) -> Value {
    json!(["queued", saved])
}
fn read(folder: i32) -> Value {
    json!(["read", folder])
}
fn read_saved() -> Value {
    json!(["readSaved"])
}
fn chat(peer: Value) -> Value {
    json!(["chat", peer])
}
fn stop() -> Value {
    json!(["stop"])
}
fn record(peer: Value, mute: Value, read: Value, pts: Value, ttl: Value) -> Value {
    json!({"peer":peer,"mute":mute,"read":read,"pts":pts,"ttl":ttl})
}

fn check_on(
    core: bool,
    peers: &[Value],
    replies: Value,
    actions: Vec<Value>,
    trace: Value,
    requests: Value,
) {
    run(
        json!({"core":core,"peers":peers,"replies":replies,"actions":actions}),
        trace,
        requests,
    );
}
fn run(mut input: Value, trace: Value, requests: Value) {
    super::require_linked_backend();
    let methods: Vec<_> = requests.as_object().unwrap().keys().cloned().collect();
    input["methods"] = json!(methods);
    let actual = crate::common::batch("linked-managed_pinned_chats", &[input]);
    assert_eq!(actual[0], json!({"trace":trace,"requests":requests}));
}
fn check(peers: &[Value], replies: Value, actions: Vec<Value>, trace: Value, requests: Value) {
    check_on(false, peers, replies, actions, trace, requests);
}

fn full_answer() -> Bytes {
    peer_dialogs(
        &[
            Dialog {
                peer: peer_user(2001),
                flags: 4 | 8,
                ids: [9, 5, 6, 3],
                mute: Some(500),
                pts: None,
                ttl: Some(86400),
            }
            .bytes(),
            folder_dialog(),
            Dialog {
                peer: peer_channel(4001),
                flags: 4,
                ids: [7, 2, 4, 1],
                mute: Some(0),
                pts: Some(50),
                ttl: None,
            }
            .bytes(),
            community_dialog(5001),
            Dialog {
                peer: peer_group(3001),
                flags: 4,
                ids: [0, 0, 0, 0],
                mute: None,
                pts: None,
                ttl: Some(604800),
            }
            .bytes(),
        ],
        &[
            message(peer_user(2001), 9, "from a person"),
            message(peer_channel(4001), 7, "from a channel"),
        ],
        &[api_channel(4001, "News"), api_group(3001, "Friends")],
        &[api_user(2001, "Ada")],
    )
}
fn full_pins() -> Value {
    json!([user(2001), channel(4001), channel(5001), group(3001)])
}

#[test]
fn an_unchanged_list_takes_the_server_order_and_stores_what_the_dialogs_say() {
    check(
        &[group(3001)],
        json!({GET:[full_answer()]}),
        vec![
            pins(0, &[group(3001)]),
            queue(0),
            queued(false),
            start(false),
            done(false),
            read(0),
            chat(user(2001)),
            chat(channel(4001)),
            chat(group(3001)),
            chat(channel(5001)),
            json!(["message", user(2001), 9]),
            json!(["message", channel(4001), 7]),
            queued(false),
            stop(),
        ],
        json!([
            1,
            full_pins(),
            record(
                json!("Ada"),
                json!(500),
                json!([5, 6, 9, 3, true]),
                json!(null),
                json!(86400)
            ),
            record(
                json!("News"),
                json!("unmuted"),
                json!([2, 4, 7, 1, false]),
                json!(50),
                json!("off")
            ),
            record(
                json!("Friends"),
                json!("default"),
                json!([0, 0, 0, 0, false]),
                json!(null),
                json!(604800)
            ),
            record(json!(null), json!(900), json!([]), json!(null), json!(null)),
            ["from a person", null],
            ["from a channel", 1],
            0
        ]),
        json!({GET:[get_pinned(0)], REORDER:[]}),
    );
}

#[test]
fn a_channel_that_already_has_a_state_keeps_it_and_one_without_messages_takes_the_dialog_pts() {
    let empty = Dialog {
        peer: peer_channel(4004),
        flags: 4,
        ids: [0, 0, 0, 0],
        mute: None,
        pts: Some(60),
        ttl: None,
    };
    let known = Dialog {
        peer: peer_channel(4001),
        flags: 4,
        ids: [7, 2, 4, 1],
        mute: None,
        pts: Some(50),
        ttl: None,
    };
    check(
        &[],
        json!({GET:[peer_dialogs(
            &[known.bytes(), empty.bytes()],
            &[],
            &[api_channel(4001, "News"), api_channel(4004, "Quiet")],
            &[]
        )]}),
        vec![
            json!(["channelState", channel(4001), 33]),
            queue(0),
            start(false),
            done(false),
            read(0),
            chat(channel(4001)),
            chat(channel(4004)),
            stop(),
        ],
        json!([
            [channel(4001), channel(4004)],
            record(
                json!("News"),
                json!("default"),
                json!([2, 4, 7, 1, false]),
                json!(33),
                json!("off")
            ),
            record(
                json!("Quiet"),
                json!("default"),
                json!([0, 0, 0, 0, false]),
                json!(60),
                json!("off")
            )
        ]),
        json!({GET:[get_pinned(0)]}),
    );
}

fn merge_answer() -> Bytes {
    peer_dialogs(
        &[
            plain_dialog(peer_user(2001)),
            plain_dialog(peer_group(3001)),
            plain_dialog(peer_channel(4001)),
        ],
        &[],
        &[api_group(3001, "Friends"), api_channel(4001, "News")],
        &[api_user(2001, "Ada")],
    )
}
fn merge_actions() -> Vec<Value> {
    vec![
        pins(0, &[user(2001), user(2004)]),
        queue(0),
        pins(0, &[user(2004), secret(5), user(2006)]),
        start(false),
        done(false),
        read(0),
        queued(false),
        stop(),
    ]
}
fn merge_order() -> Bytes {
    reorder(
        0,
        &[input_user(2006), input_group(3001), input_channel(4001)],
    )
}
fn merged_pins() -> Value {
    json!([secret(5), user(2006), group(3001), channel(4001)])
}

#[test]
fn local_and_server_changes_are_merged_and_the_result_is_sent_back_without_secret_chats() {
    check(
        &[user(2001), user(2004), user(2006), secret(5)],
        json!({GET:[merge_answer()], REORDER:[yes()]}),
        merge_actions(),
        json!([merged_pins(), 0]),
        json!({GET:[get_pinned(0)], REORDER:[merge_order()]}),
    );
}

#[test]
fn a_refused_reorder_keeps_the_merged_list_and_a_transient_one_is_sent_again() {
    check(
        &[user(2001), user(2004), user(2006), secret(5)],
        json!({GET:[merge_answer()], REORDER:["PEER_ID_INVALID"]}),
        merge_actions(),
        json!([merged_pins(), 0]),
        json!({GET:[get_pinned(0)], REORDER:[merge_order()]}),
    );
    check(
        &[user(2001), user(2004), user(2006), secret(5)],
        json!({GET:[merge_answer()], REORDER:[{"rpc":[500,"INTERNAL"]}, yes()]}),
        merge_actions(),
        json!([merged_pins(), 0]),
        json!({GET:[get_pinned(0)], REORDER:[merge_order(), merge_order()]}),
    );
}

#[test]
fn an_unchanged_list_with_a_secret_chat_loses_that_pin_to_the_server_order() {
    check(
        &[user(2001), secret(5)],
        json!({GET:[peer_dialogs(&[plain_dialog(peer_user(2001))], &[], &[], &[api_user(2001, "Ada")])]}),
        vec![
            pins(0, &[secret(5), user(2001)]),
            queue(0),
            start(false),
            done(false),
            read(0),
            stop(),
        ],
        json!([[user(2001)]]),
        json!({GET:[get_pinned(0)], REORDER:[]}),
    );
}

#[test]
fn a_definite_fetch_error_drops_the_entry_and_a_transient_one_is_asked_again() {
    check(
        &[user(2004)],
        json!({GET:["FROZEN_METHOD_INVALID"]}),
        vec![
            pins(0, &[user(2004)]),
            queue(0),
            start(false),
            done(false),
            queued(false),
            read(0),
            stop(),
        ],
        json!([0, [user(2004)]]),
        json!({GET:[get_pinned(0)], REORDER:[]}),
    );
    check(
        &[],
        json!({GET:[{"rpc":[500,"INTERNAL"]}, peer_dialogs(&[plain_dialog(peer_user(2001))], &[], &[], &[api_user(2001, "Ada")])]}),
        vec![queue(0), start(false), done(false), read(0), stop()],
        json!([[user(2001)]]),
        json!({GET:[get_pinned(0), get_pinned(0)]}),
    );
}

#[test]
fn queueing_again_before_the_delay_keeps_the_first_base_and_sends_once() {
    check(
        &[user(2001), user(2004), user(2006)],
        json!({
            GET:[peer_dialogs(&[plain_dialog(peer_user(2001))], &[], &[], &[api_user(2001, "Ada")])],
            REORDER:[yes()]
        }),
        vec![
            pins(0, &[user(2001)]),
            queue(0),
            pins(0, &[user(2004), user(2001)]),
            start(false),
            queue(0),
            pins(0, &[user(2006), user(2004), user(2001)]),
            queue(0),
            queued(false),
            done(false),
            json!(["sleep", 300]),
            read(0),
            json!(["count", GET]),
            stop(),
        ],
        json!([1, [user(2006), user(2004), user(2001)], 1]),
        json!({REORDER:[reorder(0, &[input_user(2006), input_user(2004), input_user(2001)])]}),
    );
}

#[test]
fn each_folder_is_synchronized_with_its_own_requests_and_stopping_early_sends_nothing() {
    check(
        &[],
        json!({GET:[
            peer_dialogs(&[plain_dialog(peer_user(2001))], &[], &[], &[api_user(2001, "Ada")]),
            peer_dialogs(&[plain_dialog(peer_user(2004))], &[], &[], &[api_user(2004, "Bob")])
        ]}),
        vec![
            queue(0),
            start(false),
            json!(["sleep", 400]),
            queue(1),
            done(false),
            read(0),
            read(1),
            stop(),
        ],
        json!([[user(2001)], [user(2004)]]),
        json!({GET:[get_pinned(0), get_pinned(1)]}),
    );
    check(
        &[],
        json!({}),
        vec![
            queue(0),
            start(false),
            json!(["sleep", 300]),
            stop(),
            json!(["sleep", 2300]),
            queued(false),
        ],
        json!([1]),
        json!({GET:[]}),
    );
}

#[test]
fn saved_pins_unchanged_since_queueing_take_the_server_list() {
    check(
        &[user(2006)],
        json!({GET_SAVED:[saved_full(
            &[saved_dialog(2001), monoforum_dialog(2008), saved_dialog(2004)],
            &[api_user(2001, "Ada"), api_user(2004, "Bob")]
        )]}),
        vec![
            saved_pins(&[user(2006)]),
            queue_saved(),
            queued(true),
            start(true),
            done(true),
            read_saved(),
            chat(user(2001)),
            queued(true),
            stop(),
        ],
        json!([
            1,
            [user(2001), user(2004)],
            record(
                json!("Ada"),
                json!(null),
                json!([]),
                json!(null),
                json!(null)
            ),
            0
        ]),
        json!({GET_SAVED:[get_saved()], REORDER_SAVED:[]}),
    );
}

fn saved_merge_actions() -> Vec<Value> {
    vec![
        saved_pins(&[user(2001), user(2004)]),
        queue_saved(),
        saved_pins(&[user(2004), user(2006)]),
        start(true),
        done(true),
        read_saved(),
        queued(true),
        stop(),
    ]
}
fn saved_merge_answer() -> Bytes {
    saved_slice(
        &[saved_dialog(2001), saved_dialog(2008)],
        &[api_user(2001, "Ada"), api_user(2008, "Cid")],
    )
}

#[test]
fn saved_pins_merge_local_and_server_changes_and_send_the_result() {
    for reply in [
        json!([yes()]),
        json!(["PEER_ID_INVALID"]),
        json!([{"rpc":[500,"INTERNAL"]}, yes()]),
    ] {
        let sent = reorder_saved(&[input_user(2006), input_user(2008)]);
        let count = reply.as_array().unwrap().len();
        check(
            &[user(2004), user(2006)],
            json!({GET_SAVED:[saved_merge_answer()], REORDER_SAVED:reply}),
            saved_merge_actions(),
            json!([[user(2006), user(2008)], 0]),
            json!({GET_SAVED:[get_saved()], REORDER_SAVED:vec![sent; count]}),
        );
    }
}

#[test]
fn a_saved_answer_that_changes_nothing_leaves_the_local_order() {
    for reply in [
        json!(words(&[0xc01f6fe8, 3])),
        json!("FROZEN_METHOD_INVALID"),
    ] {
        check(
            &[user(2004), user(2006)],
            json!({GET_SAVED:[reply]}),
            saved_merge_actions(),
            json!([[user(2004), user(2006)], 0]),
            json!({GET_SAVED:[get_saved()], REORDER_SAVED:[]}),
        );
    }
}

#[test]
fn the_core_path_runs_the_same_list_sync_and_leaves_new_channel_states_to_the_channel_machine() {
    check_on(
        true,
        &[group(3001)],
        json!({GET:[full_answer()]}),
        vec![
            pins(0, &[group(3001)]),
            queue(0),
            start(false),
            done(false),
            read(0),
            chat(channel(4001)),
            json!(["message", channel(4001), 7]),
            stop(),
        ],
        json!([
            full_pins(),
            record(
                json!("News"),
                json!("unmuted"),
                json!([2, 4, 7, 1, false]),
                json!(null),
                json!("off")
            ),
            ["from a channel", 1]
        ]),
        json!({GET:[get_pinned(0)], REORDER:[]}),
    );
}

#[test]
fn the_core_path_sends_merged_lists_and_ends_on_definite_errors() {
    check_on(
        true,
        &[user(2001), user(2004), user(2006), secret(5)],
        json!({GET:[merge_answer()], REORDER:[yes()]}),
        merge_actions(),
        json!([merged_pins(), 0]),
        json!({GET:[get_pinned(0)], REORDER:[merge_order()]}),
    );
    check_on(
        true,
        &[user(2004), user(2006)],
        json!({GET_SAVED:[saved_merge_answer()], REORDER_SAVED:[yes()]}),
        saved_merge_actions(),
        json!([[user(2006), user(2008)], 0]),
        json!({GET_SAVED:[get_saved()], REORDER_SAVED:[reorder_saved(&[input_user(2006), input_user(2008)])]}),
    );
    check_on(
        true,
        &[user(2004)],
        json!({GET:["FROZEN_METHOD_INVALID"]}),
        vec![
            pins(0, &[user(2004)]),
            queue(0),
            start(false),
            done(false),
            read(0),
            queued(false),
            stop(),
        ],
        json!([[user(2004)], 0]),
        json!({GET:[get_pinned(0)], REORDER:[]}),
    );
}

#[test]
fn proved_history_writes_still_create_channel_states_and_general_topic_messages_of_forums() {
    let forum = [
        words(&[0x7ad15240, 0x40002100, 0]),
        long(4001),
        long(6001),
        text("Forum"),
        words(&[0x37c1011c, 100]),
    ]
    .concat();
    let reply = |peer: Bytes| {
        [
            words(&[0xf901a47e, 8, 0, 7]),
            peer,
            words(&[0xddb5ab75, 0x10, 3, 700]),
            text("a reply"),
        ]
        .concat()
    };
    let dialog = |id: i64, top: u32| Dialog {
        peer: peer_channel(id),
        flags: 4,
        ids: [top, 2, 4, 1],
        mute: None,
        pts: Some(50),
        ttl: None,
    };
    let no_referenced_messages = [
        words(&[0xc776ba4e, 0, 1, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    run(
        json!({
            "core":false,
            "lean":true,
            "peers":[],
            "replies":{"channels.getMessages":[no_referenced_messages, no_referenced_messages], GET:[peer_dialogs(
                &[dialog(4001, 7).bytes(), dialog(4004, 0).bytes(), dialog(4008, 7).bytes()],
                &[reply(peer_channel(4001)), reply(peer_channel(4008))],
                &[forum, api_channel(4004, "Quiet"), api_channel(4008, "News")],
                &[]
            )]},
            "actions":[
                queue(0),
                start(false),
                done(false),
                read(0),
                chat(channel(4001)),
                chat(channel(4004)),
                ["message", channel(4001), 7],
                ["message", channel(4008), 7],
                stop()
            ]
        }),
        json!([
            [channel(4001), channel(4004), channel(4008)],
            record(
                json!("Forum"),
                json!("default"),
                json!([2, 4, 7, 1, false]),
                json!(50),
                json!("off")
            ),
            record(
                json!("Quiet"),
                json!("default"),
                json!([2, 4, 0, 1, false]),
                json!(50),
                json!("off")
            ),
            ["a reply", 1],
            ["a reply", 3]
        ]),
        json!({GET:[get_pinned(0)]}),
    );
}

fn server_pins(folder: i32, server: &[Value], local: Value, mark: Value) -> Value {
    json!(["serverPins", folder, server, local, mark])
}

#[test]
fn a_server_list_read_elsewhere_keeps_queued_local_changes_and_rebases_them() {
    let a = user(2001);
    let b = user(2004);
    let c = user(2006);
    let d = user(2008);
    check(
        &[a.clone(), b.clone(), c.clone(), d.clone()],
        json!({}),
        vec![
            pins(0, std::slice::from_ref(&a)),
            server_pins(0, &[b.clone(), a.clone()], json!(null), json!(null)),
            read(0),
            queue(0),
            pins(0, &[c.clone(), b.clone()]),
            server_pins(
                0,
                &[b.clone(), a.clone(), d.clone()],
                json!(null),
                json!(null),
            ),
            read(0),
            server_pins(0, std::slice::from_ref(&d), json!(null), json!(null)),
            read(0),
            server_pins(0, &[d.clone(), a.clone()], json!([d, c]), json!(null)),
            read(0),
            queued(false),
        ],
        json!([[b, a], [c, b, d], [c, d], [d, c, a], 1]),
        json!({GET:[]}),
    );
}

#[test]
fn a_server_list_older_than_the_answered_reorder_is_replaced_by_it() {
    let a = user(2001);
    let b = user(2004);
    let c = user(2006);
    check(
        &[a.clone(), b.clone(), c.clone()],
        json!({
            GET:[peer_dialogs(&[plain_dialog(peer_user(2001))], &[], &[], &[api_user(2001, "Ada")])],
            REORDER:[yes()]
        }),
        vec![
            queue(0),
            pins(0, std::slice::from_ref(&b)),
            json!(["mark", "before"]),
            start(false),
            done(false),
            read(0),
            server_pins(0, std::slice::from_ref(&c), json!(null), json!("before")),
            read(0),
            json!(["mark", "after"]),
            server_pins(0, std::slice::from_ref(&c), json!(null), json!("after")),
            read(0),
            stop(),
        ],
        json!([[b, a], [b, a], [c]]),
        json!({REORDER:[reorder(0, &[input_user(2004), input_user(2001)])]}),
    );
}

#[test]
fn a_saved_page_order_keeps_queued_local_changes_and_rebases_them() {
    let a = user(2001);
    let b = user(2004);
    let c = user(2006);
    let d = user(2008);
    let server = |items: &[Value]| json!(["serverSaved", items]);
    check(
        &[],
        json!({}),
        vec![
            server(&[a.clone(), b.clone()]),
            read_saved(),
            queue_saved(),
            saved_pins(&[c.clone(), a.clone()]),
            server(&[a.clone(), b.clone(), d.clone()]),
            read_saved(),
            server(std::slice::from_ref(&d)),
            read_saved(),
            server(std::slice::from_ref(&d)),
            read_saved(),
            queued(true),
        ],
        json!([[a, b], [c, a, d], [c, d], [c, d], 1]),
        json!({GET_SAVED:[]}),
    );
}
