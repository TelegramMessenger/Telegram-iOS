mod common;

#[test]
fn initialized_runtime_exposes_the_native_word_width() {
    let actual = common::run(
        "Smoke",
        &["width:0", "width:001", "width:18446744073709551616"],
    );
    let expected = match usize::BITS {
        64 => ["0/64", "1/64", "18446744073709551616/64"],
        32 => ["0/32", "1/32", "18446744073709551616/32"],
        bits => panic!("unsupported pointer width {bits}"),
    };
    assert_eq!(actual, expected);
}

#[test]
fn empty_single_and_repeated_inputs_keep_their_distinct_layouts() {
    let actual = common::run("Smoke", &["", "0", "0007,2,7", "18446744073709551616,0"]);
    assert_eq!(actual, ["", "0", "7,2,7", "18446744073709551616,0"]);
}
