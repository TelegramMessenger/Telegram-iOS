fn array(value: &Value) -> &[Value] {
    value
        .as_array()
        .unwrap_or_else(|| panic!("expected array: {value}"))
}

fn number(value: &Value) -> u64 {
    value
        .as_u64()
        .unwrap_or_else(|| panic!("expected number: {value}"))
}

fn flag(value: &Value) -> bool {
    value
        .as_bool()
        .unwrap_or_else(|| panic!("expected Boolean: {value}"))
}

fn has_work(channel: &Value) -> bool {
    !flag(&channel["excluded"])
        && (!channel["running"].is_null()
            || flag(&channel["wantReset"])
            || flag(&channel["wantPoll"])
            || number(&channel["held"]) != 0)
}

fn channel(frame: &Value, id: u64) -> Option<&Value> {
    frame["channels"].as_array()?.iter().find(|c| c["id"] == id)
}

fn channel_state(store: &Value, id: u64) -> &Value {
    array(&store["states"])
        .iter()
        .find(|row| row[0] == id)
        .map_or(&Value::Null, |row| &row[1])
}

fn check_world_transition(before: &Value, accepted: bool, after: &Value, event: &Value) {
    if !accepted {
        assert_eq!(before, after, "rejected {event}");
    }
    let started = flag(&after["started"]);
    assert_eq!(started, flag(&after["channelCore"]));
    if after["stores"]["account"]["state"].is_null() {
        assert!(!started, "{event}");
        for name in [
            "channelEffects",
            "channelRequests",
            "channelInbox",
            "channelTimers",
        ] {
            assert!(
                array(&after[name]).is_empty(),
                "pre-login {name} after {event}"
            );
        }
    }

    let pending = array(&after["pending"]);
    if let Some(head) = pending.first().or_else(|| {
        if started {
            array(&after["beforeStart"])
                .first()
                .or_else(|| array(&after["paced"]).first())
        } else {
            None
        }
    }) {
        assert_ne!(head[0], "other", "non-priority inbox head after {event}");
    }
    assert_eq!(flag(&after["held"]), !after["cap"].is_null());
    for effect in array(&after["kept"]) {
        assert!(
            flag(&after["held"]) || flag(&after["launchHold"]),
            "{event}"
        );
        assert_eq!(effect[0], "read", "{event}");
        assert!(array(&after["channelEffects"]).contains(effect), "{event}");
        let owner = channel(after, number(&effect[2])).expect("kept reset's channel");
        assert_eq!(owner["running"], json!([0, effect[1], true]), "{event}");
    }
    if after["phase"] == CURRENT && before["phase"] != CURRENT {
        assert!(
            flag(&after["committed"]) && flag(&after["known"]) && !flag(&after["hole"]),
            "{event}"
        );
        for id in array(&after["page"]) {
            assert!(
                !channel(after, number(id)).is_some_and(has_work),
                "current with work on {id} after {event}"
            );
        }
        assert!(
            !flag(&after["held"]) && !flag(&after["launchHold"]),
            "{event}"
        );
    }

    if let Some(id) = event["answer"]["channel"].as_u64().filter(|_| accepted) {
        let stores = &before["stores"]["channels"];
        let server = array(&stores["server"])
            .iter()
            .find(|row| row[0] == id)
            .unwrap();
        let mut positions = array(&before["positions"]).to_vec();
        positions.push(json!([id, channel_state(stores, id), true, server[1]]));
        assert_eq!(after["positions"], json!(positions), "{event}");
        assert_eq!(before["stores"], after["stores"], "{event}");
    }
    if let Some(i) = event["observe"]["index"].as_u64().filter(|_| accepted) {
        let mut positions = array(&before["positions"]).to_vec();
        let position = positions.remove(i as usize);
        let id = number(&position[0]);
        let old = channel(before, id).unwrap();
        let new = channel(after, id).unwrap();
        let idle = old["running"].is_null();
        let basis = if idle { &position[1] } else { &old["stored"] };
        let reached = basis[0]
            .as_u64()
            .zip(position[3].as_u64())
            .is_some_and(|(stored, hint)| stored >= hint);
        let view_asks = idle && flag(&old["viewWant"]) && number(&old["watchers"]) > 0;
        let expected_work = has_work(old)
            || flag(&old["excluded"])
            || (flag(&position[2]) && !reached)
            || view_asks;
        assert_eq!(
            has_work(new),
            expected_work,
            "observation of {position} after {old}"
        );
        assert_eq!(new["stored"], *basis, "{event}");
        assert_eq!(after["positions"], json!(positions), "{event}");
        assert_eq!(before["stores"], after["stores"], "{event}");
    }
}

fn check_agreement(
    stored: &BTreeMap<u64, &Value>,
    server: &BTreeMap<u64, &Value>,
    log: &Value,
    pts: u64,
    excused: impl Fn(u64, Option<&Value>, Option<&Value>) -> bool,
) {
    let ids: BTreeSet<_> = stored
        .keys()
        .chain(server.keys())
        .copied()
        .chain(
            array(log)
                .iter()
                .flat_map(|entry| array(&entry[2]).iter().map(number)),
        )
        .collect();
    for id in ids {
        let local = stored.get(&id).copied();
        let remote = server.get(&id).copied();
        let newer = touched_after(log, id, pts);
        let hole = excused(id, local, remote);
        assert!(
            newer || local == remote || hole,
            "id {id} differs at pts {pts}: {local:?}, {remote:?}"
        );
        assert!(
            remote.is_none() || !created_by(log, id, pts) || local.is_some() || hole,
            "id {id} is absent at pts {pts}"
        );
    }
}

fn touched_after(log: &Value, id: u64, pts: u64) -> bool {
    array(log)
        .iter()
        .any(|e| number(&e[0]) > pts && array(&e[2]).contains(&json!(id)))
}

fn created_by(log: &Value, id: u64, pts: u64) -> bool {
    array(log)
        .iter()
        .any(|e| number(&e[0]) <= pts && e[1] == 0 && e[2][0] == id)
}

fn records<'a>(rows: impl IntoIterator<Item = &'a Value>) -> BTreeMap<u64, &'a Value> {
    let mut result = BTreeMap::new();
    for row in rows {
        assert!(
            result.insert(number(&row[0]), row).is_none(),
            "duplicate message: {row}"
        );
    }
    result
}

fn keyed(rows: &Value) -> BTreeMap<u64, &Value> {
    records(array(rows))
        .into_iter()
        .map(|(id, row)| (id, &row[1]))
        .collect()
}

fn coarse_hole(rows: &Value, key: &Value, id: u64) -> bool {
    array(rows)
        .iter()
        .any(|r| &r[0] == key && r[1].as_u64().is_none_or(|hi| id < hi))
}

fn in_ranges(ranges: &Value, id: u64) -> bool {
    array(ranges)
        .iter()
        .any(|range| (number(&range[0])..=number(&range[1])).contains(&id))
}

fn check_history(
    chat: &Value,
    server: &Value,
    cleared: &[Value],
    log: &Value,
    pts: u64,
    spaces: &Value,
) {
    let stored = array(&chat["stored"]);
    let holes = &chat["holes"];
    let anchor = chat["anchor"].as_u64();
    let marks = keyed(&chat["marks"]);
    let server_ids: BTreeSet<_> = array(server).iter().map(|m| number(&m[0])).collect();
    let stored_ids: BTreeSet<_> = stored.iter().map(number).collect();
    let spaces_by_id = keyed(spaces);
    let main = json!([null, 0]);
    for id in &server_ids {
        let stored = stored_ids.contains(id);
        let hole = in_ranges(holes, *id);
        let made = created_by(log, *id, pts);
        let above_all = stored_ids.last().is_none_or(|top| top < id);
        assert!(
            stored || hole || above_all,
            "history agreement, server id {id}"
        );
        assert!(!made || stored || hole, "history omitted known id {id}");
        assert!(
            made || stored || hole || (above_all && anchor.is_none_or(|a| a < *id)),
            "history omitted newer id {id} below its anchor or top"
        );
        assert!(
            !made || anchor.is_none_or(|a| *id <= a) || stored,
            "known id {id} above anchor"
        );
        for space in spaces_by_id.get(id).map_or(&[][..], |s| array(s)) {
            if space == &main || stored {
                continue;
            }
            let space_hole = array(&chat["spaceHoles"])
                .iter()
                .find(|row| &row[0] == space)
                .map_or((1..=2_147_483_646).contains(id), |row| {
                    in_ranges(&row[1], *id)
                });
            let newest = stored_ids.iter().rev().find(|i| {
                spaces_by_id
                    .get(i)
                    .is_some_and(|s| array(s).contains(space))
            });
            let mark = space[0]
                .as_u64()
                .filter(|_| space[1] == 0)
                .and_then(|th| marks.get(&th))
                .map_or(0, |n| number(n));
            let proven_top = mark
                .max(anchor.unwrap_or(0))
                .max(newest.copied().unwrap_or(0));
            assert!(
                space_hole || proven_top < *id,
                "id {id} missing in proven part of {space}"
            );
            assert!(
                anchor.is_some() || !made || space_hole,
                "known id {id} omitted from {space} without anchor"
            );
        }
    }
    for id in stored_ids.iter().copied() {
        let excused = server_ids.contains(&id)
            || array(&chat["unverified"]).contains(&json!(id))
            || cleared.contains(&json!(id))
            || touched_after(log, id, pts);
        assert!(excused || in_ranges(holes, id), "unexcused history id {id}");
        assert!(
            anchor.is_none_or(|a| id <= a) || excused,
            "unexcused id {id} above anchor"
        );
        assert!(created_by(log, id, u64::MAX), "id {id} has no creation");
    }
    if let Some(anchor) = anchor {
        assert!(
            array(log)
                .iter()
                .any(|e| e[1] == 0 && number(&e[2][0]) >= anchor),
            "anchor {anchor} has no creation at or above it"
        );
    }
    for mark in marks.values().map(|v| number(v)) {
        assert!(
            mark == 0 || stored_ids.contains(&mark) || !server_ids.contains(&mark),
            "uncovered mark {mark}"
        );
    }
}

fn check_dates(chat: &Value, peer: &Value, gone: &Value) {
    for date in array(&chat["dates"]) {
        assert_eq!(&date[1], peer, "dates belong to another peer");
        assert!(
            array(&chat["stored"]).contains(&date[0])
                || array(gone).contains(&json!([peer, date[0]])),
            "dated but absent from history: {date}"
        );
    }
}

fn check_stores(stores: &Value) {
    let account = &stores["account"];
    let channels = &stores["channels"];
    let gone = &stores["gone"];
    let spaces = &stores["spaces"];
    let empty_chat = json!({"dates":[],"stored":[],"holes":[[1,2147483646]],"anchor":null,
        "unverified":[],"spaceHoles":[],"marks":[]});

    assert_eq!(account["state"], account["fineState"]);
    let pts = account["state"][0].as_u64().unwrap_or(0);
    let log = &account["log"];
    let account_stored = records(array(&account["messages"]));
    let account_server = records(array(&account["server"]).iter().flat_map(|c| array(&c[1])));
    let account_fine = records(
        array(&account["fine"])
            .iter()
            .flat_map(|c| array(&c[1]["dates"])),
    );
    assert_eq!(account_stored, account_fine);
    check_agreement(
        &account_stored,
        &account_server,
        log,
        pts,
        |id, local, remote| {
            local
                .into_iter()
                .chain(remote)
                .any(|m| coarse_hole(&account["holes"], &m[1], id))
        },
    );
    for c in array(&account["fine"]) {
        check_dates(&c[1], &c[0], gone);
        if account["state"].is_null() {
            assert!(array(&c[1]["stored"]).is_empty());
        }
    }
    for c in array(&account["server"]) {
        let fine = array(&account["fine"])
            .iter()
            .find(|row| row[0] == c[0])
            .map_or(&empty_chat, |r| &r[1]);
        check_history(fine, &c[1], array(&c[2]), log, pts, spaces);
        for reply in array(&account["resetReplies"]).iter().map(number) {
            for id in array(&c[1]).iter().map(|m| number(&m[0])) {
                assert!(
                    created_by(log, id, reply)
                        || !created_by(log, id, pts)
                        || array(&fine["stored"]).contains(&json!(id)),
                    "past reset reply {reply} would lose id {id} at pts {pts}"
                );
            }
        }
    }

    let states = keyed(&channels["states"]);
    let fine_chats = keyed(&channels["fine"]);
    assert_eq!(states, keyed(&channels["fineStates"]));
    let owed = |name: &str| {
        array(&channels[name])
            .iter()
            .map(number)
            .collect::<BTreeSet<_>>()
    };
    assert_eq!(owed("owed"), owed("fineOwed"));
    let kept = array(&channels["kept"]);
    for (id, fine) in &fine_chats {
        check_dates(fine, &json!([2, id]), gone);
        if !states.contains_key(id) {
            assert!(array(&fine["stored"]).is_empty());
        }
    }
    for c in array(&channels["server"]) {
        let id = number(&c[0]);
        let stored = records(
            array(&channels["messages"])
                .iter()
                .filter(|r| r[0] == id)
                .map(|r| &r[1]),
        );
        let fine = fine_chats.get(&id).copied().unwrap_or(&empty_chat);
        let dates = records(array(&fine["dates"]));
        for post in kept.iter().filter(|post| post[0] == id) {
            let post_id = number(&post[1]);
            assert!(
                dates.contains_key(&post_id) && !stored.contains_key(&post_id),
                "kept post {post}"
            );
        }
        assert_eq!(
            stored,
            dates
                .into_iter()
                .filter(|(post, _)| !kept.contains(&json!([id, post])))
                .collect()
        );
        if let Some(state) = states.get(&id) {
            let pts = number(&state[0]);
            check_history(fine, &c[3], &[], &c[2], pts, spaces);
            if !array(&channels["left"]).contains(&c[0]) {
                check_agreement(&stored, &records(array(&c[3])), &c[2], pts, |post, _, _| {
                    coarse_hole(&channels["holes"], &c[0], post)
                });
            }
        } else if !array(&channels["left"]).contains(&c[0]) {
            assert!(stored.is_empty(), "channel {id} has messages without state");
        }
    }
}
