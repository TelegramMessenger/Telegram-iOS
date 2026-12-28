use super::*;

fn p2a_case(id: &str, op: &str, reads: Value) {
    let mut rows = vec![];
    push(&mut rows, id, json!(["p2mediaa", op]), reads, json!([]));
    check(rows);
}

fn p2a_observed(id: &str, op: &str, reads: Value, verify: impl Fn(&mut Vec<Value>)) {
    let mut rows = vec![];
    push(&mut rows, id, json!(["p2mediaa", op]), reads, json!([]));
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, dir.path(), &rows);
        verify(replies[0]["reads"].as_array_mut().unwrap());
        compare(&want, &replies).unwrap_or_else(|err| panic!("{exe}: {err}"));
    }
}

fn payload(count: usize, mut state: u32) -> Vec<u8> {
    (0..count)
        .map(|_| {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (state >> 24) as u8
        })
        .collect()
}

fn hex(data: &[u8]) -> String {
    use std::fmt::Write;
    let mut encoded = String::with_capacity(data.len() * 2);
    for byte in data {
        write!(encoded, "{byte:02x}").unwrap();
    }
    encoded
}

fn require_incomplete(status: &mut Value) {
    assert!(
        matches!(status.as_str(), Some("failed" | "hung")),
        "{status}"
    );
    *status = json!("incomplete");
}

fn aearly_base64(data: &[u8]) -> String {
    const ALPHABET: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut encoded = String::new();
    for chunk in data.chunks(3) {
        let first = chunk[0];
        let second = chunk.get(1).copied().unwrap_or(0);
        let third = chunk.get(2).copied().unwrap_or(0);
        encoded.push(char::from(ALPHABET[usize::from(first >> 2)]));
        encoded.push(char::from(
            ALPHABET[usize::from((first & 3) << 4 | second >> 4)],
        ));
        encoded.push(if chunk.len() > 1 {
            char::from(ALPHABET[usize::from((second & 15) << 2 | third >> 6)])
        } else {
            '='
        });
        encoded.push(if chunk.len() > 2 {
            char::from(ALPHABET[usize::from(third & 63)])
        } else {
            '='
        });
    }
    encoded
}

fn aearly_expect_reads(reads: &mut Vec<Value>, raw: &Value, normalized: &Value) {
    let expected = raw.as_array().unwrap();
    assert_eq!(reads.len(), expected.len());
    for (index, (actual, expected)) in reads.iter().zip(expected).enumerate() {
        assert!(actual == expected, "unexpected raw media read at {index}");
    }
    *reads = normalized.as_array().unwrap().clone();
}

fn aearly_case(id: &str, op: &str, normalized: Value, raw: Value) {
    p2a_observed(id, op, normalized.clone(), |reads| {
        aearly_expect_reads(reads, &raw, &normalized);
    });
}

fn aearly_nonce(value: &Value) -> &str {
    let nonce = value.as_str().expect("observed file nonce");
    assert_eq!(nonce.len(), 32);
    assert!(nonce.bytes().all(|byte| byte.is_ascii_hexdigit()));
    nonce
}

#[test]
fn v2_moved_temp_file_completes_range_request() {
    aearly_case(
        "P2A01",
        "v2_moved_temp_file",
        json!(["completed", true]),
        json!(["completed", hex(&[0x22; 20])]),
    );
}

#[test]
fn v2_moved_file_completes_range_status_and_sets_local() {
    p2a_case(
        "P2A02",
        "v2_moved_range_status_local",
        json!([true, [[0, 20]], "local"]),
    );
}

#[test]
fn v2_moved_file_trailing_size_update_does_not_recreate_meta() {
    p2a_case(
        "P2A03",
        "v2_moved_trailing_size_no_meta",
        json!(["completed", true, false]),
    );
}

#[test]
fn v2_failed_move_reports_error_without_full_file() {
    p2a_case("P2A04", "v2_failed_move_error", json!(["failed", false]));
}

#[test]
fn stale_empty_partial_next_to_complete_keeps_complete_and_size() {
    p2a_case(
        "P2A05",
        "stale_empty_next_to_complete",
        json!([1, true, 100, false, false]),
    );
}

#[test]
fn stale_many_leftovers_300_paired_removed_across_batches() {
    p2a_case("P2A06", "stale_many_leftovers", json!([300, 0, 0]));
}

#[test]
fn stale_sweep_yields_data_queue_between_batches() {
    let normalized = json!([true, 2000, true, true, 0]);
    p2a_observed(
        "P2A07",
        "stale_sweep_yields_between_batches",
        normalized.clone(),
        |reads| {
            assert_eq!(reads.len(), 4);
            let remaining = reads[2]
                .as_i64()
                .expect("other queue work reported a count");
            assert!(
                (1..2000).contains(&remaining),
                "{remaining} partials remained"
            );
            aearly_expect_reads(reads, &json!(["success", 2000, remaining, 0]), &normalized);
        },
    );
}

#[test]
fn stale_recent_empty_partial_and_meta_kept() {
    p2a_case("P2A08", "stale_recent_empty_kept", json!([0, true, true]));
}

#[test]
fn stale_old_partial_with_data_and_meta_kept() {
    p2a_case("P2A09", "stale_old_with_data_kept", json!([0, true, true]));
}

#[test]
fn stale_active_download_kept_then_removed_after_cancel() {
    p2a_case(
        "P2A10",
        "stale_active_download_cancel",
        json!([true, 0, true, true, 1, false, false]),
    );
}

#[test]
fn stale_symlinks_target_and_directories_named_partial_kept() {
    p2a_case(
        "P2A11",
        "stale_symlinks_dirs_kept",
        json!([0, true, true, true]),
    );
}

#[test]
fn stale_removed_leftover_downloads_again_fresh_meta() {
    p2a_case("P2A12", "stale_removed_downloads_again", json!([1, true]));
}

#[test]
fn suspend_resume_does_not_revive_prior_queued_work() {
    p2a_case(
        "P2A13",
        "susp_resume_no_revive",
        json!([false, false, "authorized", "fresh"]),
    );
}

#[test]
fn suspend_unrelated_resources_continue_writing_and_copying() {
    p2a_case(
        "P2A14",
        "susp_unrelated_write_copy",
        json!(["ordinary", "ordinary-cache", false]),
    );
}

#[test]
fn suspend_async_representation_cannot_recreate_partial_after_lock() {
    p2a_case(
        "P2A15",
        "susp_async_repr_no_partial",
        json!(["success", false, false]),
    );
}

#[test]
fn suspend_drops_queued_representation_result_before_cancel() {
    p2a_case("P2A16", "susp_drops_queued_repr", json!([false, false]));
}

#[test]
fn suspend_custom_representation_cannot_write_old_generation() {
    p2a_case("P2A17", "susp_custom_repr_old_gen", json!([false, false]));
}

#[test]
fn suspend_queued_temporary_representation_discarded_before_rename() {
    p2a_case(
        "P2A18",
        "susp_queued_temp_repr_discarded",
        json!([false, false]),
    );
}

#[test]
fn suspend_one_resource_does_not_cancel_another_representation() {
    p2a_case(
        "P2A19",
        "susp_one_no_cancel_other_repr",
        json!([false, "ordinary"]),
    );
}

#[test]
fn suspend_new_fetch_blocked_while_suspended_restarts_after_resume() {
    p2a_case(
        "P2A20",
        "susp_new_fetch_restart",
        json!([true, 0, 1, "new"]),
    );
}

#[test]
fn suspend_waits_for_active_write_before_returning() {
    p2a_case(
        "P2A21",
        "susp_waits_active_write",
        json!([true, true, true, false, false, true, 0]),
    );
}

#[test]
fn suspend_unrelated_resource_does_not_wait_behind_slow_write() {
    p2a_case(
        "P2A22",
        "susp_unrelated_no_wait_slow",
        json!(["success", true]),
    );
}

#[test]
fn suspend_from_inside_own_write_does_not_deadlock() {
    p2a_case(
        "P2A23",
        "susp_inside_own_write_no_deadlock",
        json!(["success", null]),
    );
}

#[test]
fn suspend_completed_resource_path_does_not_link_suspended() {
    aearly_case(
        "P2A24",
        "susp_completed_path_no_link",
        json!([true, false, true, "ordinary"]),
        json!([null, false, "ordinary-file.mp4", "ordinary"]),
    );
}

#[test]
fn suspend_resource_data_does_not_link_suspended() {
    p2a_case(
        "P2A25",
        "susp_resource_data_no_link",
        json!([true, 0, false]),
    );
}

#[test]
fn suspend_purge_removes_tracked_files_without_scanning() {
    p2a_case(
        "P2A26",
        "susp_purge_tracked_no_scan",
        json!([8, 8, 0, 8, false]),
    );
}

#[test]
fn suspend_scanning_purge_removes_untracked_leftovers() {
    p2a_case("P2A27", "susp_purge_scan_untracked", json!([8, 8, 0, 8]));
}

#[test]
fn suspend_restore_decision_rematerializes_pending_purge() {
    p2a_case(
        "P2A28",
        "susp_restore_pending_purge",
        json!([true, false, "voice"]),
    );
}

#[test]
fn suspend_first_phase_removes_tracked_links_and_reprs_before_scan() {
    p2a_case("P2A29", "susp_first_phase_before_scan", json!([8, 0]));
}

#[test]
fn suspend_relaunch_finishes_purge_interrupted_by_quit() {
    p2a_case(
        "P2A30",
        "susp_relaunch_interrupted_purge",
        json!([8, true, 0]),
    );
}

#[test]
fn suspend_journal_keeps_pending_ids_of_another_instance() {
    p2a_observed(
        "P2A31",
        "susp_journal_keeps_other_instance",
        json!([["private-file"]]),
        |reads| {
            let text = reads[0].as_str().expect("pending journal contents");
            let pending: Vec<_> = ["private-file", "ordinary-file"]
                .into_iter()
                .filter(|name| text.contains(*name))
                .collect();
            reads[0] = json!(pending);
        },
    );
}

#[test]
fn suspend_damaged_journal_replaced_after_finishing_readable_ids() {
    p2a_case(
        "P2A32",
        "susp_damaged_journal_replaced",
        json!([false, false]),
    );
}

#[test]
fn suspend_purge_notifies_status_only_purged_off_data_queue() {
    p2a_case(
        "P2A33",
        "susp_purge_notifies_off_queue",
        json!([["private-file"], [false]]),
    );
}

#[test]
fn suspend_scan_matches_dotted_ids_exactly() {
    p2a_case(
        "P2A34",
        "susp_scan_dotted_ids",
        json!([false, false, "long", "long"]),
    );
}

#[test]
fn suspend_scan_removes_links_with_any_extension_of_dot_free_id() {
    p2a_case("P2A35", "susp_scan_any_ext_dot_free", json!([0]));
}

#[test]
fn suspend_scan_matches_ids_and_representations_with_colons() {
    p2a_case(
        "P2A36",
        "susp_scan_colons",
        json!([[false, false, true], [false, false, true], [false]]),
    );
}

#[test]
fn suspend_second_lock_cycle_journals_resource_again() {
    p2a_observed(
        "P2A37",
        "susp_second_lock_cycle_journal",
        json!([["private-file"], [], ["private-file"], false, false]),
        |reads| {
            for journal in &mut reads[..3] {
                let names = journal.as_array_mut().expect("pending journal names");
                assert!(names.iter().all(Value::is_string));
                names.retain(|name| name == "private-file");
            }
        },
    );
}

#[test]
fn suspend_launch_leaves_files_of_live_instance_alone() {
    p2a_case("P2A38", "susp_launch_leaves_live_alone", json!([8, 8]));
}

#[test]
fn suspend_purge_does_not_wait_for_writers_admitted_after_resume() {
    p2a_case(
        "P2A39",
        "susp_purge_no_wait_post_resume",
        json!([true, ["writer", "wait returned", "release", "released"]]),
    );
}

#[test]
fn suspend_journal_stays_out_of_media_root_listing() {
    p2a_case(
        "P2A40",
        "susp_journal_hidden_in_root",
        json!([
            [
                "cache",
                "cache-storage",
                "private-file",
                "private-file.jpg",
                "private-file_partial",
                "private-file_partial.meta",
                "short-cache",
                "storage"
            ],
            ["private-file"]
        ]),
    );
}

#[test]
fn suspend_relaunch_finishes_entries_with_reused_pid() {
    p2a_case("P2A41", "susp_relaunch_reused_pid", json!([16, 0]));
}

#[test]
fn suspend_relaunch_finishes_entries_of_dead_instance_same_pid() {
    p2a_case(
        "P2A42",
        "susp_relaunch_dead_instance_same_pid",
        json!([8, 0]),
    );
}

#[test]
fn suspend_lock_purge_keeps_crashed_session_entry_for_backstop() {
    p2a_case("P2A43", "susp_lock_purge_keeps_backstop", json!([2, 0]));
}

const AES_SBOX: [u8; 256] = [
    0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
    0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
    0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
    0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
    0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
    0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
    0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
    0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
    0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
    0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
    0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
    0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
    0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
    0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
    0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
    0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16,
];

fn aes_xtime(value: u8) -> u8 {
    (value << 1) ^ if value & 0x80 != 0 { 0x1b } else { 0 }
}

fn aes256_round_keys(key: [u8; 32]) -> [u8; 240] {
    let mut round_keys = [0; 240];
    round_keys[..32].copy_from_slice(&key);
    let mut round_constant = 1;
    for offset in (32..240).step_by(4) {
        let mut word: [u8; 4] = round_keys[offset - 4..offset].try_into().unwrap();
        if offset % 32 == 0 {
            word.rotate_left(1);
            word = word.map(|byte| AES_SBOX[byte as usize]);
            word[0] ^= round_constant;
            round_constant = aes_xtime(round_constant);
        } else if offset % 32 == 16 {
            word = word.map(|byte| AES_SBOX[byte as usize]);
        }
        for (index, byte) in word.into_iter().enumerate() {
            round_keys[offset + index] = round_keys[offset + index - 32] ^ byte;
        }
    }
    round_keys
}

fn aes256_encrypt_block(round_keys: &[u8; 240], mut state: [u8; 16]) -> [u8; 16] {
    for (round, round_key) in round_keys.chunks_exact(16).enumerate() {
        if round > 0 {
            let previous = state;
            for (index, byte) in state.iter_mut().enumerate() {
                let row = index % 4;
                let column = index / 4;
                let source = ((column + row) % 4) * 4 + row;
                *byte = AES_SBOX[previous[source] as usize];
            }
            if round < 14 {
                for column in state.chunks_exact_mut(4) {
                    let (a, b, c, d) = (column[0], column[1], column[2], column[3]);
                    let sum = a ^ b ^ c ^ d;
                    column[0] ^= sum ^ aes_xtime(a ^ b);
                    column[1] ^= sum ^ aes_xtime(b ^ c);
                    column[2] ^= sum ^ aes_xtime(c ^ d);
                    column[3] ^= sum ^ aes_xtime(d ^ a);
                }
            }
        }
        for (byte, key_byte) in state.iter_mut().zip(round_key) {
            *byte ^= *key_byte;
        }
    }
    state
}

fn keystream_ciphertext(round_keys: &[u8; 240], iv: [u8; 16], plaintext: &[u8]) -> Vec<u8> {
    let low = u64::from_be_bytes(iv[8..].try_into().unwrap());
    let mut ciphertext = Vec::with_capacity(plaintext.len());
    for (index, block) in plaintext.chunks(16).enumerate() {
        let mut counter = iv;
        counter[8..].copy_from_slice(&low.wrapping_add(index as u64).to_be_bytes());
        let stream = aes256_encrypt_block(round_keys, counter);
        ciphertext.extend(block.iter().zip(stream).map(|(&byte, mask)| byte ^ mask));
    }
    ciphertext
}

#[test]
fn enc_keystream_matches_reference_unaligned_and_counter_carry() {
    let plaintext = payload(5000, 7);
    let round_keys = aes256_round_keys(std::array::from_fn(|index| index as u8));
    let mut low_wrap_iv = [0xff; 16];
    low_wrap_iv[..8].fill(0x11);
    let ivs = [
        std::array::from_fn(|index| index as u8 * 13),
        low_wrap_iv,
        [0xff; 16],
    ];
    let decrypted = hex(&plaintext[1234..4321]);
    p2a_observed("P2A44", "enc_keystream_ref", json!([3]), |reads| {
        let offsets = [
            (0, 5000),
            (1, 17),
            (15, 1),
            (16, 16),
            (31, 100),
            (4095, 905),
            (63, 1),
        ];
        let sizes = [3, 13, 16, 1, 700, 4267];
        assert_eq!(reads.len(), ivs.len());
        for (iv_index, (reply, iv)) in reads.iter().zip(ivs).enumerate() {
            let ciphertext = keystream_ciphertext(&round_keys, iv, &plaintext);
            let reply = reply.as_array().unwrap();
            assert_eq!(reply.len(), 4);
            let samples = reply[0].as_array().unwrap();
            assert_eq!(samples.len(), offsets.len());
            for (sample, (offset, count)) in samples.iter().zip(offsets) {
                assert_eq!(
                    sample,
                    &json!([true, hex(&ciphertext[offset..offset + count])]),
                    "IV {iv_index}, offset {offset}, length {count}"
                );
            }
            assert_eq!(
                reply[1],
                json!([true, hex(&ciphertext)]),
                "IV {iv_index}, whole"
            );
            let pieces = reply[2].as_array().unwrap();
            assert_eq!(pieces.len(), sizes.len());
            let mut position = 0;
            for (piece, count) in pieces.iter().zip(sizes) {
                assert_eq!(
                    piece,
                    &json!([true, hex(&ciphertext[position..position + count])]),
                    "IV {iv_index}, piece at {position}, length {count}"
                );
                position += count;
            }
            assert_eq!(position, ciphertext.len());
            assert_eq!(reply[3], json!([true, decrypted]), "IV {iv_index}, decrypt");
        }
        *reads = vec![json!(reads.len())];
    });
}

#[test]
fn enc_header_layout_and_key_checks() {
    let normalized = json!([
        64,
        true,
        1,
        0,
        [0, 0],
        [4, 3, 2, 1],
        true,
        true,
        true,
        true,
        5
    ]);
    p2a_observed("P2A45", "enc_header_layout", normalized.clone(), |reads| {
        assert_eq!(reads.len(), 11);
        let nonces = reads[7].as_array().expect("header nonces");
        assert_eq!(nonces.len(), 2);
        assert_ne!(aearly_nonce(&nonces[0]), aearly_nonce(&nonces[1]));
        let raw = json!([
            64,
            hex(b"TGMBENC1"),
            1,
            0,
            [0, 0],
            [4, 3, 2, 1],
            true,
            nonces,
            false,
            false,
            [false, false, false, false, false]
        ]);
        aearly_expect_reads(reads, &raw, &normalized);
    });
}

#[test]
fn enc_plaintext_files_read_identically_every_path() {
    let scenarios: Vec<_> = [
        ("plain-small", 40),
        ("plain-large", 300_001),
        ("plain-empty", 0),
    ]
    .into_iter()
    .map(|(name, count): (&str, usize)| {
        let data = payload(count, count as u32);
        let whole = aearly_base64(&data);
        let ranges: Vec<_> = [
            0..count,
            0..count.min(10),
            count.min(5)..count.min(70),
            count.saturating_sub(3)..count,
        ]
        .into_iter()
        .map(|range| {
            let read = json!([aearly_base64(&data[range]), true]);
            json!([read, read])
        })
        .collect();
        let internal = (count > 100).then(|| aearly_base64(&data[10..100]));
        json!([
            whole,
            [name, count, whole],
            ranges,
            internal,
            [false, whole]
        ])
    })
    .collect();
    aearly_case(
        "P2A46",
        "enc_plain_every_path",
        json!([3, true, true, true, true, true]),
        json!(scenarios),
    );
}

#[test]
fn enc_writes_with_flag_off_byte_identical_with_key() {
    let data = payload(70_000, 1);
    let whole = hex(&data);
    p2a_case(
        "P2A47",
        "enc_writes_flag_off",
        json!([whole, true, whole, whole, false, whole, hex(&data[..200])]),
    );
}

#[test]
fn enc_no_key_never_writes_encrypted() {
    let data = payload(4096, 1);
    p2a_case(
        "P2A48",
        "enc_no_key_plain",
        json!([hex(&data), hex(&data[..100])]),
    );
}

#[test]
fn enc_complete_file_round_trips_every_read_path() {
    let data = payload(200_003, 1);
    let whole = aearly_base64(&data);
    let ranges: Vec<_> = [
        0..1,
        0..64,
        1..65,
        63..129,
        100_000..200_003,
        199_990..200_003,
    ]
    .into_iter()
    .map(|range| {
        let bytes = aearly_base64(&data[range]);
        json!([bytes, bytes])
    })
    .collect();
    let normalized = json!([true, 200067, true, 200003, true, true, true, true, true, false]);
    p2a_observed(
        "P2A49",
        "enc_complete_round_trip",
        normalized.clone(),
        |reads| {
            assert_eq!(reads.len(), 10);
            let ciphertext = reads[2].as_str().expect("ciphertext sample");
            let plaintext = aearly_base64(&data[..1000]);
            assert_eq!(ciphertext.len(), plaintext.len());
            assert_ne!(ciphertext, plaintext.as_str());
            let raw = json!([
                hex(b"TGMBENC1"),
                200067,
                ciphertext,
                200003,
                whole,
                aearly_base64(&data[13..63]),
                ranges,
                null,
                whole,
                false
            ]);
            aearly_expect_reads(reads, &raw, &normalized);
        },
    );
}

#[test]
fn enc_oversized_range_read_finishes_when_partial_arrives() {
    let mode = json!(["success", "success", [0, true], aearly_base64(&[0x7f])]);
    aearly_case(
        "P2A50",
        "enc_oversized_range_partial",
        json!([[true, true, true, true], [true, true, true, true]]),
        json!([mode, mode]),
    );
}

#[test]
fn enc_unverifiable_and_keyless_files_unavailable_never_deleted() {
    let normalized = json!([true, 3, true]);
    p2a_observed(
        "P2A51",
        "enc_unverifiable_never_deleted",
        normalized.clone(),
        |reads| {
            assert_eq!(reads.len(), 3);
            let written = reads[1].as_str().expect("writer file bytes");
            let unavailable = json!(["unavailable", null, null, ["", false], written]);
            let raw = json!([
                hex(b"TGMBENC1"),
                written,
                [unavailable, unavailable, unavailable]
            ]);
            aearly_expect_reads(reads, &raw, &normalized);
        },
    );
}

#[test]
fn enc_unconfigured_magic_content_is_plain_everywhere() {
    let mut data = b"TGMBENC1\x01".to_vec();
    data.extend(payload(5000, 1));
    let whole = hex(&data);
    let complete_ranges: Vec<_> = [0..8, 0..64, 60..70, 0..data.len()]
        .into_iter()
        .map(|range| {
            let sample = hex(&data[range]);
            json!([sample, sample])
        })
        .collect();
    let partial_range = hex(&data[..150]);
    p2a_case(
        "P2A52",
        "enc_unconfigured_magic_plain",
        json!([
            false,
            whole,
            data.len(),
            whole,
            complete_ranges,
            hex(&data[..64]),
            hex(&data[..200]),
            partial_range,
            150,
            [partial_range, partial_range],
            whole,
            data.len(),
            whole
        ]),
    );
}

#[test]
fn enc_partial_rewrites_never_reuse_keystream() {
    let data = payload(4000, 1);
    let mut replaced = data[..1500].to_vec();
    replaced[..100].fill(0xab);
    let normalized = json!([true, true, true, true, true, false, true, 74, true, true, true]);
    p2a_observed(
        "P2A53",
        "enc_partial_rewrite_no_reuse",
        normalized.clone(),
        |reads| {
            assert_eq!(reads.len(), 7);
            let statuses = reads[0].as_array_mut().expect("fetch outcomes");
            assert_eq!(statuses.len(), 6);
            for status in &mut statuses[..5] {
                require_incomplete(status);
            }
            let nonces: Vec<_> = reads[1]
                .as_array()
                .unwrap()
                .iter()
                .map(aearly_nonce)
                .collect();
            assert_eq!(nonces.len(), 5);
            assert_eq!(nonces[0], nonces[1]);
            assert_ne!(nonces[2], nonces[0]);
            assert_ne!(nonces[3], nonces[2]);
            assert_ne!(nonces[4], nonces[2]);
            let ciphertext = reads[2][0].as_str().expect("initial partial ciphertext");
            assert_eq!(ciphertext.len(), aearly_base64(&data[..1000]).len());
            let raw = json!([
                [
                    "incomplete",
                    "incomplete",
                    "incomplete",
                    "incomplete",
                    "incomplete",
                    "completed"
                ],
                nonces,
                [ciphertext, ciphertext],
                aearly_base64(&replaced),
                false,
                74,
                aearly_base64(&data)
            ]);
            aearly_expect_reads(reads, &raw, &normalized);
        },
    );
}

#[test]
fn enc_partial_kept_and_locked_without_key() {
    p2a_observed(
        "P2A54",
        "enc_partial_kept_locked_nokey",
        json!(["incomplete", "incomplete", false]),
        |reads| {
            assert_eq!(reads.len(), 5);
            require_incomplete(&mut reads[0]);
            require_incomplete(&mut reads[1]);
            let before = reads[2].as_str().expect("partial file before reopening");
            assert_eq!(reads[3], before);
            reads.drain(2..4);
        },
    );
}

#[test]
fn enc_partial_out_of_order_writes_complete_across_header_boundary() {
    let data = payload(100_000, 1);
    aearly_case(
        "P2A55",
        "enc_partial_out_of_order",
        json!([
            true,
            true,
            false,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            100000,
            true,
            10,
            [[0, 100000]]
        ]),
        json!([
            "completed",
            hex(b"TGMBENC1"),
            false,
            [true, aearly_base64(&data[60_000..60_100])],
            aearly_base64(&data[69_990..70_010]),
            null,
            true,
            "completed",
            true,
            true,
            100000,
            aearly_base64(&data),
            10,
            [[0, 100000]]
        ]),
    );
}

#[test]
fn enc_legacy_partial_plain_and_unverifiable_partial_locked() {
    let data = payload(1000, 1);
    p2a_observed(
        "P2A56",
        "enc_legacy_plain_unverifiable_locked",
        json!([
            "incomplete",
            hex(&data[..400]),
            "completed",
            hex(&data),
            "incomplete",
            hex(b"TGMBENC1"),
            "incomplete",
            true,
            false
        ]),
        |reads| {
            assert_eq!(reads.len(), 10);
            for index in [0, 4, 6] {
                require_incomplete(&mut reads[index]);
            }
            let before = reads[5]
                .as_str()
                .expect("encrypted partial before reopening");
            assert_eq!(reads[7], before);
            reads[5] = json!(before.get(..16));
            reads.remove(7);
        },
    );
}

#[test]
fn enc_discarded_map_restarts_partial_fresh_keystream() {
    let data = aearly_base64(&payload(2000, 1));
    let damage_result = json!([false, 0, true, true, true]);
    let normalized = json!([damage_result, damage_result, damage_result]);
    p2a_observed(
        "P2A57",
        "enc_discarded_map_fresh_iv",
        normalized.clone(),
        |reads| {
            assert_eq!(reads.len(), 3);
            let mut raw = Vec::new();
            for mode in reads.iter_mut() {
                let row = mode.as_array_mut().expect("damage mode row");
                assert_eq!(row.len(), 7);
                assert!(row[0].is_null() || row[0] == false);
                require_incomplete(&mut row[3]);
                let first = aearly_nonce(&row[4]);
                let second = aearly_nonce(&row[5]);
                assert_ne!(first, second);
                raw.push(json!([
                    row[0],
                    0,
                    "completed",
                    "incomplete",
                    first,
                    second,
                    data
                ]));
            }
            aearly_expect_reads(reads, &json!(raw), &normalized);
        },
    );
}

#[test]
fn enc_clearing_key_provider_never_serves_ciphertext() {
    aearly_case(
        "P2A58",
        "enc_clear_provider_no_cipher",
        json!([true, true, true, true, 10000, true, true, true, true]),
        json!([
            hex(b"TGMBENC1"),
            true,
            null,
            null,
            10000,
            ["", false],
            ["", false],
            aearly_base64(&payload(10_000, 1)),
            true
        ]),
    );
}

#[test]
fn enc_scratch_leftovers_swept_and_never_indexed() {
    let normalized = json!([true, true, 0, 5]);
    p2a_observed(
        "P2A59",
        "enc_scratch_swept_not_indexed",
        normalized.clone(),
        |reads| {
            assert_eq!(reads.len(), 2);
            let usage = reads[0].as_array().expect("usage records");
            let mut ordinary_indexed = false;
            for record in usage {
                let row = record.as_array().expect("usage record");
                assert_eq!(row.len(), 3);
                let name = row[0].as_str().expect("usage path");
                assert!(row[1].is_null() || row[1].is_string());
                assert!(row[2].is_i64());
                if [".mbtmp", ".mbcopy", ".mbrotate"]
                    .iter()
                    .any(|suffix| name.ends_with(*suffix))
                {
                    assert!(row[1].is_null(), "indexed scratch path {name}");
                }
                ordinary_indexed |= name == "g" && row[1] == "g";
            }
            assert!(ordinary_indexed, "ordinary file missing from usage records");
            let raw = json!([
                usage,
                [false, false, false, false, false, true, true, true, true, true]
            ]);
            aearly_expect_reads(reads, &raw, &normalized);
        },
    );
}

#[test]
fn enc_scratch_sweep_runs_only_after_configured() {
    let configured = json!([true, true, true, [".", "cache", "short-cache"], false, true]);
    aearly_case(
        "P2A60",
        "enc_scratch_only_after_configured",
        json!([
            false,
            false,
            0,
            true,
            [true, true, true, true, false, true],
            [true, true, true, true, false, true],
            true
        ]),
        json!([false, false, [], true, configured, configured, true]),
    );
}

#[test]
fn enc_relaunch_without_provider_keeps_files_unavailable() {
    let normalized = json!([true, true, true, true, true, 20000, true, true, true, false, 20064]);
    p2a_observed(
        "P2A61",
        "enc_relaunch_no_provider",
        normalized.clone(),
        |reads| {
            assert_eq!(reads.len(), 12);
            let before = reads[8].as_str().expect("partial file before relaunch");
            let magic = hex(b"TGMBENC1");
            let raw = json!([
                magic,
                magic,
                true,
                null,
                null,
                20000,
                ["", false],
                ["", false],
                before,
                before,
                false,
                20064
            ]);
            aearly_expect_reads(reads, &raw, &normalized);
        },
    );
}

#[test]
fn enc_cleanup_scan_preserves_marker_and_purge_journal() {
    p2a_observed(
        "P2A62",
        "enc_cleanup_keeps_marker_journal",
        json!([true, true, false]),
        |reads| {
            let mapped = reads.remove(0);
            let names: Vec<_> = mapped
                .as_array()
                .unwrap()
                .iter()
                .map(|path| path.as_str().unwrap())
                .collect();
            assert!(
                !names.iter().any(|path| {
                    path.contains(".encryption-configured") || path.contains(".purge-journal")
                }),
                "{names:?}"
            );
            assert!(
                names.iter().any(|path| path.ends_with("/fresh")),
                "{names:?}"
            );
        },
    );
}

#[test]
fn enc_ingest_of_moved_and_copied_files() {
    let data = payload(3 * 1024 * 1024 + 5, 1);
    let normalized = json!([true, false, true, data.len(), true, false, true, true, true]);
    let local_file = "p2a-ingest-local.bin";
    let temp_file = "p2a-ingest-temp.bin";
    let magic = hex(b"TGMBENC1");
    let raw = json!([
        "completed",
        false,
        magic,
        data.len(),
        local_file,
        false,
        "completed",
        magic,
        temp_file
    ]);
    let mut rows = vec![];
    push(
        &mut rows,
        "P2A63",
        json!(["p2mediaa", "enc_ingest_moved_copied"]),
        normalized.clone(),
        json!([]),
    );
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let root = tempfile::tempdir().unwrap();
        let db = root.path().join("db");
        fs::create_dir(&db).unwrap();
        let mut replies = run_batch(&exe, root.path(), &rows);
        let reads = replies[0]["reads"].as_array_mut().unwrap();
        aearly_expect_reads(reads, &raw, &normalized);
        for name in [local_file, temp_file] {
            let observed = fs::read(db.join(name)).expect("ingest read sidecar");
            assert!(observed == data, "unexpected bytes in {name}");
        }
        compare(&want, &replies).unwrap_or_else(|err| panic!("{exe}: {err}"));
    }
}

#[test]
fn enc_representations_copy_move_and_purge() {
    let data = aearly_base64(&payload(50_000, 1));
    let magic = hex(b"TGMBENC1");
    let custom = json!([50_000, magic, data, 50_000]);
    aearly_case(
        "P2A64",
        "enc_repr_copy_move_purge",
        json!([
            true,
            true,
            [50000, true, true, 50000],
            [50000, true, true, 50000],
            false,
            50000,
            true,
            50000,
            true,
            false
        ]),
        json!([magic, data, custom, custom, false, 50_000, data, 50_000, data, false]),
    );
}

const AMIG_HEADER: &str = "54474d42454e4331";

fn amig_observed(id: &str, op: &str, frozen: Value, verify: impl Fn(&[Value])) {
    p2a_observed(id, op, frozen.clone(), |reads| {
        verify(reads);
        reads.clone_from(frozen.as_array().unwrap());
    });
}

fn amig_case(id: &str, op: &str, frozen: Value, raw: Value) {
    amig_observed(id, op, frozen, |reads| {
        assert_eq!(reads, raw.as_array().unwrap().as_slice());
    });
}

fn amig_linked_inodes(inodes: &Value) {
    let pair = inodes.as_array().unwrap();
    assert_eq!(pair.len(), 2);
    assert!(pair[0].as_u64().is_some(), "missing primary inode");
    assert_eq!(pair[0], pair[1], "alias inode");
}

#[test]
fn mig_encrypts_plain_files_and_keeps_every_link() {
    let first = payload(120_000, 1);
    let second = payload(70, 2);
    let representation = payload(4000, 3);
    amig_observed(
        "P2A65",
        "mig_encrypts_plain_keeps_links",
        json!([true, false, false, 3, 0, true, true, true, true, true, true, 0, 0, 3]),
        |reads| {
            assert_eq!(reads.len(), 8);
            let paths = reads[0].as_array().unwrap();
            assert_eq!(paths.len(), 2);
            assert!(paths[1].as_str().unwrap().ends_with("/media/first.jpg"));
            assert_eq!(paths[0], paths[1]);
            assert_eq!(
                reads[1],
                json!([hex(&first[..8]), hex(&representation[..8])])
            );
            assert_eq!(reads[2], json!([3, 0]));
            assert_eq!(reads[3], json!(vec![AMIG_HEADER; 4]));
            amig_linked_inodes(&reads[4]);
            assert_eq!(
                reads[5],
                json!([hex(&first), hex(&first), hex(&second), hex(&representation)])
            );
            if let Some(entries) = reads[6].as_array() {
                for entry in entries {
                    let name = entry.as_str().unwrap();
                    assert!(
                        !name.ends_with(".mbcopy") && !name.ends_with(".mbtmp"),
                        "{name}"
                    );
                }
            } else {
                assert!(reads[6].is_null());
            }
            assert_eq!(reads[7], json!([0, 3]));
        },
    );
}

#[test]
fn mig_resources_in_use_deferred_until_released() {
    let bytes = hex(&[1; 100]);
    amig_case(
        "P2A66",
        "mig_in_use_deferred",
        json!([1, false, 1, true, true]),
        json!([1, [hex(&[1; 8]), bytes], 1, [AMIG_HEADER, bytes]]),
    );
}

#[test]
fn mig_stale_plaintext_partials_removed_fresh_kept() {
    p2a_case(
        "P2A67",
        "mig_stale_removed_fresh_kept",
        json!([1, false, false, true, true, true, true]),
    );
}

#[test]
fn mig_replaced_key_files_removed_plain_migrate_and_refetch() {
    let refetched = hex(&payload(5000, 15));
    amig_case(
        "P2A68",
        "mig_replaced_key_removed",
        json!([true, true, true, 2, 1, false, false, false, true, true, false, true, true, true]),
        json!([
            [AMIG_HEADER, AMIG_HEADER],
            null,
            [2, 1],
            [false, false, false],
            [hex(&payload(700, 6)), AMIG_HEADER],
            false,
            [AMIG_HEADER, refetched],
            ["success", refetched]
        ]),
    );
}

#[test]
fn mig_link_made_after_scan_defers_commit() {
    let bytes = payload(4000, 8);
    let full = hex(&bytes);
    let prefix = hex(&bytes[..8]);
    amig_observed(
        "P2A69",
        "mig_late_link_defers",
        json!([1, 0, false, true, 1, true, true, true, true]),
        |reads| {
            assert_eq!(reads.len(), 4);
            assert_eq!(reads[0], json!([1, 0]));
            assert_eq!(reads[2], 1);
            for (stage, header) in [(&reads[1], prefix.as_str()), (&reads[3], AMIG_HEADER)] {
                assert_eq!(stage.as_array().unwrap().len(), 3);
                assert_eq!(stage[0], json!([header, header]));
                amig_linked_inodes(&stage[1]);
                assert_eq!(stage[2], json!([full, full]));
            }
        },
    );
}

#[test]
fn mig_fresh_plaintext_partials_encrypted_in_place_sparse() {
    let head = payload(1000, 21);
    let prefix = hex(&head[..8]);
    let head = hex(&head);
    amig_observed(
        "P2A70",
        "mig_fresh_partial_sparse",
        json!([1, false, 1, 0, true, true, true, true, true, true, false, true, true, true]),
        |reads| {
            assert_eq!(reads.len(), 10);
            assert_eq!(reads[0], 1);
            assert_eq!(reads[1], json!([prefix, prefix]));
            assert_eq!(reads[2], json!([1, 0]));
            assert_eq!(reads[3], AMIG_HEADER);
            let metadata = reads[4].as_array().unwrap();
            assert_eq!(metadata.len(), 2);
            assert!(metadata[0].is_string());
            assert_eq!(metadata[0], metadata[1], "partial metadata changed");
            assert_eq!(reads[5], json!([head, hex(&payload(1000, 22))]));
            assert_eq!(reads[6].as_array().unwrap().len(), 2);
            assert_eq!(reads[6][0].as_u64(), Some(64 + 48 * 1024 * 1024 + 1000));
            assert!(reads[6][1].as_u64().unwrap() < 8 * 1024 * 1024 / 512);
            assert_eq!(reads[7], false);
            assert_eq!(reads[8], AMIG_HEADER);
            assert_eq!(reads[9], json!([hex(&payload(1000, 23)), head]));
        },
    );
}

#[test]
fn mig_without_key_or_writes_off_nothing_touched() {
    let whole = hex(&payload(500, 9));
    let empty = json!([0, 0, 0, 0, 0, 0, 0, null]);
    p2a_observed(
        "P2A71",
        "mig_no_key_or_writes_off",
        json!([[empty, empty], whole, whole]),
        |reads| {
            let inodes = reads.remove(1);
            let inodes = inodes
                .as_array()
                .expect("inodes before and after migrations");
            assert_eq!(inodes.len(), 3);
            let original = inodes[0].as_u64().expect("original file inode");
            assert_eq!(inodes[1..], [json!(original), json!(original)]);
        },
    );
}

#[test]
fn mig_internal_files_and_directories_never_candidates() {
    p2a_case(
        "P2A72",
        "mig_internal_never_candidates",
        json!([
            [
                "resource",
                "resource.jpg",
                "resource.link",
                "resource_partial"
            ],
            ["resource", "resource.link"],
            "resource",
            ["resource", "resource.link"],
            ["abc"]
        ]),
    );
}

fn amig_sorted_groups(groups: &Value) -> Vec<&Value> {
    let mut groups: Vec<_> = groups.as_array().unwrap().iter().collect();
    groups.sort_by_cached_key(|group| group[0][0].as_str().unwrap().to_owned());
    groups
}

#[test]
fn mig_streaming_scan_matches_full_listing() {
    amig_observed(
        "P2A73",
        "mig_streaming_scan_matches_full",
        json!([
            607,
            4,
            ["b", "b.mov", "b.mp4"],
            ["c"],
            ["p_partial"],
            "stopped",
            10,
            "finished",
            0,
            607,
            true,
            true
        ]),
        |reads| {
            assert_eq!(reads.len(), 7);
            let legacy = amig_sorted_groups(&reads[0]);
            assert_eq!(legacy.len(), 607);
            let listings = reads[1].as_array().unwrap();
            assert_eq!(listings.len(), 4);
            for listing in listings {
                assert_eq!(amig_sorted_groups(listing), legacy);
            }
            let groups = amig_sorted_groups(&reads[2]);
            assert_eq!(groups, legacy);
            for (name, names) in [
                ("b", json!(["b", "b.mov", "b.mp4"])),
                ("c", json!(["c"])),
                ("p_partial", json!(["p_partial"])),
            ] {
                let group = groups.iter().find(|group| group[0][0] == name).unwrap();
                assert_eq!(group[0], names);
            }
            let stopped = reads[3].as_array().unwrap();
            assert_eq!(stopped.len(), 2);
            assert_eq!(stopped[0], "stopped");
            let delivered: Vec<_> = stopped[1]
                .as_array()
                .unwrap()
                .iter()
                .flat_map(|batch| batch.as_array().unwrap())
                .collect();
            assert_eq!(delivered.len(), 10);
            for group in delivered {
                assert!(legacy.contains(&group), "unknown scanned group: {group}");
            }
            assert_eq!(reads[4], json!(["finished", [], 607]));
            assert_eq!(amig_sorted_groups(&reads[5]), legacy);
            assert_eq!(reads[6], json!([]));
        },
    );
}

#[test]
fn mig_completed_skips_unchanged_finds_later_plaintext() {
    let late = payload(800, 32);
    let overwritten = payload(500, 33);
    amig_case(
        "P2A74",
        "mig_completed_skips_unchanged",
        json!([
            false,
            [1, 5, 0, 0],
            true,
            [0, 1, 5],
            true,
            false,
            false,
            [2, 5],
            true,
            true,
            true
        ]),
        json!([
            false,
            [1, 5, 0, 0],
            true,
            [0, 1, 5],
            [0, 0, 0, 0, 0, 0, 6, 0],
            [hex(&late[..8]), hex(&overwritten[..8])],
            [2, 5],
            [hex(&late), hex(&overwritten), hex(&payload(3000, 31))]
        ]),
    );
}

#[test]
fn mig_watermark_bound_to_key_and_clock() {
    amig_observed(
        "P2A75",
        "mig_watermark_key_clock",
        json!([
            56, 1700000000, -5, true, 8, true, true, true, true, 0, true, true, 0, 1, true, true,
            false
        ]),
        |reads| {
            let now = reads[8][0].as_i64().unwrap();
            let watermark = now.checked_add(1000).unwrap();
            let later = now.checked_add(2000).unwrap();
            let rewritten = reads[14]
                .as_i64()
                .expect("rewritten watermark did not decode");
            let corruptions: Vec<_> = [0, 8, 9, 12, 16, 23, 24, 55]
                .into_iter()
                .map(|index| json!([index, null]))
                .collect();
            let expected = json!([
                56,
                [1700000000, 1700000000],
                [-5, -5],
                null,
                corruptions,
                [55, null],
                true,
                true,
                [now, watermark, null],
                0,
                true,
                [later, watermark, null],
                0,
                1,
                rewritten,
                null,
                false
            ]);
            assert_eq!(reads, expected.as_array().unwrap().as_slice());
        },
    );
}

#[test]
fn mig_interrupted_keeps_earlier_watermark() {
    amig_observed(
        "P2A76",
        "mig_interrupted_keeps_watermark",
        json!([1, true, 1, true, true, 2, 1, 1, true, true]),
        |reads| {
            assert_eq!(reads.len(), 6);
            assert_eq!(reads[..3], [json!(1), Value::Null, json!(1)]);
            let markers = reads[3].as_array().unwrap();
            assert_eq!(markers.len(), 4);
            assert!(markers[0].is_string());
            assert_eq!(markers[1], markers[0], "watermark during commit");
            assert_eq!(markers[2], markers[0], "watermark after interruption");
            assert_ne!(markers[3], markers[0], "watermark after resuming");
            assert_eq!(reads[4], json!([2, 1, 1]));
            assert_eq!(reads[5], json!(vec![AMIG_HEADER; 3]));
        },
    );
}

#[test]
fn mig_deferred_file_holds_watermark_back() {
    amig_case(
        "P2A77",
        "mig_deferred_holds_watermark",
        json!([2, false, 2, 0, true, true]),
        json!([2, hex(&[5; 8]), 2, 0, hex(&[5; 300]), hex(&[6; 1000])]),
    );
}

#[test]
fn mig_failed_directory_read_leaves_no_watermark() {
    amig_observed(
        "P2A78",
        "mig_failed_dir_read_no_watermark",
        json!([
            [true, false, false, 0, true, true, true],
            [true, false, false, 0, true, true, true],
            [true, false, false, 0, true, true, true],
            0,
            true
        ]),
        |reads| {
            assert_eq!(reads.len(), 5);
            let header = hex(&[0x42; 8]);
            let bytes = hex(&[0x42; 500]);
            for (stage, read) in reads[..3].iter().enumerate() {
                let mut row = read.as_array().unwrap().clone();
                assert!(
                    row[4].as_i64().is_some(),
                    "missing restored lag at stage {stage}"
                );
                row[4] = Value::Null;
                assert_eq!(
                    row.as_slice(),
                    json!([null, false, header, 0, null, AMIG_HEADER, bytes])
                        .as_array()
                        .unwrap()
                        .as_slice(),
                    "stage {stage}"
                );
            }
            assert_eq!(reads[3], 0);
            assert_eq!(reads[4], true);
        },
    );
}

#[test]
fn mig_file_renamed_in_after_scan_found_either_ctime_mode() {
    amig_case(
        "P2A79",
        "mig_renamed_in_after_scan",
        json!([
            true, true, false, true, false, true, 0, 1, 1, true, true, 0, 2, true, false, 1, 0,
            true, true
        ]),
        json!([
            true,
            [],
            false,
            true,
            [],
            true,
            0,
            1,
            1,
            hex(&payload(600, 61)),
            true,
            0,
            2,
            null,
            false,
            1,
            0,
            null,
            hex(&payload(600, 62))
        ]),
    );
}

#[test]
fn mig_plaintext_written_behind_scan_cursor_found_next_time() {
    let late = payload(700, 71);
    amig_case(
        "P2A80",
        "mig_written_behind_cursor",
        json!([1, 0, false, 1, true]),
        json!([1, 0, hex(&late[..8]), 1, hex(&late)]),
    );
}

#[test]
fn mig_default_slack_keeps_last_two_seconds() {
    amig_case(
        "P2A81",
        "mig_default_slack_two_seconds",
        json!([2, 1, 2, 1, 1, true]),
        json!([2, 1, 2, 1, 1, hex(&payload(400, 81))]),
    );
}

#[test]
fn mig_clock_step_during_scan_leaves_no_watermark() {
    amig_observed(
        "P2A82",
        "mig_clock_step_no_watermark",
        json!([
            [2, 1, false, false],
            [2, 1, false, false],
            [2, 1, true, true]
        ]),
        |reads| {
            assert_eq!(reads.len(), 3);
            for (row, step) in reads
                .iter()
                .zip([5_000_000_000i64, -5_000_000_000, 500_000_000])
            {
                assert_eq!(row.as_array().unwrap().len(), 5);
                assert_eq!(row[0], step);
                let samples = row[1].as_array().unwrap();
                assert_eq!(samples.len(), 2);
                let start = samples[0][0].as_i64().unwrap();
                assert_eq!(samples[0], json!([start, 0]));
                assert_eq!(
                    samples[1],
                    json!([start.checked_add(step).unwrap(), 500_000_000])
                );
                assert_eq!(row[2], 1);
                let within_drift = (step - 500_000_000).abs() <= 1_000_000_000;
                assert_eq!(row[4], within_drift);
                if within_drift {
                    assert!(row[3].as_i64().is_some());
                } else {
                    assert!(row[3].is_null());
                }
            }
        },
    );
}

#[test]
fn mig_directory_on_another_volume_leaves_no_watermark() {
    amig_observed(
        "P2A83",
        "mig_other_volume_no_watermark",
        json!([true, false, 2, true, 0, 1, 1, true, false, true]),
        |reads| {
            assert_eq!(reads.len(), 10);
            let same = reads[0].as_array().unwrap();
            let different = reads[1].as_array().unwrap();
            assert_eq!(same.len(), 2);
            assert_eq!(different.len(), 2);
            let root = same[1][0].as_i64().unwrap();
            let other = different[1][1].as_i64().unwrap();
            assert_eq!(same.as_slice(), &[json!(true), json!([root, null, root])]);
            assert_eq!(different.as_slice(), &[json!(false), json!([root, other])]);
            assert_ne!(other, root);
            let expected = json!([2, true, 0, 1, 1, null, false, hex(&payload(300, 91))]);
            assert_eq!(&reads[2..], expected.as_array().unwrap().as_slice());
        },
    );
}

#[test]
fn mig_non_local_volume_leaves_no_watermark() {
    amig_observed(
        "P2A84",
        "mig_non_local_no_watermark",
        json!([0, true, true, false, 0, 1, true, false]),
        |reads| {
            assert_eq!(reads.len(), 8);
            assert_eq!(reads[..2], [json!(0), json!(true)]);
            let paths = reads[2].as_array().unwrap();
            assert_eq!(paths.len(), 2);
            let media = paths[1].as_str().unwrap();
            assert!(media.ends_with("/media"));
            assert_eq!(paths[0], json!([media]));
            let expected = json!([[], 0, 1, null, false]);
            assert_eq!(&reads[3..], expected.as_array().unwrap().as_slice());
        },
    );
}
