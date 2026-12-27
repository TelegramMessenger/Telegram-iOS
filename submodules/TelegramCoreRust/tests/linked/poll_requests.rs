use serde_json::{json, Value};

const ID: i64 = 9_007_199_254_740_993;
const A: &[u8] = &[0, 255, 42];
const B: &[u8] = &[255, 0];
const VOTE: &str = "messages.sendVote";
const PAGE: &str = "messages.getPollVotes";

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn blob(bytes: &[u8]) -> Vec<u8> {
    let mut result = if bytes.len() < 254 {
        vec![bytes.len() as u8]
    } else {
        words(&[254 | ((bytes.len() as u32) << 8)])
    };
    result.extend_from_slice(bytes);
    while result.len() % 4 != 0 {
        result.push(0);
    }
    result
}

fn text(s: &str) -> Vec<u8> {
    blob(s.as_bytes())
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn formatted(s: &str, entities: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x751f3146]), text(s), vector(entities)].concat()
}

fn input_peer() -> Vec<u8> {
    words(&[0xdde8a54c, 11, 0, 1011, 0])
}
fn peer(id: i64) -> Vec<u8> {
    [words(&[0x59511722]), long(id)].concat()
}
fn updates(items: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x74ae4240]),
        vector(items),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ]
    .concat()
}

fn answer(s: &str, option: &[u8], entities: &[Vec<u8>], author: Option<i64>) -> Vec<u8> {
    let mut value = [
        words(&[0x4b7d786a, if author.is_some() { 2 } else { 0 }]),
        formatted(s, entities),
        blob(option),
    ]
    .concat();
    if let Some(id) = author {
        value.extend(peer(id));
        value.extend(words(&[7100]));
    }
    value
}

fn tally(option: &[u8], flags: u32, count: u32, recent: i64) -> Vec<u8> {
    [
        words(&[0x3645230a, flags | 4]),
        blob(option),
        words(&[count]),
        vector(&[peer(recent)]),
    ]
    .concat()
}

fn vote_request(options: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x10ea6184]),
        input_peer(),
        words(&[77]),
        vector(options),
    ]
    .concat()
}

fn scenario(
    method: &str,
    replies: Value,
    actions: Value,
    trace: Value,
    requests: Value,
) -> (Value, Value) {
    (
        json!({"users":[11],"local":12,"namespace":0,"hold":false,"replies":{(method):replies},"actions":actions}),
        json!({"trace":trace,"requests":{(method):requests}}),
    )
}

fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    assert_eq!(
        crate::common::batch("linked-poll_requests", &inputs),
        expected
    );
}

fn poll(id: i64, count: Option<i32>) -> Value {
    let voters = count.map(|n| json!([{"option":A,"selected":true,"correct":true,"count":n}]));
    json!({"ns":15,"id":id,"publicity":0,"quiz":false,"multiple":false,"text":"Original poll","entities":[],
        "options":[{"text":"First","entities":[],"option":A}],"voters":voters,"total":count,"recent":[],
        "solution":{"text":"Keep","entities":[]},"unseen":true,"stats":true,"closed":false,"hash":31,
        "policy":[false,false,false,false,false],"countries":[]})
}

fn seed(peer: i64, ids: &[i32], model: Value) -> Value {
    json!({"op":"seed","peer":peer,"ids":ids,"date":7100,"text":"Fixture","poll":model})
}

fn vote(peer: i64, options: &[&[u8]]) -> Value {
    json!({"op":"vote","peer":peer,"id":77,"options":options})
}

#[test]
fn minimal_results_merge_by_binary_option_across_both_stored_messages() {
    let mut model = poll(ID, Some(5));
    model["options"]
        .as_array_mut()
        .unwrap()
        .push(json!({"text":"Second","entities":[],"option":B}));
    let update = [
        words(&[0xd64c522b, 0]),
        long(ID),
        words(&[0xba7bb15e, 15]),
        vector(&[tally(B, 2, 2, 13), tally(A, 0, 6, 12)]),
        words(&[8]),
        vector(&[peer(13)]),
    ]
    .concat();
    let expected = json!([
        15,
        ID,
        0,
        "poll",
        false,
        "Original poll",
        [],
        [["First", [], A, null, null], ["Second", [], B, null, null]],
        null,
        false,
        null,
        null,
        31,
        [false, false, false, false, false],
        [],
        null,
        [[B, false, true, 2, [13]], [A, true, true, 6, [12]]],
        8,
        [13],
        ["Keep", []],
        true,
        false
    ]);
    check(vec![scenario(
        VOTE,
        json!([updates(&[update])]),
        json!([seed(11,&[77,78],model),vote(11,&[B,A]),{"op":"stored","peer":11,"id":77},{"op":"stored","peer":11,"id":78}]),
        json!([[null, expected], expected, expected]),
        json!([vote_request(&[blob(B), blob(A)])]),
    )]);
}

fn policy(hash: i64) -> Vec<u8> {
    [
        words(&[90, 8000]),
        vector(&[text("AE"), text("JP")]),
        long(hash),
    ]
    .concat()
}

fn solution() -> Vec<u8> {
    [text("Why"), vector(&[words(&[0x826f8b60, 0, 3])])].concat()
}

#[test]
fn full_results_replace_the_definition_and_retain_the_stored_map() {
    let mut model = poll(ID, Some(5));
    model["media"] = json!({"type":"map","lat":10,"lon":20});
    let hash = -4_294_967_298_i64;
    let update = [
        words(&[0xd64c522b, 1]),
        long(ID),
        words(&[0x966e2dbf]),
        long(ID),
        words(&[0x1bff]),
        formatted("Quiz now", &[words(&[0xbd610bc9, 0, 4])]),
        vector(&[answer("First", A, &[], Some(15))]),
        policy(hash),
        words(&[0xba7bb15e, 0xde]),
        vector(&[tally(A, 3, 8, 15)]),
        words(&[8]),
        vector(&[peer(15)]),
        solution(),
    ]
    .concat();
    let expected = json!([15,ID,1,"quiz",true,"Quiz now",[{"start":0,"end":4,"_rawValue":6}],
        [["First",[],A,7100,15]],null,true,90,8000,hash,[true,true,true,true,true],["AE","JP"],[10,20],
        [[A,true,true,8,[15]]],8,[15],["Why",[{"start":0,"end":3,"_rawValue":7}]],true,true]);
    check(vec![scenario(
        VOTE,
        json!([updates(&[update])]),
        json!([seed(11,&[77],model),vote(11,&[]),{"op":"stored","peer":11,"id":77}]),
        json!([[null, expected], expected]),
        json!([vote_request(&[])]),
    )]);
}

#[test]
fn restrictions_generic_errors_and_absent_poll_updates_have_distinct_outcomes() {
    let missing = [words(&[0xd64c522b, 0]), long(999), words(&[0xba7bb15e, 0])].concat();
    let unrelated = [words(&[0xe5bdf8de]), long(11), words(&[0x09d05049])].concat();
    let combined = [
        words(&[0x725b04c3]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0, 0]),
    ]
    .concat();
    let actions = [11, 11, 11, 11, 12].map(|id| vote(id, &[A]));
    check(vec![scenario(
        VOTE,
        json!([
            "POLL_MEMBER_RESTRICTED",
            "POLL_CLOSED",
            updates(&[unrelated, missing]),
            combined
        ]),
        json!(actions),
        json!([
            ["restrictedToSubscribers", null],
            ["generic", null],
            [null, null],
            [null, null],
            [null, null]
        ]),
        json!(vec![vote_request(&[blob(A)]); 4]),
    )]);
}

#[test]
fn added_answers_encode_supported_attachments_and_omit_missing_urls() {
    let url = "https://example.test/link";
    let media = [
        json!({"type":"photo","ns":0,"id":51,"cloud":52,"hash":-53}),
        json!({"type":"file","ns":5,"id":61,"cloud":62,"hash":-63,"reference":[0,128,255],"size":8,"dc":2,"name":"file","mime":"application/octet-stream"}),
        json!({"type":"map","lat":10.25,"lon":-20.5,"radius":15}),
        json!({"type":"map","lat":10.25,"lon":-20.5,"venue":{"title":"Cafe","provider":"maps"}}),
        json!({"type":"page","ns":6,"id":71,"date":7200,"url":url}),
        json!({"type":"page","ns":6,"id":72,"date":7200}),
        Value::Null,
    ];
    let mut actions:Vec<_> = media.iter().map(|item|json!({"op":"add","peer":11,"id":77,"text":"Add 📌","entities":[{"start":0,"end":3,"_rawValue":6}],"media":item})).collect();
    actions.push(json!({"op":"add","peer":11,"id":77,"text":"Rejected","entities":[]}));
    actions.push(json!({"op":"add","peer":12,"id":77,"text":"Unaddressable","entities":[]}));
    let coordinates = [10.25_f64.to_le_bytes(), (-20.5_f64).to_le_bytes()].concat();
    let attachments = [
        [
            words(&[0xe3af4434, 0, 0x3bb3b94a]),
            long(52),
            long(-53),
            blob(&[]),
        ]
        .concat(),
        [
            words(&[0xa8763ab5, 0, 0x1abfb575]),
            long(62),
            long(-63),
            blob(&[0, 128, 255]),
        ]
        .concat(),
        [
            words(&[0xf9c44144, 0x48222faf, 1]),
            coordinates.clone(),
            words(&[15]),
        ]
        .concat(),
        [
            words(&[0xc13d1c11, 0x48222faf, 0]),
            coordinates,
            text("Cafe"),
            text(""),
            text("maps"),
            text(""),
            text(""),
        ]
        .concat(),
        [words(&[0xc21b8849, 4]), text(url)].concat(),
    ];
    let header = [words(&[0x19bc4b6d]), input_peer(), words(&[77, 0x199fed96])].concat();
    let body = formatted("Add 📌", &[words(&[0xbd610bc9, 0, 3])]);
    let mut requests: Vec<_> = attachments
        .into_iter()
        .map(|item| [header.clone(), words(&[1]), body.clone(), item].concat())
        .collect();
    requests.extend(vec![[header.clone(), words(&[0]), body].concat(); 2]);
    requests.push([header, words(&[0]), formatted("Rejected", &[])].concat());
    let mut replies = vec![json!(updates(&[])); 7];
    replies.push(json!("POLL_CLOSED"));
    check(vec![scenario(
        "messages.addPollAnswer",
        json!(replies),
        json!(actions),
        json!([true, true, true, true, true, true, true, false, true]),
        json!(requests),
    )]);
}

#[test]
fn deleting_binary_options_crosses_the_short_length_boundary_and_propagates_errors() {
    let mut actions = Vec::new();
    let mut requests = Vec::new();
    for (id, len) in [(77, 253), (78, 254), (79, 255), (80, 0)] {
        let option = vec![0xfa_u8; len];
        actions.push(json!({"op":"delete","peer":11,"id":id,"option":option}));
        requests.push(
            [
                words(&[0xac8505a5]),
                input_peer(),
                words(&[id]),
                blob(&option),
            ]
            .concat(),
        );
    }
    actions.push(json!({"op":"delete","peer":12,"id":77,"option":A}));
    let ok = updates(&[]);
    check(vec![scenario(
        "messages.deletePollAnswer",
        json!([ok, ok, ok, "POLL_ANSWER_INVALID"]),
        json!(actions),
        json!([true, true, true, false, true]),
        json!(requests),
    )]);
}

#[test]
fn closing_quizzes_serializes_matching_answer_indexes_and_skips_unsupported_messages() {
    let bold = json!([{"start":0,"end":4,"_rawValue":6}]);
    let quiz = json!({"ns":15,"id":ID,"publicity":1,"quiz":true,"multiple":true,"text":"Quiz","entities":bold,
        "options":[{"text":"First","entities":[],"option":A},{"text":"Second","entities":[],"option":B},
                   {"text":"Third","entities":bold,"option":[3]}],
        "answers":[[3],[99],A],"recent":[],"solution":{"text":"Why","entities":[{"start":0,"end":3,"_rawValue":7}]},
        "stats":false,"closed":false,"timeout":90,"deadline":8000,"hash":i64::MIN,
        "policy":[true,true,true,true,true],"countries":["AE","JP"]});
    let mut plain = poll(44, None);
    plain["text"] = json!("Plain");
    plain["hash"] = json!(123);
    plain["solution"] = Value::Null;
    plain["unseen"] = Value::Null;
    plain["stats"] = json!(false);
    let mut local = poll(47, None);
    local["ns"] = json!(14);
    let mut actions = vec![
        seed(11, &[77], quiz.clone()),
        seed(11, &[78], plain),
        seed(11, &[79], local),
        seed(11, &[80], Value::Null),
        seed(12, &[81], quiz),
    ];
    for (peer, id) in [(11, 77), (11, 78), (11, 79), (11, 80), (12, 81), (11, 99)] {
        actions.push(json!({"op":"close","peer":peer,"id":id}));
    }
    let header = [words(&[0x56a3cbbd, 1 << 14]), input_peer()].concat();
    let bold = [words(&[0xbd610bc9, 0, 4])];
    let options = [
        answer("First", A, &[], None),
        answer("Second", B, &[], None),
        answer("Third", &[3], &bold, None),
    ];
    let quiz_body = [
        header.clone(),
        words(&[77, 0x883a4108, 3, 0x966e2dbf]),
        long(ID),
        words(&[0x1bff]),
        formatted("Quiz", &bold),
        vector(&options),
        policy(0),
        vector(&[words(&[0]), words(&[2])]),
        solution(),
    ]
    .concat();
    let plain_body = [
        header,
        words(&[78, 0x883a4108, 0, 0x966e2dbf]),
        long(44),
        words(&[1]),
        formatted("Plain", &[]),
        vector(&options[..1]),
        long(0),
    ]
    .concat();
    check(vec![scenario(
        "messages.editMessage",
        json!([updates(&[]), "MESSAGE_EDIT_TIME_EXPIRED"]),
        json!(actions),
        json!([true, true, true, true, true, true]),
        json!([quiz_body, plain_body]),
    )]);
}

fn page_request(offset: Option<&str>) -> Vec<u8> {
    let (flags, limit) = if offset.is_some() { (3, 50) } else { (1, 10) };
    [
        words(&[0xb86e380e, flags]),
        input_peer(),
        words(&[77]),
        blob(A),
        offset.map(text).unwrap_or_default(),
        words(&[limit]),
    ]
    .concat()
}

fn page(count: u32, votes: &[Vec<u8>], users: &[Vec<u8>], offset: Option<&str>) -> Vec<u8> {
    [
        words(&[0x4899484e, u32::from(offset.is_some()), count]),
        vector(votes),
        vector(&[]),
        vector(users),
        offset.map(text).unwrap_or_default(),
    ]
    .concat()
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

fn voter(id: i64, date: u32) -> Vec<u8> {
    [words(&[0x74cda504]), peer(id), words(&[date])].concat()
}

fn open(peer: i64, model: Value) -> Value {
    json!({"op":"open","peer":peer,"id":77,"poll":model})
}
fn state(loading: bool) -> Value {
    json!({"op":"state","option":A,"loading":loading})
}

#[test]
fn voter_pages_resolve_three_vote_types_deduplicate_and_cache_only_the_first_page() {
    let first = [words(&[0xb6cc2d5c]), peer(15), blob(A), words(&[7101])].concat();
    let third = [
        words(&[0x4628f6e6]),
        peer(17),
        vector(&[blob(A), blob(B)]),
        words(&[7103]),
    ]
    .concat();
    let cursor = "next-🧭";
    let initial = page(
        2,
        &[first, voter(16, 7102), third, voter(99, 7104)],
        &[
            user(15, "First voter"),
            user(16, "Second voter"),
            user(17, "Third voter"),
        ],
        Some(cursor),
    );
    let next = page(
        45,
        &[voter(15, 7199), voter(18, 7105), voter(99, 7104)],
        &[user(18, "Fourth voter")],
        None,
    );
    check(vec![scenario(
        PAGE,
        json!([initial, next]),
        json!([open(11,poll(ID,Some(2))),state(false),{"op":"more","option":[99]},{"op":"more","option":A},{"op":"state","option":A,"loading":false,"canLoadMore":false},
            {"op":"cache","ns":15,"id":ID,"option":A},{"op":"name","peer":18}]),
        json!([
            [[[15, 7101], [16, 7102], [17, 7103]], false, true, true, 3],
            [
                [[15, 7101], [16, 7102], [17, 7103], [18, 7105]],
                false,
                true,
                false,
                4
            ],
            [15, ID, A, [15, 16, 17], [7101, 7102, 7103], 2],
            "Fourth voter"
        ]),
        json!([page_request(None), page_request(Some(cursor))]),
    )]);
}

#[test]
fn a_pending_refresh_uses_only_complete_cache_entries_with_matching_counts() {
    let mut cases = Vec::new();
    for (id, count, peers, dates, pending) in [
        (
            81,
            2,
            json!([15]),
            json!([7120]),
            json!([[[15, 7120]], true, true, true, 2]),
        ),
        (
            82,
            3,
            json!([15]),
            json!([7121]),
            json!([[], true, false, true, 3]),
        ),
        (
            83,
            2,
            json!([15, 99]),
            json!([7122, 7123]),
            json!([[], true, false, true, 2]),
        ),
        (
            84,
            1,
            json!([15]),
            json!([7124]),
            json!([[[15, 7124]], true, true, false, 1]),
        ),
    ] {
        let (mut input, expected) = scenario(
            PAGE,
            json!([page(0, &[], &[], None)]),
            json!([{"op":"seedCache","ns":15,"id":id,"option":A,"peers":peers,"dates":dates,"count":if id==84{1}else{2}},
                open(11,poll(id,Some(count))),state(true),{"op":"release"},state(false),{"op":"cache","ns":15,"id":id,"option":A}]),
            json!([pending, [[], false, true, false, 0], [15, id, A, [], [], 0]]),
            json!([page_request(None)]),
        );
        input["users"] = json!([11, 15]);
        input["hold"] = json!(true);
        cases.push((input, expected));
    }
    check(cases);
}

#[test]
fn failed_pagination_preserves_loaded_voters_and_an_unaddressable_peer_finishes_empty() {
    let (mut input, expected) = scenario(
        PAGE,
        json!([
            page(9, &[voter(15, 7101)], &[], Some("more")),
            "POLL_VOTE_REQUIRED"
        ]),
        json!([open(11,poll(ID,None)),state(false),{"op":"more","option":A},{"op":"state","option":A,"loading":false,"canLoadMore":false},
            {"op":"cache","ns":15,"id":ID,"option":A},open(12,poll(48,None)),state(false)]),
        json!([
            [[[15, 7101]], false, true, true, 9],
            [[[15, 7101]], false, true, false, 1],
            [15, ID, A, [15], [7101], 9],
            [[], false, true, false, 0]
        ]),
        json!([page_request(None), page_request(Some("more"))]),
    );
    input["users"] = json!([11, 15]);
    check(vec![(input, expected)]);
}
