mod common;

fn key(peer: u32, kind: &str) -> String {
    format!("{{ peer := {peer}, kind := SyncCore.Refs.Kind.{kind} }}")
}

fn want(key: &str, generation: u32, visible: bool) -> String {
    format!("{{ key := {key}, gen := {generation}, visible := {visible} }}")
}

fn op(token: u32, want: &str, failures: u32, stage: &str) -> String {
    format!("{{ token := {{ n := {token} }}, want := {want}, failures := {failures}, stage := SyncCore.Refs.Stage.{stage} }}")
}

fn send(token: u32, key: &str, generation: u32) -> String {
    format!("SyncCore.Refs.Effect.send {{ n := {token} }} {key} {{ gen := {generation} }}")
}

#[test]
fn cancel_releases_a_slot_to_the_promoted_retry_while_other_backoff_and_commit_survive() {
    let reply = key(7, "reply");
    let story = key(7, "story");
    let wanted = [want(&story, 2, false), want(&key(10, "message"), 6, false)].join(", ");
    let running = [
        op(7, &want(&key(7, "topic"), 3, true), 0, "committing"),
        op(6, &want(&key(9, "emoji"), 5, false), 0, "request"),
        op(8, &want(&reply, 12, true), 1, "request"),
    ]
    .join(", ");
    let waiting = format!("{{ key := {story}, timer := some {{ n := 5 }}, failures := 1 }}, {{ key := {reply}, timer := none, failures := 1 }}");
    let effects = format!(
        "SyncCore.Refs.Effect.cancel {{ n := 4 }}, {}",
        send(8, &reply, 12)
    );
    let expected = format!("{{ state := {{ wanted := [{wanted}], running := [{running}], waiting := [{waiting}], nextToken := 9 }}, effects := #[{effects}] }}");
    assert_eq!(common::run("RefEdges", &["snapshot:12"]), [expected]);
}

#[test]
fn a_ready_want_can_lack_a_slot_and_a_busy_key_can_lack_coverage() {
    let actual = common::run("RefEdges", &["availability:12"]);
    assert_eq!(
        actual,
        [concat!(
            "false,false,true,true,1/",
            "false,true,false,false,1/",
            "true,false,false,true,0/",
            "true,false,false,false,0/",
            "true,false,false,false,0/",
            "false,false,true,true,0"
        )]
    );
}

#[test]
fn coverage_orders_generation_and_visibility_only_for_the_same_peer_and_kind() {
    let actual = common::run("RefEdges", &["coverage:0", "coverage:18446744073709551616"]);
    assert_eq!(
        actual,
        ["false,true/true,true/true,false/false,false/false,false"; 2]
    );
}

#[test]
fn stage_mismatches_spent_timers_and_drops_during_commit_are_exact_no_ops() {
    assert_eq!(
        common::run("RefEdges", &["stale:12"]),
        ["true,true,true,true,true,false,false"]
    );
}

#[test]
fn bounded_start_uses_one_unit_per_request_and_stops_at_the_three_slot_limit() {
    let actual = common::run(
        "RefEdges",
        &[
            "fuel:0",
            "fuel:1",
            "fuel:2",
            "fuel:3",
            "fuel:18446744073709551616",
        ],
    );
    let first = send(0, &key(7, "story"), 2);
    let second = send(1, &key(7, "topic"), 3);
    let third = send(2, &key(8, "reply"), 4);
    let full = format!("#[{first}, {second}, {third}]");
    assert_eq!(
        actual,
        [
            "#[]".to_owned(),
            format!("#[{first}]"),
            format!("#[{first}, {second}]"),
            full.clone(),
            full
        ]
    );
}

#[test]
fn identity_tracks_nested_wants_retry_tokens_stage_queue_order_and_the_effect_sequence() {
    let args = ["want:12", "op:12", "waiting:12", "state:12", "result:12"];
    let actual = common::run("RefEdges", &args);
    for ((name, value), mutations) in args.iter().zip(actual).zip([3, 4, 4, 4, 3]) {
        assert_eq!(
            value,
            format!("true,true,true{}", "/false,false,true".repeat(mutations)),
            "{name}"
        );
    }
}
