use serde_json::{json, Value};

type Bytes = Vec<u8>;

const TYPING: &str = "messages.setTyping";
const ENCRYPTED: &str = "messages.setEncryptedTyping";
const STATUS: &str = "account.updateStatus";
const TYPING_ACTION: u32 = 0x16bf744e;
const BOOL_TRUE: u32 = 0x997275b5;
const BOOL_FALSE: u32 = 0xbc799737;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn text(value: &str) -> Bytes {
    let mut bytes = vec![u8::try_from(value.len()).unwrap()];
    bytes.extend(value.as_bytes());
    while bytes.len() % 4 != 0 {
        bytes.push(0);
    }
    bytes
}

fn check(input: Value, expected: Value) {
    super::require_linked_backend();
    let mut input = input;
    let methods: Vec<String> = expected["requests"]
        .as_object()
        .unwrap()
        .keys()
        .cloned()
        .collect();
    input["methods"] = json!(methods);
    let actual = crate::common::batch("linked-managed_activities", &[input]);
    if actual != vec![expected.clone()] {
        eprintln!("DIFF {}\t{}", actual[0], expected);
    }
    assert_eq!(actual, vec![expected]);
}

fn user(id: u32) -> Bytes {
    words(&[0xdde8a54c, id, 0, id + 1000, 0])
}

fn channel(id: u32) -> Bytes {
    words(&[0x27bcbbfc, id, 0, id + 2000, 0])
}

fn typing(peer: Bytes, topic: Option<u32>, action: Bytes) -> Bytes {
    let mut bytes = words(&[0x58943ee2, u32::from(topic.is_some())]);
    bytes.extend(peer);
    if let Some(topic) = topic {
        bytes.extend(words(&[topic]));
    }
    bytes.extend(action);
    bytes
}

fn activities(peer: Value, kinds: &[Value]) -> Vec<Value> {
    let mut steps = Vec::new();
    let mut sent = 0;
    for kind in kinds {
        sent += 1;
        let mut add = kind.clone();
        add["peer"] = peer.clone();
        add["wait"] = json!({ (TYPING): sent });
        let mut remove = kind.clone();
        remove["peer"] = peer.clone();
        remove["present"] = json!(false);
        remove["sleep"] = json!(0.1);
        steps.push(add);
        steps.push(remove);
    }
    steps
}

#[test]
fn every_activity_of_a_chat_is_sent_as_its_action() {
    let kinds = [
        json!({"activity": "typing"}),
        json!({"activity": "recordingVoice"}),
        json!({"activity": "playingGame"}),
        json!({"activity": "uploadingFile", "progress": 10}),
        json!({"activity": "uploadingPhoto", "progress": 20}),
        json!({"activity": "uploadingVideo", "progress": 30}),
        json!({"activity": "recordingInstantVideo"}),
        json!({"activity": "uploadingInstantVideo", "progress": 40}),
        json!({"activity": "speaking", "progress": 50}),
        json!({"activity": "choosingSticker"}),
        json!({"activity": "interacting", "emoticon": "ab", "message": 77}),
        json!({"activity": "seeing", "emoticon": "cd"}),
    ];
    let interaction = [
        words(&[0x25972bcb]),
        text("ab"),
        words(&[77, 0x7d748d04]),
        text(""),
    ]
    .concat();
    let seen = [words(&[0xb665902e]), text("cd")].concat();
    let actions = [
        words(&[TYPING_ACTION]),
        words(&[0xd52f73f7]),
        words(&[0xdd6a8f48]),
        words(&[0xaa0cd9e4, 10]),
        words(&[0xd1d34a26, 20]),
        words(&[0xe9763aec, 30]),
        words(&[0x88f27fbc]),
        words(&[0x243e1c66, 40]),
        words(&[0xd92c2285]),
        words(&[0xb05ac6b1]),
        interaction,
        seen,
    ];
    let requests: Vec<Bytes> = actions
        .into_iter()
        .map(|action| typing(user(5), None, action))
        .collect();
    let mut replies = vec![json!("PEER_ID_INVALID")];
    replies.extend((1..12).map(|_| json!(words(&[BOOL_TRUE]))));
    check(
        json!({
            "peers": [["user", 5, "online"]],
            "replies": {(TYPING): replies},
            "steps": activities(json!(["user", 5]), &kinds)
        }),
        json!({"steps": [], "requests": {(TYPING): requests}}),
    );
}

#[test]
fn typing_is_sent_only_to_users_seen_recently() {
    let mut steps = Vec::new();
    for id in [6, 7, 8, 9, 10, 1000, 99] {
        steps.push(json!({"activity": "typing", "peer": ["user", id], "sleep": 0.3}));
        steps.push(json!({"activity": "typing", "peer": ["user", id], "present": false}));
    }
    steps.push(json!({"activity": "typing", "peer": ["user", 11], "wait": {(TYPING): 1}}));
    steps.push(json!({"activity": "typing", "peer": ["user", 5], "wait": {(TYPING): 2}}));
    check(
        json!({
            "peers": [
                ["user", 5, "online"], ["user", 6, "stale"], ["user", 7, "lastWeek"],
                ["user", 8, "lastMonth"], ["user", 9, "none"], ["user", 10],
                ["user", 1000, "online"], ["user", 11, "recently"]
            ],
            "steps": steps
        }),
        json!({"steps": [], "requests": {(TYPING): [
            typing(user(11), None, words(&[TYPING_ACTION])),
            typing(user(5), None, words(&[TYPING_ACTION]))
        ]}}),
    );
}

#[test]
fn a_channel_hears_only_speaking_and_a_group_hears_everything() {
    check(
        json!({
            "peers": [["channel", 7, "broadcast"], ["channel", 8, "group"]],
            "steps": [
                {"activity": "typing", "peer": ["channel", 7], "sleep": 0.3},
                {"activity": "typing", "peer": ["channel", 7], "present": false},
                {"activity": "speaking", "peer": ["channel", 7], "voice": true, "wait": {(TYPING): 1}},
                {"activity": "typing", "peer": ["channel", 8], "thread": 33, "wait": {(TYPING): 2}},
                {"activity": "typing", "peer": ["channel", 8], "wait": {(TYPING): 3}}
            ]
        }),
        json!({"steps": [], "requests": {(TYPING): [
            typing(channel(7), None, words(&[0xd92c2285])),
            typing(channel(8), Some(33), words(&[TYPING_ACTION])),
            typing(channel(8), None, words(&[TYPING_ACTION]))
        ]}}),
    );
}

#[test]
fn a_secret_chat_hears_only_text_typing() {
    check(
        json!({
            "peers": [["secret", 12]],
            "replies": {(ENCRYPTED): ["CHAT_ID_INVALID"]},
            "steps": [
                {"activity": "recordingVoice", "peer": ["secret", 12], "sleep": 0.3},
                {"activity": "recordingVoice", "peer": ["secret", 12], "present": false},
                {"activity": "typing", "peer": ["secret", 12], "wait": {(ENCRYPTED): 1}, "sleep": 0.3}
            ]
        }),
        json!({"steps": [], "requests": {
            (ENCRYPTED): [words(&[0x791451ed, 0xf141b5e1, 12, 3012, 0, BOOL_TRUE])],
            (TYPING): []
        }}),
    );
}

#[test]
fn a_repeated_activity_is_resent_after_a_second_or_when_its_progress_changes() {
    let upload = |progress: u32| typing(user(5), None, words(&[0xaa0cd9e4, progress]));
    check(
        json!({
            "peers": [["user", 5, "online"]],
            "steps": [
                {"activity": "uploadingFile", "progress": 1, "peer": ["user", 5], "wait": {(TYPING): 1}},
                {"activity": "uploadingFile", "progress": 1, "peer": ["user", 5], "sleep": 0.2, "observe": true},
                {"activity": "uploadingFile", "progress": 2, "peer": ["user", 5], "wait": {(TYPING): 2}},
                {"sleep": 1.5},
                {"activity": "uploadingFile", "progress": 2, "peer": ["user", 5], "wait": {(TYPING): 3}}
            ]
        }),
        json!({
            "steps": [{"sent": {(TYPING): 1}, "busy": false}],
            "requests": {(TYPING): [upload(1), upload(2), upload(2)]}
        }),
    );
}

#[test]
fn online_presence_is_reported_refreshed_every_half_minute_and_withdrawn() {
    let status = |offline: u32| words(&[0x6628562c, offline]);
    check(
        json!({
            "replies": {(STATUS): [
                {"held": words(&[BOOL_TRUE])},
                "STATUS_INVALID",
                words(&[BOOL_TRUE])
            ]},
            "steps": [
                {"online": false, "sleep": 0.3, "observe": true},
                {"online": true, "wait": {(STATUS): 1}, "sleep": 0.3, "observe": true},
                {"release": true, "sleep": 0.3, "observe": true},
                {"online": true, "sleep": 0.3, "observe": true},
                {"wait": {(STATUS): 2}, "sleep": 0.3, "observe": true},
                {"online": false, "wait": {(STATUS): 3}, "sleep": 0.3, "observe": true},
                {"sleep": 31.0, "observe": true}
            ]
        }),
        json!({
            "steps": [
                {"sent": {(STATUS): 0}, "busy": false},
                {"sent": {(STATUS): 1}, "busy": true},
                {"sent": {(STATUS): 1}, "busy": false},
                {"sent": {(STATUS): 1}, "busy": false},
                {"sent": {(STATUS): 2}, "busy": false},
                {"sent": {(STATUS): 3}, "busy": false},
                {"sent": {(STATUS): 3}, "busy": false}
            ],
            "requests": {(STATUS): [status(BOOL_FALSE), status(BOOL_FALSE), status(BOOL_TRUE)]}
        }),
    );
}
