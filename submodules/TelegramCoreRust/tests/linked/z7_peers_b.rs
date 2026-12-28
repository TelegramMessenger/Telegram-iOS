use serde_json::{json, Value};

type Bytes = Vec<u8>;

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

fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}

fn api_chat(id: i64, migrated_to: Option<i64>) -> Bytes {
    let flags: u32 = if migrated_to.is_some() { 1 << 6 } else { 0 };
    let mut parts = vec![
        words(&[0x41cbf256, flags]),
        long(id),
        text("Grp"),
        words(&[0x37c1011c, 5, 100, 1]),
    ];
    if let Some(ch_id) = migrated_to {
        parts.push(join(&[
            words(&[0xf35aec28]),
            long(ch_id),
            long(ch_id + 2000),
        ]));
    }
    join(&parts)
}

fn api_channel(id: i64, broadcast: bool) -> Bytes {
    let flags: u32 = (1 << 13) | if broadcast { 1 << 5 } else { 1 << 8 };
    join(&[
        words(&[0x7ad15240, flags, 0]),
        long(id),
        long(id + 2000),
        text("Ch"),
        words(&[0x37c1011c, 100]),
    ])
}

fn api_bot(id: i64) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 3 | (1 << 14), 0]),
        long(id),
        long(id + 1000),
        text("Bot"),
        words(&[1]),
    ])
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z7_peers_b", &[input])
        .pop()
        .unwrap()
}

#[test]
fn ad_peers_non_channel_assign_nil_and_empty_token_user() {
    let sp = join(&[
        words(&[0xc69708d3, 0]),
        text("rid"),
        words(&[0x36c6019a]),
        long(70),
    ]);
    let ad_reply = join(&[
        words(&[0xeb032884]),
        vector(&[sp]),
        vector(&[api_chat(70, None)]),
        vector(&[]),
    ]);
    let empty_user = join(&[words(&[0xd3bc4b7a]), long(99)]);
    let actual = run(json!({
        "kind": "ad_assign_secret_token",
        "adReply": ad_reply,
        "assignReply": words(&[0x5097fa34]),
        "emptyUser": empty_user
    }));
    assert_eq!(
        actual,
        json!({
            "adPeers": [[(1i64 << 32) | 70, null]],
            "assign": "assigned",
            "tokenErr": "ok"
        })
    );
}

#[test]
fn channel_and_app_recommendations_missing_cache_nil_timestamp_and_empty_channel() {
    let chats_reply = join(&[words(&[0x64ff9fd5]), vector(&[])]);
    let apps_reply = join(&[words(&[0x1991b13b, 0]), vector(&[])]);
    let actual = run(json!({
        "kind": "recommendations",
        "chatsReply": chats_reply,
        "appsReply": apps_reply
    }));
    assert_eq!(
        actual,
        json!({
            "reqChOk": true,
            "reqAppsOk": true,
            "emptyRecNil": true,
            "chReqs": 1,
            "appReqs": 1
        })
    );
}

#[test]
fn communities_unlink_and_early_update_all_without_cached_data() {
    let reqs_reply = join(&[
        words(&[0x2244afad, 0, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]);
    let actual = run(json!({
        "kind": "communities",
        "boolTrue": words(&[0x997275b5]),
        "reqsReply": reqs_reply
    }));
    assert_eq!(
        actual,
        json!({
            "unlinkOk": true,
            "chLinkedAfter": false,
            "toggleAllCount": 1
        })
    );
}

#[test]
fn search_group_members_and_scoped_search_peers_filters_and_skips_migrated_group() {
    let peer_chat = |id: i64| join(&[words(&[0x36c6019a]), long(id)]);
    let peer_ch = |id: i64| join(&[words(&[0xa2a5371e]), long(id)]);
    let peer_u = |id: i64| join(&[words(&[0x59511722]), long(id)]);
    let search_channels = join(&[
        words(&[0xb3134d9d]),
        vector(&[]),
        vector(&[peer_chat(11), peer_ch(12)]),
        vector(&[api_chat(11, Some(99)), api_channel(12, true)]),
        vector(&[]),
    ]);
    let search_groups = join(&[
        words(&[0xb3134d9d]),
        vector(&[peer_ch(13), peer_chat(14)]),
        vector(&[]),
        vector(&[api_channel(13, false), api_chat(14, None)]),
        vector(&[]),
    ]);
    let search_bots = join(&[
        words(&[0xb3134d9d]),
        vector(&[peer_u(15)]),
        vector(&[]),
        vector(&[]),
        vector(&[api_bot(15)]),
    ]);
    let actual = run(json!({
        "kind": "search_members_and_peers",
        "searchChannels": search_channels,
        "searchGroups": search_groups,
        "searchBots": search_bots
    }));
    assert_eq!(
        actual,
        json!({
            "memberEmissions": [[5], [5], [5]],
            "chResults": [12],
            "grpMy": [13, 14],
            "botMy": [15]
        })
    );
}

#[test]
fn preload_share_theme_ignores_resource_fetch_error() {
    let actual = run(json!({"kind": "share_theme_fetch_error"}));
    assert_eq!(actual, json!(true));
}
