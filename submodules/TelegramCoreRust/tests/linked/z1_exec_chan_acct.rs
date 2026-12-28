use serde_json::{json, Value};

fn w(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(v: i64) -> [u32; 2] {
    [v as u32, (v >> 32) as u32]
}

fn text(s: &str) -> Vec<u8> {
    let mut r = vec![s.len() as u8];
    r.extend_from_slice(s.as_bytes());
    r.resize((r.len() + 3) & !3, 0);
    r
}

fn join(parts: &[Vec<u8>]) -> Vec<u8> {
    parts.concat()
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    join(&[w(&[0x1cb5c415, items.len() as u32]), items.concat()])
}

fn peer_channel(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0xa2a5371e, a, b])
}

fn state(pts: u32, qts: u32, date: u32, seq: u32) -> Vec<u8> {
    w(&[0xa56c2a3e, pts, qts, date, seq, 0])
}

fn dialogs_empty() -> Vec<u8> {
    join(&[
        w(&[0x2dfdd993, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}

fn dialogs_not_modified() -> Vec<u8> {
    w(&[0xf0e3e596, 0])
}

fn no_folders() -> Vec<u8> {
    w(&[0x2ad93719, 0, 0x1cb5c415, 0])
}

fn channel(id: i64, access_hash: i64, title: &str) -> Vec<u8> {
    let [ia, ib] = long(id);
    let [ha, hb] = long(access_hash);
    join(&[
        w(&[0x7ad15240, (1 << 5) | (1 << 13), 0, ia, ib, ha, hb]),
        text(title),
        w(&[0x37c1011c, 100]),
    ])
}

fn dialog_channel(id: i64, top_message: u32, pts: u32) -> Vec<u8> {
    join(&[
        w(&[0xfc89f7f3, 1 << 0]),
        peer_channel(id),
        w(&[top_message, 0, 0, 0, 0, 0, 0, 0x99622c0c, 0, pts]),
    ])
}

fn channel_message(id: u32, chan_id: i64, date: u32, body: &str) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, 0, 0, id]),
        peer_channel(chan_id),
        w(&[date]),
        text(body),
    ])
}

fn dialogs_with_channel(chan_id: i64, top_id: u32, pts: u32) -> Vec<u8> {
    join(&[
        w(&[0x2dfdd993, 0]),
        vector(&[dialog_channel(chan_id, top_id, pts)]),
        vector(&[channel_message(top_id, chan_id, 100, "hi")]),
        vector(&[channel(chan_id, 101, "C1")]),
        vector(&[]),
    ])
}

fn peer_dialogs_empty() -> Vec<u8> {
    join(&[
        w(&[0xa749f3e5, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        w(&[0xa56c2a3e, 10, 1, 100, 1, 0]),
    ])
}

fn channel_diff_empty(pts: u32) -> Vec<u8> {
    w(&[0x3e11affb, 1, pts])
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z1_exec_chan_acct", &[input])
        .pop()
        .unwrap()
}

#[test]
fn channel_and_account_executors_handle_missing_state_missing_peers_and_bad_guards() {
    let observed = run(json!({ "kind": "noState" }));
    assert_eq!(observed, json!({ "ok": true }));
}

#[test]
fn channel_and_account_executors_handle_poll_trigger_deferred_top_replay_race_archive_not_modified_reset_channels_and_released_host(
) {
    let observed = run(json!({
        "kind": "chanAcct",
        "replies": {
            "messages.getPeerDialogs": [{ "ok": peer_dialogs_empty() }],
            "updates.getChannelDifference": [{ "ok": channel_diff_empty(1) }],
            "updates.getState": [
                { "ok": state(40, 2, 110, 3) },
                { "ok": state(50, 2, 111, 3) },
                { "ok": state(51, 2, 112, 3) },
                { "ok": state(60, 2, 113, 3) }
            ],
            "messages.getDialogs": [
                { "ok": dialogs_empty() },
                { "ok": dialogs_not_modified() },
                { "ok": dialogs_with_channel(710, 5, 55) },
                { "ok": dialogs_empty() },
                { "ok": dialogs_empty() },
                { "ok": dialogs_not_modified() },
                { "ok": dialogs_empty() },
                { "ok": dialogs_empty() }
            ],
            "messages.getDialogFilters": [
                { "ok": no_folders() },
                { "ok": no_folders() }
            ],
            "messages.getPinnedDialogs": [
                { "ok": w(&[0xa749f3e5, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0xa56c2a3e, 50, 1, 100, 1, 0]) },
                { "ok": w(&[0xa749f3e5, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0xa56c2a3e, 50, 1, 100, 1, 0]) },
                { "ok": w(&[0xa749f3e5, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0xa56c2a3e, 60, 1, 100, 1, 0]) },
                { "ok": w(&[0xa749f3e5, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0xa56c2a3e, 60, 1, 100, 1, 0]) }
            ]
        }
    }));
    assert_eq!(
        observed,
        json!({
            "deferredStillWaiting": 50,
            "firstLaunchArchiveCount": 0,
            "finalChanPts": 55
        })
    );
}
