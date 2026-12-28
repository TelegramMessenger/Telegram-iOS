use serde_json::{json, Value};

fn run(recent: f64, steps: &[(Value, Value, bool)]) {
    super::require_linked_backend();
    let inputs: Vec<_> = steps
        .iter()
        .map(|(ops, routes, settle)| json!([ops, routes.as_array().unwrap().len(), settle]))
        .collect();
    let expected: Vec<_> = steps.iter().map(|(_, routes, _)| routes.clone()).collect();
    let answer = crate::common::batch(
        "linked-state_counter_screens",
        &[json!({"hide": 0.2, "show": 0.02, "recent": recent, "steps": inputs})],
    );
    assert_eq!(answer, vec![json!({"trace": expected, "afterRelease": 0})]);
}

#[test]
fn a_shown_screen_is_routed_after_a_delay_and_its_key_changes_go_at_once() {
    run(
        1000.0,
        &[
            (
                json!([["keys", 1, [6, 5]], ["shown", 1, true]]),
                json!([[1, [5, 6]]]),
                false,
            ),
            (
                json!([["online", false], ["online", true]]),
                json!([]),
                true,
            ),
            (json!([["keys", 1, [6, 7]]]), json!([[1, [6, 7]]]), false),
            (json!([["keys", 1, [7, 6]]]), json!([]), true),
            (json!([["keys", 1, []]]), json!([[1, []]]), false),
            (json!([["end", 1], ["end", 9]]), json!([]), true),
            (
                json!([["shown", 2, true], ["keys", 2, [8]]]),
                json!([[2, [8]]]),
                false,
            ),
            (json!([["end", 2]]), json!([[2, []]]), false),
        ],
    );
}

#[test]
fn leaving_is_delayed_and_a_screen_that_returns_in_time_asks_nothing() {
    run(
        1000.0,
        &[
            (
                json!([["keys", 1, [5]], ["shown", 1, true]]),
                json!([[1, [5]]]),
                false,
            ),
            (
                json!([["shown", 1, false], ["shown", 1, true]]),
                json!([]),
                true,
            ),
            (json!([["shown", 1, false]]), json!([[1, []]]), false),
            (
                json!([["shown", 1, true], ["shown", 1, false]]),
                json!([]),
                true,
            ),
            (
                json!([["shown", 1, true], ["keys", 1, [7]]]),
                json!([[1, [7]]]),
                false,
            ),
            (
                json!([["shown", 1, false], ["keys", 1, [7, 8]]]),
                json!([[1, []]]),
                false,
            ),
            (json!([["shown", 1, true]]), json!([[1, [7, 8]]]), false),
            (
                json!([["shown", 1, false], ["keys", 1, []]]),
                json!([[1, []]]),
                false,
            ),
            (json!([["shown", 3, false]]), json!([]), true),
        ],
    );
}

#[test]
fn the_foreground_is_ignored_until_first_reported_and_then_hides_every_screen() {
    run(
        1000.0,
        &[
            (
                json!([
                    ["keys", 2, [6]],
                    ["keys", 1, [5]],
                    ["shown", 1, true],
                    ["shown", 2, true]
                ]),
                json!([[1, [5]], [2, [6]]]),
                false,
            ),
            (json!([["foreground", false]]), json!([]), true),
            (
                json!([["foreground", true], ["foreground", false]]),
                json!([[1, []], [2, []]]),
                false,
            ),
            (json!([["foreground", false]]), json!([]), true),
            (
                json!([["foreground", true]]),
                json!([[1, [5]], [2, [6]]]),
                false,
            ),
            (
                json!([["updating", true], ["updating", false]]),
                json!([]),
                true,
            ),
        ],
    );
}

#[test]
fn a_finished_difference_asks_again_only_for_screens_asked_online_before_it() {
    run(
        -1000.0,
        &[
            (
                json!([["updating", true], ["updating", false]]),
                json!([]),
                false,
            ),
            (
                json!([["keys", 1, [5]], ["shown", 1, true]]),
                json!([[1, [5]]]),
                false,
            ),
            (
                json!([
                    ["online", false],
                    ["online", false],
                    ["shown", 2, true],
                    ["keys", 2, [6]]
                ]),
                json!([[2, [6]]]),
                false,
            ),
            (json!([["keys", 1, [5, 9]]]), json!([[1, [5, 9]]]), false),
            (
                json!([["updating", true], ["updating", false]]),
                json!([]),
                true,
            ),
            (json!([["online", true], ["online", true]]), json!([]), true),
            (
                json!([
                    ["updating", true],
                    ["updating", true],
                    ["updating", false],
                    ["updating", false]
                ]),
                json!([[1, []], [2, []], [1, [5, 9]], [2, [6]]]),
                false,
            ),
            (
                json!([["online", false], ["updating", true], ["updating", false]]),
                json!([[1, []], [2, []], [1, [5, 9]], [2, [6]]]),
                false,
            ),
            (
                json!([["updating", true], ["updating", false]]),
                json!([]),
                true,
            ),
            (json!([["shown", 1, false]]), json!([]), false),
        ],
    );
}
