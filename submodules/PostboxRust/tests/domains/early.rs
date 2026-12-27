use super::*;

const CHAT_LIST_INDEX: u32 = 8;
const HISTORY_METADATA: u32 = 10;
const READ_STATE: u32 = 14;
const EMPTY_UNREAD_STATE: &str = "015f05c08e2bab1000000002616409000000000266640900000000";
const POPULATED_UNREAD_STATE: &str = concat!(
    "015f05c08e2bab5a000000",
    "0261640901000000",
    "2bf75b2407000000016b0001000000",
    "931ce1cc0e000000016d000900000001630002000000",
    "0266640901000000",
    "2bf75b2407000000016b0001000000",
    "931ce1cc0e000000016d000400000001630001000000"
);

enum Inclusion {
    Unspecified,
    Never,
    HasMessages,
    MessagesOrPinnedOrTimestamp {
        pin: Option<u16>,
        timestamp: Option<i32>,
    },
}

fn chat_list_index(top: Option<(i32, i32, i32)>, inclusion: Inclusion) -> String {
    let mut value = vec![u8::from(top.is_some())];
    if let Some((namespace, id, timestamp)) = top {
        value.extend(namespace.to_le_bytes());
        value.extend(id.to_le_bytes());
        value.extend(timestamp.to_le_bytes());
    }
    match inclusion {
        Inclusion::Unspecified => value.push(0),
        Inclusion::Never => value.push(1),
        Inclusion::HasMessages => value.push(2),
        Inclusion::MessagesOrPinnedOrTimestamp { pin, timestamp } => {
            value.push(3);
            let encoded_pin = pin.map_or(0, |index| u16::MAX - 1 - index);
            value.extend(encoded_pin.to_le_bytes());
            value.push(u8::from(timestamp.is_some()));
            if let Some(timestamp) = timestamp {
                value.extend(timestamp.to_le_bytes());
            }
        }
    }
    value.iter().map(|byte| format!("{byte:02x}")).collect()
}

#[test]
fn populated_early_migrations_preserve_chat_indexes_and_reset_unread_counters() {
    let top = Some((0, 42, 2111));
    let records = [
        chat_list_index(None, Inclusion::Unspecified),
        chat_list_index(top, Inclusion::Never),
        chat_list_index(None, Inclusion::HasMessages),
        chat_list_index(top, Inclusion::HasMessages),
        chat_list_index(
            None,
            Inclusion::MessagesOrPinnedOrTimestamp {
                pin: None,
                timestamp: Some(2110),
            },
        ),
        chat_list_index(
            top,
            Inclusion::MessagesOrPinnedOrTimestamp {
                pin: None,
                timestamp: None,
            },
        ),
        chat_list_index(
            None,
            Inclusion::MessagesOrPinnedOrTimestamp {
                pin: Some(5),
                timestamp: None,
            },
        ),
        chat_list_index(
            None,
            Inclusion::MessagesOrPinnedOrTimestamp {
                pin: None,
                timestamp: None,
            },
        ),
    ];
    let read_states = [
        (
            "0000000000000068",
            "01000000000000000025000000230000002a00000005000000",
        ),
        (
            "000000000000006a",
            "01000000000000000026000000250000002a00000004000000",
        ),
    ];
    for version in [15, 16] {
        let mut seeds = vec![json!([HISTORY_METADATA, "00", ""])];
        if version == 16 {
            seeds.push(json!([HISTORY_METADATA, "04", POPULATED_UNREAD_STATE]));
        }
        let mut queries = vec![
            json!([HISTORY_METADATA, "04"]),
            json!([HISTORY_METADATA, "00"]),
            json!([HISTORY_METADATA, "08", "exists"]),
        ];
        let mut reads = vec![
            json!("inplace"),
            json!(version),
            json!(version + 1),
            json!(1234),
            json!(EMPTY_UNREAD_STATE),
            json!(""),
            json!(false),
        ];
        for (i, record) in records.iter().enumerate() {
            let key = format!("{:016x}", 101 + i);
            seeds.push(json!([CHAT_LIST_INDEX, key, record]));
            queries.push(json!([CHAT_LIST_INDEX, key]));
            reads.push(json!(record));
        }
        for (key, record) in read_states {
            seeds.push(json!([READ_STATE, key, record]));
            queries.push(json!([READ_STATE, key]));
            reads.push(json!(record));
        }
        queries.push(json!([CHAT_LIST_INDEX, "000000000000006d"]));
        reads.push(Value::Null);
        let mut rows = vec![];
        push(
            &mut rows,
            &format!("UE{version}"),
            json!(["upgrades", version, seeds, queries]),
            json!(reads),
            json!([]),
        );
        check(rows);
    }
}
