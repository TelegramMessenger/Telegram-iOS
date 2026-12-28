mod common;

#[test]
fn spans_straddling_tagged_and_machine_integer_limits_preserve_exact_distance() {
    let mut inputs = Vec::new();
    let mut expected = Vec::new();
    for bits in [31, 32, 63, 64, 96] {
        let limit = 1_u128 << bits;
        for cursor in [limit - 1, limit, limit + 1] {
            for end in [cursor - 1, cursor, cursor + 1, cursor + limit] {
                for count in [0, 1, limit - 1, limit, limit + 1] {
                    for hole in [false, true] {
                        inputs.push(format!("{cursor},{hole},{end},{count}"));
                        expected.push(if end <= cursor {
                            "alreadyApplied"
                        } else if !hole && end - cursor == count {
                            "apply"
                        } else {
                            "gap"
                        });
                    }
                }
            }
        }
    }
    let args: Vec<_> = inputs.iter().map(String::as_str).collect();
    for ((input, want), actual) in inputs
        .iter()
        .zip(expected)
        .zip(common::run("Sequence", &args))
    {
        assert_eq!(actual, want, "{input}");
    }
}
