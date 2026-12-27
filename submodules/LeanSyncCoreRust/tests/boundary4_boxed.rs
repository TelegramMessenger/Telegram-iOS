mod common;

#[test]
fn accessors_passed_as_values_read_every_variant() {
    let actual = common::run(
        "Boundary4Boxed",
        &[
            "channel:difference:7",
            "channel:dialog:8",
            "group:updates:9",
            "group:tooLong:10",
            "token:request:4",
            "token:commit:5",
            "hole:request:4",
            "hole:commit:5",
        ],
    );
    assert_eq!(
        actual,
        ["7", "8", "9", "10", "4", "5", "0,4,5,6", "0,5,6,7"]
    );
}
