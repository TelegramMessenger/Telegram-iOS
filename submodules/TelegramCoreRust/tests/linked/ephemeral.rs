use serde_json::{json, Value};

const GROUP: i64 = (1 << 32) | 63;
const CHANNEL: i64 = (2 << 32) | 64;
const FETCH: &str = "ephemeral.getWelcomeMessages";
const CLEAR: &str = "ephemeral.deleteAllWelcomeMessages";
const SEND: &str = "ephemeral.sendMessage";
const DELETE: &str = "ephemeral.deleteMessage";
const CHAT: [u32; 3] = [0x35a95cb9, 63, 0];
const BOT: [u32; 5] = [0xf21158c6, 42, 0, 1042, 0];
const VECTOR: u32 = 0x1cb5c415;
type Bytes = Vec<u8>;
type Id = [i64; 3];

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}
fn text(s: &str) -> Bytes {
    let mut data = vec![u8::try_from(s.len()).unwrap()];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn vector(rows: &[Bytes]) -> Bytes {
    [words(&[VECTOR, rows.len() as u32]), rows.concat()].concat()
}
fn entities() -> Bytes {
    vector(&[words(&[0xbd610bc9, 0, 2])])
}
fn record(id: u32, body: &str, welcome: bool, receiver: u32, channel: bool) -> Bytes {
    [
        words(&[
            0xfb9b5858,
            if welcome { 0x12a6 } else { 0x207 },
            id,
            0x59511722,
            1000,
            0,
        ]),
        if channel {
            words(&[0xa2a5371e, 64, 0])
        } else {
            words(&[0x36c6019a, 63, 0])
        },
        words(&[receiver, 0, 17, 200]),
        text(body),
        entities(),
    ]
    .concat()
}
fn page(rows: &[Bytes]) -> Bytes {
    [words(&[0x104fc872, 101, 0]), vector(rows)].concat()
}
fn short(row: Bytes) -> Bytes {
    [words(&[0x78d4dec1, 0x20bcbba1]), row, words(&[201])].concat()
}
fn send_prefix(flags: u32, bot: &[u32]) -> Bytes {
    [
        words(&[0xf3d2c453, flags]),
        words(&CHAT),
        words(bot),
        text("Draft"),
    ]
    .concat()
}
fn draft(id: Id) -> Value {
    json!({"id":id,"author":1000,"date":100,"text":"Draft","flags":0,"bold":[],"invert":false,"screenshot":false})
}
fn outgoing(id: Id, random: i64, bot: i64, state: i32, welcome: bool, flags: u32) -> Value {
    let mut row = draft(id);
    row["marker"] = json!({"random":random,"bot":bot,"state":state,"welcome":welcome});
    row["flags"] = json!(flags);
    row
}
fn insert(rows: Vec<Value>) -> Value {
    json!({"op":"insert","rows":rows})
}
fn read(id: Id, field: &str) -> Value {
    json!({"op":"read","id":id,"field":field})
}
fn peer(op: &str, id: i64) -> Value {
    json!({"op":op,"peer":id})
}
fn call(op: &str, id: Id) -> Value {
    json!({"op":op,"id":id})
}
fn group(flags: i32) -> Vec<Value> {
    vec![
        json!({"op":"group","peer":GROUP,"flags":flags,"title":"Welcome","count":2,"date":0,"version":1}),
        json!({"op":"setPending","ids":[]}),
    ]
}
fn scenario(actions: Vec<Value>, replies: Value) -> Value {
    json!({"users":[41,42,1000],"actions":actions,"replies":replies})
}
fn run(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let actual = crate::common::batch("linked-ephemeral", &inputs);
    assert_eq!(actual.len(), inputs.len());
    actual
}
fn observe(actions: Vec<Value>, replies: Value, rpc: Value) -> Value {
    let actual = run(vec![scenario(actions, replies)]).pop().unwrap();
    assert_eq!(actual["rpc"], rpc);
    actual["trace"].clone()
}
fn welcome(body: &str, author: i64) -> Value {
    json!([
        body,
        author,
        201,
        17,
        true,
        true,
        0,
        null,
        42,
        true,
        true,
        null,
        [[0, 2, "Bold"]]
    ])
}

#[test]
fn refresh_preserves_identity_and_ignores_not_modified_and_denied_pages() {
    let kept = [GROUP, 9, 10];
    let stale = [GROUP, 9, 11];
    let new = [GROUP, 9, 12];
    let local = [GROUP, 10, -1];
    let other = [GROUP, 7, 10];
    let mut actions = group(2);
    actions.extend([
        insert(vec![draft(kept), draft(stale), draft(local), draft(other)]),
        read(kept, "stable"),
    ]);
    for _ in 0..3 {
        actions.extend([
            peer("refresh", GROUP),
            read(kept, "stable"),
            read(kept, "server"),
            read(stale, "text"),
            read(new, "server"),
            peer("flags", GROUP),
        ]);
    }
    actions.extend([
        peer("refresh", GROUP),
        read(kept, "text"),
        read(new, "text"),
        read(local, "text"),
        read(other, "text"),
        peer("flags", GROUP),
    ]);
    let initial = page(&[
        record(10, "Updated", true, 42, false),
        record(12, "New", true, 42, false),
    ]);
    let request = [words(&[0xdb9ac18d]), words(&CHAT), words(&[0, 0])].concat();
    let trace = observe(
        actions,
        json!({(FETCH):[initial,words(&[0x59ffdb31]),"DENIED",page(&[])]}),
        json!({(FETCH):vec![request;4]}),
    );
    let stable = trace[0].as_u64().unwrap();
    let mut expected = vec![json!(stable)];
    for _ in 0..3 {
        expected.extend([
            json!(true),
            json!(stable),
            welcome("Updated", GROUP),
            Value::Null,
            welcome("New", GROUP),
            json!(6),
        ]);
    }
    expected.extend([
        json!(true),
        Value::Null,
        Value::Null,
        json!("Draft"),
        json!("Draft"),
        json!(2),
    ]);
    assert_eq!(trace, json!(expected));
}

#[test]
fn clear_requires_true_and_only_deletes_welcome_rows_of_the_requested_peer() {
    let ids = [
        [GROUP, 10, -9],
        [GROUP, 9, 17],
        [GROUP, 7, 17],
        [GROUP, 0, 17],
        [41, 9, 17],
    ];
    let mut actions = group(6);
    actions.extend([
        insert(ids.map(draft).to_vec()),
        peer("refresh", 99),
        peer("clear", 99),
    ]);
    for _ in 0..3 {
        actions.extend([peer("clear", GROUP), peer("flags", GROUP)]);
        actions.extend(ids.map(|id| read(id, "text")));
    }
    let request = [words(&[0x734f9721]), words(&CHAT)].concat();
    let trace = observe(
        actions,
        json!({(FETCH):[],(CLEAR):[words(&[0xbc799737]),"DENIED",words(&[0x997275b5])]}),
        json!({(FETCH):[],(CLEAR):vec![request;3]}),
    );
    assert_eq!(
        trace,
        json!([
            true, true, true, 6, "Draft", "Draft", "Draft", "Draft", "Draft", true, 6, "Draft",
            "Draft", "Draft", "Draft", "Draft", true, 2, null, null, "Draft", "Draft", "Draft"
        ])
    );
}

#[test]
fn channel_fetch_and_clear_preserve_translation_settings() {
    let id = [CHANNEL, 9, 11];
    let actions = vec![
        json!({"op":"channel","peer":CHANNEL,"hash":2064,"date":1,"version":1,"flags":256,"title":"Channel"}),
        peer("refresh", CHANNEL),
        peer("flags", CHANNEL),
        read(id, "server"),
        peer("clear", CHANNEL),
        peer("flags", CHANNEL),
        read(id, "text"),
    ];
    let trace = observe(
        actions,
        json!({(FETCH):[page(&[record(11,"Welcome",true,42,true)])],(CLEAR):[words(&[0x997275b5])]}),
        json!({(FETCH):[words(&[0xdb9ac18d,0x27bcbbfc,64,0,2064,0,0,0])],(CLEAR):[words(&[0x734f9721,0x27bcbbfc,64,0,2064,0])]}),
    );
    assert_eq!(
        trace,
        json!([true, 33024, welcome("Welcome", CHANNEL), true, 256, null])
    );
}

#[test]
fn sweep_only_fails_sending_local_rows_in_indexed_chats_and_resets_pending_peers() {
    let local = [GROUP, 7, -9];
    let template = [GROUP, 10, -10];
    let other = [41, 7, -11];
    let sent = [GROUP, 9, 13];
    let failed = [GROUP, 7, -14];
    let mut row = outgoing(local, 9, 42, 0, false, 32);
    row["thread"] = json!(22);
    let mut actions = group(2);
    let pending = json!({"op":"pending"});
    let sweep = json!({"op":"sweep"});
    actions.extend([
        insert(vec![
            row,
            outgoing(template, 10, 42, 0, true, 32),
            outgoing(other, 11, 42, 0, false, 32),
            outgoing(sent, 13, 42, 0, true, 0),
            outgoing(failed, 14, 42, 1, false, 0),
        ]),
        read(failed, "version"),
        peer("mark", GROUP),
        peer("mark", GROUP),
        pending.clone(),
        sweep.clone(),
        pending.clone(),
        read(local, "draft"),
        read(template, "draft"),
        read(other, "draft"),
        read(sent, "draft"),
        read(failed, "version"),
        sweep.clone(),
        read(other, "draft"),
        json!({"op":"setPending","ids":null}),
        peer("mark", 41),
        pending.clone(),
        sweep,
        pending,
    ]);
    let trace = observe(actions, json!({(SEND):[]}), json!({(SEND):[]}));
    let version = trace[0].as_u64().unwrap();
    let untouched = json!(["Draft", null, false, 32, 42, 11, 0, false]);
    assert_eq!(
        trace,
        json!([
            version,
            [GROUP],
            true,
            [],
            ["Draft", 22, false, 0, 42, 9, 1, false],
            ["Draft", null, false, 0, 42, 10, 1, true],
            untouched,
            ["Draft", null, false, 0, 42, 13, 0, true],
            version,
            true,
            untouched,
            null,
            true,
            []
        ])
    );
}

#[test]
fn invalid_retries_leave_versions_unchanged_and_unsupported_media_fails_before_rpc() {
    let mut actions = group(2);
    let ids = [
        [GROUP, 7, -1],
        [GROUP, 7, -2],
        [GROUP, 7, -3],
        [GROUP, 9, 4],
        [99, 7, -5],
    ];
    let unsupported = [GROUP, 7, -6];
    let mut screenshot = outgoing(unsupported, 6, 42, 0, false, 0);
    screenshot["screenshot"] = json!(true);
    actions.push(insert(vec![
        draft(ids[0]),
        outgoing(ids[1], 0, 42, 1, false, 0),
        outgoing(ids[2], 3, 99, 1, false, 0),
        outgoing(ids[3], 4, 42, 1, false, 0),
        outgoing(ids[4], 5, 42, 1, false, 0),
        screenshot,
    ]));
    for id in ids {
        actions.extend([read(id, "version"), call("retry", id), read(id, "version")]);
    }
    actions.extend([
        call("send", [GROUP, 7, -8]),
        json!({"op":"pending"}),
        call("send", unsupported),
        read(unsupported, "draft"),
    ]);
    let trace = observe(actions, json!({(SEND):[]}), json!({(SEND):[]}));
    let rows = trace.as_array().unwrap();
    for triple in rows[..15].as_chunks::<3>().0 {
        let version = triple[0].as_u64().unwrap();
        assert_eq!(json!(triple), json!([version, null, version]));
    }
    assert_eq!(
        json!(&rows[15..]),
        json!([
            null,
            [],
            unsupported,
            ["Draft", null, false, 0, 42, 6, 1, false]
        ])
    );
}

#[test]
fn denied_cross_peer_quote_preserves_task_entities_and_full_width_random_id() {
    let id = [GROUP, 7, -7];
    let random = 9_007_199_254_740_993_i64;
    let mut row = outgoing(id, random, 42, 1, false, 2);
    row["bold"] = json!([[0, 2]]);
    row["invert"] = json!(true);
    row["thread"] = json!(23);
    row["reply"] = json!({"id":[41,0,65],"isQuote":true,"text":"Hi","offset":9,"task":15});
    let mut actions = group(2);
    actions.extend([
        insert(vec![row]),
        call("retry", id),
        json!({"op":"pending"}),
        read(id, "draft"),
        read(id, "reply"),
    ]);
    let request = [
        send_prefix(0x162, &BOT),
        entities(),
        random.to_le_bytes().to_vec(),
        words(&[0x75c1ad70, 0x5f, 65, 23, 0xdde8a54c, 41, 0, 1041, 0]),
        text("Hi"),
        entities(),
        words(&[9, 15]),
    ]
    .concat();
    let trace = observe(
        actions,
        json!({(SEND):["DENIED"]}),
        json!({(SEND):[request]}),
    );
    assert_eq!(
        trace,
        json!([
            id,
            [GROUP],
            ["Draft", 23, true, 0, 42, random, 1, false],
            [[41, 0, 65], true, 15, "Hi", 9, [[0, 2, "Bold"]]]
        ])
    );
}

#[test]
fn wrong_receiver_and_empty_updates_restore_failed_drafts_with_original_poll_subjects() {
    let bad = short(record(97, "Other", false, 41, false));
    let empty = words(&[0x74ae4240, VECTOR, 0, VECTOR, 0, VECTOR, 0, 100, 0]);
    let mut actions = group(2);
    let mut expected = Vec::new();
    let mut requests = Vec::new();
    let subjects = [
        ([GROUP, 7, 77], 288, words(&[0x4119b95e, 77])),
        ([GROUP, 7, 0], 256, vec![]),
        ([GROUP, 1, 79], 256, vec![]),
        ([99, 0, 80], 256, vec![]),
        (
            [GROUP, 0, 81],
            288,
            words(&[0x75c1ad70, 128, 81, 0x00020102]),
        ),
    ];
    for (i, (subject, flags, suffix)) in subjects.into_iter().enumerate() {
        let id = [GROUP, 7, -10 - i as i64];
        let random = 100 + i as i64;
        let mut row = outgoing(id, random, 42, 1, false, 0);
        row["reply"] = json!({"id":subject,"isQuote":false,"poll":[1,2]});
        actions.extend([
            insert(vec![row]),
            call("retry", id),
            read(id, "draft"),
            read(id, "reply"),
        ]);
        expected.extend([
            json!(id),
            json!(["Draft", null, false, 0, 42, random, 1, false]),
            json!([subject, false, [1, 2], null, null, null]),
        ]);
        requests.push(
            [
                send_prefix(flags, &BOT),
                random.to_le_bytes().to_vec(),
                suffix,
            ]
            .concat(),
        );
    }
    actions.push(json!({"op":"pending"}));
    expected.push(json!([GROUP]));
    let trace = observe(
        actions,
        json!({(SEND):[bad,empty,empty,empty,empty]}),
        json!({(SEND):requests}),
    );
    assert_eq!(trace, json!(expected));
}

#[test]
fn sending_contact_replaces_local_draft_with_outgoing_server_message() {
    let local = [GROUP, 7, -4];
    let server = [GROUP, 7, 74];
    let mut row = outgoing(local, 74, 42, 0, false, 32);
    row["contact"] = json!(["Ada", "Lee", "123"]);
    let mut actions = group(2);
    actions.extend([
        insert(vec![row]),
        call("send", local),
        read(local, "text"),
        read(server, "server"),
    ]);
    let request = [
        send_prefix(260, &BOT),
        words(&[0xf8ab7dfb]),
        text("123"),
        text("Ada"),
        text("Lee"),
        text(""),
        words(&[74, 0]),
    ]
    .concat();
    let trace = observe(
        actions,
        json!({(SEND):[short(record(74,"Server",false,42,false))]}),
        json!({(SEND):[request]}),
    );
    assert_eq!(
        trace,
        json!([
            server,
            null,
            [
                "Server",
                1000,
                200,
                17,
                false,
                false,
                0,
                null,
                42,
                false,
                false,
                null,
                [[0, 2, "Bold"]]
            ]
        ])
    );
}

#[test]
fn welcome_retry_accepts_short_full_and_combined_updates_and_reconciles_existing_server_rows() {
    let update = |id, body| [words(&[0x20bcbba1]), record(id, body, true, 42, false)].concat();
    let full = [
        words(&[0x74ae4240]),
        vector(&[update(52, "Full")]),
        words(&[VECTOR, 0, VECTOR, 0, 201, 0]),
    ]
    .concat();
    let combined = [
        words(&[0x725b04c3]),
        vector(&[update(53, "Combined")]),
        words(&[VECTOR, 0, VECTOR, 0, 202, 0, 0]),
    ]
    .concat();
    let mut actions = group(2);
    actions.push(insert(vec![draft([GROUP, 9, 52])]));
    let mut expected = Vec::new();
    let mut requests = Vec::new();
    for (n, body) in [(51, "Short"), (52, "Full"), (53, "Combined")] {
        let local = [GROUP, 10, -n];
        let server = [GROUP, 9, n];
        let random = 100 + n;
        actions.extend([
            insert(vec![outgoing(local, random, 99, 1, true, 0)]),
            call("retry", local),
            read(local, "text"),
            read(server, "server"),
            peer("flags", GROUP),
        ]);
        requests.push(
            [
                send_prefix(384, &[0xb98886cf]),
                random.to_le_bytes().to_vec(),
            ]
            .concat(),
        );
        expected.extend([json!(server), Value::Null, welcome(body, GROUP), json!(6)]);
    }
    let trace = observe(
        actions,
        json!({(SEND):[short(record(51,"Short",true,42,false)),full,combined]}),
        json!({(SEND):requests}),
    );
    assert_eq!(trace, json!(expected));
}

#[test]
fn reverting_is_locally_idempotent_for_denied_self_and_missing_receivers() {
    let prefix = [words(&[0x92f6e797, 1]), words(&CHAT)].concat();
    let cases = [
        (
            42,
            json!(["DENIED"]),
            vec![[prefix.clone(), words(&BOT), words(&[20])].concat()],
        ),
        (
            1000,
            json!([words(&[0x997275b5])]),
            vec![[prefix, words(&[0xf7c1b13f, 21])].concat()],
        ),
        (99, json!([]), vec![]),
    ];
    let mut inputs = Vec::new();
    let mut expectations = Vec::new();
    for (i, (receiver, replies, requests)) in cases.into_iter().enumerate() {
        let original = [GROUP, 0, 10 + i as i64];
        let replacement = [GROUP, 8, 20 + i as i64];
        let mut row = draft(original);
        row["thread"] = json!(44);
        row["invert"] = json!(true);
        row["replacement"] = json!({"id":replacement,"receiver":receiver,"state":0});
        let mut actions = group(2);
        actions.extend([
            insert(vec![row, draft(replacement)]),
            call("revert", original),
            read(replacement, "text"),
            read(original, "replacement"),
            read(original, "version"),
            call("revert", original),
            read(original, "version"),
        ]);
        inputs.push(scenario(actions, json!({(DELETE):replies})));
        expectations.push((receiver, replacement, requests));
    }
    for (actual, (receiver, replacement, requests)) in run(inputs).into_iter().zip(expectations) {
        let version = actual["trace"][3].as_u64().unwrap();
        assert_eq!(
            actual,
            json!({"rpc":{(DELETE):requests},"trace":[true,null,["Draft",44,true,1,replacement,receiver,[]],version,true,version]})
        );
    }
}
