use serde_json::{json, Value};

type Bytes = Vec<u8>;
const GROUP: i64 = 1 << 32;
const CHANNEL: i64 = 2 << 32;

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
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn run(ids: &[i64], fields: &[&str], steps: Value) -> Value {
    super::require_linked_backend();
    let input = json!({"ids": ids, "fields": fields, "steps": steps});
    crate::common::batch("linked-state_update_peers", &[input])
        .pop()
        .unwrap()
}
fn story(live: bool, max: Option<u32>) -> Bytes {
    let flags = u32::from(live) | if max.is_some() { 2 } else { 0 };
    let mut data = words(&[0x711d692d, flags]);
    if let Some(max) = max {
        data.extend(words(&[max]));
    }
    data
}
fn user(id: i64, extra: u32, status: Option<Bytes>, stories: Option<Bytes>, gone: bool) -> Bytes {
    let flags = 3 | extra | if status.is_some() { 1 << 6 } else { 0 };
    let flags2 = if stories.is_some() { 1 << 5 } else { 0 } | if gone { 1 << 4 } else { 0 };
    join(&[
        words(&[0xb1b8cc83, flags, flags2]),
        long(id),
        long(id + 1000),
        text("User"),
        status.unwrap_or_default(),
        stories.unwrap_or_default(),
    ])
}
fn empty_user(id: i64) -> Bytes {
    join(&[words(&[0xd3bc4b7a]), long(id)])
}
fn channel(id: i64, extra: u32, stories: Option<Bytes>, gone: bool) -> Bytes {
    let flags = (1 << 13) | (1 << 5) | extra;
    let flags2 = if stories.is_some() { 1 << 4 } else { 0 } | if gone { 1 << 3 } else { 0 };
    join(&[
        words(&[0x7ad15240, flags, flags2]),
        long(id),
        long(id + 2000),
        text("Channel"),
        words(&[0x37c1011c, 1]),
        stories.unwrap_or_default(),
    ])
}
fn online(until: u32) -> Bytes {
    words(&[0xedb93949, until])
}
fn offline(was: u32) -> Bytes {
    words(&[0x008c703f, was])
}
fn recently(hidden: bool) -> Bytes {
    words(&[0x7b197dc8, u32::from(hidden)])
}
fn last_week() -> Bytes {
    words(&[0x541a1d1a, 0])
}
fn last_month() -> Bytes {
    words(&[0x65899777, 0])
}

#[test]
fn chat_list_inclusion_follows_membership_and_collapsed_communities() {
    let [basic, dead, gone] = [GROUP + 1, GROUP + 2, GROUP + 3];
    let [joined, left, folded, shown, banned, removed] = [1, 2, 3, 4, 5, 6].map(|x| CHANNEL + x);
    let [collapsed, open, departed, ousted, expelled] = [7, 8, 9, 10, 11].map(|x| CHANNEL + x);
    let ids = [
        10, basic, dead, gone, joined, left, folded, shown, banned, removed, collapsed, open,
        departed, ousted, expelled,
    ];
    let community = |id: i64, status: &str, folded: bool, date: i32| json!({"kind": "community", "id": id, "status": status, "collapsed": folded, "date": date});
    let group =
        |id: i64, status: &str| json!({"kind": "group", "id": id, "status": status, "date": 50});
    let channel = |id: i64, status: &str, date: i32, link: Option<i64>| json!({"kind": "channel", "id": id, "status": status, "date": date, "community": link});
    let mut asked: Vec<i64> = ids.to_vec();
    asked.push(CHANNEL + 99);
    let seeded = |id: i64| json!(["setInclusion", id, [0, null, 1]]);
    let fold = |id: i64, on: bool, date: Option<i32>| json!(["community", id, on, date]);
    let trace = run(
        &ids,
        &["inclusion", "answer"],
        json!([
            ["store", [
                community(collapsed, "member", true, 70),
                community(open, "member", false, 71),
                community(departed, "left", true, 72),
                community(ousted, "kicked", true, 0),
                community(expelled, "kicked", true, 5)
            ]],
            ["store", [
                {"kind": "user", "id": 10},
                group(basic, "member"),
                group(dead, "deactivated"),
                group(gone, "left"),
                channel(joined, "member", 60, None),
                channel(left, "left", 61, None),
                channel(folded, "member", 63, Some(collapsed)),
                channel(shown, "member", 62, Some(open)),
                channel(banned, "kicked", 0, None),
                channel(removed, "kicked", 64, None)
            ]],
            ["exclude", asked],
            ["setInclusion", basic, [1, 3, null]],
            ["include", basic, 40, false],
            ["include", basic, 30, false],
            fold(collapsed, true, None),
            fold(collapsed, true, Some(80)),
            fold(collapsed, true, Some(75)),
            ["setInclusion", collapsed, [0, 2, null]],
            fold(collapsed, true, Some(90)),
            fold(collapsed, false, None),
            fold(collapsed, false, None),
            fold(CHANNEL + 99, true, Some(5)),
            fold(10, true, None),
            fold(departed, true, None),
            seeded(departed),
            seeded(ousted),
            seeded(expelled),
            seeded(banned),
            seeded(removed),
            ["store", [
                community(departed, "left", true, 72),
                community(ousted, "kicked", true, 0),
                community(expelled, "kicked", true, 5),
                channel(banned, "kicked", 0, None),
                channel(removed, "kicked", 64, None)
            ]],
            ["store", [community(collapsed, "member", false, 70)]],
            ["store", [channel(folded, "member", 63, Some(collapsed))]]
        ]),
    );
    let mut rows = vec![Value::Null; ids.len()];
    let state = |rows: &[Value]| json!({"inclusion": rows, "answer": null});
    let mut expected = vec![state(&rows)];
    rows[4] = json!([0, null, 60]);
    rows[7] = json!([0, null, 62]);
    expected.push(state(&rows));
    expected.push(json!({"inclusion": rows.clone(), "answer": [
        false, false, true, true, false, true, true, false, true, true,
        false, true, true, true, true, false
    ]}));
    for (index, value) in [
        (1, json!([1, 3, null])),
        (1, json!([1, 3, 40])),
        (1, json!([1, 3, 40])),
        (10, json!([0, null, 70])),
        (10, json!([0, null, 80])),
        (10, json!([0, null, 80])),
        (10, json!([0, 2, null])),
        (10, json!([0, 2, 90])),
        (10, Value::Null),
        (10, Value::Null),
        (10, Value::Null),
        (0, Value::Null),
        (12, json!([0, null, 72])),
        (12, json!([0, null, 1])),
        (13, json!([0, null, 1])),
        (14, json!([0, null, 1])),
        (8, json!([0, null, 1])),
        (9, json!([0, null, 1])),
    ] {
        rows[index] = value;
        expected.push(state(&rows));
    }
    for index in [8, 9, 12, 13, 14] {
        rows[index] = Value::Null;
    }
    expected.push(state(&rows));
    expected.push(state(&rows));
    rows[6] = json!([0, null, 63]);
    expected.push(state(&rows));
    assert_eq!(trace, json!(expected));
}

#[test]
fn story_subscriptions_move_between_the_feed_and_the_hidden_list() {
    let channel_id = CHANNEL + 21;
    let person =
        |id: i64, hidden: Option<bool>| json!({"kind": "user", "id": id, "hidden": hidden});
    let channel = |status: &str, hidden: bool| json!(["store", [{"kind": "channel", "id": channel_id, "status": status, "date": 3, "hidden": hidden}]]);
    let contact =
        |id: i64, hidden: Option<bool>, on: bool| json!(["isContact", person(id, hidden), on]);
    let store = |id: i64, hidden: bool| json!(["store", [person(id, Some(hidden))]]);
    let trace = run(
        &[channel_id],
        &["filtered", "hidden", "readSync"],
        json!([
            ["subscriptions", "filtered", [101, 103, 104]],
            ["subscriptions", "hidden", [102, 103]],
            ["setContacts", [103]],
            contact(101, Some(true), true),
            contact(102, Some(false), true),
            contact(103, Some(true), false),
            contact(103, None, false),
            contact(777000, Some(true), false),
            store(104, false),
            store(104, true),
            store(104, false),
            ["subscriptions", "filtered", [102, 104, channel_id]],
            channel("member", true),
            channel("member", false),
            ["subscriptions", "hidden", [101, channel_id]],
            channel("left", false),
            channel("member", false)
        ]),
    );
    let at = |filtered: &[i64], hidden: &[i64], sync: &[i64]| json!({"filtered": filtered, "hidden": hidden, "readSync": sync});
    assert_eq!(
        trace,
        json!([
            at(&[101, 103, 104], &[], &[]),
            at(&[101, 103, 104], &[102, 103], &[]),
            at(&[101, 103, 104], &[102, 103], &[]),
            at(&[103, 104], &[101, 102, 103], &[]),
            at(&[102, 103, 104], &[101, 103], &[]),
            at(&[102, 104], &[101], &[]),
            at(&[102, 104], &[101], &[]),
            at(&[102, 104], &[101], &[]),
            at(&[102, 104], &[101], &[]),
            at(&[102], &[101, 104], &[]),
            at(&[102, 104], &[101], &[]),
            at(&[102, 104, channel_id], &[101], &[]),
            at(&[102, 104], &[101, channel_id], &[]),
            at(&[102, 104, channel_id], &[101], &[]),
            at(&[102, 104, channel_id], &[101, channel_id], &[]),
            at(&[102, 104], &[101], &[]),
            at(&[102, 104, channel_id], &[101], &[channel_id])
        ])
    );
}

#[test]
fn server_peers_update_story_markers_presence_and_contacts() {
    let [live, quiet, silent, partial] = [31, 32, 33, 34].map(|x| CHANNEL + x);
    let ids = [
        201, 202, 203, 204, 206, 207, 1000, live, quiet, silent, partial,
    ];
    let min = 1 << 20;
    let contact = 1 << 11;
    let chats = [
        channel(31, 0, Some(story(true, Some(3))), false),
        channel(32, 0, Some(story(false, Some(4))), false),
        channel(33, 0, Some(story(false, Some(5))), false),
        channel(34, 0, Some(story(false, Some(6))), false),
    ];
    let users = [
        user(
            201,
            contact,
            Some(online(500)),
            Some(story(true, Some(7))),
            false,
        ),
        user(
            202,
            0,
            Some(recently(false)),
            Some(story(false, Some(3))),
            false,
        ),
        user(203, 0, None, Some(story(false, Some(4))), false),
        user(
            204,
            0,
            Some(last_week()),
            Some(story(false, Some(5))),
            false,
        ),
        user(1000, 0, Some(online(900)), None, false),
        empty_user(205),
    ];
    let later_chats = [
        channel(31, 0, Some(story(false, None)), false),
        channel(32, 0, Some(story(false, None)), true),
        channel(33, 0, None, true),
        channel(34, 1 << 12, None, true),
    ];
    let later_users = [
        user(201, 0, Some(online(500)), Some(story(false, None)), false),
        user(
            202,
            0,
            Some(recently(false)),
            Some(story(false, None)),
            true,
        ),
        user(203, 0, None, None, true),
        user(204, min, Some(last_month()), None, true),
        user(206, min, Some(recently(false)), None, false),
    ];
    let trace = run(
        &ids,
        &["stories", "presence", "contacts"],
        json!([
            ["api", chats, users],
            ["api", later_chats, later_users],
            ["activities", [[201, 600], [202, 50], [null, 9]]],
            ["activities", [[201, 100]]],
            ["api", [], [user(201, 0, Some(online(700)), None, false)]],
            [
                "presences",
                [
                    [201, offline(800), false],
                    [202, recently(true), true],
                    [204, recently(true), false],
                    [206, last_month(), true],
                    [207, recently(false), true],
                    [null, online(1), false]
                ]
            ],
            ["setContacts", [201, 208]],
            [
                "contacts",
                [
                    user(201, 0, None, None, false),
                    user(202, contact, None, None, false),
                    user(208, min, None, None, false),
                    empty_user(209)
                ]
            ],
            ["contacts", [user(202, contact, None, None, false)]],
            ["contacts", []],
            ["contacts", [empty_user(202)]]
        ]),
    );
    let none = Value::Null;
    let marker = |live: bool| json!([1, 1, live]);
    let presence = |status: Value, activity: i32| json!([status, activity]);
    let first_stories = json!([
        marker(true),
        marker(false),
        marker(false),
        marker(false),
        none,
        none,
        none,
        marker(true),
        marker(false),
        marker(false),
        marker(false)
    ]);
    let later_stories = json!([
        marker(true),
        none,
        none,
        marker(false),
        none,
        none,
        none,
        marker(true),
        none,
        none,
        marker(false)
    ]);
    let rows = |first: [Value; 6]| {
        let mut all = first.to_vec();
        all.push(presence(json!(["present", 2147483646u32]), 0));
        all.extend(vec![Value::Null; 4]);
        json!(all)
    };
    let state = |stories: &Value, rows: &Value, contacts: &[i64]| json!({"stories": stories, "presence": rows, "contacts": contacts});
    let recent = |hidden: bool| json!(["recently", hidden]);
    let week = presence(json!(["lastWeek", false]), 0);
    let first = rows([
        presence(json!(["present", 500]), 0),
        presence(recent(false), 0),
        presence(json!(["none"]), 0),
        week.clone(),
        Value::Null,
        Value::Null,
    ]);
    let mut current = [
        presence(json!(["present", 500]), 0),
        presence(recent(false), 0),
        presence(json!(["none"]), 0),
        week,
        presence(recent(false), 0),
        Value::Null,
    ];
    let second = rows(current.clone());
    current[0] = presence(json!(["present", 600]), 600);
    current[1] = presence(recent(false), 50);
    let active = rows(current.clone());
    current[0] = presence(json!(["present", 700]), 600);
    let newer = rows(current.clone());
    current[0] = presence(json!(["present", 800]), 600);
    current[3] = presence(recent(true), 0);
    current[5] = presence(recent(false), 0);
    let clean = rows(current);
    assert_eq!(
        trace,
        json!([
            state(&first_stories, &first, &[]),
            state(&later_stories, &second, &[]),
            state(&later_stories, &active, &[]),
            state(&later_stories, &active, &[]),
            state(&later_stories, &newer, &[]),
            state(&later_stories, &clean, &[]),
            state(&later_stories, &clean, &[201, 208]),
            state(&later_stories, &clean, &[202, 208]),
            state(&later_stories, &clean, &[202, 208]),
            state(&later_stories, &clean, &[202, 208]),
            state(&later_stories, &clean, &[208])
        ])
    );
}
