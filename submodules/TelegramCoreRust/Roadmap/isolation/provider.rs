include!("../../tests/linked/secret_out_lifecycle.rs");

#[test]
fn provider_exports_the_minimal_unsigned_field_before_serialization() {
    super::require_linked_backend();
    let fields: Vec<_> = (0..=3)
        .map(|zeros| {
            let mut value = vec![0x81u8; 256];
            value[..zeros].fill(0);
            value
        })
        .collect();
    let inputs: Vec<_> = fields
        .iter()
        .flat_map(|field| {
            [false, true].map(|round_trip| {
                json!({
                    "serializePublic":field,"providerRoundTrip":round_trip
                })
            })
        })
        .collect();
    let outputs = crate::common::batch("linked-secret_out_lifecycle", &inputs);
    assert_eq!(outputs.len(), 8);
    let prefix = [
        words(&[0xf64d_af43, 0xf211_58c6]),
        long(77),
        long(1077),
        words(&[123]),
    ]
    .concat();
    for (zeros, (field, pair)) in fields.iter().zip(outputs.chunks_exact(2)).enumerate() {
        let direct = [prefix.as_slice(), &tl_bytes(field)].concat();
        let minimal = [prefix.as_slice(), &tl_bytes(&field[zeros..])].concat();
        let expected = [prefix.as_slice(), &tl_bytes(provider_bytes(field))].concat();
        assert!(
            pair[0].as_str() == Some(&hex(&direct)),
            "raw TL field {zeros}"
        );
        assert!(
            pair[1].as_str() == Some(&hex(&minimal)),
            "provider field {zeros}"
        );
        assert!(expected == minimal, "fixture width {zeros}");
        assert_eq!(
            pair[0] == pair[1],
            zeros == 0,
            "padding sensitivity {zeros}"
        );
    }
}
