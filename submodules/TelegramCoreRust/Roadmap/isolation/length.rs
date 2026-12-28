use serde_json::json;

fn wire_hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

#[test]
fn request_encryption_serializes_the_supplied_field_length() {
    super::require_linked_backend();

    let boundaries: [(usize, &[u8], usize); 4] = [
        (253, &[253], 2),
        (254, &[254, 254, 0, 0], 2),
        (255, &[254, 255, 0, 0], 1),
        (256, &[254, 0, 1, 0], 0),
    ];
    let fixtures: Vec<_> = boundaries
        .into_iter()
        .flat_map(|(length, header, padding)| {
            [false, true].into_iter().map(move |leading_zero| {
                let mut field = vec![b'x'; length];
                field[0] = if leading_zero { 0 } else { b'w' };
                field[length - 1] = b'y';
                (field, header, padding, leading_zero)
            })
        })
        .collect();
    let inputs: Vec<_> = fixtures
        .iter()
        .map(|(field, _, _, _)| json!({"serializePublic": field}))
        .collect();
    let outputs = crate::common::batch("linked-secret_out_lifecycle", &inputs);

    let prefix = [
        0xf64d_af43u32.to_le_bytes().as_slice(),
        0xf211_58c6u32.to_le_bytes().as_slice(),
        77i64.to_le_bytes().as_slice(),
        1077i64.to_le_bytes().as_slice(),
        123i32.to_le_bytes().as_slice(),
    ]
    .concat();
    for ((field, header, padding, leading_zero), output) in fixtures.iter().zip(outputs) {
        let description = format!("{} bytes, leading zero: {leading_zero}", field.len());
        let wire = output
            .as_str()
            .unwrap_or_else(|| panic!("{description}: expected a request hex string"));
        let expected_length = prefix.len() + header.len() + field.len() + *padding;
        assert_eq!(wire.len(), 2 * expected_length, "{description}: hex length");
        let header_start = 2 * prefix.len();
        let header_end = header_start + 2 * header.len();
        assert!(
            wire.get(header_start..header_end) == Some(wire_hex(header).as_str()),
            "{description}: TL length header differs"
        );
        let mut expected = [prefix.as_slice(), *header, field.as_slice()].concat();
        expected.resize(expected_length, 0);
        assert!(
            wire == wire_hex(&expected),
            "{description}: exact request bytes differ"
        );
    }
}
