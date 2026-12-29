use crate::common::batch;
use serde_json::{json, Value};

const VIEWS: &str = "stories.getStoryViewsList";
const REACTIONS: &str = "stories.getStoryReactionsList";
const OWNER: i64 = 1000;
const GROUP: i64 = (1 << 32) | 72;
const STORY: u32 = 7;
const EXPIRES: u32 = 2_100_000_000;

fn channel(id: i64) -> i64 {
    (2 << 32) | id
}

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Vec<u8> {
    let length = value.len();
    assert!(length < 254);
    let mut result = vec![length as u8];
    result.extend(value.as_bytes());
    result.resize(length + 4 - length % 4, 0);
    result
}

fn vector(rows: &[Vec<u8>]) -> Vec<u8> {
    let mut result = words(&[0x1cb5c415, rows.len() as u32]);
    result.extend(rows.iter().flatten().copied());
    result
}

fn user(id: i64, name: &str) -> Vec<u8> {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ]
    .concat()
}

fn peer(id: i64) -> Vec<u8> {
    [words(&[0x59511722]), long(id)].concat()
}

fn api_channel(id: i64) -> Vec<u8> {
    [words(&[0xa2a5371e]), long(id)].concat()
}

fn broadcast(id: i64, title: &str) -> Vec<u8> {
    [
        words(&[0x7ad15240, 0x2020, 0]),
        long(id),
        long(id + 2000),
        text(title),
        words(&[0x37c1011c, 7200]),
    ]
    .concat()
}

fn custom(id: i64) -> Vec<u8> {
    [words(&[0x8935fc73]), long(id)].concat()
}

fn stars() -> Vec<u8> {
    words(&[0x523da4eb])
}

fn heart() -> Vec<u8> {
    [words(&[0x1b2286b8]), text("❤")].concat()
}

fn view_row(id: i64, date: u32, reaction: Option<Vec<u8>>, blocked: u32) -> Vec<u8> {
    let flags = blocked | if reaction.is_some() { 4 } else { 0 };
    [
        words(&[0xb0bdeac5, flags]),
        long(id),
        words(&[date]),
        reaction.unwrap_or_default(),
    ]
    .concat()
}

fn reaction_row(peer: Vec<u8>, date: u32, reaction: Vec<u8>) -> Vec<u8> {
    [words(&[0x6090d6d5]), peer, words(&[date]), reaction].concat()
}

fn forward_row(peer: i64, id: u32, date: u32, group: bool) -> Vec<u8> {
    [
        if group {
            words(&[0xbbab2643])
        } else {
            words(&[0x9083670b, 0])
        },
        words(&[0xf901a47e, 0x4000, 0, id]),
        api_channel(peer),
        words(&[date]),
        text("Public forward"),
    ]
    .concat()
}

fn repost_row(owner: i64, id: u32, date: u32, group: bool) -> Vec<u8> {
    let size = [words(&[0x75c78e60]), text("x"), words(&[640, 480, 7000])].concat();
    [
        if group {
            words(&[0xcfcd0f13])
        } else {
            words(&[0xbd74cf49, 0])
        },
        if group {
            api_channel(owner)
        } else {
            peer(owner)
        },
        words(&[0x53a1f8f1, 0x40089, id, date]),
        peer(41),
        words(&[EXPIRES]),
        text("Repost"),
        words(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(i64::from(id)),
        long(412),
        words(&[0, date]),
        vector(&[size]),
        words(&[2, 0x1f68f201, 3, 7]),
        vector(&[long(42), long(99)]),
    ]
    .concat()
}

fn page(rows: &[Vec<u8>], count: u32, reacted: u32, next: Option<&str>, group: bool) -> Vec<u8> {
    let mut data = words(&[
        if group { 0xaa5f789c } else { 0x59d78fc5 },
        u32::from(next.is_some()),
        count,
    ]);
    if !group {
        data.extend(words(&[16, 4, reacted]));
    }
    data.extend(vector(rows));
    data.extend(vector(&[
        broadcast(41, "Ada News"),
        broadcast(42, "Ben News"),
    ]));
    data.extend(vector(&[
        user(41, "Ada"),
        user(42, "Ben"),
        user(43, "Adele"),
        user(44, "Chris"),
    ]));
    if let Some(offset) = next {
        data.extend(text(offset));
    }
    data
}

fn view_page(rows: &[Vec<u8>]) -> Vec<u8> {
    page(rows, 20, 5, None, false)
}

fn view_request(flags: u32, query: Option<&str>, offset: &str) -> Vec<u8> {
    let mut data = [
        words(&[0x7ed23c57, flags, 0xdde8a54c]),
        long(OWNER),
        long(OWNER + 1000),
    ]
    .concat();
    if let Some(query) = query {
        data.extend(text(query));
    }
    data.extend([words(&[STORY]), text(offset), words(&[50])].concat());
    data
}

fn reaction_request(flags: u32, offset: Option<&str>) -> Vec<u8> {
    let mut data = [
        words(&[0xb9b2881f, flags, 0x35a95cb9]),
        long(72),
        words(&[STORY]),
    ]
    .concat();
    if let Some(offset) = offset {
        data.extend(text(offset));
    }
    data.extend(words(&[50]));
    data
}

fn users(ids: &[i64]) -> Value {
    json!({"op":"users","ids":ids})
}

fn group() -> Value {
    json!({"op":"group","peer":GROUP,"title":"Group","count":6,"created":1,"version":1})
}

fn seed_file() -> Value {
    json!({"op":"media","file":{"id":987,"mime":"application/x-tgsticker","size":512}})
}

fn seed_story() -> Value {
    json!({"op":"story","peer":OWNER,"story":{"id":STORY,"timestamp":7000,"expires":EXPIRES,"text":"Original",
        "flags":["pinned","closeFriends","forwardingDisabled","my"],"folders":[3],
        "views":{"seen":91,"reacted":13,"forwards":2,"peers":[41],"hasList":true}}})
}

fn begin(
    context: &str,
    peer: i64,
    mode: &str,
    sort: &str,
    query: Option<&str>,
    parent: Option<&str>,
) -> Value {
    json!({"op":"begin","context":context,"peer":peer,"id":STORY,"mode":mode,"sort":sort,"query":query,"parent":parent,
        "views":{"seen":91,"reacted":13,"forwards":2,"peers":[],"hasList":true}})
}

fn root(context: &str) -> Value {
    begin(context, OWNER, "everyone", "recent", None, None)
}

fn observe(context: &str, rows: usize, offset: Option<&str>) -> Value {
    json!({"op":"state","context":context,"wait":{"rows":rows,"offset":offset}})
}

fn load(context: &str) -> Value {
    json!({"op":"load","context":context})
}

fn copies() -> Value {
    json!({"op":"copies","peer":OWNER,"id":STORY})
}

fn copy_values(count: u32, reacted: u32, forwards: u32) -> Value {
    let row = json!([
        STORY,
        "Original",
        7000,
        EXPIRES,
        [3],
        true,
        true,
        true,
        [count, reacted, forwards, [41], true]
    ]);
    json!([row, row])
}

fn view(id: i64, date: u32, reaction: Value, file: Option<i64>, stats: Value) -> Value {
    json!([
        "view",
        [id, null, null],
        date,
        reaction,
        file,
        null,
        null,
        stats
    ])
}

fn plain(id: i64, date: u32, reaction: Value) -> Value {
    view(id, date, reaction, None, Value::Null)
}

fn custom_view(id: i64, date: u32, stats: Value) -> Value {
    view(id, date, json!(["custom", 987]), Some(987), stats)
}

fn repost(peer: i64, id: u32, date: u32) -> Value {
    json!([
        "repost",
        [peer, id, null],
        date,
        null,
        null,
        [id, "Repost", 41, 7, [42], true],
        null,
        null
    ])
}

fn forward(peer: i64, id: u32, date: u32) -> Value {
    let message = json!([peer, 0, id]);
    json!([
        "forward",
        [peer, null, message],
        date,
        null,
        null,
        null,
        [message, "Public forward"],
        null
    ])
}

fn state(count: u32, reacted: u32, next: Option<&str>, rows: &[Value]) -> Value {
    json!({"count":count,"reacted":reacted,"next":next,"rows":rows})
}

#[test]
fn user_view_pages_deduplicate_rows_but_persist_latest_blocking_flags_and_story_totals() {
    super::require_linked_backend();
    let head = page(
        &[
            view_row(41, 110, Some(custom(987)), 3),
            view_row(42, 109, Some(heart()), 2),
            view_row(43, 108, None, 0),
            view_row(99, 107, Some(stars()), 1),
        ],
        20,
        5,
        Some("after-3"),
        false,
    );
    let tail = page(
        &[
            view_row(41, 222, Some(stars()), 0),
            view_row(44, 105, Some(stars()), 0),
            view_row(44, 104, None, 0),
            view_row(42, 103, None, 1),
        ],
        23,
        7,
        None,
        false,
    );
    let blocked = json!({"op":"blocked","ids":[41,42,43,99,404]});
    let inputs = [json!({"replies":{(VIEWS):[head,tail]},"actions":[
        users(&[OWNER,41]),seed_story(),seed_file(),begin("main",OWNER,"everyone","reactions",None,None),
        observe("main",3,Some("after-3")),copies(),blocked,load("main"),load("main"),
        observe("main",4,None),copies(),blocked,load("main"),
    ]})];
    let mut rows = vec![
        custom_view(41, 110, Value::Null),
        plain(42, 109, json!(["builtin", "❤"])),
        plain(43, 108, Value::Null),
    ];
    let first = state(20, 5, Some("after-3"), &rows);
    rows.push(plain(44, 105, json!(["stars"])));
    assert_eq!(
        batch("linked-story_viewers", &inputs),
        vec![json!({"trace":[true,true,first,copy_values(20,5,4),
        [[true,true],[false,true],[false,false],[true,false],null],
        state(4,2,None,&rows),copy_values(23,7,4),[[false,false],[true,false],[false,false],[true,false],null],
    ],"requests":{(VIEWS):[view_request(4,None,""),view_request(4,None,"after-3")]}})]
    );
}

#[test]
fn contacts_and_search_serialize_independent_flags_without_replacing_story_totals() {
    super::require_linked_backend();
    let cases = [
        ("contacts", "reactions", Some("Åda"), 7),
        ("everyone", "reposts", Some(""), 2),
        ("contacts", "recent", None, 1),
    ];
    let inputs = cases.map(|(mode,sort,query,_)| json!({
        "replies":{(VIEWS):[view_page(&[view_row(41,77,Some(stars()),0)])]},
        "actions":[users(&[OWNER,41]),seed_story(),begin("main",OWNER,mode,sort,query,None),observe("main",1,None),copies()],
    }));
    let row = plain(41, 77, json!(["stars"]));
    let expected = cases.map(|(_, _, query, flags)| {
        json!({
            "trace":[true,state(1,1,None,std::slice::from_ref(&row)),copy_values(91,13,2)],
            "requests":{(VIEWS):[view_request(flags,query,"")]},
        })
    });
    assert_eq!(batch("linked-story_viewers", &inputs), expected.to_vec());
}

#[test]
fn repeated_loads_while_in_flight_issue_one_request_and_a_failed_tail_keeps_the_first_page() {
    super::require_linked_backend();
    let head = page(
        &[
            view_row(42, 72, Some(stars()), 0),
            view_row(43, 73, Some(heart()), 0),
        ],
        1,
        0,
        Some("tail"),
        false,
    );
    let inputs = [
        json!({"gates":{(VIEWS):{"index":0}},"replies":{(VIEWS):[head,"STORY_ID_INVALID"]},
            "actions":[users(&[OWNER]),begin("main",OWNER,"contacts","recent",None,None),observe("main",0,None),
                load("main"),load("main"),{"op":"payloads","method":VIEWS},
                {"op":"release","method":VIEWS},observe("main",2,Some("tail")),
                load("main"),observe("main",2,None),load("main"),
            ],
        }),
    ];
    let rows = [
        plain(42, 72, json!(["stars"])),
        plain(43, 73, json!(["builtin", "❤"])),
    ];
    assert_eq!(
        batch("linked-story_viewers", &inputs),
        vec![json!({
            "trace":[state(100,13,None,&[]),[view_request(1,None,"")],state(2,2,Some("tail"),&rows),state(2,2,None,&rows)],
            "requests":{(VIEWS):[view_request(1,None,""),view_request(1,None,"tail")]},
        })]
    );
}

#[test]
fn a_held_viewer_page_blocks_only_its_own_list_and_merges_once_when_released() {
    super::require_linked_backend();
    let head = page(
        &[view_row(41, 81, Some(stars()), 0)],
        4,
        2,
        Some("next"),
        false,
    );
    let tail = view_page(&[view_row(42, 82, Some(heart()), 0)]);
    let search = view_page(&[view_row(43, 83, None, 0)]);
    let payloads = json!({"op":"payloads","method":VIEWS});
    let input = json!({
        "gates":{(VIEWS):{"index":1}},"replies":{(VIEWS):[head,tail,search]},
        "actions":[users(&[OWNER]),root("main"),observe("main",1,Some("next")),
            load("main"),load("main"),payloads,
            begin("search",OWNER,"everyone","recent",Some("other"),None),observe("search",1,None),
            observe("main",1,Some("next")),load("main"),payloads,
            {"op":"release","method":VIEWS},observe("main",2,None),observe("search",1,None),
            load("main"),load("search"),payloads],
    });
    let first = plain(41, 81, json!(["stars"]));
    let second = plain(42, 82, json!(["builtin", "❤"]));
    let search = plain(43, 83, Value::Null);
    let paged = state(4, 2, Some("next"), std::slice::from_ref(&first));
    let searched = state(1, 0, None, &[search]);
    let pending = [view_request(0, None, ""), view_request(0, None, "next")];
    let all = [
        pending[0].clone(),
        pending[1].clone(),
        view_request(2, Some("other"), ""),
    ];
    assert_eq!(
        batch("linked-story_viewers", &[input]),
        vec![json!({
            "trace":[paged,pending,searched,paged,all,state(2,2,None,&[first,second]),searched,all],
            "requests":{(VIEWS):all},
        })]
    );
}

#[test]
fn group_reaction_pages_keep_forward_repost_and_view_identities_disjoint() {
    super::require_linked_backend();
    let head = page(
        &[
            reaction_row(api_channel(41), 240, custom(987)),
            reaction_row(peer(42), 239, stars()),
            reaction_row(peer(43), 238, heart()),
            reaction_row(peer(44), 237, words(&[0x79f5d419])),
            reaction_row(peer(99), 236, heart()),
            forward_row(41, 12, 235, true),
            repost_row(41, 12, 234, true),
        ],
        67,
        0,
        Some("group:B"),
        true,
    );
    let tail = page(
        &[
            reaction_row(api_channel(41), 999, stars()),
            repost_row(41, 12, 999, true),
            forward_row(41, 12, 998, true),
            reaction_row(peer(44), 233, stars()),
        ],
        20,
        0,
        None,
        true,
    );
    let inputs = [
        json!({"replies":{(REACTIONS):[head,tail],(VIEWS):[]},"actions":[
            group(),seed_file(),begin("main",GROUP,"everyone","reposts",None,None),
            observe("main",5,Some("group:B")),load("main"),observe("main",6,None),load("main"),
        ]}),
    ];
    let peer = channel(41);
    let mut rows = vec![
        custom_view(peer, 240, Value::Null),
        plain(42, 239, json!(["stars"])),
        plain(43, 238, json!(["builtin", "❤"])),
        forward(peer, 12, 235),
        repost(peer, 12, 234),
    ];
    let head = state(67, 67, Some("group:B"), &rows);
    rows.push(plain(44, 233, json!(["stars"])));
    assert_eq!(
        batch("linked-story_viewers", &inputs),
        vec![json!({
            "trace":[true,true,head,state(6,3,None,&rows)],
            "requests":{(VIEWS):[],(REACTIONS):[reaction_request(4,None),reaction_request(6,Some("group:B"))]},
        })]
    );
}

#[test]
fn missing_peers_keep_initial_counts_while_both_rpc_errors_settle_at_zero() {
    super::require_linked_backend();
    let group_root = begin("group", GROUP, "contacts", "reactions", None, None);
    let inputs = [
        json!({"replies":{(VIEWS):[],(REACTIONS):[]},"actions":[root("user"),group_root,
            observe("user",0,None),observe("group",0,None),load("user"),load("group"),
        ]}),
        json!({"replies":{(VIEWS):["STORY_ID_INVALID"],(REACTIONS):["CHANNEL_PRIVATE"]},"actions":[
            users(&[OWNER,41]),seed_story(),group(),root("user"),group_root,
            {"op":"state","context":"user","wait":{"rows":0,"count":0}},
            {"op":"state","context":"group","wait":{"rows":0,"count":0}},
            load("user"),load("group"),copies(),
        ]}),
    ];
    let zero = state(0, 0, None, &[]);
    assert_eq!(
        batch("linked-story_viewers", &inputs),
        vec![
            json!({"trace":[state(91,13,None,&[]),state(100,13,None,&[])],"requests":{(VIEWS):[],(REACTIONS):[]}}),
            json!({"trace":[true,true,zero,zero,copy_values(91,13,2)],
            "requests":{(VIEWS):[view_request(0,None,"")],(REACTIONS):[reaction_request(0,None)]}}),
        ]
    );
}

#[test]
fn derived_lists_sort_by_kind_reaction_time_and_peer_and_search_the_loaded_parent() {
    super::require_linked_backend();
    let wire = view_page(&[
        view_row(43, 210, None, 0),
        forward_row(42, 31, 230, false),
        repost_row(42, 32, 220, false),
        view_row(42, 200, Some(heart()), 0),
        view_row(41, 200, Some(stars()), 0),
        view_row(44, 240, None, 0),
        repost_row(41, 33, 215, false),
        forward_row(41, 34, 225, false),
    ]);
    let sorts = ["recent", "reactions", "reposts"];
    let mut actions = vec![users(&[OWNER]), root("parent"), observe("parent", 8, None)];
    for sort in sorts {
        actions.extend([
            begin(sort, OWNER, "everyone", sort, None, Some("parent")),
            observe(sort, 8, None),
        ]);
    }
    actions.extend([
        begin(
            "search",
            OWNER,
            "everyone",
            "recent",
            Some("AD"),
            Some("parent"),
        ),
        observe("search", 4, None),
    ]);
    let inputs = [json!({"replies":{(VIEWS):[wire]},"actions":actions})];
    let rows = [
        plain(43, 210, Value::Null),
        forward(channel(42), 31, 230),
        repost(42, 32, 220),
        plain(42, 200, json!(["builtin", "❤"])),
        plain(41, 200, json!(["stars"])),
        plain(44, 240, Value::Null),
        repost(41, 33, 215),
        forward(channel(41), 34, 225),
    ];
    let listed = |indices: &[usize], reacted| {
        let result: Vec<_> = indices.iter().map(|&index| rows[index].clone()).collect();
        state(result.len() as u32, reacted, None, &result)
    };
    assert_eq!(
        batch("linked-story_viewers", &inputs),
        vec![json!({
            "trace":[state(8,0,None,&rows),listed(&[5,1,7,2,6,0,4,3],0),listed(&[4,3,5,0,1,7,2,6],2),
                listed(&[2,6,1,7,5,0,4,3],0),listed(&[7,6,0,4],0)],
            "requests":{(VIEWS):[view_request(0,None,"")]},
        })]
    );
}

#[test]
fn derived_contact_lists_replace_rows_when_postbox_membership_changes() {
    super::require_linked_backend();
    let wire = view_page(&[
        view_row(41, 20, None, 0),
        view_row(42, 21, Some(heart()), 0),
        view_row(43, 22, Some(stars()), 0),
    ]);
    let inputs = [json!({"replies":{(VIEWS):[wire]},"actions":[
        users(&[OWNER]),root("parent"),observe("parent",3,None),{"op":"contacts","ids":[41]},
        begin("contacts",OWNER,"contacts","reactions",None,Some("parent")),observe("contacts",1,None),
        {"op":"contacts","ids":[42,43]},observe("contacts",2,None),
        {"op":"contacts","ids":[]},{"op":"state","context":"contacts","wait":{"rows":0,"count":0}},observe("parent",3,None),
    ]})];
    let rows = [
        plain(41, 20, Value::Null),
        plain(42, 21, json!(["builtin", "❤"])),
        plain(43, 22, json!(["stars"])),
    ];
    let parent = state(3, 0, None, &rows);
    assert_eq!(
        batch("linked-story_viewers", &inputs),
        vec![json!({
            "trace":[parent,true,state(1,0,None,&rows[..1]),true,state(2,2,None,&[rows[2].clone(),rows[1].clone()]),
                true,state(0,0,None,&[]),parent],
            "requests":{(VIEWS):[view_request(0,None,"")]},
        })]
    );
}

#[test]
fn parent_reuse_stops_at_the_limit_and_contacts_only_parents_cannot_supply_everyone() {
    super::require_linked_backend();
    let head = page(
        &[
            view_row(41, 120, Some(stars()), 0),
            view_row(42, 121, None, 0),
        ],
        100,
        12,
        Some("small"),
        false,
    );
    let tail = view_page(&[
        view_row(43, 122, Some(heart()), 0),
        view_row(44, 123, None, 0),
    ]);
    let large = page(&[view_row(41, 40, None, 0)], 101, 5, Some("large"), false);
    let inputs = [
        json!({"replies":{(VIEWS):[head,tail]},"actions":[users(&[OWNER]),root("parent"),observe("parent",2,Some("small")),
            begin("child",OWNER,"everyone","recent",Some("ad"),Some("parent")),observe("child",1,None),
            load("child"),observe("child",2,None),observe("parent",4,None),load("child"),
        ]}),
        json!({"replies":{(VIEWS):[large,view_page(&[view_row(42,41,Some(stars()),0)]),view_page(&[view_row(43,42,None,0)])]},
            "actions":[users(&[OWNER]),root("parent"),observe("parent",1,Some("large")),
                begin("contacts",OWNER,"contacts","recent",Some("ben"),Some("parent")),observe("contacts",1,None),
                begin("everyone",OWNER,"everyone","reactions",None,Some("contacts")),observe("everyone",1,None),
            ],
        }),
    ];
    let rows = [
        plain(41, 120, json!(["stars"])),
        plain(42, 121, Value::Null),
        plain(43, 122, json!(["builtin", "❤"])),
        plain(44, 123, Value::Null),
    ];
    assert_eq!(
        batch("linked-story_viewers", &inputs),
        vec![
            json!({"trace":[state(100,12,Some("small"),&rows[..2]),state(100,12,None,&rows[..1]),
            state(2,2,None,&[rows[2].clone(),rows[0].clone()]),state(4,1,None,&rows)],
            "requests":{(VIEWS):[view_request(0,None,""),view_request(0,None,"small")]}}),
            json!({"trace":[state(101,5,Some("large"),&[plain(41,40,Value::Null)]),
            state(1,1,None,&[plain(42,41,json!(["stars"]))]),state(1,0,None,&[plain(43,42,Value::Null)])],
            "requests":{(VIEWS):[view_request(0,None,""),view_request(3,Some("ben"),""),view_request(4,None,"")]}}),
        ]
    );
}

#[test]
fn postbox_story_stats_refresh_only_view_rows_and_keep_the_custom_reaction_file() {
    super::require_linked_backend();
    let wire = view_page(&[
        view_row(41, 70, Some(custom(987)), 0),
        repost_row(41, 32, 69, false),
        forward_row(41, 33, 68, false),
    ]);
    let wait = |unseen| json!({"op":"state","context":"main","wait":{"rows":3,"unseen":unseen}});
    let inputs = [json!({"replies":{(VIEWS):[wire]},"actions":[
        users(&[OWNER]),seed_file(),root("main"),observe("main",3,None),
        {"op":"stats","peer":41,"max":55,"live":true,"read":54},wait(1),
        {"op":"stats","peer":41,"read":55},wait(0),
    ]})];
    let rows = |stats| {
        [
            custom_view(41, 70, stats),
            repost(41, 32, 69),
            forward(channel(41), 33, 68),
        ]
    };
    let new_stats = json!([1, 1, false, true]);
    let read_stats = json!([1, 0, false, true]);
    assert_eq!(
        batch("linked-story_viewers", &inputs),
        vec![json!({
            "trace":[true,state(3,1,None,&rows(Value::Null)),new_stats,state(3,1,None,&rows(new_stats.clone())),
                read_stats,state(3,1,None,&rows(read_stats.clone()))],
            "requests":{(VIEWS):[view_request(0,None,"")]},
        })]
    );
}

#[test]
fn row_equality_distinguishes_content_from_identity_and_compares_reaction_files_by_id() {
    super::require_linked_backend();
    let stats = json!({"count":6,"unseen":2,"close":true,"live":false});
    let reaction = json!({"kind":"custom","id":51});
    let file = |id, size| json!({"id":id,"size":size,"mime":"video/mp4"});
    let model_view = |peer, time, reaction: Value, file: Value, stats: Value| json!({"kind":"view","peer":peer,"timestamp":time,"reaction":reaction,"file":file,"stats":stats});
    let original = model_view(42, 104, reaction.clone(), file(51, 500), stats.clone());
    let model_repost = |owner, id, stats: Value| {
        json!({"kind":"repost","peer":owner,"stats":stats,
            "story":{"id":id,"timestamp":205,"expires":900,"file":file(77,500),"text":"Repost",
                "flags":["public"],"author":91,"reaction":{"kind":"stars"}},
        })
    };
    let model_forward = |id, version, stats: Value| {
        json!({"kind":"forward","peer":42,"id":id,"version":version,
            "namespace":0,"stableId":19,"timestamp":309,"author":91,"text":"Forward","stats":stats,
        })
    };
    let inputs = [json!({"replies":{},"actions":[{"op":"model","rows":[
        original,model_view(42,104,reaction.clone(),file(51,900),stats.clone()),
        model_view(42,104,reaction.clone(),file(52,500),stats.clone()),
        model_view(42,105,reaction.clone(),file(51,500),stats.clone()),
        model_view(42,104,Value::Null,file(51,500),stats.clone()),
        model_view(43,104,reaction,file(51,500),stats.clone()),
        model_repost(42,12,stats.clone()),model_repost(42,12,Value::Null),model_repost(42,13,stats.clone()),
        model_forward(12,1,stats.clone()),model_forward(12,2,stats.clone()),model_forward(13,1,stats),
    ],"pairs":[[0,1],[0,2],[0,3],[0,4],[0,5],[0,6],[0,9],[6,7],[6,8],[6,9],[9,10],[9,11]]}]})];
    let stats = json!([6, 2, true, false]);
    let react = json!(["custom", 51]);
    let expected_view =
        |peer, date, reaction, file| view(peer, date, reaction, Some(file), stats.clone());
    let expected_repost = |id, stats: Value| {
        json!([
            "repost",
            [42, id, null],
            205,
            null,
            null,
            [id, "Repost", 91, null, null, true],
            null,
            stats
        ])
    };
    let expected_forward = |id| {
        json!([
            "forward",
            [42, null, [42, 0, id]],
            309,
            null,
            null,
            null,
            [[42, 0, id], "Forward"],
            stats
        ])
    };
    assert_eq!(
        batch("linked-story_viewers", &inputs),
        vec![json!({"trace":[{
        "rows":[expected_view(42,104,react.clone(),51),expected_view(42,104,react.clone(),51),
            expected_view(42,104,react.clone(),52),expected_view(42,105,react.clone(),51),
            expected_view(42,104,Value::Null,51),expected_view(43,104,react,51),
            expected_repost(12,stats.clone()),expected_repost(12,Value::Null),expected_repost(13,stats.clone()),
            expected_forward(12),expected_forward(12),expected_forward(13)],
        "comparisons":[[true,true],[false,true],[false,true],[false,true],[false,false],[false,false],
            [false,false],[false,true],[false,false],[false,false],[false,true],[false,false]],
    }],"requests":{}})]
    );
}

#[test]
fn pending_destinations_and_legacy_forward_metadata_round_trip_with_real_coding() {
    super::require_linked_backend();
    let cases = [
        ("pendingTarget", json!({"tt":0}), json!(["value",{"tt":0}])),
        (
            "pendingTarget",
            json!({"tt":1,"peerId":{"iv":7}}),
            json!(["value",{"tt":1,"peerId":{"iv":7}}]),
        ),
        (
            "pendingTarget",
            json!({"tt":2,"peerId":{"iv":9}}),
            json!(["value",{"tt":2,"peerId":{"iv":9}}]),
        ),
        (
            "pendingTarget",
            json!({"tt":2,"peerId":{"iv":9},"language":"pt-BR"}),
            json!(["value",{"tt":2,"peerId":{"iv":9},"language":"pt-BR"}]),
        ),
        ("pendingTarget", json!({"tt":99}), json!(["value",{"tt":0}])),
        ("pendingTarget", json!({}), json!(["decodeError"])),
        ("pendingTarget", json!({"tt":1}), json!(["decodeError"])),
        (
            "pendingTarget",
            json!({"tt":2,"peerId":{"iv":9},"language":9}),
            json!(["decodeError"]),
        ),
        (
            "pendingForward",
            json!({"peerId":77,"storyId":2147483647}),
            json!(["value",{"peerId":77,"storyId":2147483647,"isModified":false}]),
        ),
        (
            "pendingForward",
            json!({"peerId":77,"storyId":1,"isModified":true}),
            json!(["value",{"peerId":77,"storyId":1,"isModified":true}]),
        ),
    ];
    let actions = cases
        .iter()
        .map(|(op, value, _)| json!({"op":op,"value":value}))
        .collect::<Vec<_>>();
    let inputs = [json!({"replies":{},"actions":actions})];
    let expected = cases
        .into_iter()
        .map(|(_, _, expected)| expected)
        .collect::<Vec<_>>();
    assert_eq!(
        batch("linked-story_viewers", &inputs),
        vec![json!({"trace":expected,"requests":{}})]
    );
}
