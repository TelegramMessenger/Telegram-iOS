use super::*;

fn sample(rows: &mut Vec<Value>, id: &str, op: Value, reads: Value) {
    push(rows, id, op, reads, json!([]));
}

#[test]
fn key_and_salt_lengths_are_independent_and_force_is_immutable() {
    let mut rows = vec![];
    for n in [31, 32, 33] {
        for m in [15, 16, 17] {
            for force in [true, false] {
                let key = "a1".repeat(n);
                let salt = "b2".repeat(m);
                let expected = if (n, m) == (32, 16) {
                    json!([force, !force, key, salt, key, salt])
                } else {
                    json!([n == 32, m == 16])
                };
                sample(
                    &mut rows,
                    "REV-credentials",
                    json!(["misc", "credential", key, salt, force, !force]),
                    expected,
                );
            }
        }
    }
    check(rows);
}

#[test]
fn peer_wire_preserves_input_order_and_duplicate_ids() {
    let ids = [[2_i64, 9], [1, 42], [2, 7], [1, 42]];
    let payload = ids
        .iter()
        .map(|[ns, id]| {
            ((ns << 32) | id)
                .to_le_bytes()
                .iter()
                .map(|b| format!("{b:02x}"))
                .collect::<String>()
        })
        .collect::<String>();
    let encoded = format!("04000000{payload}");
    let mut rows = vec![];
    sample(
        &mut rows,
        "REV-peer-wire",
        json!(["misc", "peerWire", ids, encoded]),
        json!([
            encoded,
            payload,
            [
                "2:Id(rawValue: 9)",
                "1:Id(rawValue: 42)",
                "2:Id(rawValue: 7)",
                "1:Id(rawValue: 42)"
            ],
            [
                "1:Id(rawValue: 42)",
                "1:Id(rawValue: 42)",
                "2:Id(rawValue: 7)",
                "2:Id(rawValue: 9)"
            ],
            "7:Id(rawValue: 2147483647)",
            "0",
            ids
        ]),
    );
    check(rows);
}

#[test]
fn peer_array_order_and_dictionary_identity_diverge() {
    let a = json!([[1, "One"], [2, "Two"]]);
    let mut rows = vec![];
    for (b, expected) in [
        (a.clone(), [true, true, true, true]),
        (json!([[2, "Two"], [1, "One"]]), [false, false, true, true]),
        (json!([[1, "One"], [2, "two"]]), [true, false, false, false]),
        (json!([[1, "One"], [3, "Two"]]), [true, false, false, false]),
        (json!([[1, "One"]]), [true, false, false, false]),
        (json!([]), [false, false, false, false]),
    ] {
        sample(
            &mut rows,
            "REV-peer-sets",
            json!(["misc", "peerSets", a, b]),
            json!(expected),
        );
    }
    check(rows);
}

#[test]
fn cache_identity_includes_collection_and_every_key_byte() {
    let keys = [(-1, "00"), (1, "00"), (-1, "0000"), (-1, "00")];
    let matrix = keys.map(|lhs| keys.map(|rhs| lhs == rhs));
    let mut rows = vec![];
    sample(
        &mut rows,
        "REV-cache-keys",
        json!(["misc", "cacheKeys", keys]),
        json!([3, 2, matrix]),
    );
    check(rows);
}

#[test]
fn collection_entry_precedence_is_position_then_item_then_collection() {
    let values = [
        [0_i64, 1, 2, 3, 4],
        [0, 1, 2, 3, 5],
        [0, 1, 1, 3, 5],
        [0, -1, 9, 3, 5],
        [-1, 2, 3, 4, 5],
        [0, 1, 2, 3, 4],
        [0, 3, 4, -1, 1],
    ];
    let matrix = values.map(|a| {
        values.map(|b| {
            let item = |r: [i64; 5]| (r[3], r[4]);
            let collection = |r: [i64; 5]| (r[1], r[2]);
            let order = |r: [i64; 5]| (r[0], item(r), collection(r));
            [
                a == b,
                order(a) < order(b),
                item(a) == item(b),
                item(a) < item(b),
                collection(a) == collection(b),
                collection(a) < collection(b),
            ]
        })
    });
    let mut rows = vec![];
    sample(
        &mut rows,
        "REV-collection-order",
        json!(["misc", "collectionOrder", values]),
        json!(matrix),
    );
    check(rows);
}

#[test]
fn subscription_membership_tracks_replacement_and_empty_lists() {
    let mut rows = vec![];
    sample(
        &mut rows,
        "REV-membership",
        json!([
            "storygaps",
            "tables",
            ["membership", [7, 8]],
            ["replace", [8, 7, 8]],
            ["membership", [7, 8, 9]],
            ["replace", [7]],
            ["membership", [7, 8]],
            ["replace", []],
            ["membership", [7, 8]]
        ]),
        json!([
            [false, false],
            [[7, 8], null, 1],
            [true, true, false],
            [[7], null, 1],
            [true, false],
            [[], null, 1],
            [false, false]
        ]),
    );
    check(rows);
}

#[test]
fn operation_tags_distinguish_high_bit_and_pending_action_width() {
    let tags = [0, 127, 128, 255, 0];
    let actions = [0_u32, 1, 1 << 31, u32::MAX];
    let mut rows = vec![];
    sample(
        &mut rows,
        "REV-operations",
        json!(["misc", "operationTags", tags, actions]),
        json!([tags.map(|a| tags.map(|b| a == b)), actions]),
    );
    check(rows);
}

#[test]
fn timed_action_carries_message_and_thread_across_group_boundaries() {
    let mut rows = vec![];
    for group in [0, 1, -1] {
        sample(
            &mut rows,
            "REV-timed-action",
            json!(["misc", "entry", 11, 2, 8, 65535, -42, group, 4294967300_i64]),
            json!([
                "(tag: 65535, timestamp: -42, messageId: 0:Id(rawValue: 11):2_8)",
                "0:Id(rawValue: 11):2_8",
                2,
                group,
                "ChatListHole(0:Id(rawValue: 11):2_8, -42)",
                "0:Id(rawValue: 11)",
                true,
                "0:Id(rawValue: 11)",
                4294967300_i64
            ]),
        );
    }
    check(rows);
}

#[test]
fn counter_scope_and_marked_unread_are_independent_of_member_count() {
    let mut rows = vec![];
    for (kind, thread, count, known, lowest, confirmed, mark) in [
        (1, None, 0, 0, None, false, false),
        (2, Some(1_i64), 0, 0, None, true, true),
        (4, Some(4294967300), 9, 2, Some(7), false, false),
    ] {
        sample(
            &mut rows,
            "REV-range-count",
            json!([
                "misc",
                "rangeAndCount",
                17,
                kind,
                42,
                thread,
                count,
                known,
                lowest,
                confirmed,
                mark,
                [-1, 16, 17, 18]
            ]),
            json!([
                [true, true, true, false],
                kind,
                42,
                thread,
                kind,
                count,
                known,
                lowest,
                confirmed,
                mark,
                count > 0 || mark
            ]),
        );
    }
    check(rows);
}

fn check_misc_observed(rows: Vec<Value>, verify: impl Fn(&Value, &mut Value)) {
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, dir.path(), &rows);
        for (row, reply) in rows.iter().zip(&mut replies) {
            verify(&row["op"], &mut reply["reads"]);
        }
        compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
    }
}

#[test]
fn chat_state_codable_preserves_repeated_message_ids_and_absence() {
    let mut rows = vec![];
    let entry = |id: i32| json!({"peerId":{"iv":11},"namespace":0,"id":id});
    sample(
        &mut rows,
        "REV-chat-state",
        json!(["misc", "chatState", 11, null, [], null]),
        json!([true,null,[],null,{"associatedMessageIds":[]}]),
    );
    sample(
        &mut rows,
        "REV-chat-state",
        json!(["misc", "chatState", 11, -42, [7, 3, 7], "00ff"]),
        json!([true,-42,[7,3,7],"00ff",{"overrideChatTimestamp":-42,"associatedMessageIds":[entry(7),entry(3),entry(7)],"data":"AP8="}]),
    );
    check_misc_observed(rows, |op, reads| {
        let [original, decoded, encoded, equal] = reads.as_array().unwrap().as_slice() else {
            panic!("expected original and decoded chat state, encoded JSON and equality");
        };
        let ids: Vec<_> = op[4]
            .as_array()
            .unwrap()
            .iter()
            .map(|id| json!([op[2], 0, id]))
            .collect();
        assert_eq!(*original, json!([op[3], null, ids, op[5]]));
        assert_eq!(
            decoded, original,
            "chat state changed during coding round trip"
        );
        let message_ids: Vec<_> = decoded[2]
            .as_array()
            .unwrap()
            .iter()
            .map(|id| &id[2])
            .collect();
        assert_eq!(equal, &json!(decoded == original));
        *reads = json!([equal, decoded[0], message_ids, decoded[3], encoded]);
    });
}

#[test]
fn default_masks_and_hole_space_conversion_preserve_distinct_tags() {
    let mut rows = vec![];
    for tag in [1u32, 32, 2147483648] {
        let expected = json!([".everywhere", format!(".tag{tag}")]);
        sample(
            &mut rows,
            "REV-hole-space",
            json!(["misc", "tagDefaults", tag]),
            json!([0, 0, 0, 0, expected, expected]),
        );
    }
    check(rows);
}

#[test]
fn chat_neighbors_preserve_pin_while_holes_compare_time_and_contact() {
    let mut rows = vec![];
    for (a, b, pin) in [(10, 15, Some(2)), (21, 20, None), (9, 9, Some(0))] {
        sample(
            &mut rows,
            "REV-hole-order",
            json!(["misc", "holesOrder", 25, "Oak", 71, a, b, pin]),
            json!([
                [
                    [pin, 24, 4, 71, a],
                    [null, 25, 4, 71, a],
                    [pin, 26, 4, 71, a]
                ],
                a < b,
                b < a,
                false,
                true,
                false,
                a == b,
                a < b,
                b < a,
                25,
                71
            ]),
        );
    }
    check(rows);
}

#[test]
fn entry_identity_uses_bytes_and_history_hash_uses_variant() {
    let mut rows = vec![];
    let bytes = ["", "ff", "ff", "ff00", ""];
    let threads = [11, 22, 11];
    let eq = bytes.map(|a| bytes.map(|b| [a == b, a == b]));
    let hashes = bytes.map(|a| bytes.map(|b| a == b));
    let history = threads.map(|a| threads.map(|b| [a == b, true]));
    sample(
        &mut rows,
        "REV-entry-equality",
        json!(["misc", "entryEquality", bytes, threads]),
        json!([eq, hashes, history]),
    );
    check_misc_observed(rows, |_, reads| {
        let hash_matches = |pair: &Value| {
            let [lhs, rhs] = pair.as_array().unwrap().as_slice() else {
                panic!("expected two observed hashes: {pair}");
            };
            lhs.as_i64().unwrap() == rhs.as_i64().unwrap()
        };
        let buffers: Vec<Vec<_>> = reads[1]
            .as_array()
            .unwrap()
            .iter()
            .map(|row| row.as_array().unwrap().iter().map(hash_matches).collect())
            .collect();
        let histories: Vec<Vec<_>> = reads[2]
            .as_array()
            .unwrap()
            .iter()
            .map(|row| {
                row.as_array()
                    .unwrap()
                    .iter()
                    .map(|cell| {
                        let [equal, hashes] = cell.as_array().unwrap().as_slice() else {
                            panic!("expected history equality and hashes: {cell}");
                        };
                        json!([equal, hash_matches(hashes)])
                    })
                    .collect()
            })
            .collect();
        reads[1] = json!(buffers);
        reads[2] = json!(histories);
    });
}

#[test]
fn notice_cache_preserves_clean_entry_after_backing_row_changes() {
    let mut rows = vec![];
    sample(
        &mut rows,
        "REV-notice-cache",
        json!(["misc", "noticeCache", 905, "0102", "03", "cafe", "beef"]),
        json!([905, false, 0, 4096, true, 905, true, true, "cafe", "beef"]),
    );
    check_misc_observed(rows, |_, reads| {
        assert_eq!(reads[6], 0, "notice table binary key type");
        reads[6] = json!(true);
    });
}

#[test]
fn key_probe_keeps_unavailable_status_and_optional_error_codes() {
    let mut rows = vec![];
    for values in [json!([5, null, 26, 11]), json!([-1, 0, null, null])] {
        sample(
            &mut rows,
            "REV-key-probe",
            json!(["misc", "keyProbe", values[0], values[1], values[2], values[3]]),
            values,
        );
    }
    check(rows);
}
