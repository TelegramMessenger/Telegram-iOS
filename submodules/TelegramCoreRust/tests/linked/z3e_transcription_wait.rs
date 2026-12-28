use serde_json::{json, Value};

const UPLOAD: &str = "upload.saveFilePart";
const TRANSCRIBE: &str = "messages.transcribeAudioFile";

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn pending_transcription(id: i64, body: &str) -> Vec<u8> {
    assert!(body.len() < 254);
    let mut data = words(&[0x1f38_da69, 1]);
    data.extend_from_slice(&id.to_le_bytes());
    let mut text = vec![body.len() as u8];
    text.extend_from_slice(body.as_bytes());
    text.resize((text.len() + 3) & !3, 0);
    data.extend(text);
    data
}

#[cfg_attr(telegram_core_simulator, ignore = "macOS transcription API")]
#[test]
fn only_an_unanswered_transcription_times_out_and_a_pending_one_without_updates_stays_open() {
    assert_eq!(super::reference_platform(), "macos");
    super::require_linked_backend();
    let uploaded = words(&[0x9972_75b5]);
    let input = json!({
        "replies": {
            (UPLOAD): [uploaded, uploaded],
            (TRANSCRIBE): [pending_transcription(201, "draft")]
        }
    });
    let observed: Value = crate::common::batch("linked-z3e_transcription_wait", &[input]).remove(0);
    assert_eq!(
        observed,
        json!({
            "pending": {"values": [[201, "draft", true]], "error": null, "finished": false},
            "unanswered": {"values": [], "error": "timedOut", "finished": true},
            "waitedFullTimeout": true,
            "uploadParts": 2,
            "rpcCalls": 2
        })
    );
}
