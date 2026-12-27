use serde_json::{json, Value};

type Bytes = Vec<u8>;
const SEARCH: &str = "messages.search";
const GLOBAL: &str = "messages.searchGlobal";
const POSTS: &str = "channels.searchPosts";
const HISTORY: &str = "messages.getHistory";
const FULL: u32 = 0x1d73e7ea;
const SLICE: u32 = 0x5f206716;
const CHANNEL: u32 = 0xc776ba4e;
const MAX: u32 = 0x7ffffffe;
const EMPTY: u32 = 0x57e2f66c;
const VECTOR: u32 = 0x1cb5c415;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn text(s: &str) -> Bytes {
    assert!(s.len() < 254);
    let mut b = vec![s.len() as u8];
    b.extend_from_slice(s.as_bytes());
    b.resize((b.len() + 3) & !3, 0);
    b
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}
fn user(id: u32) -> Bytes {
    words(&[0xdde8a54c, id, 0, id + 1000, 0])
}
fn ada() -> Bytes {
    [words(&[0xb1b8cc83, 3, 0, 41, 0, 1041, 0]), text("Ada")].concat()
}
fn hit(id: u32, date: u32, s: &str) -> Bytes {
    [
        words(&[0xf901a47e, 0, 0, id, 0x59511722, 41, 0, date]),
        text(s),
    ]
    .concat()
}
fn page(header: &[u32], rows: &[Bytes]) -> Bytes {
    [
        words(header),
        vector(rows),
        vector(&[]),
        vector(&[]),
        vector(&[ada()]),
    ]
    .concat()
}
fn unchanged() -> Bytes {
    words(&[0x74535f21, 87])
}
fn seed(ids: &[u32]) -> Value {
    json!({"op":"users","ids":ids})
}
fn channel() -> Value {
    json!({"op":"channel","peer":[2,63],"hash":2063,"title":"Chat"})
}
fn row(id: u32, date: u32, s: &str) -> Value {
    json!([[0, 41, 0, id], date, s])
}
fn next(mut action: Value, index: usize) -> Value {
    action["page"] = json!(index);
    action
}
fn compare(a: usize, b: usize) -> Value {
    json!({"op":"compare","left":a,"right":b})
}
fn check(cases: Vec<(Value, Value, Value, Value)>) {
    super::require_linked_backend();
    let mut inputs = vec![];
    let mut expected = vec![];
    for (actions, replies, trace, requests) in cases {
        let methods: Vec<_> = requests.as_object().unwrap().keys().collect();
        inputs.push(json!({"actions":actions,"replies":replies,"methods":methods,"routes":{}}));
        expected.push(json!({"trace":trace,"requests":requests}));
    }
    assert_eq!(
        crate::common::batch("linked-message_search", &inputs),
        expected
    );
}

#[test]
fn count_uses_a_single_unfiltered_row_clamps_thread_and_skips_unresolved_peers() {
    let count = json!({"op":"count","scope":"peer","peer":[0,41],"query":"cat","from":[0,42],"tag":"file","thread":i64::MAX,"min":2,"max":4});
    let req = [
        words(&[0x29ee847a, 3]),
        user(41),
        text("cat"),
        user(42),
        words(&[0x7fffffff, EMPTY, 0, 0, 0, 0, 1, 0, 0, 0, 0]),
    ]
    .concat();
    check(vec![(
        json!([seed(&[41,42]),count,count,count,count,count,
        {"op":"count","scope":"sent","query":"cat"},
        {"op":"count","scope":"peer","peer":[0,41],"from":[0,999],"query":"cat"},
        {"op":"count","scope":"peer","peer":[0,999],"query":"cat"}]),
        json!({(SEARCH):[page(&[FULL],&[hit(7,200,"one"),hit(8,203,"two")]),page(&[SLICE,0,54],&[]),page(&[CHANNEL,0,17,62],&[]),unchanged(),"QUERY_INVALID"]}),
        json!([2, 54, 62, 87, null, null, null, null]),
        json!({(SEARCH):vec![req;5]}),
    )]);
}

#[test]
fn peer_retry_reuses_cursor_and_overlap_keeps_the_first_version_until_completion() {
    let a = json!({"op":"search","scope":"peer","peer":[0,41],"query":"cat","limit":3,"from":[0,42],"tag":"file","thread":25,"min":10,"max":900,"reactions":["👍"]});
    let first = page(
        &[SLICE, 1, 11, 22],
        &[hit(6, 200, "old"), hit(9, 500, "new")],
    );
    let second = page(
        &[CHANNEL, 0, 4, 9],
        &[hit(6, 201, "duplicate"), hit(4, 120, "last")],
    );
    let initial = json!([[row(9, 500, "new"), row(6, 200, "old")], 11, false]);
    let rows = json!([row(9, 500, "new"), row(6, 200, "old"), row(4, 120, "last")]);
    let requests = [0, 6, 6, 4].map(|offset| {
        [
            words(&[0x29ee847a, 11]),
            user(41),
            text("cat"),
            user(42),
            words(&[VECTOR, 1, 0x1b2286b8]),
            text("👍"),
            words(&[25, 0x9eddf188, 10, 900, offset, 0, 3, MAX, 0, 0, 0]),
        ]
        .concat()
    });
    check(vec![(
        json!([
            seed(&[41, 42]),
            a,
            next(a.clone(), 0),
            compare(0, 1),
            next(a.clone(), 1),
            compare(1, 2),
            next(a.clone(), 2),
            compare(2, 3),
            next(a.clone(), 3),
            compare(3, 4)
        ]),
        json!({(SEARCH):[first,"OTHER",second,unchanged()]}),
        json!([
            initial,
            initial,
            [true, true],
            [rows, 9, false],
            [false, false],
            [rows, 3, true],
            [true, false],
            [rows, 3, true],
            [true, true]
        ]),
        json!({(SEARCH):requests}),
    )]);
}

#[test]
fn local_searches_skip_transport_saved_threads_use_saved_peer_and_sent_media_stops() {
    let peer = |p: [u32; 2]| json!({"op":"search","scope":"peer","peer":p,"query":"cat","limit":3});
    let mut saved = peer([0, 1000]);
    saved["thread"] = json!(41);
    let mut local = saved.clone();
    local["reactions"] = json!(["👍"]);
    let sent = "messages.searchSentMedia";
    let video = json!({"op":"search","scope":"sent","query":"cat","limit":3,"tag":"video"});
    let empty = json!([[], 0, true]);
    let clip = json!([[row(5, 30, "clip")], 1, true]);
    let req = [
        words(&[0x29ee847a, 4]),
        user(1000),
        text("cat"),
        user(41),
        words(&[EMPTY, 0, MAX, 0, 0, 3, MAX, 0, 0, 0]),
    ]
    .concat();
    let sent_reqs = [0x9fc00e65, EMPTY]
        .map(|filter| [words(&[0x107e31a0]), text("cat"), words(&[filter, 3])].concat());
    check(vec![(
        json!([seed(&[41,1000]),peer([3,57]),peer([0,404]),local,saved,video,next(video.clone(),4),compare(4,5),{"op":"search","scope":"sent","query":"cat","limit":3}]),
        json!({(SEARCH):[page(&[FULL],&[hit(11,40,"saved")])],(sent):[page(&[FULL],&[hit(5,30,"clip")]),"OTHER"]}),
        json!([
            empty,
            empty,
            empty,
            [[row(11, 40, "saved")], 1, true],
            clip,
            clip,
            [true, true],
            empty
        ]),
        json!({(SEARCH):[req],(sent):sent_reqs}),
    )]);
}

#[test]
fn global_scopes_page_with_server_rate_and_community_overrides_folder_and_scope() {
    let mut cases = vec![];
    let fields = [text("cat"), words(&[0x9609a51c, 11, 900])].concat();
    let location = |scope: &str| json!({"op":"search","scope":scope,"query":"cat","limit":3,"group":7,"folder":19,"tag":"photo","min":11,"max":900});
    let start = words(&[0, 0x7f3b18ea, 0, 3]);
    for (scope, flags) in [
        ("everywhere", 1),
        ("channels", 3),
        ("groups", 5),
        ("private", 9),
        ("bots", 9),
    ] {
        let head = [words(&[0x6126a43c, flags, 7]), fields.clone()].concat();
        let first = [head.clone(), start.clone()].concat();
        let second = [head, words(&[44]), user(41), words(&[16, 3])].concat();
        let rows = json!([row(16, 400, "first")]);
        cases.push((
            json!([seed(&[41]), location(scope), next(location(scope), 0)]),
            json!({(GLOBAL):[page(&[SLICE,1,8,44],&[hit(16,400,"first")]),page(&[FULL],&[])]}),
            json!([[rows, 8, false], [rows, 1, true]]),
            json!({(GLOBAL):[first,second]}),
        ));
    }
    let mut community = location("channels");
    community["community"] = json!([2, 63]);
    let request = [
        words(&[0x6126a43c, 16, 0xf35aec28, 63, 0, 2063, 0]),
        fields,
        start,
    ]
    .concat();
    cases.push((
        json!([channel(), community]),
        json!({(GLOBAL):["OTHER"]}),
        json!([[[], 0, true]]),
        json!({(GLOBAL):[request]}),
    ));
    check(cases);
}

#[test]
fn paid_and_hashtag_searches_share_rate_pagination_and_refresh_preserves_budget_on_failure() {
    let refresh = "channels.checkSearchPostsFlood";
    let paid = json!({"op":"search","scope":"posts","stars":7,"query":"cat","limit":3});
    let tag = json!({"op":"hashtag","query":"cat","limit":3});
    let budget = json!({"op":"budget"});
    let update = json!({"op":"refresh"});
    let slice = page(
        &[SLICE, 9, 9, 31, 0x3e0b5b6a, 2, 11, 4, 9000, 7, 0],
        &[hit(15, 800, "post")],
    );
    let request = |flags: u32, offset: Bytes, tail: Bytes| {
        [words(&[0xf2c4f24d, flags]), text("cat"), offset, tail].concat()
    };
    let zero = words(&[0, 0x7f3b18ea, 0, 3]);
    let cursor = [words(&[31]), user(41), words(&[15, 3])].concat();
    let requests = [
        request(6, zero.clone(), words(&[7, 0])),
        request(6, cursor.clone(), words(&[7, 0])),
        request(1, zero.clone(), vec![]),
        request(1, cursor, vec![]),
        request(1, zero, vec![]),
    ];
    let initial = json!([[row(15, 800, "post")], 9, false]);
    let refreshed = json!([20, 19, 2, 0, null]);
    check(vec![(
        json!([
            seed(&[41]),
            paid,
            budget,
            next(paid.clone(), 0),
            compare(0, 1),
            tag,
            next(tag.clone(), 2),
            tag,
            update,
            budget,
            update,
            budget
        ]),
        json!({(POSTS):[slice,"DENIED",slice,page(&[FULL],&[]),"DENIED"],(refresh):[words(&[0x3e0b5b6a,1,20,19,2,0]),"OTHER"]}),
        json!([
            initial,
            [11, 4, 7, 0, 9000],
            initial,
            [true, true],
            initial,
            [[row(15, 800, "post")], 1, true],
            [[], 0, true],
            true,
            refreshed,
            true,
            refreshed
        ]),
        json!({(POSTS):requests,(refresh):vec![words(&[0x22567115,0]);2]}),
    )]);
}

fn lookup(peer: [u32; 2], thread: Option<i64>, date: u32) -> Value {
    json!({"op":"lookup","peer":peer,"thread":thread,"date":date})
}
fn offsets(date: u32) -> Bytes {
    words(&[0, date, u32::MAX, 1, 0, 0, 0, 0])
}

#[test]
fn timestamp_uses_history_saved_history_or_replies_and_returns_the_first_renderable_record() {
    let saved = "messages.getSavedHistory";
    let replies = "messages.getReplies";
    let records = [hit(11, 601, "nearest"), hit(15, 610, "later")];
    let responses = json!([
        page(&[FULL], &records),
        page(&[CHANNEL, 0, 9, 2], &records),
        page(&[SLICE, 0, 2], &records),
        unchanged(),
        "OTHER"
    ]);
    let mut actions = vec![
        seed(&[41, 1000]),
        channel(),
        lookup([0, 41], Some(1), 600),
        lookup([0, 1000], Some(999), 600),
        lookup([0, 999], None, 600),
    ];
    let mut trace = vec![Value::Null; 3];
    for action in [
        lookup([0, 41], None, 600),
        lookup([0, 1000], Some(41), 600),
        lookup([2, 63], Some(i64::MAX), 600),
    ] {
        actions.extend(vec![action; 5]);
        trace.extend(vec![json!([0, 41, 0, 11]); 3]);
        trace.extend(vec![Value::Null; 2]);
    }
    let ordinary = [words(&[0x4423e6c5]), user(41), offsets(600)].concat();
    let sub = [words(&[0x998ab009, 0]), user(41), offsets(600)].concat();
    let thread = [
        words(&[0x22ddd30c, 0x27bcbbfc, 63, 0, 2063, 0, 0x7fffffff]),
        offsets(600),
    ]
    .concat();
    check(vec![(
        json!(actions),
        json!({(HISTORY):responses,(saved):responses,(replies):responses}),
        json!(trace),
        json!({(HISTORY):vec![ordinary;5],(saved):vec![sub;5],(replies):vec![thread;5]}),
    )]);
}

#[test]
fn migrated_history_prefers_the_closest_timestamp_and_breaks_ties_toward_the_old_group() {
    super::require_linked_backend();
    let migrated = json!({"op":"channel","peer":[2,63],"hash":2063,"title":"Chat","group":[1,72],"oldTitle":"Old","boundary":50});
    let newer = [
        words(&[0xf901a47e, 0, 0, 28, 0xa2a5371e, 63, 0, 510]),
        text("new"),
    ]
    .concat();
    let older = [
        words(&[0xf901a47e, 0, 0, 14, 0x36c6019a, 72, 0, 490]),
        text("old"),
    ]
    .concat();
    let main = page(&[FULL], &[newer]);
    let group = |header: &[u32]| json!(page(header, std::slice::from_ref(&older)));
    let mut actions = vec![migrated];
    let mut routes = vec![];
    let mut expected = vec![];
    for (date, reply) in [
        (500, group(&[FULL])),
        (508, group(&[CHANNEL, 0, 1, 1])),
        (495, group(&[SLICE, 0, 1])),
        (498, json!(unchanged())),
        (492, json!("OTHER")),
    ] {
        let primary = [
            words(&[0x4423e6c5, 0x27bcbbfc, 63, 0, 2063, 0]),
            offsets(date),
        ]
        .concat();
        let secondary = [words(&[0x4423e6c5, 0x35a95cb9, 72, 0]), offsets(date)].concat();
        routes.push(json!([primary, main]));
        routes.push(json!([secondary, reply]));
        expected.extend([primary, secondary]);
        actions.push(lookup([2, 63], None, date));
    }
    let inputs = [
        json!({"actions":actions,"methods":[HISTORY],"replies":{},"routes":{(HISTORY):routes},"fallback":"UNKNOWN_REQUEST"}),
    ];
    let actual = crate::common::batch("linked-message_search", &inputs);
    assert_eq!(actual.len(), 1);
    let mut requests: Vec<Bytes> =
        serde_json::from_value(actual[0]["requests"][HISTORY].clone()).unwrap();
    requests.sort();
    expected.sort();
    assert_eq!(requests, expected);
    let old = json!([1, 72, 0, 14]);
    let new = json!([2, 63, 0, 28]);
    assert_eq!(actual[0]["trace"], json!([old, new, old, new, new]));
}

#[test]
fn downloads_use_cache_remote_fetch_replaces_existing_rows_and_special_namespaces_route_separately()
{
    let get = "messages.getMessages";
    let scheduled = "messages.getScheduledMessages";
    let quick = "messages.getQuickReplyMessages";
    let channels = "channels.getMessages";
    let fetch = |id: u32, ns: u32| json!({"op":"fetch","peer":[0,41],"id":id,"namespace":ns,"date":0,"incoming":true,"secret":false,"thread":i64::MAX,"ref":[0,41,1041]});
    let local = |op: &str, id: u32| json!({"op":op,"peer":[0,41],"id":id,"namespace":0});
    let mut actions = vec![
        seed(&[41]),
        channel(),
        json!({"op":"seed","peer":[0,41],"namespace":0,"id":41,"date":123,"text":"cached"}),
        local("download", 41),
    ];
    let mut trace = vec![row(41, 123, "cached")];
    let records = [hit(42, 124, "remote")];
    let full = page(&[FULL], &records);
    let variants = vec![
        json!(full),
        json!(page(&[SLICE, 0, 1], &records)),
        json!(page(&[CHANNEL, 0, 1, 1], &records)),
        json!(unchanged()),
        json!("OTHER"),
    ];
    let mut responses = variants.clone();
    responses.push(json!(page(&[FULL], &[hit(41, 123, "new")])));
    responses.extend(variants);
    let remote = row(42, 124, "remote");
    let results = vec![
        remote.clone(),
        remote.clone(),
        remote,
        Value::Null,
        Value::Null,
    ];
    actions.extend(vec![local("download", 42); 5]);
    trace.extend(results.clone());
    actions.extend([fetch(41, 0), local("stored", 41), local("download", 41)]);
    trace.extend(vec![row(41, 123, "new"); 3]);
    actions.extend(vec![fetch(42, 0); 5]);
    trace.extend(results);
    actions.extend([
        local("stored", 42),
        fetch(42, 3),
        fetch(42, 5),
        json!({"op":"download","peer":[2,63],"namespace":0,"id":15}),
    ]);
    trace.extend([
        Value::Null,
        json!([[0, 41, 3, 42], 124, "remote"]),
        json!([[0, 41, 5, 42], 124, "remote"]),
        Value::Null,
    ]);
    for reference in [[2, 63, 2063], [0, 41, 1041]] {
        actions.push(json!({"op":"fetch","peer":[2,63],"namespace":0,"id":15,"date":0,"incoming":true,"secret":false,"ref":reference}));
        trace.push(Value::Null);
    }
    let requests = [42, 42, 42, 42, 42, 41, 42, 42, 42, 42, 42]
        .map(|id| words(&[0x63c66506, VECTOR, 1, 0xa676a322, id]));
    let schedule = [words(&[0xbdbb0464]), user(41), words(&[VECTOR, 1, 42])].concat();
    let channel_request = words(&[
        0xad8c9a23, 0xf35aec28, 63, 0, 2063, 0, VECTOR, 1, 0xa676a322, 15,
    ]);
    check(vec![(
        json!(actions),
        json!({(get):responses,(scheduled):[full],(quick):[full],(channels):[unchanged(),"OTHER"]}),
        json!(trace),
        json!({(get):requests,(scheduled):[schedule],(quick):[words(&[0x94a495c3,1,0x7fffffff,VECTOR,1,42,0,0])],(channels):[channel_request,channel_request]}),
    )]);
}

#[test]
fn remote_refresh_rejects_missing_or_mismatched_peers_and_preserves_matching_names() {
    let users = "users.getUsers";
    let groups = "messages.getChats";
    let channels = "channels.getChannels";
    let group = [words(&[0x6592a1a7, 72, 0]), text("Archived")].concat();
    let channel = [words(&[0x17d493d5, 32, 63, 0, 2063, 0]), text("News")].concat();
    let full = [words(&[0x64ff9fd5]), vector(&[group])].concat();
    let slice = [words(&[0x9cd81144, 1]), vector(&[channel])].concat();
    let mut actions = vec![];
    for reference in [json!([0, 41, 1041]), json!([1, 72]), json!([2, 63, 2063])] {
        actions.extend(vec![json!({"op":"update","ref":reference}); 3]);
    }
    actions.push(json!({"op":"names","peers":[[0,41],[1,72],[2,63]]}));
    let user_request = words(&[0x0d91a548, VECTOR, 1, 0xf21158c6, 41, 0, 1041, 0]);
    let group_request = words(&[0x49e9528f, VECTOR, 1, 72, 0]);
    let channel_request = words(&[0x0a7f6bbb, VECTOR, 1, 0xf35aec28, 63, 0, 2063, 0]);
    check(vec![(
        json!(actions),
        json!({(users):[vector(&[ada()]),vector(&[]),"OTHER"],(groups):[full,slice,"OTHER"],(channels):[slice,full,"OTHER"]}),
        json!([
            true,
            false,
            false,
            true,
            false,
            false,
            true,
            false,
            false,
            ["Ada", "Archived", "News"]
        ]),
        json!({(users):vec![user_request;3],(groups):vec![group_request;3],(channels):vec![channel_request;3]}),
    )]);
}

#[test]
fn voice_transcripts_filter_by_status_author_thread_and_date_then_join_at_server_boundary() {
    let rows:Vec<_>=(1..=8).map(|id|{
        let author=if id==5 {42} else {41};
        let thread=if id==4 {12} else {11};
        json!({"id":id,"date":100*id,"author":[0,author],"thread":thread,"body":"","transcript":"The Cat sleeps","pending":id==2,"failed":id==3,"voice":id!=8})
    }).collect();
    let scan = |q: &str, min: i32, max: i32| json!({"op":"scan","query":q,"peer":[0,41],"from":[0,41],"thread":11,"min":min,"max":max});
    let search = json!({"op":"search","query":"cat","scope":"peer","peer":[0,41],"from":[0,41],"thread":11,"limit":3,"tag":"voice"});
    let requests = [0, 20].map(|offset| {
        [
            words(&[0x29ee847a, 3]),
            user(41),
            text("cat"),
            user(41),
            words(&[11, 0x7a7c17a4, 0, MAX, offset, 0, 3, MAX, 0, 0, 0]),
        ]
        .concat()
    });
    check(vec![(
        json!([seed(&[41,42]),{"op":"transcripts","peer":[0,41],"rows":rows,"mime":"audio/ogg","size":100,"duration":7},
        scan("cat",0,0),scan("Cat",101,600),scan("...",0,0),search,next(search.clone(),0)]),
        json!({(SEARCH):[page(&[SLICE,0,5],&[hit(20,650,"server")]),page(&[FULL],&[])]}),
        json!([
            [7, 6, 1],
            [6],
            [],
            [[row(7, 700, ""), row(20, 650, "server")], 8, false],
            [
                [
                    row(7, 700, ""),
                    row(20, 650, "server"),
                    row(6, 600, ""),
                    row(1, 100, "")
                ],
                4,
                true
            ]
        ]),
        json!({(SEARCH):requests}),
    )]);
}

#[test]
fn migrated_search_defers_older_group_hits_and_empty_channel_queries_use_history() {
    super::require_linked_backend();
    let migrated = json!({"op":"channel","peer":[2,63],"hash":2063,"title":"Chat","group":[1,72],"oldTitle":"Old","boundary":50});
    let channel_hit = [
        words(&[0xf901a47e, 0, 0, 27, 0xa2a5371e, 63, 0, 700]),
        text("channel"),
    ]
    .concat();
    let group_hit = [
        words(&[0xf901a47e, 0, 0, 14, 0x36c6019a, 72, 0, 500]),
        text("group"),
    ]
    .concat();
    let search = json!({"op":"search","query":"cat","scope":"peer","peer":[2,63],"limit":3});
    let request = |peer: Bytes, offset: u32| {
        [
            words(&[0x29ee847a, 0]),
            peer,
            text("cat"),
            words(&[EMPTY, 0, MAX, offset, 0, 3, MAX, 0, 0, 0]),
        ]
        .concat()
    };
    let primary = request(words(&[0x27bcbbfc, 63, 0, 2063, 0]), 0);
    let secondary = request(words(&[0x35a95cb9, 72, 0]), 0);
    let cursor = request(words(&[0x27bcbbfc, 63, 0, 2063, 0]), 27);
    let routes = json!([
        [
            primary,
            page(&[CHANNEL, 0, 1, 4], std::slice::from_ref(&channel_hit))
        ],
        [secondary, page(&[FULL], &[group_hit])],
        [cursor, page(&[FULL], &[])]
    ]);
    let inputs = [
        json!({"methods":[SEARCH,HISTORY],"actions":[migrated,search,next(search.clone(),0)],"routes":{(SEARCH):routes},"fallback":"UNKNOWN_REQUEST","replies":{}}),
        json!({"methods":[SEARCH,HISTORY],"actions":[channel(),{"op":"search","query":"","scope":"peer","peer":[2,63],"limit":3}],"routes":{},"replies":{(HISTORY):[page(&[FULL],&[channel_hit])]}}),
    ];
    let mut results = crate::common::batch("linked-message_search", &inputs);
    let mut requests: Vec<Bytes> =
        serde_json::from_value(results[0]["requests"][SEARCH].clone()).unwrap();
    requests.sort();
    results[0]["requests"][SEARCH] = json!(requests);
    let mut expected = [primary, secondary, cursor];
    expected.sort();
    let current = json!([[2, 63, 0, 27], 700, "channel"]);
    let former = json!([[1, 72, 0, 14], 500, "group"]);
    let history = words(&[
        0x4423e6c5, 0x27bcbbfc, 63, 0, 2063, 0, 0, 0, 0, 3, MAX, 0, 0, 0,
    ]);
    assert_eq!(
        results,
        vec![
            json!({"trace":[[[current],5,false],[[current,former],2,true]],"requests":{(SEARCH):expected,(HISTORY):[]}}),
            json!({"trace":[[[current],1,true]],"requests":{(SEARCH):[],(HISTORY):[history]}})
        ]
    );
}
