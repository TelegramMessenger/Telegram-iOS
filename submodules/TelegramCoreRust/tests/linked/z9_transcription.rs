use serde_json::{json, Value};

type Bytes = Vec<u8>;

const BOOL_TRUE: u32 = 0x9972_75b5;
const UPDATE_CONFIG: u32 = 0xa229_dd06;
const UPDATE_TRANSCRIBED_AUDIO_FILE: u32 = 0xc989_bb31;
const TRANSCRIBED_AUDIO: u32 = 0x1f38_da69;
const VECTOR: u32 = 0x1cb5_c415;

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

fn vector(records: &[Bytes]) -> Bytes {
    let mut data = words(&[VECTOR, records.len() as u32]);
    data.extend(records.iter().flatten().copied());
    data
}

fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}

fn update_transcribed(flags: u32, id: i64, body: &str) -> Bytes {
    join(&[
        words(&[UPDATE_TRANSCRIBED_AUDIO_FILE, flags]),
        long(id),
        text(body),
    ])
}

fn transcribed_audio(flags: u32, id: i64, body: &str, trial: Option<(u32, u32)>) -> Bytes {
    let mut parts = vec![words(&[TRANSCRIBED_AUDIO, flags]), long(id), text(body)];
    if let Some((num, until)) = trial {
        parts.push(words(&[num, until]));
    }
    join(&parts)
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-z9_transcription", inputs)
}

#[cfg_attr(telegram_core_simulator, ignore = "macOS transcription API")]
#[test]
fn macos_audio_file_transcription_updates_upload_rpc_and_languages() {
    assert_eq!(super::reference_platform(), "macos");
    let yes = words(&[BOOL_TRUE]);
    let inputs = vec![
        json!({
            "kind": "updates",
            "updates": [
                update_transcribed(1, 10, "draft"),
                words(&[UPDATE_CONFIG]),
                update_transcribed(0, 11, "final")
            ]
        }),
        json!({
            "kind": "transcribe",
            "header": "bad",
            "padding": 0,
            "duration": 5.0
        }),
        json!({
            "kind": "transcribe",
            "header": "OggS",
            "padding": 12,
            "duration": 5.0,
            "replies": {
                "upload.saveFilePart": ["UPLOAD_FAILED"]
            }
        }),
        json!({
            "kind": "transcribe",
            "header": "OggS",
            "padding": 20000,
            "duration": 5.0,
            "replies": {
                "upload.saveFilePart": [yes, yes],
                "messages.transcribeAudioFile": [transcribed_audio(2, 101, "hello", Some((3, 5000)))]
            }
        }),
        json!({
            "kind": "transcribe",
            "header": "OggS",
            "padding": 12,
            "duration": 5.0,
            "replies": {
                "upload.saveFilePart": [yes],
                "messages.transcribeAudioFile": [transcribed_audio(2, 102, "cooldown", Some((0, 9000)))]
            }
        }),
        json!({
            "kind": "transcribe",
            "header": "OggS",
            "padding": 12,
            "duration": 5.0,
            "initialCooldown": 8000,
            "replies": {
                "upload.saveFilePart": [yes],
                "messages.transcribeAudioFile": [transcribed_audio(0, 103, "cleared", None)]
            }
        }),
        json!({
            "kind": "transcribe",
            "header": "OggS",
            "padding": 12,
            "duration": 5.0,
            "replies": {
                "upload.saveFilePart": [yes],
                "messages.transcribeAudioFile": ["FLOOD_WAIT_45"]
            }
        }),
        json!({
            "kind": "transcribe",
            "header": "OggS",
            "padding": 12,
            "duration": 5.0,
            "replies": {
                "upload.saveFilePart": [yes],
                "messages.transcribeAudioFile": ["TRANSCRIPTION_FAILED"]
            }
        }),
        json!({
            "kind": "languages",
            "peerKind": "secret"
        }),
        json!({
            "kind": "languages",
            "peerKind": "none",
            "replies": {
                "messages.getTranscriptionLangs": [vector(&[text(""), text("en"), text("ru"), text("de"), text("fr")])]
            }
        }),
        json!({
            "kind": "languages",
            "peerKind": "user",
            "replies": {
                "messages.getTranscriptionLangs": [vector(&[text("es")])]
            }
        }),
        json!({
            "kind": "languages",
            "peerKind": "none",
            "replies": {
                "messages.getTranscriptionLangs": ["LANG_ERROR"]
            }
        }),
        json!({
            "kind": "languages",
            "peerKind": "none"
        }),
    ];
    let out = run(&inputs);
    assert_eq!(out[0], json!([[10, "draft", true], [11, "final", false]]));
    assert_eq!(
        out[1],
        json!({
            "values": [],
            "error": "invalidAudio",
            "remainingCount": 1,
            "hasCooldown": false,
            "cooldownUntilTime": null,
            "uploadParts": 0,
            "rpcCalls": 0
        })
    );
    assert_eq!(out[2]["error"], json!("generic"));
    assert_eq!(out[2]["rpcCalls"], json!(0));
    assert_eq!(
        out[3],
        json!({
            "values": [[101, "hello", false]],
            "error": null,
            "remainingCount": 3,
            "hasCooldown": false,
            "cooldownUntilTime": null,
            "uploadParts": 2,
            "rpcCalls": 1
        })
    );
    assert_eq!(
        out[4],
        json!({
            "values": [[102, "cooldown", false]],
            "error": null,
            "remainingCount": 0,
            "hasCooldown": true,
            "cooldownUntilTime": 9000,
            "uploadParts": 1,
            "rpcCalls": 1
        })
    );
    assert_eq!(
        out[5],
        json!({
            "values": [[103, "cleared", false]],
            "error": null,
            "remainingCount": 1,
            "hasCooldown": false,
            "cooldownUntilTime": null,
            "uploadParts": 1,
            "rpcCalls": 1
        })
    );
    assert_eq!(out[6]["error"], json!("limitExceeded(45)"));
    assert_eq!(out[6]["remainingCount"], json!(0));
    assert_eq!(out[6]["hasCooldown"], json!(true));
    assert_eq!(out[7]["error"], json!("failed"));
    assert_eq!(out[8], json!({"langs": [], "rpcCalls": 0, "payloads": []}));
    assert_eq!(out[9]["langs"], json!(["en", "ru", "de"]));
    assert_eq!(out[9]["rpcCalls"], json!(1));
    assert_eq!(out[10]["langs"], json!(["es"]));
    assert_eq!(out[10]["rpcCalls"], json!(1));
    assert_eq!(out[11]["langs"], json!([]));
    assert_eq!(out[11]["rpcCalls"], json!(1));
    assert_eq!(out[12]["langs"], json!([]));
    assert_eq!(out[12]["rpcCalls"], json!(1));
}
