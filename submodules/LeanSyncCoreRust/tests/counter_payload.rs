mod common;

fn distinct(domain: &str, records: &[&str]) {
    let mut queries = Vec::new();
    let mut expected = Vec::new();
    for left in records {
        for right in records {
            queries.push(format!("{domain}|{left}|{right}"));
            expected.push(if left == right { "true" } else { "false" });
        }
    }
    let args: Vec<_> = queries.iter().map(String::as_str).collect();
    let actual = common::run("CounterPayload", &args);
    for ((query, got), want) in queries.iter().zip(actual).zip(expected) {
        assert_eq!(got, want, "{query}");
    }
}

#[test]
fn key_and_request_identity_preserves_zero_topics_kinds_order_and_bounds() {
    distinct(
        "key",
        &[
            "3/m",
            "4/m",
            "3/r",
            "3/p",
            "3/0/m",
            "3/1/m",
            "3/18446744073709551616/m",
        ],
    );
    distinct(
        "request",
        &[
            "confirm:-",
            "confirm:3/m",
            "confirm:3/m,3/m",
            "confirm:3/m,3/r",
            "confirm:3/r,3/m",
            "fill:3/m:0:8",
            "fill:3/m:1:8",
            "fill:3/m:0:9",
            "fill:3/0/m:0:8",
            "read:3/m:8",
            "read:3/m:9",
            "read:3/p:8",
        ],
    );
}

#[test]
fn opaque_answer_payload_and_error_identity_survive_plan_construction() {
    distinct(
        "answer",
        &[
            "ok:1,2",
            "ok:2,1",
            "ok:1",
            "transient",
            "flood:0",
            "flood:1",
            "error:400:A",
            "error:403:A",
            "error:400:B",
        ],
    );
    distinct(
        "plan",
        &[
            "confirm:3/m,4/r=ok:1,2",
            "confirm:4/r,3/m=ok:1,2",
            "confirm:3/m,4/r=ok:1,3",
            "fill:3/p:1:2=ok:1,2",
            "fill:4/p:1:2=ok:1,2",
            "fill:3/p:0:2=ok:1,2",
            "fill:3/p:1:3=ok:1,2",
            "fill:3/p:1:2=ok:2,1",
            "read:3/p:4=ok:1,2",
            "read:3/p:5=ok:1,2",
            "read:3/r:4=ok:1,2",
            "read:3/p:4=ok:1,3",
            "read:3/p:4=error:400:A",
            "read:3/p:5=error:400:A",
            "read:3/p:4=error:400:B",
        ],
    );
}

#[test]
fn callbacks_distinguish_races_ended_keys_and_stale_tokens() {
    distinct(
        "result",
        &[
            "more",
            "done:-:-",
            "done:1/r:-",
            "done:-:1/r",
            "done:1/r:2/p",
            "done:1/r:2/m",
        ],
    );
    distinct(
        "input",
        &[
            "visible:2/m",
            "visible:2/m,2/m",
            "stats:2/m:0",
            "stats:2/m:1",
            "stats:2/r:1",
            "jump:2/m:1:2",
            "jump:2/m:1:3",
            "jump:2/m:0:2",
            "jump:2/p:1:2",
            "read:2/m:1",
            "read:2/m:2",
            "read:2/0/m:1",
            "answer:0:ok:7",
            "answer:1:ok:7",
            "answer:0:flood:7",
            "commit:0:more",
            "commit:1:more",
            "commit:0:done:-:-",
            "fire:0",
            "fire:18446744073709551616",
        ],
    );
}

#[test]
fn effect_identity_includes_acknowledgement_request_plan_and_delay() {
    distinct(
        "effect",
        &[
            "send:0:read:2/p:7",
            "send:1:read:2/p:7",
            "send:0:read:2/p:8",
            "write:0:read:2/p:7=ok:3",
            "write:1:read:2/p:7=ok:3",
            "write:0:read:2/p:7=ok:4",
            "timer:0:300",
            "timer:1:300",
            "timer:0:1000",
            "cancel:0",
            "cancel:1",
        ],
    );
}

#[test]
fn commit_effects_route_out_of_order_results_to_their_own_requests() {
    let actual = common::run(
        "CounterPayload",
        &[
            concat!(
                "flow|jump:9/0/p:2:8>send:0:fill:9/0/p:2:8",
                "|read:9/0/p:18446744073709551616>send:1:read:9/0/p:18446744073709551616",
                "|answer:1:ok:7,8>write:2:read:9/0/p:18446744073709551616=ok:7,8",
                "|answer:0:ok:11,10>write:3:fill:9/0/p:2:8=ok:11,10",
                "|commit:0:more>-|commit:3:done:9/0/p:->send:4:fill:9/0/p:2:8",
                "|commit:2:more>send:5:read:9/0/p:18446744073709551616"
            ),
            concat!(
                "flow|visible:1/m,1/r>timer:0:300+timer:1:1000",
                "|fire:0>send:2:confirm:1/m,1/r",
                "|answer:2:error:403:PRIVATE>write:3:confirm:1/m,1/r=error:403:PRIVATE",
                "|answer:2:ok:100>-|commit:3:done:-:1/m,1/r>-|fire:1>-"
            ),
        ],
    );
    assert_eq!(actual, ["ok:7", "ok:6"]);
}
