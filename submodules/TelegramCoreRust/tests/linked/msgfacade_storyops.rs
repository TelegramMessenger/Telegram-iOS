use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ME: i64 = 1000;
const USER: i64 = 301;
const BOT: i64 = 302;
const UNKNOWN: i64 = 999;
const CHANNEL_ID: i64 = 401;
const CHANNEL: i64 = (2 << 32) + CHANNEL_ID;
const BOOL_TRUE: u32 = 0x997275b5;
const BOOL_FALSE: u32 = 0xbc799737;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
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

fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}

fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}

fn ints(values: &[u32]) -> Bytes {
    vector(&values.iter().map(|x| words(&[*x])).collect::<Vec<_>>())
}

fn user_peer(id: i64) -> Bytes {
    join(&[words(&[0xdde8a54c]), long(id), long(id + 1000)])
}

fn channel_peer() -> Bytes {
    join(&[
        words(&[0x27bcbbfc]),
        long(CHANNEL_ID),
        long(CHANNEL_ID + 2000),
    ])
}

fn self_peer() -> Bytes {
    words(&[0x7da07ec9])
}

fn input_user(id: i64) -> Bytes {
    join(&[words(&[0xf21158c6]), long(id), long(id + 1000)])
}

fn boolean(value: bool) -> Bytes {
    words(&[if value { BOOL_TRUE } else { BOOL_FALSE }])
}

fn everyone() -> Bytes {
    vector(&[words(&[0x184b35ce])])
}

fn updates() -> Bytes {
    join(&[
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[0, 0]),
    ])
}

fn story_views(views: u32, reactions: u32) -> Bytes {
    words(&[0x1f68f201, 16, views, reactions])
}

fn story(id: u32) -> Bytes {
    let photo = join(&[
        words(&[0xfb197a65, 0]),
        long(70),
        long(71),
        text(""),
        words(&[1]),
        vector(&[join(&[
            words(&[0x75c78e60]),
            text("x"),
            words(&[100, 100, 10]),
        ])]),
        words(&[2]),
    ]);
    join(&[
        words(&[0x63c3dd0a, 0, 1]),
        vector(&[join(&[
            words(&[0x53a1f8f1, 8, id, 100, 2000000000, 0xe216eb63, 1]),
            photo,
            story_views(5, 2),
        ])]),
        vector(&[]),
        vector(&[]),
    ])
}

fn by_id(peer: Bytes, ids: &[u32]) -> Bytes {
    join(&[words(&[0x5774ca74]), peer, ints(ids)])
}

fn views_request(ids: &[u32]) -> Bytes {
    join(&[words(&[0x28e16cc8]), channel_peer(), ints(ids)])
}

fn views_reply(views: u32, reactions: u32) -> Bytes {
    join(&[
        words(&[0xde9eed1d]),
        vector(&[story_views(views, reactions)]),
        vector(&[]),
    ])
}

fn peer(id: i64, kind: &str) -> Value {
    json!(["peer", id, kind])
}

fn done() -> Value {
    json!({"values":[],"end":"done"})
}

fn value(value: Value) -> Value {
    json!({"values":[value],"end":"done"})
}

fn failed(error: &str) -> Value {
    json!({"values":[],"end":error})
}

fn fetched() -> Value {
    value(json!([7, 100, 2000000000, 5, false, ""]))
}

struct Case {
    replies: Value,
    steps: Vec<Value>,
    trace: Vec<Value>,
    payloads: Value,
    random: Vec<(&'static str, usize, usize)>,
}

fn case(replies: Value, steps: Vec<Value>, trace: Vec<Value>, payloads: Value) -> Case {
    Case {
        replies,
        steps,
        trace,
        payloads,
        random: Vec::new(),
    }
}

fn run(cases: Vec<Case>) {
    super::require_linked_backend();
    let inputs: Vec<Value> = cases
        .iter()
        .map(|case| {
            json!({"replies":case.replies,"steps":case.steps,
                "methods":case.payloads.as_object().unwrap().keys().collect::<Vec<_>>()})
        })
        .collect();
    let actual = crate::common::batch("linked-msgfacade_storyops", &inputs);
    for (index, (mut actual, case)) in actual.into_iter().zip(cases).enumerate() {
        for (method, request, offset) in &case.random {
            let bytes = actual["payloads"][*method][*request]
                .as_array_mut()
                .unwrap();
            for byte in &mut bytes[*offset..*offset + 8] {
                *byte = json!(0);
            }
        }
        assert_eq!(
            actual,
            json!({"trace":case.trace,"payloads":case.payloads}),
            "case {index}"
        );
    }
}

#[test]
fn stories_are_fetched_refreshed_and_polled_by_id() {
    run(vec![case(
        json!({
            "stories.getStoriesByID":[story(7), "OTHER", "OTHER"],
            "stories.getPeerStories":["OTHER"]
        }),
        vec![
            peer(CHANNEL, "channel"),
            peer(USER, "user"),
            json!(["getStory", CHANNEL, 7]),
            json!(["stored", CHANNEL, 7]),
            json!(["getStory", CHANNEL, 8]),
            json!(["getStory", UNKNOWN, 8]),
            json!(["refresh", CHANNEL, [0, -1]]),
            json!(["refresh", UNKNOWN, [1]]),
            json!(["refresh", CHANNEL, [3, 3]]),
            json!(["pollLive", USER]),
            json!(["pollLive", UNKNOWN]),
        ],
        vec![
            fetched(),
            json!([5, 2, null, false]),
            value(Value::Null),
            value(Value::Null),
            done(),
            done(),
            done(),
            value(Value::Null),
            value(Value::Null),
        ],
        json!({
            "stories.getStoriesByID":[
                by_id(channel_peer(), &[7]), by_id(channel_peer(), &[8]), by_id(channel_peer(), &[3])],
            "stories.getPeerStories":[join(&[words(&[0x2c4ada50]), user_peer(USER)])]
        }),
    )]);
}

#[test]
fn view_refresh_applies_counts_unless_a_reaction_is_pending() {
    let reaction = join(&[
        words(&[0x7fd736b2, 0]),
        channel_peer(),
        words(&[7, 0x1b2286b8]),
        text("x"),
    ]);
    run(vec![
        case(
            json!({
                "stories.getStoriesByID":[story(7)],
                "stories.getStoriesViews":[views_reply(9, 4), "OTHER"]
            }),
            vec![
                peer(CHANNEL, "channel"),
                peer(USER, "user"),
                json!(["getStory", CHANNEL, 7]),
                json!(["refreshViews", USER, [7]]),
                json!(["refreshViews", CHANNEL, [0]]),
                json!(["refreshViews", ME, []]),
                json!(["refreshViews", CHANNEL, [7, 7, -1]]),
                json!(["stored", CHANNEL, 7]),
                json!(["refreshViews", CHANNEL, [7]]),
                json!(["stored", CHANNEL, 7]),
            ],
            vec![
                fetched(),
                done(),
                done(),
                done(),
                done(),
                json!([9, 4, null, false]),
                done(),
                json!([9, 4, null, false]),
            ],
            json!({"stories.getStoriesViews":[views_request(&[7]), views_request(&[7])]}),
        ),
        case(
            json!({
                "stories.getStoriesByID":[story(7)],
                "stories.getStoriesViews":[views_reply(9, 4)]
            }),
            vec![
                peer(CHANNEL, "channel"),
                json!(["getStory", CHANNEL, 7]),
                json!(["holdRefresh", CHANNEL, [7]]),
                json!(["awaitRequest", "stories.getStoriesByID", 2]),
                json!(["refreshViews", CHANNEL, [7]]),
                json!(["stored", CHANNEL, 7]),
            ],
            vec![fetched(), done(), json!([9, 4, null, false])],
            json!({
                "stories.getStoriesByID":[by_id(channel_peer(), &[7]), by_id(channel_peer(), &[7])],
                "stories.getStoriesViews":[views_request(&[7])]
            }),
        ),
        case(
            json!({
                "stories.getStoriesByID":[story(7)],
                "stories.getStoriesViews":[views_reply(9, 4)]
            }),
            vec![
                peer(CHANNEL, "channel"),
                json!(["getStory", CHANNEL, 7]),
                json!(["holdReact", CHANNEL, 7, "x"]),
                json!(["awaitRequest", "stories.sendReaction", 1]),
                json!(["stored", CHANNEL, 7]),
                json!(["refreshViews", CHANNEL, [7]]),
                json!(["stored", CHANNEL, 7]),
            ],
            vec![
                fetched(),
                json!([5, 3, "x", false]),
                done(),
                json!([5, 3, "x", false]),
            ],
            json!({
                "stories.sendReaction":[reaction],
                "stories.getStoriesViews":[views_request(&[7])]
            }),
        ),
    ]);
}

#[test]
fn reactions_and_stars_change_the_stored_story() {
    let reaction =
        |tail: Bytes| join(&[words(&[0x7fd736b2, 0]), channel_peer(), words(&[7]), tail]);
    run(vec![
        case(
            json!({
                "stories.getStoriesByID":[story(7)],
                "stories.sendReaction":["STORY_NOT_MODIFIED", "STORY_NOT_MODIFIED"]
            }),
            vec![
                peer(CHANNEL, "channel"),
                json!(["getStory", CHANNEL, 7]),
                json!(["react", UNKNOWN, 7, "x"]),
                json!(["react", CHANNEL, 0, "x"]),
                json!(["react", CHANNEL, 7, "stars"]),
                json!(["react", CHANNEL, 7, "x"]),
                json!(["stored", CHANNEL, 7]),
                json!(["reactFrom", CHANNEL, 7, null, "x"]),
                json!(["stored", CHANNEL, 7]),
            ],
            vec![
                fetched(),
                done(),
                done(),
                done(),
                done(),
                json!([5, 3, "x", false]),
                done(),
                json!([5, 2, null, false]),
            ],
            json!({"stories.sendReaction":[
                reaction(join(&[words(&[0x1b2286b8]), text("x")])),
                reaction(words(&[0x79f5d419]))]}),
        ),
        case(
            json!({"stories.getStoriesByID":[story(7)]}),
            vec![
                peer(CHANNEL, "channel"),
                json!(["getStory", CHANNEL, 7]),
                json!(["stars", CHANNEL, 7, 0]),
                json!(["stars", CHANNEL, 0, 5]),
                json!(["stars", UNKNOWN, 7, 5]),
                json!(["stored", CHANNEL, 7]),
                json!(["stars", CHANNEL, 7, 5]),
                json!(["stored", CHANNEL, 7]),
            ],
            vec![
                fetched(),
                done(),
                done(),
                done(),
                json!([5, 2, null, false]),
                done(),
                json!([5, 3, "stars", false]),
            ],
            json!({"stories.sendReaction":[],"messages.sendPaidStoryReaction":[]}),
        ),
    ]);
}

#[test]
fn stories_are_pinned_marked_exported_and_deleted() {
    let toggle = |pinned: bool| {
        join(&[
            words(&[0x9a75a1ef]),
            channel_peer(),
            ints(&[7]),
            boolean(pinned),
        ])
    };
    let top = join(&[words(&[0x0b297e9b]), channel_peer(), ints(&[5, 6])]);
    let delete = join(&[words(&[0xae59db5f]), channel_peer(), ints(&[7, 8])]);
    let increment = join(&[words(&[0xb2028afb]), channel_peer(), ints(&[7])]);
    let export = join(&[words(&[0x7b8def20]), channel_peer(), words(&[7])]);
    run(vec![
        case(
            json!({
                "stories.getStoriesByID":[story(7)],
                "stories.togglePinned":[ints(&[7]), ints(&[7]), "OTHER"],
                "stories.deleteStories":[ints(&[7, 8]), "OTHER"]
            }),
            vec![
                peer(CHANNEL, "channel"),
                json!(["getStory", CHANNEL, 7]),
                json!(["pin", CHANNEL, [[7, 7]], true]),
                json!(["stored", CHANNEL, 7]),
                json!(["pin", CHANNEL, [[7, 7]], false]),
                json!(["stored", CHANNEL, 7]),
                json!(["pin", CHANNEL, [[7, 7]], true]),
                json!(["pin", CHANNEL, [[8, 7]], true]),
                json!(["pin", CHANNEL, [], true]),
                json!(["pin", UNKNOWN, [[7, 7]], true]),
                json!(["delete", CHANNEL, []]),
                json!(["delete", UNKNOWN, [7]]),
                json!(["delete", CHANNEL, [7, 7, 8]]),
                json!(["stored", CHANNEL, 7]),
                json!(["delete", CHANNEL, [7, 8]]),
            ],
            vec![
                fetched(),
                done(),
                json!([5, 2, null, true]),
                done(),
                json!([5, 2, null, false]),
                failed("generic"),
                failed("generic"),
                done(),
                failed("generic"),
                done(),
                failed("generic"),
                done(),
                Value::Null,
                failed("generic"),
            ],
            json!({
                "stories.togglePinned":[toggle(true), toggle(false), toggle(true)],
                "stories.deleteStories":[delete, delete]
            }),
        ),
        case(
            json!({
                "stories.togglePinnedToTop":[boolean(true), boolean(false), "OTHER"],
                "stories.incrementStoryViews":[boolean(true), "OTHER"],
                "stories.exportStoryLink":[join(&[words(&[0x3fc9053b]), text("https://t.me/s/7")]), "OTHER"]
            }),
            vec![
                peer(CHANNEL, "channel"),
                json!(["pinTop", CHANNEL, [5, 5, 6]]),
                json!(["pinTop", CHANNEL, [5, 6]]),
                json!(["pinTop", CHANNEL, [5, 6]]),
                json!(["pinTop", UNKNOWN, [5]]),
                json!(["seen", CHANNEL, 7, true]),
                json!(["seen", CHANNEL, 7, true]),
                json!(["seen", UNKNOWN, 7, true]),
                json!(["seen", CHANNEL, 7, false]),
                json!(["exportLink", CHANNEL, 7]),
                json!(["exportLink", CHANNEL, 7]),
                json!(["exportLink", UNKNOWN, 7]),
            ],
            vec![
                done(),
                failed("generic"),
                failed("generic"),
                failed("generic"),
                done(),
                done(),
                done(),
                done(),
                value(json!("https://t.me/s/7")),
                value(Value::Null),
                value(Value::Null),
            ],
            json!({
                "stories.togglePinnedToTop":[top, top, top],
                "stories.incrementStoryViews":[increment, increment],
                "stories.exportStoryLink":[export, export]
            }),
        ),
    ]);
}

#[test]
fn upload_availability_and_pending_uploads_are_reported() {
    let can = |peer: Bytes| join(&[words(&[0x30eb63f0]), peer]);
    let count = join(&[words(&[0xc387c04e, 3])]);
    run(vec![
        case(
            json!({"stories.canSendStory":[
                count, "STORY_SEND_FLOOD_WEEKLY_1", "STORY_SEND_FLOOD_MONTHLY_1",
                "PREMIUM_ACCOUNT_REQUIRED", "STORIES_TOO_MUCH", "BOOSTS_REQUIRED", "OTHER"]}),
            vec![
                peer(CHANNEL, "channel"),
                json!(["canUpload", ["mine"]]),
                json!(["canUpload", ["peer", CHANNEL]]),
                json!(["canUpload", ["mine"]]),
                json!(["canUpload", ["mine"]]),
                json!(["canUpload", ["mine"]]),
                json!(["canUpload", ["mine"]]),
                json!(["canUpload", ["mine"]]),
                json!(["canUpload", ["peer", UNKNOWN]]),
                json!(["canUpload", ["bot", BOT]]),
            ],
            vec![
                value(json!("available(remainingCount: 3)")),
                value(json!("weeklyLimit")),
                value(json!("monthlyLimit")),
                value(json!("premiumRequired")),
                value(json!("expiringLimit")),
                value(json!("channelBoostRequired")),
                value(json!("unknownLimit")),
                value(json!("unknownLimit")),
                value(json!("unknownLimit")),
            ],
            json!({"stories.canSendStory":[
                can(self_peer()), can(channel_peer()), can(self_peer()), can(self_peer()),
                can(self_peer()), can(self_peer()), can(self_peer())]}),
        ),
        case(
            json!({}),
            vec![
                json!(["uploads"]),
                json!(["upload", ["mine"], "one", true, false, 86400, 42]),
                json!(["upload", ["peer", CHANNEL], "two", false, true, 60, 43]),
                json!(["uploads"]),
            ],
            vec![
                json!([]),
                value(json!(true)),
                value(json!(true)),
                json!([
                    ["one", true, false, 86400, 42, [3], true],
                    ["two", false, true, 60, 43, [3], false]
                ]),
            ],
            json!({"stories.sendStory":[]}),
        ),
    ]);
}

#[test]
fn livestreams_and_story_edits_send_their_privacy() {
    let start = |flags: u32, peer: Bytes, enabled: bool, stars: Option<i64>| {
        join(&[
            words(&[0xd069ccde, flags]),
            peer,
            everyone(),
            long(0),
            boolean(enabled),
            stars.map(long).unwrap_or_default(),
        ])
    };
    let edit = |flags: u32, tail: Vec<Bytes>| {
        join(&[
            words(&[0x2c63a72b, flags]),
            user_peer(USER),
            words(&[5]),
            join(&tail),
        ])
    };
    let caption = edit(2, vec![text("t"), vector(&[])]);
    let privacy = join(&[
        words(&[0x2c63a72b, 4]),
        self_peer(),
        words(&[5]),
        everyone(),
    ]);
    let mut live = case(
        json!({"stories.startLive":[updates(), "OTHER"]}),
        vec![
            peer(CHANNEL, "channel"),
            peer(USER, "user"),
            json!(["golive", CHANNEL, true, true, true, 5]),
            json!(["golive", USER, false, false, false, null]),
        ],
        vec![value(Value::Null), value(Value::Null)],
        json!({"stories.startLive":[
            start(240, channel_peer(), true, Some(5)),
            start(64, self_peer(), false, None)]}),
    );
    live.random = vec![("stories.startLive", 0, 40), ("stories.startLive", 1, 24)];
    run(vec![
        live,
        case(
            json!({"stories.editStory":[
                updates(), "STORY_NOT_MODIFIED", "OTHER", updates(),
                updates(), "STORY_NOT_MODIFIED", "OTHER"]}),
            vec![
                peer(USER, "user"),
                json!(["edit", USER, 5, "t"]),
                json!(["edit", USER, 5, "t"]),
                json!(["edit", USER, 5, "t"]),
                json!(["edit", USER, 5, null]),
                json!(["edit", UNKNOWN, 5, "t"]),
                json!(["editPrivacy", 5]),
                json!(["editPrivacy", 5]),
                json!(["editPrivacy", 5]),
            ],
            vec![
                value(json!(["completed", 5])),
                value(json!(["completed", 5])),
                value(json!(["completed", null])),
                value(json!(["completed", 5])),
                value(json!(["completed", null])),
                done(),
                done(),
                failed("generic"),
            ],
            json!({"stories.editStory":[
                caption, caption, caption, edit(0, vec![]), privacy, privacy, privacy]}),
        ),
    ]);
}

#[test]
fn stealth_previews_and_post_search_state_update_local_data() {
    let preview = |language: &str| {
        join(&[
            words(&[0x2d0135b3]),
            input_user(BOT),
            text(language),
            vector(&[]),
        ])
    };
    let stealth = words(&[0x57bbd166, 3]);
    let flood = words(&[0x22567115, 0]);
    let limited = join(&[words(&[0x3e0b5b6a, 2, 10, 4, 99]), long(25)]);
    let free = join(&[words(&[0x3e0b5b6a, 0, 5, 5]), long(0)]);
    run(vec![case(
        json!({
            "stories.activateStealthMode":[updates(), "OTHER"],
            "bots.deletePreviewMedia":[boolean(true), boolean(true), "OTHER"],
            "channels.checkSearchPostsFlood":[limited, "OTHER", free]
        }),
        vec![
            json!(["stealth"]),
            json!(["stealth"]),
            peer(BOT, "bot"),
            json!(["botPreview", BOT, ["de", "fr"]]),
            json!(["deletePreviews", BOT, null]),
            json!(["previewCodes", BOT]),
            json!(["deletePreviewsLanguage", BOT, "de"]),
            json!(["previewCodes", BOT]),
            json!(["deletePreviews", BOT, "fr"]),
            json!(["previewCodes", BOT]),
            json!(["deletePreviews", UNKNOWN, null]),
            json!(["deletePreviewsLanguage", UNKNOWN, "de"]),
            json!(["postSearch"]),
            json!(["refreshPostSearch"]),
            json!(["postSearch"]),
            json!(["refreshPostSearch"]),
            json!(["postSearch"]),
            json!(["refreshPostSearch"]),
            json!(["postSearch"]),
            json!(["groupMessages", 55]),
        ],
        vec![
            done(),
            done(),
            done(),
            json!(["de", "fr"]),
            done(),
            json!(["fr"]),
            done(),
            json!(["fr"]),
            done(),
            done(),
            Value::Null,
            done(),
            json!([10, 4, 25, 0, 99]),
            done(),
            json!([10, 4, 25, 0, 99]),
            done(),
            json!([5, 5, 0, 0, null]),
            json!([0, 0, 0, 0, 0]),
        ],
        json!({
            "stories.activateStealthMode":[stealth, stealth],
            "bots.deletePreviewMedia":[preview(""), preview("de"), preview("fr")],
            "channels.checkSearchPostsFlood":[flood, flood, flood]
        }),
    )]);
}

#[test]
fn sponsored_and_content_reports_return_the_server_choice() {
    let ad = |option: &str| join(&[words(&[0x12cbf0c4]), text("ad"), text(option)]);
    let choose = join(&[
        words(&[0x846f9e42]),
        text("T"),
        vector(&[join(&[words(&[0x430d3150]), text("o"), text("k")])]),
    ]);
    let report = |constructor: u32, ids: &[u32], option: &str, message: &str| {
        join(&[
            words(&[constructor]),
            user_peer(USER),
            ints(ids),
            text(option),
            text(message),
        ])
    };
    let options = join(&[
        words(&[0xf0e4e0b6]),
        text("R"),
        vector(&[join(&[words(&[0x7903e3d9]), text("a"), text("b")])]),
    ]);
    let comment = join(&[words(&[0x6f09ac31, 1]), text("o")]);
    let extended = join(&[words(&[0x84f80814]), user_peer(USER), ints(&[1, 2])]);
    let click = |flags: u32| join(&[words(&[0x8235057e, flags]), text("ad")]);
    run(vec![
        case(
            json!({"messages.reportSponsoredMessage":[
                choose, words(&[0x3e3bcf2f]), words(&[0xad798849]),
                "PREMIUM_ACCOUNT_REQUIRED", "OTHER"]}),
            vec![
                json!(["reportAd", "ad", null]),
                json!(["reportAd", "ad", [107]]),
                json!(["reportAd", "ad", [107]]),
                json!(["reportAd", "ad", [107]]),
                json!(["reportAd", "ad", [107]]),
            ],
            vec![
                value(json!(["options", "T", [["o", [107]]]])),
                value(json!(["adsHidden"])),
                value(json!(["reported"])),
                failed("premiumRequired"),
                failed("generic"),
            ],
            json!({"messages.reportSponsoredMessage":[ad(""), ad("k"), ad("k"), ad("k"), ad("k")]}),
        ),
        case(
            json!({
                "messages.report":[options, words(&[0x8db33c4b]), "MESSAGE_ID_REQUIRED", "OTHER"],
                "stories.report":[comment]
            }),
            vec![
                peer(USER, "user"),
                json!(["report", ["peer", USER], null, null]),
                json!(["report", ["stories", USER, [1, 2]], "o", null]),
                json!(["report", ["messages", USER, [1]], "o", "why"]),
                json!(["report", ["peer", USER], "o", null]),
                json!(["report", ["peer", USER], "o", null]),
                json!(["report", ["peer", UNKNOWN], "o", null]),
            ],
            vec![
                value(json!(["options", "R", [["a", [98]]]])),
                value(json!(["comment", true, [111]])),
                value(json!(["reported"])),
                failed("messageIdRequired"),
                failed("generic"),
                failed("generic"),
            ],
            json!({
                "messages.report":[
                    report(0xfc78af9b, &[], "", ""), report(0xfc78af9b, &[1], "o", "why"),
                    report(0xfc78af9b, &[], "o", ""), report(0xfc78af9b, &[], "o", "")],
                "stories.report":[report(0x19d8eb45, &[1, 2], "o", "")]
            }),
        ),
        case(
            json!({
                "messages.getExtendedMedia":[updates(), "OTHER"],
                "messages.clickSponsoredMessage":[boolean(true), "OTHER"],
                "messages.viewSponsoredMessage":[boolean(true)]
            }),
            vec![
                peer(USER, "user"),
                json!(["extendedMedia", USER, [1, 2]]),
                json!(["extendedMedia", USER, [1, 2]]),
                json!(["extendedMedia", UNKNOWN, [1]]),
                json!(["adAction", "ad", true, true]),
                json!(["awaitRequest", "messages.clickSponsoredMessage", 1]),
                json!(["adAction", "ad", false, false]),
                json!(["awaitRequest", "messages.clickSponsoredMessage", 2]),
                json!(["adSeen", "ad"]),
                json!(["awaitRequest", "messages.viewSponsoredMessage", 1]),
            ],
            vec![done(), done(), done()],
            json!({
                "messages.getExtendedMedia":[extended, extended],
                "messages.clickSponsoredMessage":[click(3), click(0)],
                "messages.viewSponsoredMessage":[join(&[words(&[0x269e3643]), text("ad")])]
            }),
        ),
    ]);
}
