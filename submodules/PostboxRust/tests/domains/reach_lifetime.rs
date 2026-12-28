use super::*;

#[test]
fn cancelled_transaction_signal_commits_pins_and_chat_count_skips_missing_peer() {
    let mut rows = vec![];
    push(
        &mut rows,
        "RL01",
        json!(["reachlifetime", 21911, 21912]),
        json!([["disposed"], [21911, 21912], null, 1]),
        json!([]),
    );
    let want = expected(&rows);
    for (field, replacement) in [
        (0, json!([])),
        (0, json!(["next", "disposed"])),
        (0, json!(["completed", "disposed"])),
        (1, json!([21911])),
        (2, json!(21912)),
        (3, json!(2)),
    ] {
        let mut wrong = want.clone();
        wrong[0]["reads"][field] = replacement;
        assert!(compare(&want, &wrong).unwrap_err().starts_with("\"RL01\"/1 "));
    }
    check(rows);
}
