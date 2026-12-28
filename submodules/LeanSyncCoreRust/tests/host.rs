mod common;

const INIT: &str = "init=0 0/0/0/0";
const MADE: &str = "identity=1 0/0/0/0";
const LIVE: &str = "0/0/0/0";
const DROPPED: &str = "1/1/0/1";

#[test]
fn pushed_reset_releases_its_source_on_the_consuming_thread_once() {
    assert_eq!(
        common::run("Host", &["core", "make", "push"]),
        [INIT, MADE, "1/0/0/1"]
    );
}

#[test]
fn postbox_startup_allows_later_release_registration() {
    assert_eq!(
        common::run("Host", &["postbox", "core", "make", "drop"]),
        [INIT, INIT, MADE, DROPPED]
    );
}

#[test]
fn live_handle_uses_first_nonnull_callback_at_final_drop() {
    assert_eq!(
        common::run(
            "Host",
            &["postbox", "make", "retain", "core", "other", "drop", "drop"]
        ),
        [INIT, MADE, LIVE, INIT, INIT, LIVE, DROPPED]
    );
}

#[test]
fn creator_retain_defers_release_past_worker_consumption() {
    assert_eq!(
        common::run("Host", &["core", "make", "retain", "push", "drop"]),
        [INIT, MADE, LIVE, LIVE, DROPPED]
    );
}

#[test]
fn dropping_before_release_registration_does_not_defer_the_callback() {
    assert_eq!(
        common::run("Host", &["postbox", "make", "drop", "core", "make", "drop"]),
        [INIT, MADE, LIVE, INIT, MADE, DROPPED]
    );
}

#[test]
fn an_empty_handle_never_calls_the_release_hook() {
    assert_eq!(
        common::run("Host", &["core", "empty", "retain", "drop", "drop"]),
        [INIT, "identity=0 0/0/0/0", LIVE, LIVE, LIVE]
    );
}

#[test]
fn retained_host_strings_preserve_empty_and_distinct_unicode_bytes() {
    let samples = ["", "hello", "é", "e\u{301}", "東京", "a\nb", "🦀"];
    let actions: Vec<_> = std::iter::once("core".to_owned())
        .chain(samples.iter().map(|s| format!("string={s}")))
        .collect();
    let inputs: Vec<_> = actions.iter().map(String::as_str).collect();
    let observed = common::run("Host", &inputs);
    assert_eq!(observed[0], INIT);
    for (value, raw) in samples.iter().zip(&observed[1..]) {
        let bytes: String = value.bytes().map(|b| format!("{b:02x}")).collect();
        assert_eq!(raw, &format!("utf8={bytes} {LIVE}"));
    }
}

#[test]
fn boxed_default_handle_is_persistent_empty_and_never_releases_a_payload() {
    let empty = "default=1/1 0/0/0/0";
    assert_eq!(
        common::run(
            "Host",
            &["postbox", "default", "core", "make", "default", "drop", "default"]
        ),
        [
            INIT,
            empty,
            INIT,
            MADE,
            empty,
            DROPPED,
            "default=1/1 1/1/0/1"
        ]
    );
}

#[test]
fn pushed_reset_source_survives_the_effects_until_the_state_drops() {
    for first in [false, true] {
        let mut actions = Vec::new();
        let mut expected = Vec::new();
        if first {
            actions.push("postbox");
            expected.push(INIT);
        }
        actions.extend([
            "core", "make", "keep", "end", "make", "keep", "end", "make", "keep", "end",
        ]);
        expected.extend([
            INIT,
            MADE,
            LIVE,
            DROPPED,
            "identity=1 1/1/0/1",
            DROPPED,
            "2/2/0/1",
            "identity=1 2/2/0/1",
            "2/2/0/1",
            "3/3/0/1",
        ]);
        assert_eq!(common::run("Host", &actions), expected);
    }
}

#[test]
fn concurrent_initializers_agree_and_only_the_first_nonnull_callback_survives() {
    for before in ["postbox", "core", "other"] {
        let actual = common::run(
            "Host",
            &[
                before, "make", "race", "drop", "other", "core", "make", "push",
            ],
        );
        assert_eq!(actual[..3], [INIT, MADE, "race=0/0/0 0/0/0/0"]);
        let primary = match before {
            "core" => true,
            "other" => false,
            _ => actual[3] == DROPPED,
        };
        let once = if primary { DROPPED } else { "0/0/1/1" };
        assert_eq!(actual[3], once);
        assert_eq!(actual[4], format!("init=0 {once}"));
        assert_eq!(actual[5], format!("init=0 {once}"));
        assert_eq!(actual[6], format!("identity=1 {once}"));
        assert_eq!(actual[7], if primary { "2/1/0/1" } else { "0/0/2/1" });
    }
}
