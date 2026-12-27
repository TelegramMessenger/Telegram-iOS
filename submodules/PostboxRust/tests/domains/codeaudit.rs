use super::*;

fn hex(bytes: impl IntoIterator<Item = u8>) -> String {
    bytes
        .into_iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

#[test]
fn old_history_cleanup_preserves_pinned_secret_chats_and_skips_missing_media() {
    let cloud = 101_u64;
    let cloud_id = 11_u32;
    let date = 90_u32;
    let absent_media_namespace = 1_u32;
    let absent_media_id = 305_u64;
    let history_index_key = format!("{cloud:016x}00000000{cloud_id:08x}");
    let history_key = format!("{cloud:016x}{date:08x}00000000{cloud_id:08x}");
    let media_key = format!("{absent_media_namespace:08x}{absent_media_id:016x}");
    let history_index_value = hex([2].into_iter().chain(date.to_le_bytes()));
    let history_value = hex([0]
        .into_iter()
        .chain(cloud_id.to_le_bytes())
        .chain(0_u32.to_le_bytes())
        .chain([0])
        .chain(4_u32.to_le_bytes())
        .chain(0_u32.to_le_bytes())
        .chain([0, 0])
        .chain(0_u32.to_le_bytes())
        .chain(0_u32.to_le_bytes())
        .chain(0_u32.to_le_bytes())
        .chain(1_u32.to_le_bytes())
        .chain(absent_media_namespace.to_le_bytes())
        .chain(absent_media_id.to_le_bytes()));
    let secret = (3_u64 << 32) | 102;
    let secret_id = 12_u32;
    let secret_date = 91_u32;
    let secret_namespace = 2_u32;
    let stored_pin = u16::MAX - 1 - 2;
    let pin_bytes = hex(stored_pin.to_le_bytes());
    let secret_chat_key = format!(
        "00000001{pin_bytes}{secret_date:08x}{secret_namespace:02x}{secret_id:08x}{secret:016x}01"
    );
    let secret_chat_value = hex(secret_namespace
        .to_le_bytes()
        .into_iter()
        .chain(secret_id.to_le_bytes())
        .chain(secret_date.to_le_bytes()));
    let secret_index_value = format!("01{secret_chat_value}03{pin_bytes}00");

    for version in [19, 20] {
        let mut rows = vec![];
        push(
            &mut rows,
            &format!("UA{version}"),
            json!([
                "codeaudit",
                version,
                [
                    [4, history_index_key, history_index_value],
                    [7, history_key, history_value],
                    [8, format!("{secret:016x}"), secret_index_value],
                    [9, secret_chat_key, secret_chat_value]
                ],
                [
                    [4, history_index_key],
                    [7, history_key],
                    [6, media_key, "exists"],
                    [8, format!("{secret:016x}")],
                    [9, secret_chat_key],
                    [10, "08", "exists"]
                ]
            ]),
            json!([
                "inplace",
                version,
                version + 1,
                1234,
                null,
                null,
                false,
                secret_index_value,
                secret_chat_value,
                true
            ]),
            json!([]),
        );
        check(rows);
    }
}
