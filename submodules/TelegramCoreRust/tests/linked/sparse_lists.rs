use crate::common::batch;
use serde_json::{json, Value};

const USER: u64 = 41;
const CHANNEL: u64 = (2 << 32) + 63;
const GROUP: u64 = (1 << 32) + 72;
const PHOTOS: u32 = 1;
const CALENDAR: &str = "messages.getSearchResultsCalendar";
const POSITIONS: &str = "messages.getSearchResultsPositions";
const SEARCH: &str = "messages.search";

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn wire(parts: impl IntoIterator<Item = Vec<u8>>) -> Vec<u8> {
    parts.into_iter().flatten().collect()
}

fn long(value: u64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    wire(std::iter::once(words(&[0x1cb5c415, records.len() as u32])).chain(records.iter().cloned()))
}

fn user_input() -> Vec<u8> {
    wire([words(&[0xdde8a54c]), long(41), long(1041)])
}

fn channel_input() -> Vec<u8> {
    wire([words(&[0x27bcbbfc]), long(63), long(2063)])
}

fn group_input() -> Vec<u8> {
    wire([words(&[0x35a95cb9]), long(72)])
}

fn photo(id: u32, date: u32, constructor: u32, peer: u64) -> Vec<u8> {
    wire([
        words(&[0xf901a47e, 512, 0, id, constructor]),
        long(peer),
        words(&[date, 0x63697003, 0xe216eb63, 1, 0xfb197a65, 0]),
        long(u64::from(id)),
        long(433),
        words(&[0, date]),
        vector(&[words(&[0x75c78e60, 0x7801, 640, 480, 7000])]),
        words(&[2]),
    ])
}

fn user_photo(id: u32, date: u32) -> Vec<u8> {
    photo(id, date, 0x59511722, 41)
}

fn calendar_page(minimum: u32, periods: &[(u32, u32, u32)], messages: &[Vec<u8>]) -> Vec<u8> {
    let days = periods
        .iter()
        .map(|&(day, id, count)| words(&[0xc9b0539f, day, id, id + count - 1, count]))
        .collect::<Vec<_>>();
    wire([
        words(&[0x147ee23c, 0, 27, minimum, 1]),
        vector(&days),
        vector(messages),
        vector(&[]),
        vector(&[]),
    ])
}

fn calendar_request(peer: Vec<u8>, offset: u32) -> Vec<u8> {
    wire([
        words(&[0x6aa3f6bd, 0]),
        peer,
        words(&[0x56e9f0e4, offset, 0]),
    ])
}

fn position_page(count: u32, positions: &[(u32, u32, u32)]) -> Vec<u8> {
    let values = positions
        .iter()
        .map(|&(id, date, offset)| words(&[0x7f648b67, id, date, offset]))
        .collect::<Vec<_>>();
    wire([words(&[0x53b22baf, count]), vector(&values)])
}

fn position_request(peer: Vec<u8>) -> Vec<u8> {
    wire([words(&[0x9c7f2f10, 0]), peer, words(&[0x56e9f0e4, 0, 1000])])
}

fn search_page(messages: &[Vec<u8>]) -> Vec<u8> {
    wire([
        words(&[0x1d73e7ea]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}

fn message_id(peer: u64, id: u32) -> Value {
    json!({"peer":peer,"id":id,"namespace":0})
}

fn message_row(peer: u64, id: u32, date: u32) -> Value {
    json!([[peer, 0, id], date, "pic", true])
}

fn closed_photo_history(peer: u64) -> Value {
    json!({"peer":peer,"namespace":0,"tags":PHOTOS,"from":1,"through":i32::MAX-1})
}

fn setup(users: &[u64]) -> Value {
    json!({"users":users,"peers":[],"migrations":[],"close":[]})
}

fn migrated_setup() -> Value {
    let mut setup = setup(&[]);
    setup["peers"] = json!([
        {"kind":"channel","id":CHANNEL,"hash":2063,"title":"Photos","date":1,"version":1},
        {"kind":"group","id":GROUP,"count":6,"title":"Album","date":0,"version":0},
    ]);
    setup["migrations"] = json!([{"peer":CHANNEL,"reference":message_id(GROUP,50)}]);
    setup["close"] = json!([closed_photo_history(CHANNEL), closed_photo_history(GROUP)]);
    setup
}

fn calendar(peer: u64, thread: Option<u64>, tags: u32, display: bool) -> Value {
    json!({"op":"calendar","peer":peer,"thread":thread,"tags":tags,"display":display})
}

fn calendar_state(when: Value) -> Value {
    json!({"op":"calendarState","when":when})
}

fn load_calendar() -> Value {
    json!({"op":"calendarMore"})
}

fn day(day: u32, count: u32, peer: u64, id: u32, date: u32) -> Value {
    json!([day, count, [peer, 0, id], date])
}

fn days(minimum: Option<u32>, more: bool, days: Vec<Value>) -> Value {
    json!({"minimum":minimum,"more":more,"days":days})
}

fn list(peer: u64, focus: Value) -> Value {
    json!({"op":"list","peer":peer,"tags":PHOTOS,"focus":focus})
}

fn list_state(when: Value) -> Value {
    json!({"op":"listState","when":when})
}

fn placeholder(index: u32, peer: u64, id: u32, date: u32) -> Value {
    json!([index, "placeholder", [peer, 0, id], date])
}

fn message_item(index: usize, id: u32) -> Value {
    json!([index, "message", [USER, 0, id], id * 10, "pic"])
}

fn listing(total: u32, items: Vec<Value>) -> Value {
    json!({"total":total,"loading":false,"items":items})
}

fn fill(peer: u64, id: u32, direction: &str) -> Value {
    json!({"op":"fill","anchor":message_id(peer,id),"direction":direction})
}

fn stored(ids: Vec<Value>) -> Value {
    json!({"op":"messages","ids":ids,"tags":PHOTOS})
}

fn contract(
    mut input: Value,
    replies: Value,
    routes: Value,
    actions: Vec<Value>,
    trace: Vec<Value>,
    payloads: Value,
) -> (Value, Value) {
    input["replies"] = replies;
    input["routes"] = routes;
    input["actions"] = json!(actions);
    input["methods"] = json!(payloads.as_object().unwrap().keys().collect::<Vec<_>>());
    (input, json!({"trace":trace,"payloads":payloads}))
}

fn check(cases: impl IntoIterator<Item = (Value, Value)>, initial_pair: Option<&str>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    for (index, (mut actual, mut expected)) in batch("linked-sparse_lists", &inputs)
        .into_iter()
        .zip(expected)
        .enumerate()
    {
        if let Some(method) = initial_pair {
            for result in [&mut actual, &mut expected] {
                result["payloads"][method].as_array_mut().unwrap()[..2]
                    .sort_by_cached_key(Value::to_string);
            }
        }
        assert_eq!(actual, expected, "sparse list input {index}");
    }
}

#[test]
fn calendar_cursors_use_the_lowest_period_even_without_its_message_and_clear_only_the_requested_range(
) {
    let first = calendar_page(
        510,
        &[(172800, 30, 4), (86400, 17, 2), (0, 12, 1)],
        &[user_photo(30, 172900), user_photo(17, 87000)],
    );
    let second = calendar_page(
        510,
        &[(86400, 11, 7), (0, 5, 3)],
        &[user_photo(11, 86500), user_photo(5, 510)],
    );
    let ids = [30, 17, 12, 11, 5].map(|id| message_id(USER, id)).to_vec();
    let first_day = day(0, 3, USER, 5, 510);
    let updated_day = day(86400, 7, USER, 11, 86500);
    let last_day = day(172800, 4, USER, 30, 172900);
    let visible = vec![first_day.clone(), updated_day, last_day.clone()];
    let rows = vec![
        message_row(USER, 30, 172900),
        message_row(USER, 17, 87000),
        message_row(USER, 11, 86500),
        message_row(USER, 5, 510),
    ];
    let requests = [0, 12, 5].map(|offset| calendar_request(user_input(), offset));
    check(
        [contract(
            setup(&[USER]),
            json!({(CALENDAR):[first,second,"PEER_ID_INVALID"]}),
            json!({}),
            vec![
                calendar(USER, None, PHOTOS, true),
                calendar_state(json!({"minimumPresent":true})),
                load_calendar(),
                calendar_state(json!({"day":0})),
                stored(ids.clone()),
                load_calendar(),
                calendar_state(json!({"more":false})),
                load_calendar(),
                json!({"op":"calendarLoading"}),
                json!({"op":"calendarClear","from":86500,"through":87000,"type":0}),
                calendar_state(json!({})),
                stored(ids),
            ],
            vec![
                Value::Null,
                days(
                    Some(510),
                    true,
                    vec![day(86400, 2, USER, 17, 87000), last_day.clone()],
                ),
                Value::Null,
                days(Some(510), true, visible.clone()),
                json!(rows),
                Value::Null,
                days(Some(510), false, visible),
                Value::Null,
                json!(false),
                json!(true),
                days(Some(510), false, vec![first_day, last_day]),
                json!([message_row(USER, 30, 172900), message_row(USER, 5, 510)]),
            ],
            json!({(CALENDAR):requests}),
        )],
        None,
    );
}

#[test]
fn migrated_calendar_merges_the_same_day_and_finishes_channel_and_group_cursors_independently() {
    let requests = [
        calendar_request(channel_input(), 0),
        calendar_request(group_input(), 0),
        calendar_request(channel_input(), 7),
        calendar_request(group_input(), 40),
        calendar_request(group_input(), 6),
    ];
    let pages = [
        calendar_page(88000, &[(86400, 7, 3)], &[photo(7, 88000, 0xa2a5371e, 63)]),
        calendar_page(100, &[(86400, 40, 2)], &[photo(40, 87000, 0x36c6019a, 72)]),
        calendar_page(88000, &[], &[]),
        calendar_page(100, &[(0, 6, 1)], &[photo(6, 100, 0x36c6019a, 72)]),
        calendar_page(100, &[], &[]),
    ];
    let entries: Vec<_> = requests
        .iter()
        .zip(pages)
        .map(|(request, reply)| json!({"request":request,"reply":reply}))
        .collect();
    let overlap = day(86400, 5, GROUP, 40, 87000);
    let all_days = vec![day(0, 1, GROUP, 6, 100), overlap.clone()];
    check(
        [contract(
            migrated_setup(),
            json!({}),
            json!({(CALENDAR):{"entries":entries,"fallback":"REQUEST_INVALID"}}),
            vec![
                calendar(CHANNEL, None, PHOTOS, true),
                calendar_state(json!({"minimumPresent":true})),
                load_calendar(),
                json!({"op":"calendarLoading","value":false}),
                calendar_state(json!({})),
                load_calendar(),
                calendar_state(json!({"day":0})),
                load_calendar(),
                calendar_state(json!({"more":false})),
                stored(vec![
                    message_id(CHANNEL, 7),
                    message_id(GROUP, 40),
                    message_id(GROUP, 6),
                ]),
            ],
            vec![
                Value::Null,
                days(Some(100), true, vec![overlap.clone()]),
                Value::Null,
                json!(false),
                days(Some(100), true, vec![overlap]),
                Value::Null,
                days(Some(100), true, all_days.clone()),
                Value::Null,
                days(Some(100), false, all_days),
                json!([
                    message_row(CHANNEL, 7, 88000),
                    message_row(GROUP, 40, 87000),
                    message_row(GROUP, 6, 100)
                ]),
            ],
            json!({(CALENDAR):requests}),
        )],
        Some(CALENDAR),
    );
}

#[test]
fn calendar_skips_threads_hidden_media_and_unsupported_tag_masks() {
    let configurations = [
        (Some(10), PHOTOS, true, true),
        (None, PHOTOS, false, true),
        (None, (1 << 8) | (1 << 1), true, false),
    ];
    check(
        configurations.map(|(thread, tags, display, more)| {
            contract(
                setup(&[USER]),
                json!({}),
                json!({}),
                vec![
                    calendar(USER, thread, tags, display),
                    load_calendar(),
                    json!({"op":"calendarLoading","value":false}),
                    calendar_state(json!({"more":more})),
                ],
                vec![
                    Value::Null,
                    Value::Null,
                    json!(false),
                    days(None, more, vec![]),
                ],
                json!({(CALENDAR):[]}),
            )
        }),
        None,
    );
}

#[test]
fn position_skeletons_sort_anchors_fill_missing_photos_and_reindex_after_deletion() {
    let mut input = setup(&[USER]);
    input["state"] = json!({"pts":1,"qts":0,"date":7200,"seq":0,"testing":true,"dc":2});
    input["close"] = json!([closed_photo_history(USER)]);
    let ids = [90, 70, 60, 40, 30];
    let photos = ids.map(|id| user_photo(id, id * 10));
    let full: Vec<_> = ids
        .into_iter()
        .enumerate()
        .map(|(index, id)| message_item(index, id))
        .collect();
    let remaining_ids = [90, 70, 40, 30];
    let remaining: Vec<_> = remaining_ids
        .into_iter()
        .enumerate()
        .map(|(index, id)| message_item(index, id))
        .collect();
    let recorded = |ids: &[u32]| {
        Value::Array(
            ids.iter()
                .map(|id| message_row(USER, *id, *id * 10))
                .collect(),
        )
    };
    let cache = stored(ids.map(|id| message_id(USER, id)).to_vec());
    let search = wire([
        words(&[0x29ee847a, 0]),
        user_input(),
        words(&[0, 0x56e9f0e4, 0, 0, 0x7fffffff, 0, 100, 0x7fffffff, 0, 0, 0]),
    ]);
    check(
        [contract(
            input,
            json!({(POSITIONS):[position_page(5,&[(30,300,4),(90,900,0),(60,600,2)])],(SEARCH):[search_page(&photos)]}),
            json!({}),
            vec![
                list(USER, Value::Null),
                list_state(json!({"total":5,"loading":false})),
                fill(USER, 120, "earlier"),
                fill(42, 60, "later"),
                json!({"op":"payloads","methods":[SEARCH]}),
                fill(USER, 60, "around"),
                list_state(json!({"items":5,"loading":false})),
                cache.clone(),
                json!({"op":"listMore"}),
                json!({"op":"delete","ids":[message_id(USER,60)]}),
                list_state(json!({"total":4,"items":4,"loading":false})),
                cache,
            ],
            vec![
                Value::Null,
                listing(
                    5,
                    vec![
                        placeholder(0, USER, 90, 900),
                        placeholder(2, USER, 60, 600),
                        placeholder(4, USER, 30, 300),
                    ],
                ),
                json!(true),
                json!(true),
                json!({(SEARCH):[]}),
                json!(true),
                listing(5, full),
                recorded(&ids),
                Value::Null,
                json!(true),
                listing(4, remaining),
                recorded(&remaining_ids),
            ],
            json!({(POSITIONS):[position_request(user_input())],(SEARCH):[search]}),
        )],
        None,
    );
}

#[test]
fn migration_appends_legacy_anchors_and_removing_the_cached_link_drops_that_segment() {
    let main = position_request(channel_input());
    let legacy = position_request(group_input());
    let main_items = vec![
        placeholder(0, CHANNEL, 8, 800),
        placeholder(3, CHANNEL, 6, 600),
    ];
    let mut merged = main_items.clone();
    merged.extend([
        placeholder(4, GROUP, 45, 500),
        placeholder(5, GROUP, 31, 400),
    ]);
    check(
        [contract(
            migrated_setup(),
            json!({}),
            json!({(POSITIONS):{"entries":[
            {"request":main,"reply":position_page(4,&[(8,800,0),(6,600,3)])},
            {"request":legacy,"reply":position_page(2,&[(45,500,0),(31,400,1)])},
        ],"fallback":"PEER_ID_INVALID"}}),
            vec![
                list(CHANNEL, Value::Null),
                list_state(json!({"total":6})),
                fill(GROUP, 7, "later"),
                json!({"op":"removeMigration","peer":CHANNEL}),
                list_state(json!({"total":4,"loading":false})),
                fill(GROUP, 45, "earlier"),
            ],
            vec![
                Value::Null,
                listing(6, merged),
                json!(true),
                json!(true),
                listing(4, main_items),
                json!(true),
            ],
            json!({(POSITIONS):[main,legacy],(SEARCH):[]}),
        )],
        Some(POSITIONS),
    );
}

#[test]
fn a_failed_positions_request_resolves_focused_loading_without_requesting_a_hole() {
    let mut input = setup(&[USER]);
    input["close"] = json!([closed_photo_history(USER)]);
    let mut focus = message_id(USER, 22);
    focus["date"] = json!(220);
    check(
        [contract(
            input,
            json!({(POSITIONS):["FILTER_INVALID"]}),
            json!({}),
            vec![
                list(USER, focus),
                list_state(json!({"loading":false})),
                fill(USER, 22, "around"),
                list_state(json!({})),
            ],
            vec![
                Value::Null,
                listing(0, vec![]),
                json!(true),
                listing(0, vec![]),
            ],
            json!({(POSITIONS):[position_request(user_input())],(SEARCH):[]}),
        )],
        None,
    );
}
