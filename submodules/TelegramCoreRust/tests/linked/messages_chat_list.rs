use serde_json::{json, Value};

const ME: i64 = 1000;
const ANN: i64 = 11;
const BEN: i64 = 12;
const CAT: i64 = 13;
const GROUP: i64 = (1 << 32) | 30;
const FORUM: i64 = (2 << 32) | 20;
const MONO: i64 = (2 << 32) | 21;
const PLAIN: i64 = (2 << 32) | 22;
const SECRET: i64 = (3 << 32) | 40;

fn run(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-messages_chat_list", &inputs)
}

fn user(id: i64) -> Value {
    json!({"id":id,"name":"User"})
}

fn message(peer: i64, id: i32, ts: i32, text: &str) -> Value {
    json!({"peer":peer,"id":id,"ts":ts,"text":text,"incoming":true})
}

fn root(peer: i64) -> Value {
    json!({"peer":peer,"group":0})
}

#[test]
fn rows_carry_badges_counters_drafts_and_cached_marks_in_index_order() {
    let setup = json!({
        "peers": [{"id":ME,"name":"Me"}, {"id":ANN,"name":"Ann","requirePremium":true}, {"id":BEN,"name":"Ben"},
            {"id":CAT,"name":"Cat","requirePremium":true}, {"id":SECRET,"user":BEN}],
        "messages": [
            message(ANN, 1, 100, "ann"),
            message(BEN, 1, 90, "ben"),
            {"peer":CAT,"id":1,"ts":80,"text":"cat","failed":true},
            {"peer":SECRET,"id":1,"ts":70,"ns":2,"text":"secret","incoming":true},
            message(ME, 1, 60, "note")
        ],
        "include": [root(ANN), root(BEN), root(CAT), root(SECRET), root(ME)],
        "counters": [{"peer":BEN,"kind":"mention","count":1}, {"peer":BEN,"kind":"reaction","count":2},
            {"peer":BEN,"kind":"pollVote","count":1}, {"peer":CAT,"kind":"mention","count":0}],
        "read": [{"peer":ANN,"in":0,"out":0,"known":1,"count":4,"marked":false},
            {"peer":BEN,"in":1,"out":0,"known":1,"count":0,"marked":true}],
        "muted": [ANN],
        "cached": [{"peer":ANN,"premiumRequired":true,"spam":true,"autoremove":86400}, {"peer":CAT,"premiumRequired":true},
            {"peer":BEN,"spam":false}],
        "contacts": [BEN],
        "presences": [{"peer":BEN,"until":2000000000}],
        "drafts": [{"peer":CAT,"text":"typed","ts":500,"bold":[0,2]}, {"peer":BEN,"ts":0,"media":[1,95]},
            {"peer":ME,"text":"older","ts":50,"media":[0,55]}],
        "savedAsTopics": true,
        "actions": [{"op":"tail","group":0,"count":10,"premium":true}, {"op":"tail","group":0,"count":10},
            {"op":"engine","group":0,"count":3}, {"op":"peers","group":0,"count":2}, {"op":"peers","group":0,"count":10}]
    });
    let output = run(vec![setup]).remove(0);
    let ann = |flags: Value| {
        json!({"id":ANN,"index":[100,ANN,1,null],"messages":[[1,"ann"]],"read":[4,false,false,true],"flags":flags,
            "peer":ANN,"peers":[ANN],"autoremove":86400})
    };
    let ben = json!({"id":BEN,"index":[95,BEN,1,null],"messages":[[1,"ben"]],"read":[0,false,true,true],
        "flags":["mentions","reactions","pollVotes","contact"],"peer":BEN,"peers":[BEN],"presence":2000000000,"mediaDraft":1});
    let cat = |flags: Value| {
        json!({"id":CAT,"index":[500,CAT,1,null],"messages":[[1,"cat"]],"flags":flags,"draft":["typed",[[0,2]]],
            "peer":CAT,"peers":[CAT]})
    };
    let secret = json!({"id":SECRET,"index":[70,SECRET,1,null],"messages":[[1,"secret"]],"flags":[],"peer":SECRET,
        "peers":[BEN,SECRET],"presence":2000000000});
    let own = json!({"id":ME,"index":[60,ME,1,null],"messages":[[1,"note"]],"flags":["topicList"],"presence":2147483646,
        "draft":["older",[]],"mediaDraft":0,"peer":ME,"peers":[ME]});
    assert_eq!(
        output[0],
        json!({"items":[own, secret, ben, ann(json!(["muted","premiumRequired","spam"])), cat(json!(["failed","premiumRequired"]))],
            "groups":[],"additional":[],"state":[false,false,false]})
    );
    assert_eq!(
        output[1],
        json!({"items":[own, secret, ben, ann(json!(["muted","spam"])), cat(json!(["failed"]))],
            "groups":[],"additional":[],"state":[false,false,false]})
    );
    assert_eq!(
        output[2],
        json!({"items":[ann(json!(["muted"])), cat(json!(["failed"]))],"groups":[],"additional":[],"state":[true,false,false]})
    );
    assert_eq!(output[3], json!([[CAT], true]));
    assert_eq!(output[4], json!([[CAT, ANN, BEN, SECRET, ME], false]));
}

#[test]
fn a_hole_above_the_window_loads_and_chats_above_the_highest_hole_stay() {
    let base = |holes: Value, actions: Value| {
        json!({"peers":[user(ANN), user(BEN), user(CAT)],
            "messages":[message(ANN, 1, 100, "a"), message(BEN, 1, 80, "b"), message(CAT, 1, 60, "c")],
            "include":[root(ANN), root(BEN), root(CAT)], "holes":holes, "actions":actions})
    };
    let hole = |ts: i32| json!([{"group":0,"peer":ANN,"id":5,"ts":ts}]);
    let actions = json!([{"op":"tail","group":0,"count":10}, {"op":"around","group":0,"count":2,"index":[70, BEN, 1]}]);
    let outputs = run(vec![
        base(hole(90), actions.clone()),
        base(hole(200), actions.clone()),
        base(hole(70), actions.clone()),
        base(json!([]), actions),
    ]);
    let ids = |value: &Value| -> Vec<i64> {
        value["items"]
            .as_array()
            .unwrap()
            .iter()
            .map(|item| item["id"].as_i64().unwrap())
            .collect()
    };
    let summary = |output: &Value| {
        output
            .as_array()
            .unwrap()
            .iter()
            .map(|view| json!([ids(view), view["state"]]))
            .collect::<Vec<_>>()
    };
    let above_window = json!([[CAT, BEN], [false, true, false]]);
    assert_eq!(
        summary(&outputs[0]),
        vec![json!([[ANN], [false, false, false]]), above_window.clone()]
    );
    assert_eq!(
        summary(&outputs[1]),
        vec![json!([[], [false, false, true]]), above_window.clone()]
    );
    assert_eq!(
        summary(&outputs[2]),
        vec![
            json!([[BEN, ANN], [false, false, false]]),
            json!([[], [false, true, true]])
        ]
    );
    assert_eq!(
        summary(&outputs[3]),
        vec![
            json!([[CAT, BEN, ANN], [false, false, false]]),
            above_window
        ]
    );
}

#[test]
fn forum_rows_show_topics_and_drop_drafts_while_plain_channels_drop_topics() {
    let thread = |peer: i64, id: i64, title: &str, unread: i32, out: i32| json!({"peer":peer,"id":id,"author":ANN,"title":title,"icon":7,"color":3,"unread":unread,"top":id + 1,"outRead":out});
    let post = |peer: i64, id: i32, ts: i32, thread: i64| json!({"peer":peer,"id":id,"ts":ts,"text":"post","thread":thread,"incoming":true,"author":ANN});
    let setup = json!({
        "peers": [user(ANN), {"id":FORUM,"name":"Forum","forum":true}, {"id":MONO,"name":"Mono","monoforum":true},
            {"id":PLAIN,"name":"Plain"}, {"id":GROUP,"name":"Group"}],
        "threads": [thread(FORUM, 5, "Five", 2, 3), thread(FORUM, 9, "Nine", 0, 4), thread(MONO, ANN, "Direct", 1, 2),
            thread(PLAIN, 5, "Ignored", 1, 1)],
        "messages": [post(FORUM, 6, 100, 5), post(FORUM, 10, 110, 9), post(MONO, 3, 90, ANN), post(PLAIN, 6, 80, 5),
            message(GROUP, 1, 70, "g")],
        "include": [root(FORUM), root(MONO), root(PLAIN), root(GROUP)],
        "drafts": [{"peer":FORUM,"text":"forum draft","ts":10}, {"peer":PLAIN,"text":"plain draft","ts":10}],
        "actions": [{"op":"tail","group":0,"count":10}]
    });
    let output = run(vec![setup]).remove(0);
    let items = output[0]["items"].as_array().unwrap();
    let rows: Vec<Value> = items
        .iter()
        .map(|item| {
            json!([
                item["id"],
                item.get("topic"),
                item.get("topTopics"),
                item.get("draft")
            ])
        })
        .collect();
    let nine = json!([9, "Nine", 7, 3, [FORUM, 4], false, null]);
    let five = json!([5, "Five", 7, 3, [FORUM, 3], true, null]);
    assert_eq!(
        json!(rows),
        json!([
            [GROUP, null, null, null],
            [PLAIN, null, null, ["plain draft", []]],
            [MONO, null, null, null],
            [FORUM, nine, [nine, five], null]
        ])
    );
}

#[test]
fn the_root_list_has_the_archive_group_pinned_chats_and_promoted_peers() {
    let setup = |promo: Value| {
        json!({"peers":[user(ANN), user(BEN), user(CAT), {"id":PLAIN,"name":"Promo"}, user(14)],
            "messages":[message(ANN, 1, 100, "a"), message(BEN, 1, 80, "b"), message(CAT, 1, 60, "c"),
                message(PLAIN, 1, 50, "p"), message(14, 1, 40, "d")],
            "include":[{"peer":ANN,"group":0}, {"peer":BEN,"group":1}, {"peer":CAT,"group":1}, {"peer":14,"group":0,"pin":0}, {"peer":PLAIN,"group":0,"hidden":true}],
            "read":[{"peer":CAT,"in":0,"out":0,"known":1,"count":1,"marked":false}],
            "promo":promo, "actions":[{"op":"tail","group":0,"count":10}, {"op":"tail","group":1,"count":10}]})
    };
    let outputs = run(vec![
        setup(json!([{"peer":PLAIN}])),
        setup(json!([{"peer":PLAIN,"psa":"covid","message":"Stay home"}])),
    ]);
    assert_eq!(
        outputs[0][0]["groups"],
        json!([[1, null, [[BEN, false], [CAT, true]], 0]])
    );
    assert_eq!(outputs[0][1]["groups"], json!([]));
    let ids: Vec<&Value> = outputs[0][0]["items"]
        .as_array()
        .unwrap()
        .iter()
        .map(|item| &item["index"])
        .collect();
    assert_eq!(json!(ids), json!([[100, ANN, 1, null], [40, 14, 1, 0]]));
    let promoted = json!({"id":PLAIN,"index":[50,PLAIN,1,null],"messages":[[1,"p"]],"flags":[],"peer":PLAIN,"peers":[PLAIN]});
    assert_eq!(outputs[0][0]["additional"], json!([[promoted, "proxy"]]));
    assert_eq!(
        outputs[1][0]["additional"],
        json!([[promoted, ["covid", "Stay home"]]])
    );
    assert_eq!(
        outputs[0][1]["items"][0]["read"],
        json!([1, false, false, true])
    );
    assert_eq!(outputs[0][1]["items"][1]["read"], Value::Null);
}

#[test]
fn every_compared_field_breaks_equality() {
    let items = [
        "none",
        "id",
        "index",
        "messages",
        "readCounters",
        "isMuted",
        "draft",
        "threadData",
        "renderedPeer",
        "presence",
        "hasUnseenMentions",
        "hasUnseenReactions",
        "hasUnseenPollVotes",
        "forumTopicData",
        "topForumTopicItems",
        "hasFailed",
        "isContact",
        "autoremoveTimeout",
        "storyStats",
        "displayAsTopicList",
        "isPremiumRequiredToMessage",
        "isSpam",
        "mediaDraftContentType",
    ];
    let topics = [
        "none",
        "id",
        "title",
        "iconFileId",
        "iconColor",
        "maxOutgoingReadMessageId",
        "isUnread",
        "threadPeer",
    ];
    let output = run(vec![
        json!({"actions":[{"op":"equality","items":items,"topics":topics}]}),
    ])
    .remove(0);
    let expected = |names: &[&str]| -> Value {
        json!(names
            .iter()
            .map(|name| json!([name, *name == "none", true]))
            .collect::<Vec<_>>())
    };
    assert_eq!(output[0]["items"], expected(&items));
    assert_eq!(output[0]["topics"], expected(&topics));
    assert_eq!(
        output[0]["groups"],
        json!([true, false, false, false, false, false, false])
    );
    assert_eq!(output[0]["additional"], json!([true, false, false]));
    assert_eq!(
        output[0]["lists"],
        json!([true, false, false, false, false, false, false])
    );
    let peer = 5;
    assert_eq!(
        output[0]["summary"],
        json!([
            {"id":peer,"index":[10,peer,1,null],"messages":[[1,"m"]],"read":[3,true,false,true],"flags":["muted"],
                "peer":peer,"peers":[peer]},
            {"id":peer,"index":[10,peer,1,null],"messages":[],"flags":["spam"],"peer":peer,"peers":[peer]}
        ])
    );
}

#[test]
fn chat_indices_sort_before_forum_indices_and_positions_keep_only_chat_indices() {
    let indices = json!([
        {"chat":[10, ANN, 1]},
        {"ts":5,"thread":1,"ns":0,"id":1},
        {"chat":[20, ANN, 2]},
        {"pinned":1,"ts":5,"thread":1,"ns":0,"id":1},
        {"pinned":2,"ts":5,"thread":1,"ns":0,"id":1},
        {"ts":6,"thread":1,"ns":0,"id":1},
        {"ts":5,"thread":2,"ns":0,"id":1},
        {"ts":5,"thread":1,"ns":1,"id":1},
        {"ts":5,"thread":1,"ns":0,"id":2}
    ]);
    let output = run(vec![
        json!({"actions":[{"op":"ordering","indices":indices}]}),
    ])
    .remove(0);
    assert_eq!(
        output[0],
        json!({
            "less":[
                "011111111",
                "000001111",
                "010111111",
                "010001111",
                "010101111",
                "000000000",
                "000001000",
                "000001100",
                "000001110"
            ],
            "pinnedLess":["000","110","111"],
            "positions":[
                ["earlier",[10,ANN,1,null]], ["later",[10,ANN,1,null]], null, null,
                null, null, null, null
            ],
            "groups":[0,1]
        })
    );
}

#[test]
fn premium_is_never_required_of_a_premium_account_or_for_saved_messages() {
    let setup = |premium: bool| {
        json!({"peers":[{"id":ME,"name":"Me","premium":premium}, {"id":ANN,"name":"Ann","requirePremium":true},
                {"id":BEN,"name":"Ben"}],
            "messages":[message(ME, 1, 100, "me"), message(ANN, 1, 80, "a"), message(BEN, 1, 60, "b")],
            "include":[root(ME), root(ANN), root(BEN)],
            "cached":[{"peer":ME,"premiumRequired":true}, {"peer":ANN,"premiumRequired":true},
                {"peer":BEN,"premiumRequired":true}],
            "actions":[{"op":"tail","group":0,"count":10,"premium":true}]})
    };
    let flags: Vec<Value> = run(vec![setup(false), setup(true)])
        .iter()
        .map(|output| {
            json!(output[0]["items"]
                .as_array()
                .unwrap()
                .iter()
                .map(|item| json!([item["id"], item["flags"]]))
                .collect::<Vec<_>>())
        })
        .collect();
    assert_eq!(
        json!(flags),
        json!([
            [[BEN, []], [ANN, ["premiumRequired"]], [ME, []]],
            [[BEN, []], [ANN, []], [ME, []]]
        ])
    );
}
