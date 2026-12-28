use serde_json::{json, Value};

const ME: i64 = 1000;
const SERVICE: i64 = 777000;
const HIDDEN_CHANNEL: i64 = (2 << 32) + 8;

fn run(cases: Vec<(Vec<Value>, Vec<Value>)>) {
    super::require_linked_backend();
    let inputs: Vec<Value> = cases
        .iter()
        .map(|(steps, _)| json!({ "steps": steps }))
        .collect();
    let actual = crate::common::batch("linked-msgfacade_stories", &inputs);
    for (index, (actual, (_, trace))) in actual.into_iter().zip(cases).enumerate() {
        assert_eq!(actual, json!({"trace":trace,"payloads":{}}), "case {index}");
    }
}

fn user(id: i64) -> Value {
    json!({"id":id,"kind":"user"})
}

fn premium(id: i64) -> Value {
    json!({"id":id,"kind":"user","premium":true})
}

fn hidden_user(id: i64) -> Value {
    json!({"id":id,"kind":"user","hidden":true})
}

fn hidden_channel(id: i64) -> Value {
    json!({"id":id,"kind":"channel","hidden":true})
}

fn story(id: i32, date: i32) -> Value {
    json!({"id":id,"date":date,"media":100 + id})
}

fn close(id: i32, date: i32) -> Value {
    json!({"id":id,"date":date,"media":100 + id,"close":true})
}

fn live(id: i32, date: i32) -> Value {
    json!({"id":id,"date":date,"kind":"live"})
}

fn stories(peer: i64, items: &[Value]) -> Value {
    json!(["stories", peer, items])
}

fn read(peer: i64, id: i32) -> Value {
    json!(["peerState", peer, id])
}

fn subscriptions(key: &str, state: Value, ids: &[i64]) -> Value {
    json!(["subscriptions", key, state, ids])
}

fn item(
    peer: i64,
    unseen: bool,
    close: bool,
    live: bool,
    pending: bool,
    count: u32,
    unseen_count: u32,
    date: i32,
) -> Value {
    json!([
        peer,
        unseen,
        close,
        live,
        pending,
        count,
        unseen_count,
        date
    ])
}

fn seen(peer: i64, date: i32) -> Value {
    item(peer, false, false, false, false, 1, 0, date)
}

fn feed() -> Vec<Value> {
    vec![
        json!([
            "peers",
            [
                user(ME),
                user(1),
                premium(2),
                user(SERVICE),
                user(4),
                user(5),
                user(6),
                user(7),
                hidden_user(12),
                hidden_channel(HIDDEN_CHANNEL),
                user(10)
            ]
        ]),
        stories(1, &[story(1, 100)]),
        stories(2, &[story(1, 90)]),
        stories(SERVICE, &[story(1, 80)]),
        stories(4, &[story(1, 10), close(2, 20), live(3, 30)]),
        read(4, 1),
        stories(5, &[story(1, 200)]),
        read(5, 1),
        stories(6, &[story(1, 200)]),
        read(6, 1),
        stories(11, &[story(1, 300)]),
        stories(12, &[story(1, 400)]),
        stories(HIDDEN_CHANNEL, &[story(1, 500)]),
        subscriptions(
            "filtered",
            json!(["cur", 7, true]),
            &[1, 2, SERVICE, 4, 5, 6, 10, 11, 12, HIDDEN_CHANNEL, ME],
        ),
    ]
}

#[test]
fn subscriptions_rank_unseen_then_service_premium_and_recency() {
    let mut steps = feed();
    steps.push(json!(["subs", false]));
    steps.extend([
        stories(ME, &[story(1, 5), close(2, 6), live(3, 7)]),
        read(ME, 1),
        json!(["subs", false]),
    ]);
    let ranked = vec![
        item(4, true, true, true, false, 3, 2, 30),
        seen(SERVICE, 80),
        seen(2, 90),
        seen(5, 200),
        seen(6, 200),
        seen(1, 100),
    ];
    run(vec![(
        steps,
        vec![
            json!([
                item(ME, false, false, false, false, 0, 0, 0),
                ranked,
                "cur_7"
            ]),
            json!([item(ME, true, true, true, false, 3, 2, 7), ranked, "cur_7"]),
        ],
    )]);
}

#[test]
fn pending_uploads_mark_their_targets_and_add_unsubscribed_ones() {
    let mut steps = feed();
    steps.extend([
        stories(ME, &[story(1, 5)]),
        json!([
            "local",
            [
                ["mine", 500],
                ["mine", 501],
                [4, 999],
                [5, 600],
                [5, 550],
                [1, 50],
                [7, 10],
                [12, 10],
                [11, 10],
                [HIDDEN_CHANNEL, 10]
            ]
        ]),
        json!(["subs", false]),
        subscriptions("hidden", json!(["h", 1, false]), &[12, HIDDEN_CHANNEL, 1]),
        json!(["subs", true]),
        subscriptions("filtered", Value::Null, &[]),
        json!(["local", []]),
        json!(["subs", false]),
    ]);
    run(vec![(
        steps,
        vec![
            json!([
                item(ME, false, false, false, true, 3, 0, 5),
                [
                    item(4, true, true, true, true, 3, 2, 999),
                    item(5, false, false, false, true, 1, 0, 600),
                    item(1, false, false, false, true, 1, 0, 100),
                    item(7, false, false, false, true, 0, 0, 0),
                    seen(SERVICE, 80),
                    seen(2, 90),
                    seen(6, 200),
                ],
                "cur_7"
            ]),
            json!([
                item(ME, false, false, false, true, 3, 0, 5),
                [
                    item(HIDDEN_CHANNEL, false, false, false, true, 1, 0, 500),
                    item(12, false, false, false, true, 1, 0, 400),
                ],
                null
            ]),
            json!([item(ME, false, false, false, false, 1, 0, 5), [], ""]),
        ],
    )]);
}

#[test]
fn subscriptions_without_an_account_peer_are_empty_and_archived_peers_can_be_kept() {
    let watch = |keep: bool, last: Value| {
        (
            vec![
                json!(["peers", [user(ME), user(1), premium(2)]]),
                stories(1, &[story(1, 100)]),
                stories(2, &[story(1, 90)]),
                subscriptions("filtered", json!(["a", 1, false]), &[1, 2]),
                json!(["watch", false, keep]),
                json!(["watched", 1]),
                subscriptions("filtered", json!(["a", 1, false]), &[1]),
                stories(1, &[story(1, 101)]),
                json!(["watched", 2]),
            ],
            vec![json!([seen(2, 90), seen(1, 100)]), last],
        )
    };
    run(vec![
        (
            vec![json!(["subs", false]), json!(["preload", false, false])],
            vec![json!([null, [], null]), json!([])],
        ),
        watch(true, json!([seen(2, 90), seen(1, 101)])),
        watch(false, json!([seen(1, 101)])),
    ]);
}

#[test]
fn preload_picks_the_first_unwatched_story_media_in_subscription_rank() {
    let peers = json!([
        "peers",
        [
            user(ME),
            user(1),
            premium(2),
            user(SERVICE),
            user(4),
            user(5),
            user(6),
            user(7),
            user(9)
        ]
    ]);
    let setup = vec![
        peers,
        stories(1, &[story(1, 100)]),
        stories(2, &[story(2, 90)]),
        stories(SERVICE, &[story(3, 80)]),
        stories(
            4,
            &[
                json!({"id":4,"date":10,"media":41}),
                json!({"id":5,"date":20,"media":42,"alternative":43,"reactions":["a","b","a"]}),
                json!({"id":6,"date":30,"media":44}),
            ],
        ),
        read(4, 4),
        stories(
            5,
            &[json!({"id":7,"date":200,"media":51,"alternative":52,"mine":true})],
        ),
        stories(6, &[live(8, 250)]),
        read(6, 1),
        stories(7, &[json!({"id":9,"date":260,"kind":"placeholder"})]),
        stories(8, &[story(10, 270)]),
        subscriptions(
            "filtered",
            json!(["a", 1, false]),
            &[1, 2, SERVICE, 4, 5, 6, 7, 8, 9],
        ),
    ];
    let preload = |four: i64| {
        json!([
            [42, 4, 5, four, ["a", "b"], ["top", 0]],
            [103, SERVICE, 3, 103, [], ["top", 1]],
            [102, 2, 2, 102, [], ["top", 2]],
            [51, 5, 7, 51, [], ["top", 3]],
            [101, 1, 1, 101, [], ["top", 4]],
        ])
    };
    let mut steps = setup;
    steps.extend([
        json!(["preload", false, false]),
        json!(["preload", false, true]),
        json!(["preload", true, true]),
    ]);
    run(vec![(steps, vec![preload(43), preload(42), json!([])])]);
}

#[test]
fn preload_stops_after_ten_peers_and_story_readiness_compares_ids() {
    let ids: Vec<i64> = (1..=12).collect();
    let mut peers = vec![user(ME)];
    peers.extend(ids.iter().map(|id| user(*id)));
    let mut steps = vec![json!(["peers", peers])];
    steps.extend(
        ids.iter()
            .map(|id| stories(*id, &[json!({"id":1,"date":*id * 10,"media":*id + 500})])),
    );
    steps.extend([
        subscriptions("filtered", json!(["a", 1, false]), &ids),
        json!(["preload", false, false]),
        stories(3, &[story(1, 1), story(2, 2)]),
        json!(["ready", 3, 2]),
        json!(["ready", 3, 3]),
        json!(["ready", 99, 1]),
    ]);
    let expected: Vec<Value> = (0..10)
        .map(|position| {
            let id = 12 - position;
            json!([id + 500, id, 1, id + 500, [], ["top", position]])
        })
        .collect();
    run(vec![(
        steps,
        vec![json!(expected), json!(true), json!(false), json!(false)],
    )]);
}

#[test]
fn story_upload_queries_are_inert_without_a_pending_story_manager() {
    let done = |values: Value| json!({"values":values,"end":"done"});
    run(vec![(
        vec![
            json!(["uploads"]),
            json!(["local", [["mine", 1], [1, 2]]]),
            json!(["cancelUpload", 1]),
        ],
        vec![
            json!([
                done(json!([])),
                null,
                done(json!([0])),
                done(json!([0])),
                done(json!([0])),
                done(json!([0]))
            ]),
            json!([2]),
        ],
    )]);
}

#[test]
fn service_peers_lead_equal_times_order_by_id_and_unaddressable_peers_are_not_preloaded() {
    let peers = json!([
        "peers",
        [
            user(ME),
            user(20),
            user(21),
            json!({"id":30,"kind":"user","nohash":true}),
            user(333000),
            user(500000)
        ]
    ]);
    let feed = vec![
        stories(333000, &[story(1, 50)]),
        stories(500000, &[story(2, 200)]),
        stories(30, &[story(3, 100)]),
        stories(20, &[story(4, 40)]),
        stories(21, &[story(5, 40)]),
        subscriptions(
            "filtered",
            json!(["a", 1, false]),
            &[333000, 500000, 30, 20, 21],
        ),
    ];
    let mut listing = vec![peers.clone(), stories(ME, &[story(6, 5)])];
    listing.extend(feed.clone());
    listing.push(json!(["subs", false]));
    let mut preload = vec![peers];
    preload.extend(feed);
    preload.push(json!(["preload", false, false]));
    run(vec![
        (
            listing,
            vec![json!([
                seen(ME, 5),
                [
                    seen(333000, 50),
                    seen(500000, 200),
                    seen(30, 100),
                    seen(20, 40),
                    seen(21, 40),
                ],
                null
            ])],
        ),
        (
            preload,
            vec![json!([
                [101, 333000, 1, 101, [], ["top", 0]],
                [102, 500000, 2, 102, [], ["top", 1]],
                [104, 20, 4, 104, [], ["top", 2]],
                [105, 21, 5, 105, [], ["top", 3]],
            ])],
        ),
    ]);
}
