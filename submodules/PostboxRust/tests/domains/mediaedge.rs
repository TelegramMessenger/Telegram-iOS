use super::*;

const EDGE_PAYLOAD: &str = "0011223344556677";

fn media_edge(mode: &str, protected: bool, expected: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        mode,
        json!(["mediaedge", mode, protected, EDGE_PAYLOAD]),
        expected,
        json!([]),
    );
    check(rows);
}

#[test]
fn mediaedge_inaccessible_complete_link_falls_back_to_partial_window() {
    for encrypted in [false, true] {
        media_edge(
            "fallback",
            encrypted,
            json!(["local", ["22334455", true], "done", 0]),
        );
    }
}

#[test]
fn mediaedge_cache_overloads_preserve_content_and_consume_the_source() {
    for encrypted in [false, true] {
        media_edge(
            "cache",
            encrypted,
            json!([
                ["/short-cache/edge:tiny", encrypted, EDGE_PAYLOAD],
                ["/cache/edge:large", encrypted, EDGE_PAYLOAD],
                false
            ]),
        );
    }
}

#[test]
fn mediaedge_late_local_status_releases_the_file_context() {
    media_edge("completion", false, json!([["remote-0", "local"], 0]));
}

#[test]
fn mediaedge_removal_notifies_live_observers() {
    media_edge(
        "notify",
        false,
        json!([
            0,
            1,
            ["edge"],
            ["remote-0", "remote-0", "remote-0", "remote-0", "remote-0"]
        ]),
    );
}
