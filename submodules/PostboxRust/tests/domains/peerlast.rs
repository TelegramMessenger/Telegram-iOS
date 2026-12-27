use super::*;

fn request(rows: &mut Vec<Value>, case: &str, args: Value, reads: Value) {
    let mut op = vec![json!("peerlast")];
    op.extend(args.as_array().unwrap().iter().cloned());
    push(rows, case, json!(op), reads, json!([]));
}

fn restart(rows: &mut Vec<Value>, case: &str) {
    push(rows, case, json!(["restart"]), json!([]), json!([]));
}

#[test]
fn peer_id_neighbors_respect_namespace_boundaries_and_signed_legacy_ids() {
    let mut rows = vec![];
    let case = "D10-peer-last-id-bounds";
    request(
        &mut rows,
        case,
        json!([
            "ids",
            [0, "0"],
            [0, "2147483647"],
            [1, "0"],
            [3, "-1"],
            [7, "0"],
            [7, "2147483647"],
            [2, "4294967303"]
        ]),
        json!([
            [["0", "0"], "0", ["0", "0"], ["0", "0"], ["0", "1"]],
            [
                ["0", "2147483647"],
                "2147483647",
                ["0", "2147483647"],
                ["0", "2147483646"],
                ["1", "0"]
            ],
            [
                ["1", "0"],
                "4294967296",
                ["1", "0"],
                ["0", "2147483647"],
                ["1", "1"]
            ],
            [
                ["3", "-1"],
                "17179869183",
                ["3", "-1"],
                ["3", "-2"],
                ["3", "0"]
            ],
            [
                ["7", "0"],
                "9223372032559808512",
                ["7", "0"],
                ["6", "2147483647"],
                ["7", "1"]
            ],
            [
                ["7", "2147483647"],
                "32212254719",
                ["7", "2147483647"],
                ["7", "2147483646"],
                ["7", "2147483647"]
            ],
            [
                ["2", "4294967303"],
                "42949672967",
                ["2", "4294967303"],
                ["2", "4294967302"],
                ["2", "4294967304"]
            ]
        ]),
    );
    request(
        &mut rows,
        case,
        json!(["defaults", 10, true]),
        json!([false, null, [2, 8], true]),
    );
    request(
        &mut rows,
        case,
        json!(["defaults", 0, false]),
        json!([false, null, [], false]),
    );
    check(rows);
}

#[test]
fn notification_behavior_codec_preserves_reset_time_and_default_resolution() {
    let mut rows = vec![];
    let case = "D10-peer-last-settings-codec";
    request(
        &mut rows,
        case,
        json!([
            "behaviors",
            ["none"],
            ["empty"],
            ["reset", 4291, 1],
            ["reset", -5, -1],
            ["legacy", 0]
        ]),
        json!([
            ["none", "025f760000000000", 0],
            ["none", "", null],
            ["reset", 4291, 1, 1, 4291],
            ["reset", -5, -1, 1, -5],
            ["reset", 0, 0, 1, null]
        ]),
    );
    request(
        &mut rows,
        case,
        json!([
            "notificationResolve",
            [true, null],
            [false, null],
            [true, -1],
            [false, -1],
            [true, 1],
            [false, 0],
            [true, 0],
            [false, 1]
        ]),
        json!([false, true, false, true, true, false, false, true]),
    );
    check(rows);
}

#[test]
fn thread_boundary_and_summary_codecs_preserve_order_and_bit_patterns() {
    let mut rows = vec![];
    let case = "D10-peer-last-thread-summary";
    request(
        &mut rows,
        case,
        json!([
            "comparisons",
            [
                [10, 9, 4],
                [10, 9, 2],
                [10, 4294967297_i64, 1],
                [10, 8, 4],
                [8, 9, 4],
                [10, 9, 2],
                [15, 0, 0]
            ]
        ]),
        json!([[
            [8, 9, 4],
            [10, 8, 4],
            [10, 9, 2],
            [10, 9, 2],
            [10, 9, 4],
            [10, 4294967297_i64, 1],
            [15, 0, 0]
        ]]),
    );
    request(
        &mut rows,
        case,
        json!([
            "summaries",
            [
                "normal",
                12,
                true,
                [[1, 5], [2147483648_u64, 1], [4294967295_u64, 2]]
            ],
            ["normal", 12, false, [[8, 4]]],
            ["legacy", 4, null],
            ["legacy", null, true],
            ["legacy", null, null]
        ]),
        json!([
            [
                12,
                true,
                1,
                [[1, 5], [2147483648_u64, 1], [4294967295_u64, 2]]
            ],
            [12, false, 0, [[8, 4]]],
            [4, false, 0, []],
            [0, true, 1, []],
            [0, false, 0, []]
        ]),
    );
    check(rows);
}

#[test]
fn incompatible_thread_rows_read_as_missing_and_are_replaceable() {
    let mut rows = vec![];
    let case = "D10-peer-last-legacy-thread-rows";
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["combined", 24],
            ["summary", 37],
            ["badCombined", 24],
            ["badSummary", 37],
            ["combined", 24],
            ["summary", 37]
        ]),
        json!([null, null, null, null]),
    );
    restart(&mut rows, case);
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["combined", 24],
            ["summary", 37],
            ["repairCombined", 24, "cafe"],
            ["repairCombined", 37, "bead"],
            ["combined", 24],
            ["combined", 37]
        ]),
        json!([null, null, "cafe", "bead"]),
    );
    restart(&mut rows, case);
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["combined", 24],
            ["combined", 37],
            ["summary", 24],
            ["summary", 37]
        ]),
        json!(["cafe", "bead", [0, false, 0, []], [0, false, 0, []]]),
    );
    check(rows);
}

#[test]
fn top_tagged_lookup_loads_neighboring_namespaces_after_restart() {
    let mut rows = vec![];
    let case = "D10-peer-last-top-tagged";
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["pinIndexMessage", 7, null, 0, 11],
            ["pinIndexMessage", 7, null, 1, 12],
            ["pinIndexMessage", 7, 5, 0, 21],
            ["pinIndexMessage", 7, 5, 1, 22]
        ]),
        json!([]),
    );
    restart(&mut rows, case);
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["topTagged", 7, null, 0],
            ["topTagged", 7, null, 1],
            ["topTagged", 7, null, 0],
            ["topTagged", 7, 5, 1],
            ["topTagged", 7, 5, 0],
            ["topTagged", 7, 5, 1],
            ["topTagged", 7, 9, 1],
            ["topTagged", 7, 5, 2]
        ]),
        json!([11, 12, 11, 22, 21, 22, null, null]),
    );
    check(rows);
}

#[test]
fn basic_peer_view_replays_peer_replacement_and_group_transitions() {
    let mut rows = vec![];
    let case = "D10-peer-last-basic-view";
    request(
        &mut rows,
        case,
        json!([
            "basic",
            1,
            [["peer", 2, "Other"], ["group", 2, 7]],
            [
                ["peer", 1, "First"],
                ["group", 1, 6],
                ["contacts", 1, true],
                ["inclusion", 1]
            ],
            [["peer", 1, "Second"]],
            [["group", 1, 6]],
            [["group", 1, 0], ["inclusion", 1]],
            [["group", 1, null], ["contacts", 1, false], ["inclusion", 1]]
        ]),
        json!([
            [[null, false, null]],
            [[], []],
            [[6], [["First", true, 6]]],
            [[], [["Second", true, 6]]],
            [[], []],
            [[0], [["Second", true, 0]]],
            [[null], [["Second", false, null]]]
        ]),
    );
    restart(&mut rows, case);
    request(
        &mut rows,
        case,
        json!(["basic", 1]),
        json!([[["Second", false, null]]]),
    );
    check(rows);
}

#[test]
fn topic_interface_state_replaces_associated_ids_and_data_independently() {
    let mut rows = vec![];
    let case = "D10-peer-last-topic-interface";
    request(
        &mut rows,
        case,
        json!([
            "tx",
            ["setThreadInterface", 6, 21, [4, 5], "ff"],
            ["setThreadInterface", 6, 21, [4, 5], "ff"],
            ["threadInterface", 6, 21],
            ["setThreadInterface", 6, 21, [4, 6], "ff"],
            ["threadInterface", 6, 21],
            ["setThreadInterface", 6, 21, [4, 6], "00"],
            ["threadInterface", 6, 21],
            ["threadInterface", 6, 22]
        ]),
        json!([[[4, 5], "ff"], [[4, 6], "ff"], [[4, 6], "00"], null]),
    );
    restart(&mut rows, case);
    request(
        &mut rows,
        case,
        json!(["tx", ["threadInterface", 6, 21], ["threadInterface", 6, 22]]),
        json!([[[4, 6], "00"], null]),
    );
    check(rows);
}

#[test]
fn contact_view_replays_presence_for_a_current_member() {
    let mut rows = vec![];
    request(
        &mut rows,
        "D10-peer-last-contact-presence",
        json!([
            "contactWatch",
            [
                ["peer", 1, "Member"],
                ["peer", 2, "Other"],
                ["contacts", 1, true]
            ],
            [["presence", 2, 100]],
            [["presence", 1, 200]],
            [["presence", 1, 200]],
            [["presence", 1, 201]],
            [["contacts", 1, false]],
            [["presence", 1, 203]]
        ]),
        json!([
            [[[], {}]], [[], [[[1], {}]]], [[], []], [[], [[[1], {"1": 200}]]],
            [[], []], [[], [[[1], {"1": 201}]]], [[], [[[], {}]]], [[], []]
        ]),
    );
    check(rows);
}
