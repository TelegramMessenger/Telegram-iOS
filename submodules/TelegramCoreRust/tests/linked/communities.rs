use serde_json::{json, Value};

const OWNER: i64 = channel_id(71);
const A: i64 = channel_id(81);
const B: i64 = channel_id(82);
const C: i64 = channel_id(83);
const ADMIN: &str = "CHAT_ADMIN_REQUIRED";
const LIMIT: &str = "COMMUNITY_PEERS_TOO_MUCH";
const TOGGLE: &str = "communities.togglePeerLink";
const APPROVE: &str = "communities.togglePeerLinkRequestApproval";
const ALL: &str = "communities.toggleAllPeerLinkRequestApproval";
const REQUESTS: &str = "communities.getPeerLinkRequests";

const fn channel_id(id: i64) -> i64 {
    (2_i64 << 32) + id
}
const fn group_id(id: i64) -> i64 {
    (1_i64 << 32) + id
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}
fn long(n: i64) -> Vec<u8> {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Vec<u8> {
    let mut data = if s.len() < 254 {
        vec![s.len() as u8]
    } else {
        words(&[254 | ((s.len() as u32) << 8)])
    };
    data.extend_from_slice(s.as_bytes());
    while data.len() % 4 != 0 {
        data.push(0);
    }
    data
}
fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn community(id: i64, title: &str, collapsed: bool) -> Vec<u8> {
    [
        words(&[0x65efe954, 0x2001, if collapsed { 0x100000 } else { 0 }]),
        long(id),
        long(id + 1000),
        text(title),
        words(&[0x37c1011c, 55]),
    ]
    .concat()
}
fn updates(chats: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(chats),
        words(&[7200, 0]),
    ]
    .concat()
}
fn input(constructor: u32, id: i64) -> Vec<u8> {
    [words(&[constructor]), long(id), long(id + 1000)].concat()
}
fn owner(id: i64) -> Vec<u8> {
    input(0xf35aec28, id)
}
fn room(id: i64) -> Vec<u8> {
    input(0x27bcbbfc, id)
}
fn user(id: i64) -> Vec<u8> {
    input(0xdde8a54c, id)
}
fn empty_user(id: i64) -> Vec<u8> {
    [words(&[0xd3bc4b7a]), long(id)].concat()
}
fn operation(constructor: u32, flags: u32, peer: Vec<u8>) -> Vec<u8> {
    [words(&[constructor, flags]), owner(71), peer].concat()
}
fn ok() -> Vec<u8> {
    words(&[0x997275b5])
}
fn no() -> Vec<u8> {
    words(&[0xbc799737])
}

fn community_peer(id: i64, collapsed: Option<bool>) -> Value {
    json!({"kind":"community","id":channel_id(id),"hash":id+1000,"title":"Community","date":10,"creator":true,"collapsed":collapsed})
}
fn channel(id: i64, linked: Option<i64>) -> Value {
    json!({"kind":"channel","id":channel_id(id),"hash":id+1000,"title":"Channel","date":15,"linked":linked})
}
fn person(id: i64) -> Value {
    json!({"kind":"user","id":id})
}
fn linked(id: i64, visible: Option<bool>, history: bool) -> Value {
    json!({"id":id,"visible":visible,"history":history})
}
fn scenario(
    peers: Value,
    replies: Value,
    actions: Value,
    trace: Value,
    requests: Value,
) -> (Value, Value) {
    (
        json!({"peers":peers,"replies":replies,"routes":{},"actions":actions}),
        json!({"trace":trace,"requests":requests}),
    )
}
fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    assert_eq!(
        crate::common::batch("linked-communities", &inputs),
        expected
    );
}

#[test]
fn joined_communities_store_only_community_ids_and_retain_state_across_errors() {
    let method = "communities.getJoinedCommunities";
    let group = [words(&[0x29562865]), long(8)].concat();
    let first = [
        words(&[0x64ff9fd5]),
        vector(&[
            community(71, "Joined", false),
            group,
            community(72, "Collapsed", true),
        ]),
    ]
    .concat();
    let slice = [
        words(&[0x9cd81144, 9]),
        vector(&[community(73, "New", false)]),
    ]
    .concat();
    let empty = [words(&[0x64ff9fd5]), vector(&[])].concat();
    let ids = json!([OWNER, channel_id(72)]);
    let read = json!({"op":"state"});
    let sync = json!({"op":"sync"});
    check(vec![scenario(
        json!([]),
        json!({(method):[first,ADMIN,ADMIN,{"code":500,"error":"INTERNAL"},slice,empty]}),
        json!([read,{"op":"joined"},read,{"op":"community","community":channel_id(72)},{"op":"peer","peer":group_id(8)},
               {"op":"joined"},read,sync,read,sync,read,sync,read,{"op":"managed"},read]),
        json!([
            null,
            ids,
            ids,
            ["Collapsed", true],
            group_id(8),
            [],
            ids,
            "refused",
            ids,
            "failed",
            ids,
            ["answered", null],
            [channel_id(73)],
            true,
            []
        ]),
        json!({(method):vec![words(&[0xa663e830]);6]}),
    )]);
}

#[test]
fn create_appends_only_new_ids_to_loaded_state_and_classifies_failures() {
    let method = "communities.create";
    let created = |id, title: &str| updates(&[community(id, title, false)]);
    let other = [words(&[0x29562865]), long(8)].concat();
    let hidden = [
        words(&[0xa63859ec, 3]),
        text("Hidden"),
        text("Invite only"),
        room(81),
    ]
    .concat();
    let visible = [words(&[0xa63859ec, 0]), text("Visible"), room(81)].concat();
    let create = json!({"op":"create","peer":A,"title":"Visible","visible":true});
    let read = json!({"op":"state"});
    let ids = json!([channel_id(70), OWNER]);
    check(vec![scenario(
        json!([channel(81, None)]),
        json!({(method):[created(71,"Hidden"),created(71,"Duplicate"),created(72,"Unloaded"),updates(&[other]),ADMIN,"COMMUNITY_TITLE_INVALID"]}),
        json!([{"op":"seedState","ids":[channel_id(70)]},{"op":"create","peer":A,"title":"Hidden","about":"Invite only","visible":false},
            read,create,read,{"op":"seedState","ids":null},create,read,create,create,create,{"op":"create","peer":404,"title":"Missing","visible":true}]),
        json!([
            OWNER,
            ids,
            OWNER,
            ids,
            channel_id(72),
            null,
            "generic",
            "adminRequired",
            "generic",
            "generic"
        ]),
        json!({(method):[hidden,visible,visible,visible,visible,visible]}),
    )]);
}

#[test]
fn create_encodes_empty_about_independently_of_visibility_and_handles_long_utf8_titles() {
    let method = "communities.create";
    let mut cases = Vec::new();
    for (visible, about, flags, length) in [(true, Some(""), 1, 253), (false, None, 2, 254)] {
        let title = "é".repeat(length / 2) + if length % 2 == 0 { "" } else { "a" };
        let request = [
            words(&[0xa63859ec, flags]),
            text(&title),
            about.map(text).unwrap_or_default(),
            user(11),
        ]
        .concat();
        cases.push(scenario(json!([person(11)]),json!({(method):[updates(&[community(71,"New",false)])]}),
            json!([{"op":"seedState","ids":[]},{"op":"create","peer":11,"title":title,"about":about,"visible":visible},{"op":"state"}]),
            json!([OWNER,[OWNER]]),json!({(method):[request]})));
    }
    check(cases);
}

#[test]
fn toggle_distinguishes_visibility_unlink_pending_admin_limit_and_server_errors() {
    let visible = json!({"op":"toggle","community":OWNER,"peer":A,"visible":true});
    let payloads = [1, 2, 4, 1, 1, 1, 1, 1].map(|flags| operation(0x736dcfea, flags, room(81)));
    check(vec![scenario(
        json!([community_peer(71, None), channel(81, None)]),
        json!({(TOGGLE):[ok(),no(),ok(),"COMMUNITY_REQUEST_CREATED",ADMIN,LIMIT,"PEER_ID_INVALID",{"code":406,"error":ADMIN}]}),
        json!([visible,{"op":"toggle","community":OWNER,"peer":A,"visible":false},{"op":"toggle","community":OWNER,"peer":A},
            visible,visible,visible,visible,visible,{"op":"toggle","community":OWNER,"peer":404},{"op":"toggle","community":404,"peer":A}]),
        json!([
            "completed",
            "completed",
            "completed",
            "requestCreated",
            "adminRequired",
            "peersTooMuch",
            "generic",
            ["serverProvided", ADMIN],
            "generic",
            "generic"
        ]),
        json!({(TOGGLE):payloads}),
    )]);
}

#[test]
fn unlink_clears_channel_and_user_links_only_after_rpc_success_and_preserves_pending_count() {
    let other = group_id(6);
    let group = json!({"kind":"group","id":other,"title":"Group","members":6,"date":0});
    let cache = json!({"op":"cache","community":OWNER});
    let links = [A, 11, other].map(|id| linked(id, Some(true), false));
    let unlink = |peer| json!({"op":"unlink","community":OWNER,"peer":peer});
    let read = |peer| json!({"op":"linked","peer":peer});
    let requests = [room(81), room(81), user(11), words(&[0x35a95cb9, 6, 0])]
        .map(|peer| operation(0x736dcfea, 4, peer));
    check(vec![scenario(
        json!([community_peer(71,None),channel(81,Some(OWNER)),{"kind":"user","id":11,"linked":OWNER},group]),
        json!({(TOGGLE):[ADMIN,ok(),ok(),ok()]}),
        json!([{"op":"seedCache","community":OWNER,"links":links,"pending":9},unlink(A),read(A),cache,unlink(A),read(A),read(11),cache,
               unlink(11),unlink(other),read(A),read(11),cache]),
        json!([
            "adminRequired",
            OWNER,
            [
                [[A, true, false], [11, true, false], [other, true, false]],
                9
            ],
            "completed",
            null,
            OWNER,
            [[[11, true, false], [other, true, false]], 9],
            "completed",
            "completed",
            null,
            null,
            [[], 9]
        ]),
        json!({(TOGGLE):requests}),
    )]);
}

#[test]
fn individual_and_bulk_approval_differ_on_server_provided_errors() {
    let replies = json!([ok(),ok(),ADMIN,LIMIT,"UNKNOWN",{"code":406,"error":"Reason"}]);
    let mut cases = Vec::new();
    for (method, op, constructor, peer, error, missing_owner, missing_peer) in [
        (
            APPROVE,
            "approve",
            0x8c8219a8_u32,
            user(11),
            json!(["serverProvided", "Reason"]),
            OWNER,
            404,
        ),
        (
            ALL,
            "approveAll",
            0xbfe3dd3d,
            vec![],
            json!("generic"),
            404,
            11,
        ),
    ] {
        let approve = json!({"op":op,"community":OWNER,"peer":11,"approve":true});
        let requests = [0, 1, 0, 0, 0, 0].map(|flags| operation(constructor, flags, peer.clone()));
        cases.push(scenario(json!([community_peer(71,None),person(11)]),json!({(method):replies}),
            json!([approve,{"op":op,"community":OWNER,"peer":11,"approve":false},approve,approve,approve,approve,
                {"op":op,"community":missing_owner,"peer":missing_peer,"approve":true}]),
            json!(["completed","completed","adminRequired","peersTooMuch","generic",error,"generic"]),json!({(method):requests})));
    }
    check(cases);
}

#[test]
fn banning_and_unbanning_emit_a_value_for_both_boolean_replies() {
    let method = "communities.toggleParticipantBanned";
    let ban = json!({"op":"ban","community":OWNER,"peer":11,"banned":true});
    let requests = [0, 1, 0, 0].map(|flags| operation(0x9967ad0f, flags, user(11)));
    check(vec![scenario(
        json!([community_peer(71, None), person(11)]),
        json!({(method):[ok(),no(),ADMIN,"UNKNOWN"]}),
        json!([ban,{"op":"ban","community":OWNER,"peer":11,"banned":false},ban,ban,{"op":"ban","community":OWNER,"peer":404,"banned":true}]),
        json!(["value", "value", "adminRequired", "generic", "generic"]),
        json!({(method):requests}),
    )]);
}

#[test]
fn expanding_restores_only_rooms_outside_other_collapsed_communities() {
    let method = "communities.toggleCommunityCollapsedInDialogs";
    let other = channel_id(72);
    let links = [
        linked(A, Some(true), false),
        linked(B, Some(false), false),
        linked(A, None, false),
        linked(channel_id(999), Some(true), false),
    ];
    let hidden = |peer| json!({"op":"hidden","peer":peer});
    let groups = json!({"op":"groups","ids":[A,B]});
    let collapse = json!({"op":"collapse","community":OWNER,"collapsed":true});
    let requests = [1, 0, 1].map(|flag| operation(0xd766e3ea, flag, vec![]));
    check(vec![scenario(
        json!([
            community_peer(71, Some(false)),
            community_peer(72, Some(true)),
            channel(81, Some(OWNER)),
            channel(82, Some(other))
        ]),
        json!({(method):[updates(&[]),updates(&[]),ADMIN]}),
        json!([{"op":"seedCache","community":OWNER,"links":links},{"op":"include","peer":A,"group":0,"timestamp":15},
        hidden(A),hidden(B),collapse,hidden(A),groups,{"op":"collapse","community":OWNER,"collapsed":false},groups,hidden(A),hidden(B),
        collapse,{"op":"collapse","community":404,"collapsed":true},{"op":"community","community":OWNER}]),
        json!([
            false,
            true,
            "completed",
            true,
            [null, null],
            "completed",
            [0, null],
            false,
            true,
            "generic",
            "generic",
            ["Community", false]
        ]),
        json!({(method):requests}),
    )]);
}

fn row(id: i64, requester: i64, date: u32, visible: bool) -> Vec<u8> {
    [
        words(&[0x7beafa85, u32::from(visible), 0xa2a5371e]),
        long(id),
        long(requester),
        words(&[date]),
    ]
    .concat()
}
fn page(
    rows: &[Vec<u8>],
    total: u32,
    next: Option<&str>,
    chats: &[Vec<u8>],
    users: &[i64],
) -> Vec<u8> {
    let users = users.iter().map(|&id| empty_user(id)).collect::<Vec<_>>();
    [
        words(&[0x2244afad, u32::from(next.is_some()), total]),
        vector(rows),
        next.map(text).unwrap_or_default(),
        vector(chats),
        vector(&users),
    ]
    .concat()
}
fn request(community: i64, offset: &str, limit: u32) -> Vec<u8> {
    [
        words(&[0x93773344]),
        owner(community),
        text(offset),
        words(&[limit]),
    ]
    .concat()
}
fn state(rows: Value, peers: &[i64], more: bool, count: i32) -> Value {
    json!([rows, peers, false, true, more, count])
}

#[test]
fn link_requests_and_joined_chats_keep_unresolved_ids_but_resolve_distinct_peer_sets() {
    let method = "communities.getParticipantJoinedChats";
    let missing = channel_id(99);
    let results = page(
        &[
            row(81, 11, 90, true),
            row(82, 12, 85, false),
            row(99, 404, 80, true),
        ],
        31,
        Some("next"),
        &[community(82, "Fetched", false)],
        &[12, 13],
    );
    let chats = [
        words(&[0x8d78512a]),
        vector(&[long(83), long(99)]),
        vector(&[long(81), long(83)]),
        vector(&[community(83, "Joined", false)]),
        vector(&[empty_user(14)]),
    ]
    .concat();
    let joined = |peer| json!({"op":"chats","community":OWNER,"peer":peer});
    let empty = json!([0, [], null, []]);
    let chats_request = [words(&[0xf87eabab]), owner(71), user(11)].concat();
    check(vec![scenario(
        json!([community_peer(71, None), person(11), channel(81, None)]),
        json!({(REQUESTS):[results,ADMIN],(method):[chats,ADMIN]}),
        json!([{"op":"requests","community":OWNER,"offset":"start","limit":12},{"op":"community","community":B},{"op":"peer","peer":13},
        {"op":"requests","community":OWNER,"limit":5},{"op":"requests","community":404,"limit":5},
        joined(11),{"op":"peer","peer":14},joined(11),joined(404)]),
        json!([
            [
                31,
                [
                    [A, 11, 90, true],
                    [B, 12, 85, false],
                    [missing, 404, 80, true]
                ],
                "next",
                [11, 12, 13, A, B]
            ],
            ["Fetched", false],
            13,
            empty,
            empty,
            [[C, missing], [A, C], [A, C]],
            14,
            [[], [], []],
            [[], [], []]
        ]),
        json!({(REQUESTS):[request(71,"start",12),request(71,"",5)],(method):[chats_request,chats_request]}),
    )]);
}

#[test]
fn context_retries_the_same_offset_deduplicates_and_moderates_without_overwriting_existing_links() {
    let first = page(
        &[
            row(81, 11, 90, true),
            row(82, 12, 86, false),
            row(81, 12, 81, false),
        ],
        9,
        Some("more"),
        &[],
        &[],
    );
    let last = page(
        &[row(82, 11, 70, true), row(83, 12, 65, true)],
        100,
        None,
        &[],
        &[],
    );
    let read = json!({"op":"page"});
    let a = json!([A, 11, 90, true]);
    let b = json!([B, 12, 86, false]);
    let c = json!([C, 12, 65, true]);
    let initial = state(json!([a, b]), &[11, 12, A, B], true, 9);
    let peers = &[11, 12, A, B, C];
    let actions = json!([{"op":"seedCache","community":OWNER,"pending":9,"links":[linked(A,Some(false),true)]},
        {"op":"open","community":OWNER,"limit":17},read,{"op":"stored","community":OWNER,"waitCount":9},
        {"op":"more","limit":21},read,{"op":"more","limit":22},read,{"op":"more","limit":23},read,
        {"op":"moderate","index":0,"approve":true},read,{"op":"wait","method":APPROVE,"count":1},{"op":"cache","community":OWNER,"waitPending":2},
        {"op":"moderate","index":0,"approve":false},read,{"op":"wait","method":APPROVE,"count":2},
        {"op":"moderate","approve":true},read,{"op":"wait","method":ALL,"count":1},
        {"op":"cache","community":OWNER,"waitPending":0},{"op":"stored","community":OWNER,"waitCount":0}]);
    let complete = state(json!([a, b, c]), peers, false, 3);
    let trace = json!([initial,{"peerIds":[A,B],"requestedByIds":[11,12],"dates":[90,86],"visibility":[1,0],"count":9},
        initial,complete,complete,state(json!([b,c]),peers,false,2),[[[A,false,true]],2],
        state(json!([c]),peers,false,1),state(json!([]),peers,false,0),[[[A,false,true],[C,true,false]],0],
        {"peerIds":[],"requestedByIds":[],"dates":[],"visibility":[],"count":0}]);
    let (mut input, expected) = scenario(
        json!([
            community_peer(71, None),
            channel(81, None),
            channel(82, None),
            channel(83, None),
            person(11),
            person(12)
        ]),
        json!({(REQUESTS):[first,ADMIN,last]}),
        actions,
        trace,
        json!({(REQUESTS):[request(71,"",17),request(71,"more",21),request(71,"more",22)],
            (APPROVE):[operation(0x8c8219a8,0,room(81)),operation(0x8c8219a8,1,room(82))],(ALL):[operation(0xbfe3dd3d,0,vec![])]}),
    );
    input["routes"] = json!({(APPROVE):ok(),(ALL):ok()});
    check(vec![(input, expected)]);
}

fn cache() -> Value {
    json!({"peerIds":[A],"requestedByIds":[11],"dates":[90],"visibility":[1],"count":8})
}

#[test]
fn valid_cache_survives_errors_while_malformed_rows_or_missing_peers_require_reload() {
    let other = channel_id(72);
    let fresh = page(&[row(81, 11, 100, false)], 40, None, &[], &[]);
    let mut cases = Vec::new();
    for (key, value) in [
        ("requestedByIds", json!([])),
        ("dates", json!([])),
        ("visibility", json!([])),
        ("peerIds", json!([B])),
        ("requestedByIds", json!([404])),
    ] {
        let mut invalid = cache();
        invalid[key] = value;
        let read = json!({"op":"page"});
        cases.push(scenario(json!([community_peer(71,None),community_peer(72,None),channel(81,None),person(11)]),
                json!({(REQUESTS):[ADMIN,ADMIN,fresh]}),
                json!([{"op":"seedRequests","community":OWNER,"entry":cache()},{"op":"seedRequests","community":other,"entry":invalid},
                {"op":"open","community":OWNER,"limit":10},read,{"op":"open","community":other,"limit":11},read,
                {"op":"reload","limit":31},read,{"op":"stored","community":other,"waitCount":1}]),
                json!([state(json!([[A,11,90,true]]),&[11,A],true,8),state(json!([]),&[],false,0),
                    state(json!([[A,11,100,false]]),&[11,A],false,1),{"peerIds":[A],"requestedByIds":[11],"dates":[100],"visibility":[0],"count":1}]),
                json!({(REQUESTS):[request(71,"",10),request(72,"",11),request(72,"",31)]})));
    }
    check(cases);
}

#[test]
fn request_cache_caps_persisted_rows_at_one_hundred_without_truncating_live_state() {
    let mut cases = Vec::new();
    for count in [99_u32, 100, 101] {
        let ids: Vec<_> = (0..count).map(|i| channel_id(200 + i64::from(i))).collect();
        let rows: Vec<_> = (0..count)
            .map(|i| row(200 + i64::from(i), 11, 900 + i, i % 2 == 0))
            .collect();
        let live: Vec<_> = ids
            .iter()
            .enumerate()
            .map(|(i, id)| json!([id, 11, 900 + i, i % 2 == 0]))
            .collect();
        let n = count.min(100) as usize;
        let stored = json!({"peerIds":&ids[..n],"requestedByIds":vec![11;n],"dates":(900..900+n).collect::<Vec<_>>(),
            "visibility":(0..n).map(|i|usize::from(i%2==0)).collect::<Vec<_>>(),"count":count});
        cases.push(scenario(json!([community_peer(71,None),person(11)]),json!({(REQUESTS):[page(&rows,300,None,&[],&[])]}),
            json!([{"op":"open","community":OWNER,"limit":110},{"op":"page"},{"op":"stored","community":OWNER,"waitCount":count}]),
            json!([state(json!(live),&[11],false,count as i32),stored]),json!({(REQUESTS):[request(71,"",110)]})));
    }
    check(cases);
}
