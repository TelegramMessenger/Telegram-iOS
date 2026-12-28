use super::*;

fn p2mb_case(name: &str, op: Value, reads: Value) {
    let mut rows = vec![];
    push(&mut rows, name, op, reads, json!([]));
    check(rows);
}

const MEDIA_HEADER: &str = "54474d42454e4331";

fn p2mb_observe(
    id: &str,
    operation: &str,
    reads: Value,
    normalize: impl Fn(&[Value], &Path) -> Value,
) {
    let mut rows = vec![];
    push(
        &mut rows,
        id,
        json!(["p2mediab", operation]),
        reads,
        json!([]),
    );
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        let db = dir.path().join("db");
        fs::create_dir(&db).unwrap();
        let mut replies = run_batch(&exe, dir.path(), &rows);
        let observed = replies[0]["reads"].as_array().expect("raw reads");
        replies[0]["reads"] = normalize(observed, &db);
        compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
    }
}

fn p2mb_cleanup_case(id: &str, operation: &str, files: Value) {
    let mut expected = vec![json!(true)];
    expected.extend(files.as_array().unwrap().iter().cloned());
    p2mb_observe(id, operation, json!(expected), |observed, _| {
        let mut result = observed.to_vec();
        result[0] = json!(observed[0].as_u64().unwrap() >= 1);
        json!(result)
    });
}

fn p2mb_refreshed(now: &Value, mtime: &Value) -> bool {
    mtime.as_i64().unwrap_or(0) >= now.as_i64().unwrap() - 60
}

fn p2mb_hex(bytes: impl IntoIterator<Item = u8>) -> String {
    bytes
        .into_iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

fn p2mb_payload(count: usize) -> String {
    let mut state = 7_u32;
    p2mb_hex((0..count).map(|_| {
        state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        (state >> 24) as u8
    }))
}

#[test]
fn cached_peer_set_after_miss_reports_no_previous_value() {
    p2mb_case(
        "P2MB01",
        json!(["p2mediab", "cached_peer_miss_prev"]),
        json!([true, true, true, [3]]),
    );
}

#[test]
fn cached_peer_clear_memory_cache_forgets_misses() {
    p2mb_case(
        "P2MB02",
        json!(["p2mediab", "cached_peer_clear_miss"]),
        json!([true, [4]]),
    );
}

#[test]
fn cached_peer_without_caches_misses_do_not_outlive_tx() {
    p2mb_case(
        "P2MB03",
        json!(["p2mediab", "cached_peer_nocache_miss"]),
        json!([true, [5]]),
    );
}

#[test]
fn generational_cache_keeps_cached_absence_like_optional_dict() {
    p2mb_case(
        "P2MB04",
        json!(["p2mediab", "gen_cache_absence"]),
        json!([1, true, true, true, true, true]),
    );
}

#[test]
fn generational_table_unused_rows_leave_cache_and_reload() {
    p2mb_observe(
        "P2MB05",
        "gen_table_unused_reload",
        json!([3, true, [101], true, 3, true, 1, [102], [103], 3]),
        |reads, _| {
            let [count0, trim0, row1, trim1, count1, trim2, count2, row2, row3, count3] = reads
            else {
                panic!("invalid cache aging observations");
            };
            json!([
                count0,
                bearly_empty(trim0),
                row1,
                bearly_empty(trim1),
                count1,
                bearly_empty(trim2),
                count2,
                row2,
                row3,
                count3
            ])
        },
    );
}

#[test]
fn generational_table_write_aged_out_after_commit_reloads() {
    p2mb_case(
        "P2MB06",
        json!(["p2mediab", "gen_table_postcommit_age"]),
        json!([0, [70]]),
    );
}

#[test]
fn generational_table_remembered_miss_forgotten_on_age() {
    p2mb_case(
        "P2MB07",
        json!(["p2mediab", "gen_table_miss_age"]),
        json!([true, true, [90]]),
    );
}

#[test]
fn memory_cache_trim_cached_peer_data_limit() {
    p2mb_case(
        "P2MB08",
        json!(["p2mediab", "trim_peer_limit"]),
        json!([1024]),
    );
}

#[test]
fn memory_cache_trim_over_limit_clears_and_reloads() {
    p2mb_case(
        "P2MB09",
        json!(["p2mediab", "trim_over_limit"]),
        json!([1034, 1, 0, [100006], 1]),
    );
}

#[test]
fn memory_cache_trim_within_limit_keeps_cache() {
    p2mb_case(
        "P2MB10",
        json!(["p2mediab", "trim_within_limit"]),
        json!([true, 50]),
    );
}

fn bearly_empty(read: &Value) -> bool {
    read.as_array().expect("expected an array").is_empty()
}

fn bearly_preference(read: &Value, byte: u8) -> bool {
    read.as_str()
        .is_some_and(|value| value == format!("{byte:02x}").repeat(16))
}

#[test]
fn memory_cache_trim_preferences_clear_and_reload() {
    p2mb_observe(
        "P2MB11",
        "trim_prefs_clear",
        json!([true, 3, 0, true, true, true, 3]),
        |reads, _| {
            let [miss, before, cleared, first, second, missing, after] = reads else {
                panic!("invalid preference cache clear observations");
            };
            json!([
                miss.is_null(),
                before,
                cleared,
                bearly_preference(first, 1),
                bearly_preference(second, 2),
                missing.is_null(),
                after
            ])
        },
    );
}

#[test]
fn memory_cache_trim_preferences_pending_writes_survive_clear() {
    p2mb_observe(
        "P2MB12",
        "trim_prefs_pending",
        json!([true, true, true, true, 3]),
        |reads, _| {
            let [pending_deleted, pending_added, deleted, added, operations] = reads else {
                panic!("invalid pending preference observations");
            };
            json!([
                pending_deleted.is_null(),
                bearly_preference(pending_added, 2),
                deleted.is_null(),
                bearly_preference(added, 2),
                operations
            ])
        },
    );
}

#[test]
fn memory_cache_trim_preferences_clear_drops_aged_generation() {
    p2mb_observe(
        "P2MB13",
        "trim_prefs_aged_clear",
        json!([true, true, 0, true, true]),
        |reads, _| {
            let [first, missing, cleared, replaced, inserted] = reads else {
                panic!("invalid aged preference observations");
            };
            json!([
                bearly_preference(first, 1),
                missing.is_null(),
                cleared,
                bearly_preference(replaced, 7),
                bearly_preference(inserted, 8)
            ])
        },
    );
}

#[test]
fn memory_cache_trim_preferences_unread_rows_age_out() {
    p2mb_observe(
        "P2MB14",
        "trim_prefs_two_trims",
        json!([4, true, 4, true, true, 1, true, true, 2]),
        |reads, _| {
            let [before, trim1, count1, first, trim2, count2, reread, reloaded, after] = reads
            else {
                panic!("invalid preference trim observations");
            };
            json!([
                before,
                bearly_empty(trim1),
                count1,
                bearly_preference(first, 1),
                bearly_empty(trim2),
                count2,
                bearly_preference(reread, 1),
                bearly_preference(reloaded, 4),
                after
            ])
        },
    );
}

#[test]
fn sqlite_exists_matches_get_on_every_table_layout() {
    let row = json!([false, true, [true, true, true, false], false, true]);
    let payloads = [
        Value::Null,
        json!("5a".repeat(64)),
        json!(""),
        json!("5a".repeat(20_000)),
        Value::Null,
    ];
    p2mb_observe(
        "P2MB15",
        "sql_exists_layouts",
        json!([row, row, row, row]),
        |reads, _| {
            let layouts = reads.iter().map(|layout| {
                let [before, observations, checks, removed, retained] =
                    layout.as_array().unwrap().as_slice()
                else {
                    panic!("invalid SQLite layout observations");
                };
                let observations = observations.as_array().unwrap();
                assert_eq!(observations.len(), payloads.len());
                let parity = observations.iter().zip(&payloads).fold(
                    true,
                    |parity, (read, expected_payload)| {
                        let [exists, payload] = read.as_array().unwrap().as_slice() else {
                            panic!("invalid SQLite existence and get pair");
                        };
                        assert_eq!(payload, expected_payload);
                        let matches = exists.as_bool().unwrap() == !payload.is_null();
                        parity && matches
                    },
                );
                json!([before, parity, checks, removed, retained])
            });
            json!(layouts.collect::<Vec<_>>())
        },
    );
}

#[test]
fn sqlite_exists_survives_repeated_interleaved_reads() {
    let payload = json!("5a".repeat(16));
    p2mb_observe(
        "P2MB16",
        "sql_exists_interleaved",
        json!([150, 150]),
        |reads, _| {
            assert_eq!(reads.len(), 3);
            let mut exists_matches = 0;
            let mut get_matches = 0;
            for pass in reads {
                let pass = pass.as_array().unwrap();
                assert_eq!(pass.len(), 50);
                for (key, observation) in pass.iter().enumerate() {
                    let [exists, data] = observation.as_array().unwrap().as_slice() else {
                        panic!("invalid SQLite existence and get pair");
                    };
                    let present = key % 2 == 0;
                    let expected_data = if present { &payload } else { &Value::Null };
                    exists_matches += (exists.as_bool().unwrap() == present) as usize;
                    get_matches += (data == expected_data) as usize;
                }
            }
            json!([exists_matches, get_matches])
        },
    );
}

#[test]
fn recovery_transient_result_codes_not_encryption_verdict() {
    p2mb_case(
        "P2MB17",
        json!(["p2mediab", "rec_transient_codes"]),
        json!([
            [true, true, true, true, true, true, true, true, true],
            [false, false, false, false, false, false]
        ]),
    );
}

#[test]
fn recovery_remove_database_files_derives_set_from_path() {
    p2mb_case(
        "P2MB18",
        json!(["p2mediab", "rec_remove_set"]),
        json!([false, false, false, false, true]),
    );
}

#[test]
fn recovery_failed_open_reports_system_errno() {
    p2mb_case(
        "P2MB19",
        json!(["p2mediab", "rec_open_errno"]),
        json!(["failure", 14, 21]),
    );
}

#[test]
fn recovery_non_owner_never_reencrypts_plaintext_in_place() {
    p2mb_case(
        "P2MB20",
        json!(["p2mediab", "rec_non_owner_plaintext"]),
        json!([true, true, true, [5, 5]]),
    );
}

#[test]
fn v2_reopen_keeps_consistent_partial_map() {
    p2mb_case(
        "P2MB21",
        json!(["p2mediab", "v2_reopen_consistent"]),
        json!([true, [[0, 40]]]),
    );
}

#[test]
fn v2_retry_status_returns_to_remote_after_error() {
    p2mb_observe(
        "P2MB22",
        "v2_retry_status_live",
        json!([true, true, ["remote", 0]]),
        |reads, _| {
            let [signaled, error, statuses] = reads else {
                panic!("invalid retry status observations");
            };
            let statuses = statuses.as_array().unwrap();
            let fetching = statuses.iter().any(|status| {
                status[0] == "fetching" && status[1] == true && status[2].as_f64() == Some(0.0)
            });
            json!([
                signaled.as_bool().unwrap() && error == "generic",
                fetching,
                statuses.last()
            ])
        },
    );
}

#[test]
fn v2_retry_late_status_subscriber_sees_remote() {
    p2mb_case(
        "P2MB23",
        json!(["p2mediab", "v2_retry_status_late"]),
        json!([true, [["remote", 0]]]),
    );
}

#[test]
fn filemap_read_rejects_int32_overflow_count() {
    p2mb_case(
        "P2MB24",
        json!(["p2mediab", "filemap_overflow_count"]),
        json!([true, "generic"]),
    );
}

#[test]
fn incremental_finite_range_keeps_complete_semantics() {
    p2mb_case(
        "P2MB25",
        json!(["p2mediab", "inc_finite_range"]),
        json!([[0], [0, 8], 4, true]),
    );
}

#[test]
fn incremental_final_data_part_completes_both_modes() {
    p2mb_case(
        "P2MB26",
        json!(["p2mediab", "inc_final_completes_both"]),
        json!([4, true, [0, 4], true]),
    );
}

#[test]
fn incremental_wait_suppresses_empty_then_reports_prefix() {
    p2mb_observe(
        "P2MB27",
        "inc_wait_suppresses_empty",
        json!([true, 3, false]),
        |reads, _| {
            let [before, deliveries] = reads else {
                panic!("invalid incremental delivery observations");
            };
            let last = deliveries
                .as_array()
                .unwrap()
                .last()
                .expect("expected a delivery");
            let [offset, size, complete, bytes] = last.as_array().unwrap().as_slice() else {
                panic!("invalid incremental delivery");
            };
            assert_eq!(offset, &json!(0));
            assert_eq!(bytes, &json!("010203"));
            json!([bearly_empty(before), size, complete])
        },
    );
}

#[test]
fn request_reentry_3000_ranges_complete_without_nesting() {
    p2mb_case("P2MB28", json!(["p2mediab", "reentry_3000"]), json!([3000]));
}

#[test]
fn released_v2_context_stops_partial_range_fetch_writes() {
    p2mb_case(
        "P2MB29",
        json!(["p2mediab", "released_v2_stops_writes"]),
        json!([true, 4, true, true, 4]),
    );
}

#[test]
fn cleanup_scan_eviction_stops_once_limit_met() {
    p2mb_case(
        "P2MB30",
        json!(["p2mediab", "scan_eviction_limit"]),
        json!([["/oldest", "/older"], 600]),
    );
}

#[test]
fn cleanup_scan_visits_1300_entries_oldest_first_across_pages() {
    p2mb_observe(
        "P2MB31",
        "scan_1300_pages",
        json!([1300, true]),
        |reads, _| {
            let [visits] = reads else {
                panic!("invalid cleanup scan observations");
            };
            let visits = visits.as_array().unwrap();
            let paths = visits
                .iter()
                .flat_map(|visit| visit.as_array().unwrap())
                .map(|path| path.as_str().unwrap());
            let expected = (0..1300).map(|index| format!("/file-{index:05}"));
            json!([visits.len(), paths.eq(expected)])
        },
    );
}

#[test]
fn cleanup_scan_equal_timestamps_visited_once() {
    p2mb_case(
        "P2MB32",
        json!(["p2mediab", "scan_equal_ts"]),
        json!([["/x", "/y", "/z"], 3]),
    );
}

#[test]
fn cleanup_scan_counts_distinct_equal_size_files_separately() {
    p2mb_case(
        "P2MB33",
        json!(["p2mediab", "scan_distinct_equal_size"]),
        json!([500, 2]),
    );
}

#[test]
fn cleanup_symlink_to_device_node_scanned_without_trapping() {
    p2mb_case(
        "P2MB34",
        json!(["p2mediab", "cleanup_device_symlink"]),
        json!([10, ["disabled-cache", "normal"]]),
    );
}

#[test]
fn cleanup_touch_refreshes_mtime_after_batch_interval() {
    p2mb_observe(
        "P2MB35",
        "cleanup_touch_batch",
        json!([true, true, false]),
        |reads, _| {
            let [now, touched, untouched_before, untouched_after, missing_exists] = reads else {
                panic!("expected touch batch observations: {reads:?}");
            };
            json!([
                p2mb_refreshed(now, touched),
                untouched_before == untouched_after,
                missing_exists
            ])
        },
    );
}

#[test]
fn cleanup_touch_30000_paths_flushes_within_interval() {
    p2mb_observe(
        "P2MB36",
        "cleanup_touch_30k",
        json!([true, true]),
        |reads, _| {
            json!([
                p2mb_refreshed(&reads[0], &reads[1]),
                reads[2].as_f64().unwrap() < 16.0
            ])
        },
    );
}

#[test]
fn cleanup_symlink_under_limit_keeps_target_and_link() {
    p2mb_cleanup_case(
        "P2MB37",
        "cleanup_symlink_under_limit",
        json!([true, true, true]),
    );
}

#[test]
fn cleanup_pre_epoch_file_does_not_evict_whole_cache() {
    p2mb_cleanup_case("P2MB38", "cleanup_pre_epoch_eviction", json!([false, true]));
}

#[test]
fn cleanup_short_lived_files_count_towards_size_limit() {
    p2mb_cleanup_case(
        "P2MB39",
        "cleanup_short_lived_limit",
        json!([false, false, true]),
    );
}

#[test]
fn cleanup_forever_keeps_old_cache_files_under_limit() {
    p2mb_cleanup_case("P2MB40", "cleanup_forever_old_kept", json!([true, true]));
}

#[test]
fn cleanup_without_size_limit_trims_only_by_age() {
    p2mb_cleanup_case("P2MB41", "cleanup_no_size_limit", json!([true, true]));
}

#[test]
fn cleanup_changing_settings_stops_running_scan() {
    p2mb_observe(
        "P2MB42",
        "cleanup_settings_cancel",
        json!([1, true, true, true, true, true]),
        |reads, _| {
            let [started, first_finished, second_finished, oldest, newest, diagnostics] = reads
            else {
                panic!("invalid cleanup cancellation observations");
            };
            let cancelled = diagnostics
                .as_array()
                .unwrap()
                .iter()
                .any(|line| line.as_str().unwrap().contains("finished (cancelled)"));
            json!([
                started,
                first_finished.as_u64().unwrap() >= 1,
                second_finished.as_u64().unwrap() >= 2,
                oldest,
                newest,
                cancelled
            ])
        },
    );
}

#[test]
fn cleanup_scans_never_overlap() {
    p2mb_observe(
        "P2MB43",
        "cleanup_no_overlap",
        json!([true, true]),
        |reads, _| {
            let events = reads[2].as_array().unwrap();
            assert!(!events.is_empty(), "expected scan events");
            let mut running = None;
            for event in events {
                let id = event[0].as_str().unwrap();
                if event[1].as_bool().unwrap() {
                    assert_eq!(running.take(), Some(id), "unexpected scan finish");
                } else {
                    assert!(running.replace(id).is_none(), "overlapping scans");
                }
            }
            assert!(running.is_none(), "unfinished scan");
            json!([
                reads[0].as_u64().unwrap() >= 1,
                reads[1].as_u64().unwrap() >= 2
            ])
        },
    );
}

#[test]
fn cleanup_releasing_stops_running_scan() {
    p2mb_observe(
        "P2MB44",
        "cleanup_release_cancel",
        json!([true, true, true]),
        |reads, _| {
            let cancelled = reads[2]
                .as_array()
                .unwrap()
                .iter()
                .any(|line| line.as_str().unwrap().contains("finished (cancelled)"));
            json!([reads[0].as_u64().unwrap() >= 1, reads[1], cancelled])
        },
    );
}

#[test]
fn content_reads_decrypt_through_registry_and_plain_stays_plain() {
    let payload = p2mb_payload(200_000);
    p2mb_observe(
        "P2MB45",
        "content_reads_decrypt",
        json!([true, true, true, true, 200000, true, true, true, true, true, false, false, true]),
        |reads, _| {
            let [raw, whole, encrypted, protected, size, middle, tail, resource, resource_encrypted, plain, plain_encrypted, plain_protected, missing] =
                reads
            else {
                panic!("invalid content read observations");
            };
            json!([
                raw.as_str().expect("expected stored bytes") != payload,
                whole.as_str() == Some(payload.as_str()),
                encrypted,
                protected,
                size,
                middle.as_str() == Some(&payload[70_001 * 2..70_334 * 2]),
                tail.as_str() == Some(&payload[199_990 * 2..]),
                resource.as_str() == Some(payload.as_str()),
                resource_encrypted,
                plain.as_str() == Some(&payload[..2_000]),
                plain_encrypted,
                plain_protected,
                missing.is_null()
            ])
        },
    );
}

#[test]
fn content_keyless_box_never_hands_out_ciphertext() {
    p2mb_case(
        "P2MB46",
        json!(["p2mediab", "content_keyless_refuses"]),
        json!([null, true, ["NSCocoaErrorDomain", 260], null]),
    );
}

#[test]
fn content_partial_resource_data_reads_available_range() {
    let payload = p2mb_payload(4096);
    p2mb_case(
        "P2MB47",
        json!(["p2mediab", "content_partial_range"]),
        json!([MEDIA_HEADER, payload, &payload[200..300]]),
    );
}

#[test]
fn content_copy_item_decrypts_and_keeps_fm_semantics() {
    let payload = p2mb_payload(50_000);
    let file_exists_error = json!(["NSCocoaErrorDomain", 516]);
    p2mb_observe(
        "P2MB48",
        "content_copy_semantics",
        json!([true, true, true, true, false, true, true, true, true, 0, true]),
        |reads, _| {
            let [copied, encrypted_error, after, missing_error, never_exists, directory_copy, plain_copy, plain_error, rename_status, copy_status, replaced_copy] =
                reads
            else {
                panic!("invalid copy observations");
            };
            let missing_threw = missing_error
                .as_array()
                .is_some_and(|error| error.len() == 2 && error[0].is_string() && error[1].is_i64());
            json!([
                copied.as_str() == Some(payload.as_str()),
                encrypted_error == &file_exists_error,
                after.as_str() == Some(payload.as_str()),
                missing_threw,
                never_exists,
                directory_copy.as_str() == Some("010203"),
                plain_copy.as_str() == Some(&payload[..20]),
                plain_error == &file_exists_error,
                rename_status.as_i64() == Some(0),
                copy_status,
                replaced_copy.as_str() == Some(&payload[..40])
            ])
        },
    );
}

#[test]
fn content_export_replaces_destination_atomically() {
    let payload = p2mb_payload(30_000);
    p2mb_observe(
        "P2MB49",
        "content_export_atomic",
        json!([true, true, ["photo.jpg"], false, ["photo.jpg"]]),
        |reads, _| {
            let [exported, destination, before, missing, after] = reads else {
                panic!("invalid atomic export observations");
            };
            json!([
                exported,
                destination.as_str() == Some(payload.as_str()),
                before,
                missing,
                after
            ])
        },
    );
}

fn bearly_file_name(path: &Value) -> Option<&str> {
    Path::new(path.as_str()?).file_name()?.to_str()
}

fn bearly_lease_inside(path: &Value, process: &Value) -> bool {
    path.as_str()
        .unwrap()
        .strip_prefix(process.as_str().unwrap())
        .is_some_and(|suffix| suffix.starts_with('/'))
}

#[test]
fn content_leases_decrypt_private_files_and_remove_on_last_release() {
    let payload = p2mb_payload(40_000);
    p2mb_observe(
        "P2MB50",
        "content_leases_private",
        json!([
            true,
            true,
            "photo.jpg",
            true,
            384,
            448,
            448,
            true,
            true,
            true,
            true,
            false,
            false,
            false,
            true
        ]),
        |reads, _| {
            let [decrypted, paths, content, file_mode, parent_mode, process_mode, first_release, repeat_release, second_release, parent_after, other_after, active] =
                reads
            else {
                panic!("invalid private lease observations");
            };
            let [first, second, process, other] = paths.as_array().unwrap().as_slice() else {
                panic!("invalid private lease paths");
            };
            json!([
                decrypted,
                first == second,
                bearly_file_name(first),
                content.as_str() == Some(payload.as_str()),
                file_mode,
                parent_mode,
                process_mode,
                bearly_lease_inside(first, process),
                other != first,
                first_release,
                repeat_release,
                second_release,
                parent_after,
                other_after,
                bearly_empty(active)
            ])
        },
    );
}

#[test]
fn content_dropping_last_lease_releases_it() {
    p2mb_observe(
        "P2MB51",
        "content_lease_drop",
        json!([true, true, false]),
        |reads, _| json!([reads[0], reads[1].is_string(), reads[2]]),
    );
}

#[test]
fn content_plain_leases_are_copies_with_sanitized_names() {
    p2mb_observe(
        "P2MB52",
        "content_plain_lease_sanitize",
        json!([
            false,
            true,
            true,
            1,
            384,
            true,
            true,
            "video.mp4",
            true,
            "_hidden",
            "file",
            true,
            true
        ]),
        |reads, _| {
            let [decrypted, stat_status, kind, links, mode, initial, isolated, paths, source_exists, directory_lease] =
                reads
            else {
                panic!("invalid plaintext lease observations");
            };
            let [file, process, hidden, blank] = paths.as_array().unwrap().as_slice() else {
                panic!("invalid plaintext lease paths");
            };
            json!([
                decrypted,
                stat_status.as_i64() == Some(0),
                kind.as_u64() == Some(0o100000),
                links,
                mode,
                initial.as_str() == Some("090807"),
                isolated.as_str() == Some("090807"),
                bearly_file_name(file),
                bearly_lease_inside(file, process),
                bearly_file_name(hidden),
                bearly_file_name(blank),
                source_exists,
                directory_lease.is_null()
            ])
        },
    );
}

#[test]
fn content_lease_grace_reuse_cancels_removal_then_expires() {
    p2mb_observe(
        "P2MB53",
        "content_lease_grace",
        json!([true, true, true, false]),
        |reads, _| {
            assert_eq!(
                reads[0].as_str().unwrap(),
                reads[1].as_str().unwrap(),
                "reused lease path"
            );
            json!(&reads[2..])
        },
    );
}

#[test]
fn content_purge_removes_by_source_and_all_including_retained() {
    p2mb_case(
        "P2MB54",
        json!(["p2mediab", "content_lease_purge"]),
        json!([false, true, false, false, false, 0, p2mb_payload(3000)]),
    );
}

#[test]
fn content_retained_copies_released_after_keep_alive() {
    p2mb_case(
        "P2MB55",
        json!(["p2mediab", "content_lease_retain"]),
        json!([true, false]),
    );
}

#[test]
fn content_abandoned_process_dirs_removed_live_stay() {
    p2mb_case(
        "P2MB56",
        json!(["p2mediab", "content_abandoned_dirs"]),
        json!([3, true, true, false, false, false]),
    );
}

#[test]
fn content_media_key_created_once_by_owner_when_enabled() {
    p2mb_observe(
        "P2MB57",
        "content_media_key_creation",
        json!([true, true, true, 32, true, true, true, true, true, true]),
        |reads, _| {
            let [disabled, no_create, first, repeated, while_disabled, persisted, second] = reads
            else {
                panic!("invalid media key observations");
            };
            let [id, key] = first.as_array().expect("first media key").as_slice() else {
                panic!("invalid first media key");
            };
            let [second_id, other_key] = second.as_array().expect("second media key").as_slice()
            else {
                panic!("invalid second media key");
            };
            let key = key.as_str().unwrap();
            let other_key = other_key.as_str().unwrap();
            assert!(key.bytes().all(|byte| byte.is_ascii_hexdigit()) && key.len() % 2 == 0);
            assert!(
                other_key.bytes().all(|byte| byte.is_ascii_hexdigit()) && other_key.len() == 64
            );
            assert!(second_id.as_u64().unwrap() <= u64::from(u32::MAX));
            json!([
                disabled.is_null(),
                no_create.is_null(),
                !first.is_null(),
                key.len() / 2,
                id.as_u64().unwrap() != 0,
                repeated == first,
                while_disabled == first,
                persisted == first,
                !second.is_null(),
                other_key != key
            ])
        },
    );
}

#[test]
fn content_encrypted_file_outside_box_never_read_as_plaintext() {
    p2mb_case(
        "P2MB58",
        json!(["p2mediab", "content_outside_box"]),
        json!([
            null,
            null,
            true,
            ["NSCocoaErrorDomain", 260],
            null,
            p2mb_payload(3000),
            false
        ]),
    );
}

#[test]
fn content_configuring_owner_records_key_id_in_marker() {
    p2mb_case(
        "P2MB59",
        json!(["p2mediab", "content_owner_marker_key_id"]),
        json!([2, 2, 5]),
    );
}

#[test]
fn content_configuring_box_encrypts_only_when_enabled() {
    let payload = p2mb_payload(9000);
    p2mb_observe(
        "P2MB60",
        "content_configure_enabled",
        json!([true, MEDIA_HEADER, payload, false, payload, true]),
        |reads, _| {
            let mut result = reads.to_vec();
            result[3] = json!(reads[3].as_str() == Some(MEDIA_HEADER));
            json!(result)
        },
    );
}

#[test]
fn content_protected_directories_encrypt_writes_and_existing() {
    let legacy = p2mb_payload(20_000);
    let fresh = bearly_seeded_payload(5000, 3);
    p2mb_observe(
        "P2MB61",
        "content_protected_dirs",
        json!([
            true, false, true, true, true, false, true, 1, true, true, true, 0, false, true, false,
            0, 0, true
        ]),
        |reads, _| {
            let [wrote_outside, outside_header, wrote_fresh, fresh_header, fresh_read, legacy_before_header, legacy_before, migrated1, legacy_after_header, legacy_after, hidden, migrated2, listing, wrote_keyless, keyless_header, keyless_enc, keyless_rem, keyless_exists, outside_read, keyless_read] =
                reads
            else {
                panic!("invalid protected directory observations");
            };
            assert!(
                outside_read.as_str() == Some(legacy.as_str()),
                "outside bytes"
            );
            assert!(
                keyless_read.as_str() == Some(fresh.as_str()),
                "keyless bytes"
            );
            let has_tmp = listing
                .as_array()
                .unwrap()
                .iter()
                .any(|file| file.as_str().unwrap().ends_with(".mbtmp"));
            json!([
                wrote_outside,
                outside_header.as_str() == Some(MEDIA_HEADER),
                wrote_fresh,
                fresh_header.as_str() == Some(MEDIA_HEADER),
                fresh_read.as_str() == Some(fresh.as_str()),
                legacy_before_header.as_str() == Some(MEDIA_HEADER),
                legacy_before.as_str() == Some(legacy.as_str()),
                migrated1,
                legacy_after_header.as_str() == Some(MEDIA_HEADER),
                legacy_after.as_str() == Some(legacy.as_str()),
                hidden.as_str() == Some("01"),
                migrated2,
                has_tmp,
                wrote_keyless,
                keyless_header.as_str() == Some(MEDIA_HEADER),
                keyless_enc,
                keyless_rem,
                keyless_exists
            ])
        },
    );
}

fn bearly_seeded_payload(count: usize, mut state: u32) -> String {
    p2mb_hex((0..count).map(|_| {
        state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        (state >> 24) as u8
    }))
}

#[test]
fn content_append_writer_encrypts_frames_and_reads_at_offsets() {
    let first = bearly_seeded_payload(3000, 11);
    let second = bearly_seeded_payload(17, 12);
    let third = bearly_seeded_payload(70_000, 13);
    p2mb_observe(
        "P2MB62",
        "content_append_writer",
        json!([
            true,
            true,
            [0, 3000, 3017],
            true,
            true,
            73017,
            true,
            true,
            true,
            false,
            0,
            true,
            true
        ]),
        |reads, _| {
            let [encrypted1, encrypted2, offsets, raw, size, frame2, frame3, frame1, plain_encrypted, plain_offset, plain, keyless_writer] =
                reads
            else {
                panic!("invalid append writer observations");
            };
            let raw = raw.as_str().expect("expected stored frame bytes");
            let prefix = &first.as_bytes()[..128];
            let contains_plain = raw
                .as_bytes()
                .windows(prefix.len())
                .step_by(2)
                .any(|window| window == prefix);
            json!([
                encrypted1,
                encrypted2,
                offsets,
                raw.starts_with(MEDIA_HEADER),
                !contains_plain,
                size,
                frame2.as_str() == Some(second.as_str()),
                frame3.as_str() == Some(third.as_str()),
                frame1.as_str() == Some(first.as_str()),
                plain_encrypted,
                plain_offset,
                plain.as_str() == Some(first.as_str()),
                keyless_writer.is_null()
            ])
        },
    );
}

#[test]
fn content_deprecated_path_accessors_return_storage_path() {
    p2mb_observe(
        "P2MB63",
        "content_deprecated_paths",
        json!([true, true, null, true]),
        |reads, _| {
            let path = reads[0].as_str().unwrap();
            json!([
                reads[1].as_str() == Some(path),
                reads[2].as_str() == Some(path),
                reads[3],
                reads[4].as_str() == Some(path)
            ])
        },
    );
}

#[test]
fn rotation_non_owners_open_previous_key_without_rewriting() {
    p2mb_observe(
        "P2MB64",
        "rot_non_owners",
        json!([true, true, true, ["previous"], true]),
        |reads, _| {
            let [read_only, temporary, non_owner, state, before, after] = reads else {
                panic!("invalid non-owner open observations");
            };
            for rows in [read_only, temporary, non_owner] {
                p2mb_assert_rotation_rows(rows);
            }
            let before = before.as_str().expect("original first page");
            let after = after.as_str().expect("first page after non-owner opens");
            assert_eq!(before.len(), 4096 * 2, "original first-page hex length");
            assert!(before == after, "non-owner opens changed the first page");
            json!([true, true, true, state, true])
        },
    );
}

#[test]
fn rotation_failure_at_any_step_recovers_on_next_open() {
    let phases = [
        "sourceOpened",
        "checkpointed",
        "exclusive",
        "exportPrepared",
        "exported",
        "verified",
        "sourceSidecarsRemoved",
        "renamed",
        "sourceClosed",
        "cleanedUp",
    ];
    let written_payloads = json!((1000..1300)
        .map(|index| p2mb_hex((0..64).map(|offset| (offset * 31 + index) as u8)))
        .collect::<Vec<_>>());
    p2mb_observe(
        "P2MB65",
        "rot_failure_every_step",
        json!([20, true]),
        |reads, _| {
            assert_eq!(reads.len(), phases.len() * 2, "fault fixture count");
            let mut renamed = false;
            for (phase, fixtures) in phases.into_iter().zip(reads.chunks_exact(2)) {
                renamed |= phase == "renamed";
                for (source, fixture) in ["previous", "plaintext"].into_iter().zip(fixtures) {
                    let [actual_source, injected, initial_rows, state, export_dir, reopened_rows, written, final_state] =
                        fixture.as_array().expect("fault fixture").as_slice()
                    else {
                        panic!("invalid {phase} fault observations for {source}");
                    };
                    assert_eq!(
                        actual_source.as_str(),
                        Some(source),
                        "{phase} fixture source"
                    );
                    assert_eq!(injected.as_str(), Some(phase), "fault for {source}");
                    assert_eq!(
                        state,
                        &json!([if renamed { "current" } else { source }]),
                        "key state after {phase} fault for {source}"
                    );
                    assert_eq!(
                        export_dir,
                        &json!(false),
                        "export directory survived {phase} fault for {source}"
                    );
                    p2mb_assert_rotation_rows(initial_rows);
                    p2mb_assert_rotation_rows(reopened_rows);
                    let [payloads, matches] = written
                        .as_array()
                        .expect("rows written after fault")
                        .as_slice()
                    else {
                        panic!("invalid post-fault write observations for {source} at {phase}");
                    };
                    assert_eq!(
                        payloads, &written_payloads,
                        "rows written after {phase} fault for {source}"
                    );
                    assert!(
                        matches
                            .as_array()
                            .unwrap()
                            .iter()
                            .any(|item| item.as_str() == Some("item1000")),
                        "full-text index lost writes after {phase} fault for {source}"
                    );
                    assert_eq!(
                        final_state,
                        &json!(["current"]),
                        "key state after reopening {source} following {phase}"
                    );
                }
            }
            json!([reads.len(), true])
        },
    );
}

#[test]
fn rotation_never_runs_while_another_connection_open() {
    p2mb_observe(
        "P2MB66",
        "rot_blocked_by_reader",
        json!([
            true,
            true,
            ["previous"],
            true,
            ["migrated", ["previous"]],
            true
        ]),
        |reads, _| {
            let [reader_before, blocked, state, reader_after, retry, reopened] = reads else {
                panic!("invalid reader contention observations");
            };
            for rows in [reader_before, reader_after, reopened] {
                p2mb_assert_rotation_rows(rows);
            }
            let [outcome, source, reason] =
                blocked.as_array().expect("blocked migration").as_slice()
            else {
                panic!("invalid blocked migration result: {blocked}");
            };
            assert_eq!(
                outcome,
                &json!("failed"),
                "migration ran with the reader open"
            );
            assert_eq!(source, &json!(["previous"]), "blocked migration source key");
            assert!(reason.is_string(), "missing blocked migration reason");
            json!([true, true, state, true, retry, true])
        },
    );
}

#[test]
fn rotation_probe_and_migrate_helpers_all_states() {
    p2mb_observe(
        "P2MB67",
        "rot_probe_migrate",
        json!([
            ["missing"],
            ["missing"],
            false,
            ["plaintext"],
            ["plaintextKept"],
            ["plaintext"],
            ["migrated", ["plaintext"]],
            ["current"],
            true,
            ["previous"],
            ["current"],
            ["migrated", ["previous"]],
            ["alreadyCurrent"],
            true,
            ["unreadable"],
            ["unreadable"],
            true,
            true
        ]),
        |reads, db| {
            assert_eq!(reads.len(), 19, "probe and migration observations");
            for index in [8, 13, 18] {
                p2mb_assert_rotation_rows(&reads[index]);
            }
            p2mb_assert_snapshot(db, &reads[16], &reads[17], "p2mb67-foreign");
            let mut normalized = reads[..16].to_vec();
            normalized[8] = json!(true);
            normalized[13] = json!(true);
            normalized.extend([json!(true), json!(true)]);
            json!(normalized)
        },
    );
}

#[test]
fn rotation_owner_open_straddling_concurrent_rotation() {
    p2mb_case(
        "P2MB68",
        json!(["p2mediab", "rot_owner_straddle"]),
        json!([["migrated", ["previous"]], 300]),
    );
}

#[test]
fn rotation_owner_open_waits_past_busy_timeout() {
    p2mb_case(
        "P2MB69",
        json!(["p2mediab", "rot_owner_long_hold"]),
        json!([["migrated", ["previous"]], 300]),
    );
}

#[test]
fn rotation_owner_open_file_replaced_under_handle() {
    p2mb_observe(
        "P2MB70",
        "rot_owner_replaced_handle",
        json!([true, 300, true, ["current"]]),
        |reads, _| {
            let [outcome, rows, diagnostics, state] = reads else {
                panic!("invalid replaced-handle observations");
            };
            assert_eq!(outcome, &json!(["reencrypted"]));
            let saw_replaced = diagnostics
                .as_array()
                .expect("replaced-handle diagnostics")
                .iter()
                .any(|line| line.as_str().unwrap().contains("replaced while opening"));
            json!([true, rows, saw_replaced, state])
        },
    );
}

#[test]
fn rotation_binary_and_without_rowid_tables_survive() {
    p2mb_case(
        "P2MB71",
        json!(["p2mediab", "rot_binary_compact_tables"]),
        json!([400, ["current"]]),
    );
}

#[test]
fn rotation_empty_database_keyed_directly_without_export() {
    p2mb_observe(
        "P2MB72",
        "rot_empty_direct",
        json!([[], ["current"], true, true]),
        |reads, _| {
            let [steps, state, header, rows] = reads else {
                panic!("invalid direct-keying observations");
            };
            assert_eq!(
                header,
                &json!(p2mb_hex(b"SQLite format 3\0".iter().copied()))
            );
            p2mb_assert_rotation_rows(rows);
            json!([steps, state, true, true])
        },
    );
}

#[test]
fn rotation_readonly_opens_rollback_mode_database() {
    let rows: Vec<_> = (1..=300)
        .map(|index| p2mb_hex((0..64).map(|offset| (offset * 31 + index) as u8)))
        .collect();
    p2mb_observe(
        "P2MB73",
        "rot_readonly_rollback",
        json!([true, true, rows, true]),
        |reads, _| {
            let matches = reads[3].as_array().expect("full-text matches");
            json!([
                reads[0],
                reads[1],
                reads[2],
                matches.iter().any(|item| item.as_str() == Some("item1"))
            ])
        },
    );
}

#[test]
fn rotation_low_disk_space_skips_and_retries() {
    p2mb_observe(
        "P2MB74",
        "rot_low_disk_space",
        json!([
            [
                true,
                ["failed", ["previous"], "lowDiskSpace"],
                true,
                ["previous"],
                true,
                ["migrated", ["previous"]],
                true
            ],
            [
                true,
                ["failed", ["plaintext"], "lowDiskSpace"],
                true,
                ["plaintext"],
                true,
                ["migrated", ["plaintext"]],
                true
            ]
        ]),
        |reads, _| {
            assert_eq!(reads.len(), 2, "low-space fixture count");
            json!(reads
                .iter()
                .map(|fixture| {
                    let [initial_rows, low_result, low_steps, state, export_dir, retry, reopened] =
                        fixture.as_array().expect("low-space fixture").as_slice()
                    else {
                        panic!("invalid low-space fixture observations");
                    };
                    p2mb_assert_rotation_rows(initial_rows);
                    p2mb_assert_rotation_rows(reopened);
                    assert_eq!(
                        low_steps,
                        &json!([]),
                        "low-space attempt entered reencryption for {state}"
                    );
                    assert_eq!(
                        export_dir,
                        &json!(false),
                        "low-space attempt left an export directory for {state}"
                    );
                    json!([true, low_result, true, state, true, retry, true])
                })
                .collect::<Vec<_>>())
        },
    );
}

fn p2mb_assert_rotation_rows(observed: &Value) {
    let [rows, matches] = observed
        .as_array()
        .expect("opened database rows")
        .as_slice()
    else {
        panic!("expected rows and full-text matches");
    };
    let expected: Vec<_> = (1..=300)
        .map(|index| p2mb_hex((0..64).map(|offset| (offset * 31 + index) as u8)))
        .collect();
    assert_eq!(rows, &json!(expected), "rotation row payloads");
    assert!(
        matches
            .as_array()
            .unwrap()
            .iter()
            .any(|item| item.as_str() == Some("item1")),
        "rotation full-text matches: {matches}"
    );
}

fn p2mb_assert_snapshot(db: &Path, before: &Value, after: &Value, name: &str) -> usize {
    let before_name = format!("{name}-before");
    let after_name = format!("{name}-after");
    assert_eq!(before.as_str(), Some(before_name.as_str()));
    assert_eq!(after.as_str(), Some(after_name.as_str()));
    let before_bytes = fs::read(db.join(before_name)).unwrap();
    let after_bytes = fs::read(db.join(after_name)).unwrap();
    assert!(before_bytes == after_bytes, "file bytes changed for {name}");
    before_bytes.len()
}

fn p2mb_assert_key_probe(probe: &Value, state: &str, current: i64, previous: Option<i64>) {
    let [actual_state, plaintext_code, current_code, previous_code] =
        probe.as_array().expect("key probe").as_slice()
    else {
        panic!("invalid key probe: {probe}");
    };
    assert!(
        plaintext_code.is_null() || plaintext_code.as_i64().is_some(),
        "plaintext code: {probe}"
    );
    assert_eq!(actual_state, &json!([state]), "probe state: {probe}");
    assert_eq!(
        current_code.as_i64(),
        Some(current),
        "current key code: {probe}"
    );
    if let Some(previous) = previous {
        assert_eq!(
            previous_code.as_i64(),
            Some(previous),
            "previous key code: {probe}"
        );
    }
}

fn p2mb_assert_rotation_key_codes(observed: &Value) {
    let [wrong, wrong_no_previous, previous, current, mismatch] =
        observed.as_array().expect("rotation key probes").as_slice()
    else {
        panic!("invalid rotation key probes: {observed}");
    };
    p2mb_assert_key_probe(wrong, "unreadable", 26, Some(26));
    assert_eq!(
        mismatch,
        &json!(true),
        "NOTADB must classify as a key mismatch"
    );
    p2mb_assert_key_probe(wrong_no_previous, "unreadable", 26, None);
    assert!(
        wrong_no_previous[3].is_null(),
        "probe used an absent previous key"
    );
    p2mb_assert_key_probe(previous, "previous", 26, Some(0));
    p2mb_assert_key_probe(current, "current", 0, None);
}

#[test]
fn rotation_non_database_file_unreadable_then_owner_recreates() {
    p2mb_observe(
        "P2MB75",
        "rot_garbage_file",
        json!([
            ["unreadable"],
            ["unreadable"],
            true,
            true,
            true,
            true,
            true,
            ["current"]
        ]),
        |reads, _| {
            let [initial, migration, after_migration, reader_opened, after_reader, rows, end] =
                reads
            else {
                panic!("invalid garbage-file observations");
            };
            let garbage = p2mb_hex(b"not a databas".iter().copied());
            assert_eq!(
                after_migration.as_str(),
                Some(garbage.as_str()),
                "migration changed the garbage file"
            );
            assert_eq!(
                reader_opened,
                &json!(false),
                "read-only open accepted the garbage file"
            );
            assert_eq!(
                after_reader.as_str(),
                Some(garbage.as_str()),
                "read-only open changed the garbage file"
            );
            p2mb_assert_rotation_rows(rows);
            json!([initial, migration, true, true, true, true, true, end])
        },
    );
}

#[test]
fn rotation_key_probe_reports_every_key_code_without_writing() {
    p2mb_observe(
        "P2MB76",
        "rot_probe_codes",
        json!([
            true,
            true,
            true,
            true,
            true,
            [true, true, true, true, true, true, true, true],
            [true, true, true, true, true, true],
            [true, true, true, true, true],
            true
        ]),
        |reads, db| {
            let [classifications, missing, garbage, garbage_bytes, previous, corrupt, busy, after_commit] =
                reads
            else {
                panic!("invalid probe-code observations");
            };
            assert_eq!(
                classifications,
                &json!([
                    [26, true],
                    [0, false],
                    [11, false],
                    [8, false],
                    [10, false],
                    [10 | (2 << 8), false],
                    [5, false],
                    [14, false],
                    [1, false]
                ])
            );
            assert_eq!(missing, &json!([["missing"], null, null, null]));
            assert_eq!(garbage, &json!([["unreadable"], 26, 26, 26]));
            assert_eq!(
                garbage_bytes,
                &json!(p2mb_hex(b"not a databas".iter().copied()))
            );

            let [previous_probe, state, before, after, wal, shm] =
                previous.as_array().unwrap().as_slice()
            else {
                panic!("invalid previous-key observations: {previous}");
            };
            p2mb_assert_key_probe(previous_probe, "previous", 26, Some(0));
            assert_ne!(
                previous_probe[1].as_i64(),
                Some(0),
                "plaintext code: {previous_probe}"
            );
            assert_eq!(
                state, &previous_probe[0],
                "state-only probe disagreed with the detailed probe"
            );
            p2mb_assert_snapshot(db, before, after, "p2mb76-previous");
            assert_eq!(wal, &json!(false), "probe left a WAL file");
            assert_eq!(shm, &json!(false), "probe left an SHM file");

            let [corrupt_probe, mismatch, transient, before, after] =
                corrupt.as_array().unwrap().as_slice()
            else {
                panic!("invalid corrupt-schema observations: {corrupt}");
            };
            p2mb_assert_key_probe(corrupt_probe, "unreadable", 26, None);
            assert_eq!(
                corrupt_probe[3].as_i64().unwrap() & 0xff,
                11,
                "corrupt schema: {corrupt_probe}"
            );
            assert_eq!(
                mismatch,
                &json!(false),
                "corrupt schema classified as a key mismatch"
            );
            assert_eq!(
                transient,
                &json!(false),
                "corrupt schema classified as transient"
            );
            p2mb_assert_snapshot(db, before, after, "p2mb76-corrupt");

            let [elapsed, busy_probe, transient] = busy.as_array().unwrap().as_slice() else {
                panic!("invalid locked database observations: {busy}");
            };
            assert!(
                elapsed.as_f64().unwrap() < 2.0,
                "locked database probe took {elapsed} seconds"
            );
            p2mb_assert_key_probe(busy_probe, "previous", 26, Some(0));
            assert_eq!(transient, &json!(true), "BUSY must classify as transient");
            assert_eq!(after_commit[0], json!(["previous"]));
            json!([
                true,
                true,
                true,
                true,
                true,
                vec![true; 8],
                vec![true; 6],
                vec![true; 5],
                true
            ])
        },
    );
}

#[test]
fn rotation_key_probe_checks_main_file_for_all_wal_sizes() {
    let row = vec![true; 9];
    p2mb_observe(
        "P2MB77",
        "rot_probe_wal_sizes",
        json!([row, row]),
        |reads, db| {
            let targets = [16 * 1024, 1024 * 1024];
            assert_eq!(reads.len(), targets.len());
            for (observation, target) in reads.iter().zip(targets) {
                let [live, before, crashed, after, wal_only, closed_wal, closed, reopened_rows, inserted_rows] =
                    observation.as_array().unwrap().as_slice()
                else {
                    panic!("invalid observations for WAL target {target}");
                };
                p2mb_assert_rotation_key_codes(live);
                p2mb_assert_rotation_key_codes(crashed);
                p2mb_assert_snapshot(db, &before[0], &after[0], &format!("p2mb77-{target}-db"));
                let wal_length = p2mb_assert_snapshot(
                    db,
                    &before[1],
                    &after[1],
                    &format!("p2mb77-{target}-db-wal"),
                );
                assert!(
                    wal_length >= target,
                    "copied WAL length {wal_length} below {target}"
                );
                assert_eq!(wal_only, &json!([["unavailable", 16], 16, 16, 16]));
                assert_eq!(closed_wal, &json!(0), "WAL length after closing the owner");
                p2mb_assert_rotation_key_codes(closed);
                let inserted = inserted_rows.as_u64().unwrap();
                assert!(inserted > 0, "fixture inserted no rows");
                assert_eq!(
                    reopened_rows.as_u64(),
                    Some(inserted),
                    "rows recovered from the copied database"
                );
            }
            json!([row, row])
        },
    );
}

#[test]
fn rotation_key_probes_of_quiet_database_never_wait() {
    p2mb_observe(
        "P2MB78",
        "rot_probe_quiet_timing",
        json!([["current"], ["previous"], ["unreadable"], ["unreadable"]]),
        |reads, _| {
            let mut states = Vec::new();
            for (index, probe) in reads.iter().enumerate() {
                let [state, current, previous, elapsed] = probe.as_array().unwrap().as_slice()
                else {
                    panic!("expected key probe observations: {probe}");
                };
                if index >= 2 {
                    assert_eq!(current, &json!(26), "current key result for probe {index}");
                    assert_eq!(
                        previous,
                        &json!(26),
                        "previous key result for probe {index}"
                    );
                }
                assert!(
                    elapsed.as_f64().unwrap() < 1.0,
                    "probe {index} took {elapsed} seconds"
                );
                states.push(state);
            }
            json!(states)
        },
    );
}

#[test]
fn rotation_crash_torn_page_one_reads_through_wal() {
    p2mb_observe(
        "P2MB79",
        "rot_torn_page_one",
        json!([true, true, true, true, true, true, true, true, true, true, 3000]),
        |reads, _| {
            let [wal_length, rotating, previous_mismatch, current, wrong, without_wal, rows] =
                reads
            else {
                panic!("invalid torn-page observations");
            };
            assert!(
                wal_length.as_u64().unwrap() > 0,
                "crash snapshot has an empty WAL"
            );
            p2mb_assert_key_probe(rotating, "previous", 26, Some(0));
            assert_eq!(
                previous_mismatch,
                &json!(false),
                "successful probe classified as a key mismatch"
            );
            assert_eq!(current[0], json!(["current"]));
            p2mb_assert_key_probe(wrong, "unreadable", 26, Some(26));
            assert_eq!(
                without_wal[2].as_i64(),
                Some(26),
                "torn page one without its WAL: {without_wal}"
            );
            json!([true, true, true, true, true, true, true, true, true, true, rows])
        },
    );
}

#[test]
fn rotation_partial_checkpoint_encrypted_reads_through_wal() {
    p2mb_observe(
        "P2MB80",
        "rot_partial_ckpt_enc",
        json!([
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            ["migrated", ["previous"]],
            ["current"],
            true
        ]),
        |reads, db| {
            let [main_code, page_one_code, current, rotating, wrong, before, after, damaged, damaged_mismatch, migration, state, rows] =
                reads
            else {
                panic!("invalid encrypted checkpoint observations");
            };
            assert_ne!(
                main_code.as_i64().unwrap(),
                0,
                "main-file probe unexpectedly succeeded"
            );
            assert_eq!(page_one_code, &json!(0), "page-one probe failed");
            p2mb_assert_key_probe(current, "current", 0, None);
            p2mb_assert_key_probe(rotating, "previous", 26, Some(0));
            p2mb_assert_key_probe(wrong, "unreadable", 26, Some(26));
            assert_ne!(
                wrong[1].as_i64(),
                Some(0),
                "wrong-key fixture accepted as plaintext"
            );
            p2mb_assert_snapshot(db, &before[0], &after[0], "p2mb80-db");
            let wal_length = p2mb_assert_snapshot(db, &before[1], &after[1], "p2mb80-db-wal");
            assert!(
                wal_length > 0,
                "partial checkpoint fixture has an empty WAL"
            );
            assert_eq!(damaged[0], json!(["unreadable"]));
            assert_eq!(
                damaged[2].as_i64().unwrap() & 0xff,
                11,
                "partially checkpointed main file without its WAL: {damaged}"
            );
            assert_eq!(
                damaged_mismatch,
                &json!(false),
                "damaged schema classified as a key mismatch"
            );
            assert_eq!(rows, &json!(1900), "rows recovered after migration");
            json!([true, true, true, true, true, true, true, true, migration, state, true])
        },
    );
}

#[test]
fn rotation_partial_checkpoint_plaintext_stays_plaintext() {
    p2mb_observe(
        "P2MB81",
        "rot_partial_ckpt_plain",
        json!([
            true,
            ["plaintext"],
            0,
            ["unreadable"],
            true,
            ["unreadable"],
            1900,
            1900
        ]),
        |reads, db| {
            for index in 0..2 {
                let before_name = format!("p2mb81-before-{index}");
                let after_name = format!("p2mb81-after-{index}");
                assert_eq!(reads[3][index].as_str(), Some(before_name.as_str()));
                assert_eq!(reads[4][index].as_str(), Some(after_name.as_str()));
                let before = fs::read(db.join(&before_name)).unwrap();
                let after = fs::read(db.join(&after_name)).unwrap();
                assert!(before == after, "probe changed {before_name}");
            }
            json!([
                reads[0].as_i64().unwrap() != 0,
                reads[1],
                reads[2],
                reads[5],
                reads[6].as_u64().unwrap() > 0,
                reads[7],
                reads[8],
                reads[9]
            ])
        },
    );
}

#[test]
fn rotation_readonly_opens_plaintext_and_encrypted_non_forcing() {
    p2mb_observe(
        "P2MB82",
        "rot_readonly_non_forcing",
        json!([true, true, ["plaintext"], true]),
        |reads, _| {
            let [plaintext, forced_open, state, encrypted] = reads else {
                panic!("invalid non-forcing read-only open observations");
            };
            p2mb_assert_rotation_rows(plaintext);
            p2mb_assert_rotation_rows(encrypted);
            assert_eq!(
                forced_open,
                &json!(false),
                "forcing read-only open accepted plaintext"
            );
            json!([true, true, state, true])
        },
    );
}

#[test]
fn rotation_reencryption_reports_progress_before_export() {
    p2mb_observe(
        "P2MB83",
        "rot_progress_before_export",
        json!([["plaintext"], true, [0], ["plaintext"], true, ["current"]]),
        |reads, _| {
            let [initial, rows, calls, state_at_call, header, end] = reads else {
                panic!("invalid reencryption progress observations");
            };
            p2mb_assert_rotation_rows(rows);
            let header = header
                .as_str()
                .expect("header at the first progress callback");
            assert_eq!(
                header.len(),
                92 * 2,
                "header byte count at the first progress callback"
            );
            let reserved = header.as_bytes().get(72 * 2..92 * 2).unwrap();
            assert!(
                reserved.iter().all(|byte| *byte == b'0'),
                "header bytes 72 through 91 at the first progress callback: {header}"
            );
            json!([initial, true, calls, state_at_call, true, end])
        },
    );
}

#[test]
fn rotation_extension_opens_never_rewrite_plaintext() {
    p2mb_observe(
        "P2MB84",
        "rot_ext_no_rewrite_plain",
        json!([[true, true, ["plaintext"]], [true, true, ["plaintext"]]]),
        |reads, db| {
            assert_eq!(reads.len(), 2);
            json!(reads
                .iter()
                .enumerate()
                .map(|(index, observed)| {
                    let [rows, before, after, state] = observed.as_array().unwrap().as_slice()
                    else {
                        panic!("invalid extension open observations: {index}");
                    };
                    p2mb_assert_rotation_rows(rows);
                    p2mb_assert_snapshot(db, before, after, &format!("p2mb84-{index}-db"));
                    json!([true, true, state])
                })
                .collect::<Vec<_>>())
        },
    );
}
