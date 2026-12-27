use super::*;

fn migration(version: u32, seeds: Value, queries: Value, results: Value) {
    let kind = if version == 21 {
        "standalone"
    } else {
        "inplace"
    };
    let mut reads = vec![json!(kind), json!(version), json!(version + 1), json!(1234)];
    reads.extend(results.as_array().unwrap().iter().cloned());
    let mut rows = vec![];
    push(
        &mut rows,
        &format!("U{version}"),
        json!(["upgrades", version, seeds, queries]),
        json!(reads),
        json!([]),
    );
    check(rows);
}

fn hex_data(bytes: impl IntoIterator<Item = u8>) -> String {
    bytes
        .into_iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

fn index_bytes(namespace: i32, id: i32, timestamp: i32) -> String {
    hex_data(
        namespace
            .to_le_bytes()
            .into_iter()
            .chain(id.to_le_bytes())
            .chain(timestamp.to_le_bytes()),
    )
}

fn chat_key(
    group: u32,
    pin_value: u16,
    timestamp: u32,
    ns: u8,
    id: u32,
    peer: u64,
    kind: u8,
) -> String {
    let pin = hex_data(pin_value.to_le_bytes());
    format!("{group:08x}{pin}{timestamp:08x}{ns:02x}{id:08x}{peer:016x}{kind:02x}")
}

#[test]
fn historical_upgrade_registry_has_contiguous_versions() {
    let registered: Vec<Value> = (12..25)
        .map(|version| {
            json!([
                version,
                if version == 21 {
                    "standalone"
                } else {
                    "inplace"
                }
            ])
        })
        .collect();
    let mut rows = vec![];
    push(
        &mut rows,
        "U00",
        json!(["upgrades"]),
        json!(registered),
        json!([]),
    );
    check(rows);
}

#[test]
fn historical_upgrades_reset_operation_logs_and_wrap_notification_settings() {
    migration(
        12,
        json!([
            [30, "0000000700000000000000650200000004", ""],
            [31, "00000000000000650200000004", "07000000016e0001000000"],
            [10, "08", ""]
        ]),
        json!([
            [30, "0000000700000000000000650200000004"],
            [31, "00000000000000650200000004"],
            [10, "08"]
        ]),
        json!([null, null, ""]),
    );

    migration(
        13,
        json!([
            [19, "0000000000000065", "016e0001000000"],
            [19, "0000000100000066", "016e0002000000017a0b"]
        ]),
        json!([
            [19, "0000000000000065"],
            [19, "0000000100000066"],
            [19, "0000000000000099"]
        ]),
        json!([
            "0100000007000000016e0001000000",
            "010000000a000000016e0002000000017a0b",
            null
        ]),
    );
}

#[test]
fn historical_upgrades_assign_root_chat_group_and_create_unread_state() {
    let legacy = "fcff000000f00000000100000011000000000000006501";
    let updated = "00000000fcff000000f00100000011000000000000006501";
    let last_message = index_bytes(1, 17, 240);
    migration(
        14,
        json!([[9, legacy, last_message]]),
        json!([[9, legacy], [9, updated]]),
        json!([null, last_message]),
    );

    let peer = "0000000000000065";
    let legacy_index = format!("01{last_message}03fcff01e0000000");
    for version in [15, 16] {
        migration(
            version,
            json!([[8, peer, legacy_index]]),
            json!([[8, peer], [10, "04", "exists"], [10, "08", "exists"]]),
            json!([legacy_index, true, false]),
        );
    }
}

#[test]
fn historical_upgrades_extend_read_states_and_clear_stale_global_ids() {
    let id_based = "01000000000000000017000000130000001800000003000000";
    let index_based = "010000000100000001010100006500000003000000010000001d000000020100006500000003000000010000001e00000002000000";
    migration(
        17,
        json!([
            [14, "0000000000000065", id_based],
            [14, "0000000300000065", index_based]
        ]),
        json!([[14, "0000000000000065"], [14, "0000000300000065"]]),
        json!([
            format!("{id_based}00000000"),
            format!("{index_based}00000000")
        ]),
    );

    migration(
        18,
        json!([
            [3, "0000000000000017", "650000000000000000000000"],
            [10, "08", ""]
        ]),
        json!([[3, "0000000000000017"], [10, "08"]]),
        json!([null, ""]),
    );
}

#[test]
fn historical_chat_resets_remove_cloud_chat_rows_and_keep_secret_chats() {
    let cloud = "0000000000000065";
    let secret = "0000000300000066";
    let cloud_chat = chat_key(0, 0, 300, 0, 21, 101, 1);
    let secret_chat = chat_key(0, 0, 301, 0, 22, 0x3_0000_0066, 1);
    let secret_hole = chat_key(0, 0, 200, 0, 12, 0x3_0000_0066, 2);
    let cloud_index = index_bytes(0, 21, 300);
    let secret_index = index_bytes(0, 22, 301);
    let secret_inclusion = format!("01{secret_index}02");
    for version in [19, 20] {
        migration(
            version,
            json!([
                [8, cloud, format!("01{cloud_index}02")],
                [8, secret, secret_inclusion],
                [9, cloud_chat, cloud_index],
                [9, secret_chat, secret_index],
                [9, secret_hole, ""],
                [10, "00", ""]
            ]),
            json!([
                [8, cloud],
                [8, secret],
                [9, cloud_chat],
                [9, secret_chat],
                [9, secret_hole],
                [10, "00"],
                [10, "08"]
            ]),
            json!([null, secret_inclusion, null, secret_index, null, null, ""]),
        );
    }
}

#[test]
fn historical_standalone_upgrade_preserves_stored_rows() {
    migration(
        21,
        json!([[8, "0000000000000065", "0000"], [10, "08", ""]]),
        json!([[8, "0000000000000065"], [10, "08"]]),
        json!(["0000", ""]),
    );
}

#[test]
fn historical_upgrades_rekey_messages_and_schedule_unread_reindex() {
    let old_message = "00000000000000650000012c0000000100000015";
    let new_message = "0000000000000065000000010000012c00000015";
    let old_tag = "0000000000000065000000010000012c0000000100000015";
    let new_tag = "000000000000006500000001000000010000012c00000015";
    let stored_message = concat!(
        "00",
        "01000000",
        "00000000",
        "00",
        "00000000",
        "01000000",
        "00",
        "00",
        "03000000686579",
        "00000000",
        "00000000",
        "00000000"
    );
    migration(
        22,
        json!([[7, old_message, stored_message], [12, old_tag, ""]]),
        json!([
            [7, old_message],
            [7, new_message],
            [12, old_tag],
            [12, new_tag],
            [7, new_tag],
            [12, new_message]
        ]),
        json!([null, stored_message, null, "", null, null]),
    );

    migration(
        23,
        json!([[7, new_message, stored_message], [12, new_tag, ""]]),
        json!([
            [7, new_message],
            [12, new_tag],
            [10, "08"],
            [59, "0000000100000000"]
        ]),
        json!([stored_message, "", "", null]),
    );
}

#[test]
fn historical_chat_list_index_upgrade_preserves_pins_timestamps_and_groups() {
    let archive_index = index_bytes(0, 1030, 10030);
    let archive_chat = chat_key(1, 0, 10030, 0, 1030, 103, 1);
    let root_pin_chat = chat_key(0, 0xfffc, 10040, 0, 0, 104, 1);
    let archive_pin_index = index_bytes(0, 1050, 10050);
    let archive_pin_chat = chat_key(1, 0xfffe, 10050, 0, 1050, 105, 1);
    let missing_index = index_bytes(0, 1060, 10060);
    let hole = chat_key(1, 0, 10070, 0, 1070, 107, 2);

    migration(
        24,
        json!([
            [8, "0000000000000065", "0000"],
            [8, "0000000000000066", "0001"],
            [8, "0000000000000067", format!("01{archive_index}02")],
            [8, "0000000000000068", "0003fcff0138270000"],
            [
                8,
                "0000000000000069",
                format!("01{archive_pin_index}03feff00")
            ],
            [8, "000000000000006a", format!("01{missing_index}02")],
            [8, "000000000000006b", "00030000015f270000"],
            [9, archive_chat, archive_index],
            [9, root_pin_chat, ""],
            [9, archive_pin_chat, archive_pin_index],
            [9, hole, ""]
        ]),
        json!([
            [8, "0000000000000065"],
            [8, "0000000000000066"],
            [8, "0000000000000067"],
            [8, "0000000000000068"],
            [8, "0000000000000069"],
            [8, "000000000000006a"],
            [8, "000000000000006b"],
            [9, archive_chat],
            [9, root_pin_chat],
            [9, archive_pin_chat],
            [9, hole],
            [10, "08"],
            [59, "0000000100000000"],
            [59, "0000000000000000"]
        ]),
        json!([
            "0000",
            "0000",
            format!("01{archive_index}0100000001000000"),
            "0001fcff013827000000000000",
            format!("01{archive_pin_index}01feff0001000000"),
            format!("01{missing_index}00"),
            "0000",
            archive_index,
            "",
            archive_pin_index,
            "",
            "",
            "",
            null
        ]),
    );
}

#[test]
fn unpinned_chat_migrates_to_root_with_zero_pin_and_untouched_value() {
    let legacy = "0000000000f00000000100000011000000000000006501";
    let updated = "000000000000000000f00100000011000000000000006501";
    let last = index_bytes(1, 17, 240);
    migration(
        14,
        json!([[9, legacy, last]]),
        json!([[9, legacy], [9, updated]]),
        json!([null, last]),
    );
}
