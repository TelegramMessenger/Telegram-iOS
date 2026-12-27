use super::*;

fn fixture_payload(count: usize, seed: u32) -> Vec<u8> {
    let mut state = seed;
    (0..count)
        .map(|_| {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (state >> 24) as u8
        })
        .collect()
}

fn encode_hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn observed(format: &str, data: &[u8]) -> Value {
    let stored_len = data.len() + if format == "encrypted" { 64 } else { 0 };
    json!([format, data.len(), stored_len, encode_hex(data)])
}

fn expect(rows: &mut Vec<Value>, id: &str, op: Value, reads: Value) {
    push(rows, id, op, reads, json!([]));
}

#[test]
fn encrypted_file_round_trip_reopens_exports_and_replaces_atomically() {
    let payload = fixture_payload(97, 7);
    let replacement = fixture_payload(17, 8);
    let mut rows = vec![];
    expect(
        &mut rows,
        "E01",
        json!(["encryption", "read", "sealed"]),
        json!(["missing"]),
    );
    expect(
        &mut rows,
        "E01",
        json!(["encryption", "write", "sealed", encode_hex(&payload), false]),
        json!([true]),
    );
    expect(&mut rows, "E01", json!(["restart"]), json!([]));
    expect(
        &mut rows,
        "E01",
        json!(["encryption", "read", "sealed"]),
        observed("encrypted", &payload),
    );
    expect(
        &mut rows,
        "E01",
        json!(["encryption", "locked", "sealed"]),
        json!(["unavailable"]),
    );
    expect(
        &mut rows,
        "E01",
        json!(["encryption", "export", "sealed"]),
        json!([true, encode_hex(&payload)]),
    );
    expect(
        &mut rows,
        "E01",
        json!([
            "encryption",
            "write",
            "sealed",
            encode_hex(&replacement),
            true
        ]),
        json!([true]),
    );
    expect(
        &mut rows,
        "E01",
        json!(["encryption", "read", "sealed"]),
        observed("encrypted", &replacement),
    );
    expect(
        &mut rows,
        "E01",
        json!(["encryption", "write", "empty", "", true]),
        json!([true]),
    );
    expect(
        &mut rows,
        "E01",
        json!(["encryption", "read", "empty"]),
        observed("encrypted", &[]),
    );
    check(rows);
}

#[test]
fn streamed_encrypted_file_keeps_offsets_across_chunks_after_reopen() {
    let size = 1_048_576 + 83;
    let payload = fixture_payload(size, 11);
    let ranges = [
        [0, 9],
        [13, 34],
        [1_048_571, 41],
        [size - 12, 12],
        [size, 0],
    ];
    let slices: Vec<String> = ranges
        .iter()
        .map(|&[offset, count]| encode_hex(&payload[offset..offset + count]))
        .collect();
    let mut rows = vec![];
    expect(
        &mut rows,
        "E02",
        json!(["encryption", "stream", "streamed", size, 11]),
        json!([true, false]),
    );
    expect(&mut rows, "E02", json!(["restart"]), json!([]));
    expect(
        &mut rows,
        "E02",
        json!(["encryption", "read", "streamed", ranges]),
        json!(["encrypted", size, size + 64, slices]),
    );
    check(rows);
}

#[test]
fn media_migration_updates_links_and_representations_without_rewriting_on_retry() {
    let primary = fixture_payload(120, 1);
    let secondary = fixture_payload(70, 2);
    let thumbnail = fixture_payload(113, 3);
    let snapshot = |format| {
        json!([
            [
                observed(format, &primary),
                observed(format, &primary),
                observed(format, &secondary),
                observed(format, &thumbnail)
            ],
            true
        ])
    };
    let mut rows = vec![];
    expect(
        &mut rows,
        "E03",
        json!([
            "encryption",
            "migration",
            "seed",
            encode_hex(&primary),
            encode_hex(&secondary),
            encode_hex(&thumbnail)
        ]),
        json!([true, true, true]),
    );
    expect(
        &mut rows,
        "E03",
        json!(["encryption", "migration", "run", false]),
        json!([0, 0, 0, 0, 0, 0, 0]),
    );
    expect(
        &mut rows,
        "E03",
        json!(["encryption", "migration", "read"]),
        snapshot("plain"),
    );
    expect(
        &mut rows,
        "E03",
        json!(["encryption", "migration", "run", true]),
        json!([3, 0, 0, 0, 0, 0, 0]),
    );
    expect(&mut rows, "E03", json!(["restart"]), json!([]));
    expect(
        &mut rows,
        "E03",
        json!(["encryption", "migration", "read"]),
        snapshot("encrypted"),
    );
    expect(
        &mut rows,
        "E03",
        json!(["encryption", "migration", "run", true]),
        json!([0, 3, 0, 0, 0, 0, 0]),
    );
    expect(
        &mut rows,
        "E03",
        json!(["encryption", "migration", "read"]),
        snapshot("encrypted"),
    );
    check(rows);
}

#[test]
fn media_migration_defers_a_replacement_and_retries_the_new_contents() {
    let initial = fixture_payload(90, 4);
    let replacement = b"replaced while migrating";
    let mut rows = vec![];
    expect(
        &mut rows,
        "E04",
        json!(["encryption", "migration", "seed-busy", encode_hex(&initial)]),
        json!([]),
    );
    expect(
        &mut rows,
        "E04",
        json!([
            "encryption",
            "migration",
            "run",
            true,
            encode_hex(replacement)
        ]),
        json!([0, 0, 1, 0, 0, 0, 0]),
    );
    expect(
        &mut rows,
        "E04",
        json!(["encryption", "migration", "read-busy"]),
        observed("plain", replacement),
    );
    expect(&mut rows, "E04", json!(["restart"]), json!([]));
    expect(
        &mut rows,
        "E04",
        json!(["encryption", "migration", "run", true]),
        json!([1, 0, 0, 0, 0, 0, 0]),
    );
    expect(
        &mut rows,
        "E04",
        json!(["encryption", "migration", "read-busy"]),
        observed("encrypted", replacement),
    );
    check(rows);
}

#[test]
fn media_migration_defers_recent_partial_then_preserves_distant_ranges() {
    let head = fixture_payload(11, 21);
    let tail = fixture_payload(17, 22);
    let far = 2 * 1_024 * 1_024;
    let size = far + tail.len();
    let ranges = [[0, head.len()], [far, tail.len()]];
    let contents = [encode_hex(&head), encode_hex(&tail)];
    let mut rows = vec![];
    expect(
        &mut rows,
        "E05",
        json!([
            "encryption",
            "migration",
            "seed-partial",
            encode_hex(&head),
            encode_hex(&tail)
        ]),
        json!([]),
    );
    expect(
        &mut rows,
        "E05",
        json!(["encryption", "migration", "run", true]),
        json!([0, 0, 1, 0, 0, 0, 0]),
    );
    expect(
        &mut rows,
        "E05",
        json!(["encryption", "migration", "read-partial", ranges]),
        json!(["plain", size, size, contents]),
    );
    expect(
        &mut rows,
        "E05",
        json!(["encryption", "migration", "age-partial"]),
        json!([]),
    );
    expect(&mut rows, "E05", json!(["restart"]), json!([]));
    expect(
        &mut rows,
        "E05",
        json!(["encryption", "migration", "run", true]),
        json!([1, 0, 0, 0, 0, 0, 0]),
    );
    expect(
        &mut rows,
        "E05",
        json!(["encryption", "migration", "read-partial", ranges]),
        json!(["encrypted", size, size + 64, contents]),
    );
    check(rows);
}
