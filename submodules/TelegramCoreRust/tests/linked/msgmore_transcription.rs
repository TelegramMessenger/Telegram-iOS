use serde_json::{json, Value};

type Bytes = Vec<u8>;
const TRANSCRIBE: &str = "messages.transcribeAudio";
const RATE: &str = "messages.rateTranscribedAudio";
const VECTOR: u32 = 0x1cb5c415;
const YES: u32 = 0x997275b5;
const NO: u32 = 0xbc799737;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn string(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn input_user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn transcribed(
    pending: bool,
    id: i64,
    text: &str,
    trial: Option<(u32, u32)>,
    timestamps: Option<&[(u32, u32)]>,
) -> Bytes {
    let flags =
        u32::from(pending) | u32::from(trial.is_some()) << 1 | u32::from(timestamps.is_some()) << 2;
    let mut data = [words(&[0x1f38da69, flags]), long(id), string(text)].concat();
    if let Some((count, until)) = trial {
        data.extend(words(&[count, until]));
    }
    if let Some(timestamps) = timestamps {
        data.extend(words(&[VECTOR, timestamps.len() as u32]));
        for (offset, time) in timestamps {
            data.extend(words(&[0x0c1032f2, *offset, *time]));
        }
    }
    data
}
fn transcribe(id: u32) -> Bytes {
    [words(&[0x269e9a49]), input_user(31), words(&[id])].concat()
}
fn rate(id: u32, transcription: i64, good: u32) -> Bytes {
    [
        words(&[0x7f1d072f]),
        input_user(31),
        words(&[id]),
        long(transcription),
        words(&[good]),
    ]
    .concat()
}
fn attribute(found: Value) -> Value {
    json!([found, "voice", null])
}
fn check(replies: Value, actions: Value, trace: Value, requests: Value) {
    super::require_linked_backend();
    let methods: Vec<_> = requests.as_object().unwrap().keys().collect();
    let input =
        json!({"users": [31, 32], "replies": replies, "actions": actions, "methods": methods});
    assert_eq!(
        crate::common::batch("linked-msgmore_transcription", &[input]),
        vec![json!({"trace": trace, "requests": requests})]
    );
}

#[test]
fn server_transcriptions_replace_the_attribute_and_update_the_free_trial_state() {
    check(
        json!({ (TRANSCRIBE): [
            transcribed(true, 9001, "partial", Some((3, 1_900_000_000)), Some(&[(0, 100), (5, 400)])),
            transcribed(false, 9002, "exhausted", Some((0, 1_900_000_000)), None),
            transcribed(false, 9003, "unlimited", None, Some(&[])),
        ] }),
        json!([
            ["message", [31, 1], 32],
            ["trial"],
            ["transcribe", [31, 1]],
            ["attribute", [31, 1]],
            ["trial"],
            ["transcribe", [31, 1]],
            ["attribute", [31, 1]],
            ["trial"],
            ["transcribe", [31, 1]],
            ["attribute", [31, 1]],
            ["trial"],
        ]),
        json!([
            null,
            "success",
            [
                [[9001, "partial", true, false, null, [[0, 100], [5, 400]]]],
                "voice",
                32
            ],
            [null, 3],
            "success",
            [[[9002, "exhausted", false, false, null, []]], "voice", 32],
            [1_900_000_000, 0],
            "success",
            [[[9003, "unlimited", false, false, null, []]], "voice", 32],
            [null, 1],
        ]),
        json!({ (TRANSCRIBE): [transcribe(1), transcribe(1), transcribe(1)] }),
    );
}

#[test]
fn transcription_without_trial_fields_keeps_a_larger_remaining_count() {
    check(
        json!({ (TRANSCRIBE): [transcribed(false, 7, "ok", None, None)] }),
        json!([
            ["message", [31, 1], null],
            ["setTrial", 1_900_000_000, 5],
            ["transcribe", [31, 1]],
            ["trial"],
        ]),
        json!(["success", [null, 5]]),
        json!({ (TRANSCRIBE): [transcribe(1)] }),
    );
}

#[test]
fn refused_transcriptions_store_the_error_but_flood_waits_only_start_the_cooldown() {
    check(
        json!({ (TRANSCRIBE): [
            "MSG_VOICE_TOO_LONG",
            "TRANSCRIPTION_FAILED",
            "FLOOD_WAIT_SOON",
            "FLOOD_WAIT_1000000",
        ] }),
        json!([
            ["message", [31, 1], null],
            ["message", [31, 2], null],
            ["message", [31, 3], null],
            ["message", [31, 4], null],
            ["message", [99, 5], null],
            ["transcribe", [31, 1]],
            ["attribute", [31, 1]],
            ["transcribe", [31, 2]],
            ["attribute", [31, 2]],
            ["transcribe", [31, 3]],
            ["attribute", [31, 3]],
            ["trial"],
            ["transcribe", [31, 4]],
            ["attribute", [31, 4]],
            ["trialIn"],
            ["transcribe", [99, 5]],
            ["attribute", [99, 5]],
        ]),
        json!([
            "error",
            attribute(json!([[0, "", false, false, 1, []]])),
            "error",
            attribute(json!([[0, "", false, false, 0, []]])),
            "error",
            attribute(json!([[0, "", false, false, 0, []]])),
            null,
            "error",
            attribute(json!([])),
            [1_000_000, 0],
            "error",
            attribute(json!([])),
        ]),
        json!({ (TRANSCRIBE): [transcribe(1), transcribe(2), transcribe(3), transcribe(4)] }),
    );
}

#[test]
fn rating_marks_the_message_first_and_ignores_the_server_answer() {
    check(
        json!({
            (TRANSCRIBE): [
                transcribed(false, 55, "rated", None, None),
                transcribed(false, 56, "again", None, None),
            ],
            (RATE): [words(&[YES]), "TRANSCRIPTION_ID_INVALID", words(&[NO])],
        }),
        json!([
            ["message", [31, 1], 32],
            ["message", [31, 2], null],
            ["message", [99, 3], null],
            ["transcribe", [31, 1]],
            ["rate", [31, 1], 55, true],
            ["attribute", [31, 1]],
            ["rate", [31, 1], -4, false],
            ["rate", [31, 2], 77, true],
            ["attribute", [31, 2]],
            ["rate", [99, 3], 1, true],
            ["transcribe", [31, 1]],
            ["attribute", [31, 1]],
        ]),
        json!([
            "success",
            true,
            [[[55, "rated", false, true, null, []]], "voice", 32],
            true,
            true,
            attribute(json!([])),
            true,
            "success",
            [[[56, "again", false, true, null, []]], "voice", 32],
        ]),
        json!({
            (TRANSCRIBE): [transcribe(1), transcribe(1)],
            (RATE): [rate(1, 55, YES), rate(1, -4, NO), rate(2, 77, YES)],
        }),
    );
}

#[test]
fn local_derived_data_is_set_per_key_and_an_emptied_attribute_stays() {
    check(
        json!({}),
        json!([
            ["message", [31, 1], null],
            ["message", [31, 2], null],
            ["derive", [31, 1], "b", 2],
            ["derive", [31, 1], "a", 1],
            ["derived", [31, 1]],
            ["derive", [31, 1], "a", 3],
            ["derive", [31, 1], "b", null],
            ["derived", [31, 1]],
            ["derive", [31, 1], "a", null],
            ["derived", [31, 1]],
            ["derive", [31, 2], "a", null],
            ["derived", [31, 2]],
        ]),
        json!([
            true,
            true,
            [["a", 1], ["b", 2]],
            true,
            true,
            [["a", 3]],
            true,
            [],
            true,
            null,
        ]),
        json!({}),
    );
}
