use crate::common::batch;
use serde_json::{json, Value};

fn int(value: i32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Vec<u8> {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn tl(id: u32, parts: &[Vec<u8>]) -> Vec<u8> {
    let mut out = id.to_le_bytes().to_vec();
    for part in parts {
        out.extend_from_slice(part);
    }
    out
}

fn list(items: &[Vec<u8>]) -> Vec<u8> {
    let mut parts = vec![int(items.len() as i32)];
    parts.extend_from_slice(items);
    tl(0x1cb5c415, &parts)
}

fn ints(values: &[i32]) -> Vec<u8> {
    list(&values.iter().map(|value| int(*value)).collect::<Vec<_>>())
}

fn longs(values: &[i64]) -> Vec<u8> {
    list(&values.iter().map(|value| long(*value)).collect::<Vec<_>>())
}

fn hex(bytes: Vec<u8>) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn peer_user(id: i64) -> Vec<u8> {
    tl(0x59511722, &[long(id)])
}

fn peer_chat(id: i64) -> Vec<u8> {
    tl(0x36c6019a, &[long(id)])
}

fn peer_channel(id: i64) -> Vec<u8> {
    tl(0xa2a5371e, &[long(id)])
}

fn user(id: i64, name: &str, flags: i32) -> Vec<u8> {
    tl(
        0xb1b8cc83,
        &[int(3 | flags), int(0), long(id), long(9), text(name)],
    )
}

fn chat(id: i64, title: &str) -> Vec<u8> {
    tl(
        0x41cbf256,
        &[
            int(0),
            long(id),
            text(title),
            tl(0x37c1011c, &[]),
            int(2),
            int(100),
            int(1),
        ],
    )
}

fn channel(id: i64, title: &str, flags: i32) -> Vec<u8> {
    tl(
        0x7ad15240,
        &[
            int(1 << 13 | flags),
            int(0),
            long(id),
            long(7),
            text(title),
            tl(0x37c1011c, &[]),
            int(100),
        ],
    )
}

fn updates_with(items: &[Vec<u8>], users: &[Vec<u8>]) -> String {
    hex(tl(
        0x74ae4240,
        &[list(items), list(users), list(&[]), int(2000), int(0)],
    ))
}

fn updates(items: &[Vec<u8>]) -> String {
    updates_with(items, &[])
}

fn push(wire: &[String]) -> Value {
    json!({"op":"push","wire":wire})
}

fn seeded() -> Vec<Value> {
    vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":[
            hex(user(1000, "Me", 0)),
            hex(user(1001, "Ann", 0)),
            hex(user(1002, "Bob", 0)),
            hex(user(1003, "Cid", 0)),
        ],"chats":[
            hex(chat(300, "Room")),
            hex(chat(301, "Left")),
            hex(chat(302, "Bare")),
            hex(channel(400, "News", 1 << 5)),
            hex(channel(401, "Forum", 1 << 8 | 1 << 30)),
        ]}),
        json!({"op":"include","peers":["u:1001","u:1002","g:300","c:400","c:401"]}),
    ]
}

fn run(setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    let mut all_steps = setup;
    all_steps.extend(steps);
    let mut results = batch("linked-sync_replay_peers", &[json!({"steps":all_steps})]);
    let all = results.remove(0).as_array().unwrap().clone();
    all[skip..].to_vec()
}

fn observe(queries: Value) -> Value {
    json!({"op":"observe","queries":queries})
}

fn query(kind: &str, peer: &str) -> Value {
    json!({"kind":kind,"peer":peer})
}

#[test]
fn basic_group_participants_follow_add_delete_admin_and_rank_updates() {
    let creator = tl(0xe1f867b8, &[int(0), long(1000)]);
    let member = tl(0x38e79fde, &[int(0), long(1001), long(1000), int(50)]);
    let admin = tl(
        0x0360d5d2,
        &[int(1), long(1002), long(1000), int(60), text("Mod")],
    );
    let participants = tl(
        0x07761198,
        &[tl(
            0x3cbc93f8,
            &[long(300), list(&[creator, member, admin]), int(4)],
        )],
    );
    let forbidden = tl(0x07761198, &[tl(0x8763d3e1, &[int(0), long(301)])]);
    let add = |chat: i64, user: i64| {
        tl(
            0x3dda5451,
            &[long(chat), long(user), long(1001), int(70), int(5)],
        )
    };
    let delete = |chat: i64, user: i64| tl(0xe32f3d77, &[long(chat), long(user), int(6)]);
    let promote = |chat: i64, user: i64, on: bool| {
        tl(
            0xd7ca61a2,
            &[
                long(chat),
                long(user),
                tl(if on { 0x997275b5 } else { 0xbc799737 }, &[]),
                int(7),
            ],
        )
    };
    let rank = |chat: i64, user: i64, value: &str| {
        tl(0xbd8367b9, &[long(chat), long(user), text(value), int(8)])
    };
    let cached = observe(json!([query("cached", "g:300")]));
    let results = run(
        seeded(),
        vec![
            push(&[updates(&[participants, forbidden])]),
            cached.clone(),
            push(&[updates(&[
                add(300, 1003),
                add(300, 1001),
                promote(300, 1001, true),
                promote(300, 1002, false),
                rank(300, 1003, "New"),
                add(302, 1003),
                delete(302, 1003),
                promote(302, 1003, true),
                rank(302, 1003, "x"),
            ])]),
            cached.clone(),
            push(&[updates(&[
                delete(300, 1000),
                delete(300, 1001),
                delete(300, 1001),
                promote(300, 1003, false),
                promote(300, 1001, true),
                rank(300, 1001, "x"),
            ])]),
            cached.clone(),
            observe(json!([query("cached", "g:301"), query("cached", "g:302")])),
            push(&[updates(&[add(300, 1999), rank(300, 1001, "lost")])]),
            cached,
        ],
    );
    let group = |participants: Value| json!({"autoremove":"unknown","bots":[],"call":null,"group":true,"participants":participants,"requests":null,"status":null,"theme":null,"version":4});
    let remaining = group(json!([
        "member u:1002 u:1000 60 Mod",
        "member u:1003 u:1001 70 New"
    ]));
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([group(json!([
                "creator u:1000 -",
                "member u:1001 u:1000 50 -",
                "admin u:1002 u:1000 60 Mod"
            ]))]),
            json!({}),
            json!([group(json!([
                "creator u:1000 -",
                "admin u:1001 u:1000 50 -",
                "member u:1002 u:1000 60 Mod",
                "member u:1003 u:1001 70 New"
            ]))]),
            json!({}),
            json!([remaining]),
            json!([
                {"autoremove":"unknown","bots":[],"call":null,"group":true,"participants":null,"requests":null,"status":null,"theme":null,"version":null},
                null
            ]),
            json!({"rejected":true}),
            json!([remaining]),
        ]
    );
}

#[test]
fn peer_profiles_and_cached_settings_update_from_their_own_updates() {
    let banned = |flags: i32| tl(0x9f120418, &[int(flags), int(0)]);
    let default_rights = |peer: Vec<u8>, flags: i32| tl(0x54c01850, &[peer, banned(flags), int(5)]);
    let blocked = |flags: i32, peer: Vec<u8>| tl(0xebe07752, &[int(flags), peer]);
    let status = |user: i64, value: Vec<u8>| tl(0xe5bdf8de, &[long(user), value]);
    let online = |expires: i32| tl(0xedb93949, &[int(expires)]);
    let offline = |was: i32| tl(0x008c703f, &[int(was)]);
    let name = tl(
        0xa7848924,
        &[
            long(1001),
            text("Ann"),
            text(""),
            list(&[tl(0xb4073647, &[int(2), text("ann")])]),
        ],
    );
    let phone = |user: i64, value: &str| tl(0x05492a13, &[long(user), text(value)]);
    let emoji = |user: i64| {
        tl(
            0x28373599,
            &[long(user), tl(0xe7ff068a, &[int(0), long(55)])],
        )
    };
    let settings =
        |peer: Vec<u8>, flags: i32| tl(0x6a7e7366, &[peer, tl(0x2441c84b, &[int(flags)])]);
    let ttl = |peer: Vec<u8>, value: Option<i32>| {
        let mut parts = vec![int(value.is_some() as i32), peer];
        if let Some(value) = value {
            parts.push(int(value));
        }
        tl(0xbb9bb9a5, &parts)
    };
    let requests = |peer: Vec<u8>| tl(0x7063c3db, &[peer, int(3), longs(&[1001])]);
    let wallpaper = |peer: Vec<u8>, id: i64| {
        tl(
            0xae3f101d,
            &[int(1), peer, tl(0xe0804116, &[long(id), int(0)])],
        )
    };
    let observe_all = observe(json!([
        query("peer", "g:300"),
        query("peer", "c:401"),
        query("peer", "u:1001"),
        query("presence", "u:1001"),
        query("presence", "u:1002"),
        query("cached", "u:1001"),
        query("cached", "u:1002"),
        query("cached", "g:300"),
        query("cached", "c:401"),
        query("cached", "c:400"),
    ]));
    let results = run(
        seeded(),
        vec![
            push(&[updates(&[
                default_rights(peer_chat(300), 1 << 3),
                default_rights(peer_channel(401), 1 << 5),
                default_rights(peer_user(1001), 1 << 3),
                blocked(3, peer_user(1001)),
                blocked(0, peer_user(1002)),
                status(1001, online(5000)),
                status(1002, offline(4000)),
                name,
                phone(1001, "4477"),
                emoji(1001),
                settings(peer_user(1001), 1),
                settings(peer_chat(300), 2),
                settings(peer_channel(401), 4),
                ttl(peer_user(1001), Some(86400)),
                ttl(peer_chat(300), Some(604800)),
                ttl(peer_channel(401), None),
                requests(peer_user(1001)),
                requests(peer_chat(300)),
                requests(peer_channel(401)),
                wallpaper(peer_user(1002), 31),
                wallpaper(peer_channel(400), 32),
            ])]),
            observe_all.clone(),
            push(&[updates(&[phone(1001, ""), status(1000, online(6000))])]),
            push(&[updates(&[status(1000, offline(7000))])]),
            push(&[updates(&[status(1000, tl(0x7b197dc8, &[int(0)]))])]),
            push(&[updates_with(&[], &[user(1000, "Me", 1 << 28)])]),
            observe_all,
        ],
    );
    let profiles = |phone: Value| {
        json!([
            {"banned":"8 0","title":"Room","version":5},
            {"banned":"32 0","participation":"member","title":"Forum"},
            {"emoji":"emoji(fileId: 55)","phone":phone,"premium":false,"title":"Ann","usernames":["ann:true"]},
            "present(until: 5000) activity=0",
            "present(until: 4000) activity=0",
            {"autoremove":"known(Optional(CachedPeerAutoremoveTimeout.Value(peerValue: 86400)))","blocked":true,"commands":null,"flags":2,"menu":null,"status":"2","stories":true,"theme":null,"user":true,"wallpaper":null},
            {"autoremove":"unknown","blocked":false,"commands":null,"flags":0,"menu":null,"status":null,"stories":false,"theme":null,"user":true,"wallpaper":"color(16777215)"},
            {"autoremove":"known(Optional(CachedPeerAutoremoveTimeout.Value(peerValue: 604800)))","bots":[],"call":null,"group":true,"participants":null,"requests":3,"status":"16","theme":null,"version":null},
            {"autoremove":"known(nil)","bots":[],"call":null,"channel":true,"migration":null,"minAvailable":null,"requests":3,"slowUntil":null,"status":"8","theme":null},
            {"autoremove":"unknown","blocked":false,"commands":null,"flags":0,"menu":null,"status":null,"stories":false,"theme":null,"user":true,"wallpaper":"color(16777215)"}
        ])
    };
    assert_eq!(
        results,
        vec![
            json!({}),
            profiles(json!("4477")),
            json!({"delayUntil":6030}),
            json!({"delayUntil":7000}),
            json!({}),
            json!({"premium":true}),
            profiles(Value::Null),
        ]
    );
}

#[test]
fn settings_updates_reach_wallpapers_of_channels_and_secret_chats() {
    let mut setup = seeded();
    setup.push(json!({"op":"secretChat","peer":"s:77","regular":"u:1001"}));
    let wallpaper = |peer: Vec<u8>| tl(0xae3f101d, &[int(0), peer]);
    let settings = tl(0x6a7e7366, &[peer_channel(400), tl(0x2441c84b, &[int(1)])]);
    let discarded = tl(0xb4a2e88d, &[tl(0x1e1c7c45, &[int(0), int(77)]), int(900)]);
    let empty = tl(0xb4a2e88d, &[tl(0xab7ec0a0, &[int(78)]), int(900)]);
    let results = run(
        setup,
        vec![
            push(&[updates(&[settings, discarded, empty])]),
            observe(json!([query("cached", "c:400"), query("peer", "s:77")])),
            push(&[updates(&[wallpaper(peer_channel(400))])]),
            observe(json!([query("cached", "c:400")])),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([
                {"autoremove":"unknown","bots":[],"call":null,"channel":true,"migration":null,"minAvailable":null,"requests":null,"slowUntil":null,"status":"2","theme":null},
                {"state":"terminated","title":""}
            ]),
            json!({}),
            json!([
                {"autoremove":"unknown","blocked":false,"commands":null,"flags":0,"menu":null,"status":null,"stories":false,"theme":null,"user":true,"wallpaper":null}
            ]),
        ]
    );
}

#[test]
fn pinned_dialogs_apply_locally_or_queue_a_resync() {
    let dialog = |peer: Vec<u8>| tl(0xe56dbf05, &[peer]);
    let folder = tl(0x514519e2, &[int(1)]);
    let pinned = |flags: i32, peer: Vec<u8>| tl(0x6e6fe51c, &[int(flags), peer]);
    let order = |items: Option<Vec<Vec<u8>>>| match items {
        Some(items) => tl(0xfa0f3ca2, &[int(1), list(&items)]),
        None => tl(0xfa0f3ca2, &[int(0)]),
    };
    let saved = |flags: i32, peer: Vec<u8>| tl(0xaeaf9e74, &[int(flags), peer]);
    let saved_order = |items: Option<Vec<Vec<u8>>>| match items {
        Some(items) => tl(0x686c85a6, &[int(1), list(&items)]),
        None => tl(0x686c85a6, &[int(0)]),
    };
    let seen = observe(json!([
        {"kind":"pinned"},
        {"kind":"operations","tag":4,"peer":"u:0"},
        {"kind":"operations","tag":6,"peer":"u:0"},
        {"kind":"pinnedThreads","peer":"u:1000"},
        {"kind":"operations","tag":26,"peer":"u:0"},
    ]));
    let results = run(
        seeded(),
        vec![
            push(&[updates(&[
                pinned(1, dialog(peer_user(1001))),
                pinned(1, dialog(peer_chat(300))),
                pinned(1, dialog(peer_chat(300))),
                pinned(1, folder.clone()),
                saved(1, dialog(peer_user(1001))),
                saved(1, dialog(peer_user(1002))),
                saved(1, dialog(peer_user(1002))),
                saved(1, folder.clone()),
            ])]),
            seen.clone(),
            push(&[updates(&[
                pinned(0, dialog(peer_user(1001))),
                saved(0, dialog(peer_user(1001))),
            ])]),
            seen.clone(),
            push(&[updates(&[
                order(Some(vec![dialog(peer_chat(300)), folder.clone()])),
                saved_order(Some(vec![dialog(peer_user(1002))])),
            ])]),
            seen.clone(),
            push(&[updates(&[pinned(1, dialog(peer_user(1009)))])]),
            seen.clone(),
            push(&[updates(&[pinned(0, dialog(peer_user(1001)))])]),
            seen.clone(),
            push(&[updates(&[order(Some(vec![dialog(peer_user(1002))]))])]),
            seen.clone(),
            push(&[updates(&[order(None)])]),
            seen.clone(),
            push(&[updates(&[saved(0, dialog(peer_user(1009)))])]),
            seen.clone(),
            push(&[updates(&[saved_order(Some(vec![dialog(peer_user(1001))]))])]),
            seen.clone(),
            push(&[updates(&[saved_order(None)])]),
            seen,
        ],
    );
    let state = |pinned: &[&str], chats: i32, saved: i32, saved_ids: &[i64], saved_sync: i32| {
        json!([pinned, chats, saved, saved_ids, saved_sync])
    };
    let kept = |chats: i32, saved_sync: i32| state(&["g:300"], 0, chats, &[1002], saved_sync);
    assert_eq!(
        results,
        vec![
            json!({}),
            state(&["g:300", "u:1001"], 0, 0, &[1002, 1001], 0),
            json!({}),
            kept(0, 0),
            json!({}),
            kept(0, 0),
            json!({}),
            kept(1, 0),
            json!({}),
            kept(2, 0),
            json!({}),
            kept(3, 0),
            json!({}),
            kept(4, 0),
            json!({}),
            kept(4, 1),
            json!({}),
            kept(4, 2),
            json!({}),
            kept(4, 3),
        ]
    );
}

#[test]
fn folder_moves_and_filter_updates_change_local_folders() {
    let folder_peer = |peer: Vec<u8>, folder: i32| tl(0xe9baa668, &[peer, int(folder)]);
    let folders = tl(
        0x19360dc0,
        &[
            list(&[
                folder_peer(peer_user(1001), 1),
                folder_peer(peer_channel(401), 0),
            ]),
            int(11),
            int(1),
        ],
    );
    let filter = |id: i32, title: &str| {
        tl(
            0xaa472651,
            &[
                int(1),
                int(id),
                tl(0x751f3146, &[text(title), list(&[])]),
                list(&[]),
                list(&[]),
                list(&[]),
            ],
        )
    };
    let order = |ids: &[i32]| tl(0xa5d72105, &[ints(ids)]);
    let change = |id: i32, value: Option<Vec<u8>>| {
        let mut parts = vec![int(value.is_some() as i32), int(id)];
        if let Some(value) = value {
            parts.push(value);
        }
        tl(0x26ffde7d, &parts)
    };
    let sync = tl(0x3504914f, &[]);
    let filters = observe(json!([{"kind":"filters"},{"kind":"operations","tag":20,"peer":"u:0"}]));
    let local = json!({"op":"filters","local":[hex(filter(2, "Two")), hex(filter(3, "Three"))]});
    let results = run(
        seeded(),
        vec![
            push(&[updates(&[folders])]),
            observe(json!([
                query("inclusion", "u:1001"),
                query("inclusion", "c:401"),
            ])),
            local.clone(),
            push(&[updates(&[order(&[3, 2])])]),
            filters.clone(),
            push(&[updates(&[order(&[2, 3])])]),
            filters.clone(),
            push(&[updates(&[
                change(2, Some(filter(2, "Deux"))),
                change(3, None),
            ])]),
            filters.clone(),
            json!({"op":"filters","local":[hex(filter(2, "Two")), hex(filter(3, "Mine"))],"remote":[hex(filter(2, "Two")), hex(filter(3, "Three"))]}),
            push(&[updates(&[order(&[3, 2])])]),
            filters.clone(),
            push(&[updates(&[
                change(2, Some(filter(2, "Deux"))),
                change(3, Some(filter(3, "Trois"))),
            ])]),
            filters.clone(),
            push(&[updates(&[change(3, None)])]),
            filters.clone(),
            json!({"op":"filters","local":[hex(filter(2, "Two")), hex(filter(3, "Three"))],"remote":[hex(filter(3, "Three"))]}),
            push(&[updates(&[change(2, Some(filter(2, "Deux")))])]),
            filters.clone(),
            json!({"op":"filters","local":[hex(filter(3, "Three")), hex(filter(2, "Two"))],"remote":[hex(filter(2, "Two")), hex(filter(3, "Three"))]}),
            push(&[updates(&[order(&[3, 2])])]),
            filters.clone(),
            push(&[updates(&[order(&[2])])]),
            filters.clone(),
            local.clone(),
            push(&[updates(&[change(9, None), change(2, None)])]),
            filters.clone(),
            push(&[updates(&[sync, order(&[3, 2]), change(2, None)])]),
            filters,
        ],
    );
    let folders =
        |local: &[&str], remote: Value, syncs: i32| json!([{"local":local,"remote":remote}, syncs]);
    let same = |titles: &[&str], syncs: i32| folders(titles, json!(titles), syncs);
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([[1, null, null], [0, null, null]]),
            Value::Null,
            json!({}),
            same(&["3 Three", "2 Two"], 0),
            json!({}),
            same(&["2 Two", "3 Three"], 0),
            json!({}),
            same(&["2 Deux"], 0),
            Value::Null,
            json!({}),
            folders(&["3 Mine", "2 Two"], json!(["3 Three", "2 Two"]), 0),
            json!({}),
            folders(&["3 Mine", "2 Deux"], json!(["3 Trois", "2 Deux"]), 0),
            json!({}),
            same(&["2 Deux"], 0),
            Value::Null,
            json!({}),
            folders(&["2 Two", "3 Three"], json!(["3 Three", "2 Deux"]), 0),
            Value::Null,
            json!({}),
            same(&["3 Three", "2 Two"], 0),
            json!({}),
            same(&["3 Three", "2 Two"], 1),
            Value::Null,
            json!({}),
            folders(&["2 Two", "3 Three"], Value::Null, 2),
            json!({}),
            folders(&["2 Two", "3 Three"], Value::Null, 3),
        ]
    );
}

#[test]
fn notification_settings_forum_topics_and_sticker_lists_change_on_update() {
    let mute = |until: i32| tl(0x99622c0c, &[int(4), int(until)]);
    let notify = |peer: Vec<u8>, until: i32| tl(0xbec268ef, &[peer, mute(until)]);
    let pinned_topic =
        |flags: i32, peer: Vec<u8>, topic: i32| tl(0x683b2c52, &[int(flags), peer, int(topic)]);
    let topic_order = |peer: Vec<u8>, order: Option<&[i32]>| match order {
        Some(order) => tl(0xdef143d0, &[int(1), peer, ints(order)]),
        None => tl(0xdef143d0, &[int(0), peer]),
    };
    let edit_topic = |flags: i32, topic: i32, parts: Vec<Vec<u8>>| {
        let mut all = vec![int(flags), peer_channel(401), int(topic)];
        all.extend(parts);
        tl(0x2366665c, &all)
    };
    let topic_message = |id: i32, topic: i32| {
        hex(tl(
            0xf901a47e,
            &[
                int(1 << 3 | 1 << 8),
                int(0),
                int(id),
                peer_user(1001),
                peer_channel(401),
                tl(0xddb5ab75, &[int(1 << 3 | 1 << 4), int(topic)]),
                int(1500),
                text("in topic"),
            ],
        ))
    };
    let mut setup = seeded();
    setup.push(
        json!({"op":"messages","forum":true,"wire":[topic_message(50, 5), topic_message(60, 6)]}),
    );
    setup.push(json!({"op":"thread","peer":"c:401","thread":5,"value":[1,2,3,4]}));
    setup.push(json!({"op":"thread","peer":"c:401","thread":6,"value":[0,0,0,0]}));
    let results = run(
        setup,
        vec![
            push(&[updates(&[
                notify(tl(0x9fd40bd8, &[peer_user(1001)]), 111),
                notify(tl(0x226e6308, &[peer_channel(401), int(5)]), 222),
                notify(tl(0x226e6308, &[peer_channel(401), int(99)]), 223),
                notify(tl(0xbe376999, &[long(400)]), 333),
                notify(tl(0xb4c83b4c, &[]), 444),
                notify(tl(0xc007cec3, &[]), 555),
                notify(tl(0xd612e8ef, &[]), 666),
                pinned_topic(1, peer_channel(401), 5),
                pinned_topic(1, peer_channel(401), 6),
                pinned_topic(1, peer_channel(401), 6),
                edit_topic(
                    1 | 2 | 4 | 8,
                    5,
                    vec![
                        text("Renamed"),
                        long(77),
                        tl(0x997275b5, &[]),
                        tl(0x997275b5, &[]),
                    ],
                ),
                edit_topic(0, 6, vec![]),
                tl(0x86fccf85, &[int(0), long(91)]),
                tl(0x86fccf85, &[int(1), long(92)]),
                tl(0x86fccf85, &[int(2), long(93)]),
                tl(0x0bb2d201, &[int(0), longs(&[1, 2])]),
                tl(0x0bb2d201, &[int(1), longs(&[3])]),
                tl(0x0bb2d201, &[int(2), longs(&[4])]),
                tl(0x31c24808, &[int(0)]),
                tl(0x688a30aa, &[tl(0xd3f924eb, &[])]),
                tl(0x9375341e, &[]),
            ])]),
            observe(json!([
                query("notify", "u:1001"),
                {"kind":"thread","peer":"c:401","thread":5},
                {"kind":"thread","peer":"c:401","thread":6},
                query("notify", "c:400"),
                {"kind":"preferences","key":0,"type":"global"},
                query("pinnedThreads", "c:401"),
                {"kind":"operations","tag":8,"peer":"u:0"},
                {"kind":"operations","tag":9,"peer":"u:0"},
                {"kind":"operations","tag":22,"peer":"u:0"},
                {"kind":"operations","tag":12,"peer":"u:0"},
            ])),
            push(&[updates(&[
                pinned_topic(0, peer_channel(401), 5),
                pinned_topic(0, peer_channel(401), 8),
            ])]),
            observe(json!([query("pinnedThreads", "c:401")])),
            push(&[updates(&[topic_order(peer_channel(401), Some(&[5, 6]))])]),
            observe(json!([query("pinnedThreads", "c:401")])),
            push(&[updates(&[topic_order(peer_user(1001), None)])]),
        ],
    );
    let defaults = "MessageNotificationSettings(enabled: false, displayPreviews: true, sound: PeerMessageSound.default, storySettings: PeerStoryNotificationSettings(mute: PeerStoryNotificationSettings.Mute.default, hideSender: PeerStoryNotificationSettings.HideSender.default, sound: PeerMessageSound.default))";
    let seeded_thread = json!({"author":"u:1000","closed":false,"color":7,"created":100,"feeRemoved":false,"hidden":false,"icon":null,"marked":false,"maxIn":0,"maxKnown":0,"maxOut":0,"mute":"unmuted","owned":true,"title":"Seed","unread":0});
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([
                "muted(until: 111) default",
                {"author":"u:1000","closed":true,"color":7,"created":100,"feeRemoved":false,"hidden":true,"icon":77,"marked":false,"maxIn":2,"maxKnown":3,"maxOut":4,"mute":"muted(until: 222)","owned":true,"title":"Renamed","unread":1},
                seeded_thread,
                "muted(until: 333) default",
                {"channels":defaults,"groups":defaults,"private":defaults},
                [6, 5],
                1,
                1,
                1,
                2
            ]),
            json!({}),
            json!([[6]]),
            json!({}),
            json!([[5, 6]]),
            json!({}),
        ]
    );
}
