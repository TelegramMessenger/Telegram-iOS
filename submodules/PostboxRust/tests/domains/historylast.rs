use super::*;

fn sample(id: &str, mode: &str, actions: Value, expected: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        id,
        json!(["historylast", mode, actions]),
        expected,
        json!([]),
    );
    check(rows);
}

#[test]
fn replay_distinguishes_album_members_single_messages_and_saved_thread_heads() {
    let mut expected = vec![json!([1, 2]), json!([true, false]), json!(1), json!(false)];
    let actions = [
        ("media", 2),
        ("time", 2),
        ("group", 2),
        ("drop", 2),
        ("put", 2),
        ("media", 3),
        ("time", 3),
        ("group", 3),
        ("drop", 3),
        ("put", 3),
        ("read", 3),
    ];
    for (kind, id) in actions {
        let content = matches!(kind, "media" | "put" | "drop");
        let album = id == 2 && content;
        let single = id == 3 && content;
        let selected = id == 2 && content;
        let saved = id == 3 && (content || kind == "time");
        let additional = id == 2 || kind == "read";
        expected.push(json!([
            album, single, selected, saved, additional, selected
        ]));
    }
    sample("HL01", "replay", json!(actions), Value::Array(expected));
}

#[test]
fn only_same_space_hole_replay_releases_a_tagged_message_anchor() {
    let states = json!([true, [false, true], [true, true], [true, false]]);
    sample("HL02", "loading", json!([]), json!([states, states]));
}

#[test]
fn replacing_rendered_replies_removes_only_the_matching_reverse_reference() {
    sample(
        "HL03",
        "replies",
        json!([
            [3, true],
            [1, true],
            [2, true],
            [3, false],
            [1, false],
            [2, false],
            [2, true],
            [3, true],
            [2, false],
            [3, false]
        ]),
        json!([
            [3],
            [1, 3],
            [1, 2, 3],
            [1, 2],
            [2],
            null,
            [2],
            [2, 3],
            [3],
            null
        ]),
    );
}

#[test]
fn unread_chat_uses_first_predecessor_and_external_inputs_keep_their_own_read_states() {
    let chat = json!([false, false, [1, 2, 3], 0, 10]);
    sample(
        "HL04",
        "inputs",
        json!([]),
        json!([
            chat,
            chat,
            [false, false, [1, 2, 3], null, null],
            [false, false, [2], null, null]
        ]),
    );
}

#[test]
fn thread_metadata_alone_marks_transaction_dirty_and_default_counters_keep_attributes() {
    sample(
        "HL-isolated",
        "isolated",
        json!([]),
        json!([
            [false, true],
            [true, false, false, false, false],
            7,
            1,
            true,
            0
        ]),
    );
}
