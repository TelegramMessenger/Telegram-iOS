use serde_json::{json, Value};

const DISCUSSION: &str = "messages.getDiscussionMessage";
const REPLIES: &str = "messages.getReplies";
const CHANNEL_MESSAGES: &str = "channels.getMessages";
const READ: &str = "messages.readDiscussion";
const SAVED: &str = "messages.readSavedHistory";
const EXPORT: &str = "channels.exportMessageLink";
const POST: i64 = (2_i64 << 32) | 41;
const GROUP: i64 = (2_i64 << 32) | 42;
const FORUM: u32 = 1 << 11;
const MONO: u32 = 1 << 13;
type Bytes = Vec<u8>;

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = crate::common::batch("linked-reply_threads", &inputs);
    for ((input, expected), actual) in inputs.iter().zip(expected).zip(actual) {
        assert_eq!(actual, expected, "{}", input["actions"]);
    }
}

fn case(
    flags: u32,
    users: &[i64],
    replies: Value,
    actions: Value,
    trace: Value,
    rpc: Value,
) -> (Value, Value) {
    let channels = json!([
        {"peer":POST,"hash":2041,"broadcast":true,"flags":0,"title":"Thread","date":1,"version":1},
        {"peer":GROUP,"hash":2042,"broadcast":false,"flags":flags,"title":"Thread","date":1,"version":1}
    ]);
    (
        json!({"testing":true,"dc":1,"channels":channels,"users":users,"replies":replies,"actions":actions}),
        json!({"trace":trace,"rpc":rpc}),
    )
}
fn w(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(id: i64) -> Bytes {
    id.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut bytes = vec![s.len() as u8];
    bytes.extend_from_slice(s.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}
fn vector(rows: Vec<Bytes>) -> Bytes {
    [w(&[0x1cb5c415, rows.len() as u32]), rows.concat()].concat()
}
fn channel(id: i64) -> Bytes {
    [w(&[0x27bcbbfc]), long(id), long(id + 2000)].concat()
}
fn discussion(peer: i64, id: u32) -> Bytes {
    [w(&[0x446972fd]), channel(peer), w(&[id])].concat()
}
fn around(thread: u32, anchor: u32) -> Bytes {
    [
        w(&[0x22ddd30c]),
        channel(42),
        w(&[thread, anchor, 0, (-20_i32) as u32, 40, 0x7fffffff, 1, 0, 0]),
    ]
    .concat()
}
fn oldest(thread: u32) -> Bytes {
    [
        w(&[0x22ddd30c]),
        channel(42),
        w(&[thread, 1, 0, (-40_i32) as u32, 40, 0x7ffffffe, 0, 0, 0]),
    ]
    .concat()
}
fn record(id: u32, body: &str, thread: Option<u32>, forwarded: bool) -> Bytes {
    let flags = if forwarded { 0x800004 } else { 0 } | if thread.is_some() { 8 } else { 0 };
    let mut result = [w(&[0xf901a47e, flags, 0, id, 0xa2a5371e]), long(42)].concat();
    if forwarded {
        result.extend([w(&[0x4e4df4bb, 16, 100, 0xa2a5371e]), long(41), w(&[10])].concat());
    }
    if let Some(thread) = thread {
        result.extend(w(&[0xddb5ab75, 18, thread, thread]));
    }
    result.extend(w(&[100 + id]));
    result.extend(text(body));
    if forwarded {
        result.extend(w(&[0x83d60fc2, 12, 8, 1, 94, 61]));
    }
    result
}
fn head(id: u32) -> Bytes {
    record(id, "head", None, false)
}
fn forwarded() -> Bytes {
    record(20, "head", None, true)
}
fn answer(
    records: Vec<Bytes>,
    max: Option<u32>,
    inbox: Option<u32>,
    outbox: Option<u32>,
    unread: u32,
) -> Bytes {
    let flags =
        max.is_some() as u32 | ((inbox.is_some() as u32) << 1) | ((outbox.is_some() as u32) << 2);
    [
        w(&[0xa6341782, flags]),
        vector(records),
        w(max.as_slice()),
        w(inbox.as_slice()),
        w(outbox.as_slice()),
        w(&[unread]),
        vector(vec![]),
        vector(vec![]),
    ]
    .concat()
}
fn page(records: Vec<Bytes>) -> Bytes {
    [
        w(&[0x1d73e7ea]),
        vector(records),
        vector(vec![]),
        vector(vec![]),
        vector(vec![]),
    ]
    .concat()
}
fn op(name: &str, peer: i64, id: u32) -> Value {
    json!({"op":name,"peer":peer,"namespace":0,"id":id})
}
fn open(id: u32) -> Value {
    op("open", GROUP, id)
}
fn msg(id: u32) -> Value {
    json!([GROUP, 0, id])
}
fn row(peer: i64, id: u32, thread: Option<u32>) -> Value {
    json!({"peer":peer,"namespace":0,"id":id,"thread":thread,"date":100+id,"text":"stored"})
}
fn read(id: u32, namespace: u32) -> Value {
    json!({"op":"read","peer":GROUP,"namespace":namespace,"id":id,"date":100+id})
}
fn close(thread: u32, hi: u32) -> Value {
    json!({"op":"close","peer":GROUP,"thread":thread,"lo":1,"hi":hi})
}
fn holes(thread: u32, ids: &[u32]) -> Value {
    json!({"op":"holes","peer":GROUP,"thread":thread,"namespace":0,"indices":ids})
}
fn thread(
    id: u32,
    max: Option<u32>,
    inbox: Option<u32>,
    outbox: Option<u32>,
    unread: u32,
) -> Value {
    json!([
        GROUP,
        id,
        null,
        false,
        false,
        false,
        max.map(msg),
        inbox.map(msg),
        outbox.map(msg),
        unread,
        [],
        "automatic",
        false,
        msg(id)
    ])
}
fn without_comments(mut data: Value) -> Value {
    data[10] = json!([[1, 2147483646]]);
    data
}
fn post_thread(mut data: Value) -> Value {
    data[2] = json!([POST, 0, 10]);
    data[3] = json!(true);
    data
}
fn forum_thread(mut data: Value, mono: bool) -> Value {
    data[4] = json!(true);
    data[5] = json!(mono);
    data
}
fn opened(data: Value) -> Value {
    json!([true, data])
}

#[test]
fn missing_peer_empty_answer_and_private_channel_fail_without_fetching_replies() {
    let missing = (2_i64 << 32) | 99;
    let empty = answer(vec![], None, None, None, 0);
    check([case(
        0,
        &[],
        json!({(DISCUSSION):[empty,"CHANNEL_PRIVATE"],(REPLIES):[]}),
        json!([op("open", missing, 5), open(6), open(7)]),
        json!([[false, null], [false, null], [false, null]]),
        json!({(DISCUSSION):[discussion(42,6),discussion(42,7)],(REPLIES):[]}),
    )]);
}

#[test]
fn last_record_is_the_head_and_the_context_reuses_the_recent_fetch_and_stored_messages() {
    let reply = answer(
        vec![record(34, "extra", None, false), head(25)],
        None,
        Some(12),
        Some(17),
        4,
    );
    let data = without_comments(thread(25, None, Some(12), Some(17), 4));
    let actions = json!([open(33),{"op":"normalized"},op("download",GROUP,25),op("download",GROUP,34),
        {"op":"context"},{"op":"outgoing"},{"op":"unread"},{"op":"state"}]);
    let trace = json!([
        opened(data.clone()),
        data,
        "head",
        "extra",
        msg(17),
        4,
        [GROUP, 25, [[0, []]], msg(12), msg(17)]
    ]);
    check([case(
        0,
        &[],
        json!({(DISCUSSION):[reply],(REPLIES):[],(CHANNEL_MESSAGES):[]}),
        actions,
        trace,
        json!({(DISCUSSION):[discussion(42,33)],(REPLIES):[],(CHANNEL_MESSAGES):[]}),
    )]);
}

#[test]
fn sequential_fill_stores_comments_and_closes_only_through_the_newest_returned_id() {
    let reply = answer(vec![head(20)], Some(52), None, None, 8);
    let comments = page(vec![
        record(36, "later", Some(20), false),
        record(30, "first", Some(20), false),
    ]);
    let mut data = thread(20, Some(52), None, None, 8);
    data[10] = json!([[1, 37]]);
    data[11] = json!([msg(30), 130]);
    let actions = json!([
        open(20),
        op("row", GROUP, 30),
        op("row", GROUP, 36),
        holes(20, &[30, 35, 36, 42])
    ]);
    check([case(
        0,
        &[],
        json!({(DISCUSSION):[reply],(REPLIES):[comments]}),
        actions,
        json!([
            opened(data),
            [20, "first"],
            [20, "later"],
            [false, false, false, true]
        ]),
        json!({(DISCUSSION):[discussion(42,20)],(REPLIES):[oldest(20)]}),
    )]);
}

#[test]
fn private_fill_marks_thread_unavailable_but_retains_server_bounds_and_unread_count() {
    let reply = answer(vec![head(20)], Some(60), Some(38), Some(41), 6);
    let mut data = thread(20, Some(60), Some(38), Some(41), 6);
    data[12] = json!(true);
    check([case(
        0,
        &[],
        json!({(DISCUSSION):[reply],(REPLIES):["CHANNEL_PRIVATE"]}),
        json!([open(20)]),
        json!([opened(data)]),
        json!({(DISCUSSION):[discussion(42,20)],(REPLIES):[around(20,38)]}),
    )]);
}

#[test]
fn linked_comment_overrides_inbox_and_empty_page_closes_the_requested_hole() {
    let reply = answer(vec![head(20)], Some(90), Some(44), None, 7);
    let mut linked = open(20);
    linked["at"] = json!(62);
    let mut data = thread(20, Some(90), Some(44), None, 7);
    data[10] = json!([[1, 2147483647]]);
    check([case(
        0,
        &[],
        json!({(DISCUSSION):[reply],(REPLIES):[page(vec![])]}),
        json!([linked, holes(20, &[62])]),
        json!([opened(data), [false]]),
        json!({(DISCUSSION):[discussion(42,20)],(REPLIES):[around(20,62)]}),
    )]);
}

#[test]
fn cached_forwarded_discussion_uses_the_earliest_stored_comment_without_a_page_request() {
    let mut post = row(POST, 10, None);
    post["replies"] = json!({"count":3,"users":[],"peer":GROUP,"max":39});
    let mut root = row(GROUP, 20, None);
    root["source"] = json!({"peer":POST,"namespace":0,"id":10});
    let reply = answer(vec![forwarded()], Some(39), None, None, 0);
    let mut data = post_thread(thread(20, Some(39), None, None, 0));
    data[11] = json!([msg(30), 130]);
    let actions = json!([{"op":"store","rows":[post,root,row(GROUP,30,Some(20))]},close(20,39),
        op("open",POST,10),op("counters",POST,10),holes(20,&[25,30,39])]);
    check([case(
        0,
        &[],
        json!({(DISCUSSION):[reply],(REPLIES):[]}),
        actions,
        json!([opened(data), [8, [], GROUP, 94, 61], [false, false, false]]),
        json!({(DISCUSSION):[discussion(41,10)],(REPLIES):[]}),
    )]);
}

fn pending(wait: bool) -> Value {
    json!({"op":"pending","wait":wait})
}
fn pushed(thread: u32) -> Value {
    json!({"op":"pushed","peer":GROUP,"thread":thread})
}
fn push(thread: u32, max: u32) -> Bytes {
    [w(&[0xf731a9f4]), channel(42), w(&[thread, max])].concat()
}

#[test]
fn forwarded_discussion_refreshes_source_counters_ignores_local_reads_and_pushes_cloud_maximum() {
    let mut post = row(POST, 10, None);
    post["replies"] = json!({"count":2,"users":[73],"peer":GROUP,"read":3});
    let reply = answer(vec![forwarded()], None, Some(61), None, 2);
    let data = post_thread(without_comments(thread(20, None, Some(61), None, 2)));
    let counters = op("counters", POST, 10);
    let actions = json!([
        {"op":"store","rows":[post,row(GROUP,61,Some(20))]},counters,op("open",POST,10),counters,
        {"op":"context"},{"op":"state"},read(99,1),read(72,0),pending(true),counters,
        {"op":"worker"},pushed(20),pending(false)
    ]);
    let trace = json!([
        [2, [73], GROUP, null, 3],
        opened(data),
        [8, [73], GROUP, 94, 61],
        [GROUP, 20, [[0, []]], msg(61), null],
        [[GROUP, 20, 72]],
        [8, [73], GROUP, 94, 72],
        true,
        []
    ]);
    check([case(
        0,
        &[],
        json!({(DISCUSSION):[reply],(REPLIES):[],(READ):[w(&[0x997275b5])],(SAVED):[]}),
        actions,
        trace,
        json!({(DISCUSSION):[discussion(41,10)],(REPLIES):[],(READ):[push(20,72)],(SAVED):[]}),
    )]);
}

#[test]
fn monoforum_normalizes_as_forum_and_pushes_to_saved_peer_instead_of_discussion() {
    let reply = answer(vec![head(31)], None, None, Some(34), 4);
    let data = forum_thread(without_comments(thread(31, None, None, Some(34), 4)), true);
    let normalized = forum_thread(thread(31, None, None, None, 0), true);
    let actions = json!([open(31),{"op":"normalized"},{"op":"context"},{"op":"unread"},read(70,0),
        pending(true),{"op":"worker"},pushed(31),pending(false)]);
    let trace = json!([opened(data), normalized, 4, [[GROUP, 31, 70]], true, []]);
    let request = [
        w(&[0xba4a3b5b]),
        channel(42),
        w(&[0xdde8a54c]),
        long(31),
        long(1031),
        w(&[70]),
    ]
    .concat();
    check([case(
        MONO,
        &[31],
        json!({(DISCUSSION):[reply],(REPLIES):[],(SAVED):[w(&[0x997275b5])],(READ):[]}),
        actions,
        trace,
        json!({(DISCUSSION):[discussion(42,31)],(REPLIES):[],(SAVED):[request],(READ):[]}),
    )]);
}

#[test]
fn forum_metadata_and_stored_window_skip_open_requests_then_context_refreshes_and_persists_read() {
    let rows = [80, 90, 100].map(|id| row(GROUP, id, Some(25)));
    let topic = json!({"op":"topic","peer":GROUP,"thread":25,"date":100,"owned":false,"author":11,"title":"Topic",
        "icon":3,"color":31,"unread":2,"marked":true,"inbox":80,"max":100,"outbox":83,
        "closed":false,"hidden":false,"feeRemoved":false});
    let list = json!({"op":"threads","peer":GROUP,"mono":false});
    let metadata = json!({"op":"metadata","peer":GROUP,"thread":25});
    let actions = json!([{"op":"store","rows":rows},topic,close(25,100),open(25),{"op":"normalized"},list,
        {"op":"boundary","peer":GROUP,"date":0,"thread":0,"id":1},
        {"op":"top","peer":GROUP,"thread":25,"namespace":0},list,metadata,
        {"op":"requests","method":DISCUSSION},{"op":"requests","method":REPLIES},
        {"op":"context"},{"op":"outgoing","after":83},read(100,0),{"op":"unread","after":2},pending(true),metadata]);
    let data = forum_thread(thread(25, Some(100), Some(80), Some(83), 2), false);
    let normalized = forum_thread(thread(25, None, None, None, 0), false);
    let trace = json!([
        opened(data),
        normalized,
        [true, []],
        [msg(100), 200],
        [false, [[25, "Topic"]]],
        [2, 80, 100],
        [],
        [],
        msg(92),
        0,
        [[GROUP, 25, 100]],
        [0, 100, 100]
    ]);
    let reply = answer(vec![head(25)], None, None, Some(92), 0);
    check([case(
        FORUM,
        &[],
        json!({(DISCUSSION):[reply],(REPLIES):[]}),
        actions,
        trace,
        json!({(DISCUSSION):[discussion(42,25)],(REPLIES):[]}),
    )]);
}

#[test]
fn thread_and_grouped_links_use_distinct_flags_and_skip_unavailable_message_peers() {
    let link = "https://t.me/c/42/25?thread=25";
    let reply = [w(&[0x5dab1af4]), text(link), text("<a>25</a>")].concat();
    let export = |peer: i64, is_thread: bool| json!({"op":"export","target":GROUP,"peer":peer,"namespace":0,"id":25,"isThread":is_thread});
    let requests = [3, 1].map(|flags| {
        [
            w(&[0xe63fadeb, flags, 0xf35aec28]),
            long(42),
            long(2042),
            w(&[25]),
        ]
        .concat()
    });
    check([case(
        0,
        &[],
        json!({(EXPORT):[reply,"CHANNEL_PRIVATE"]}),
        json!([
            export(GROUP, true),
            export(GROUP, false),
            export((2_i64 << 32) | 999, true)
        ]),
        json!([link, null, null]),
        json!({(EXPORT):requests}),
    )]);
}

#[test]
fn queued_reads_keep_the_highest_mark_and_drop_unresolvable_saved_peers_without_transport() {
    let queue = |max: u32| json!({"op":"queue","peer":GROUP,"thread":31,"max":max});
    let actions = json!([queue(20),queue(10),pending(false),queue(80),queue(80),pending(false),
        {"op":"worker"},pushed(31),pending(false)]);
    let trace = json!([[[GROUP, 31, 20]], [[GROUP, 31, 80]], true, []]);
    let empty = json!({(SAVED):[],(READ):[]});
    check([
        case(
            MONO,
            &[],
            empty.clone(),
            actions.clone(),
            trace.clone(),
            empty,
        ),
        case(
            0,
            &[],
            json!({(SAVED):[],(READ):[w(&[0xbc799737])]}),
            actions,
            trace,
            json!({(SAVED):[],(READ):[push(31,80)]}),
        ),
    ]);
}
