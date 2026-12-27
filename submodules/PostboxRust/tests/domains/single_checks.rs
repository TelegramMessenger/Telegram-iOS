use super::*;

#[test]
fn single_value_containers_preserve_path_order_index_and_user_info() {
    let mut rows = vec![];
    push(
        &mut rows,
        "SVAL01",
        json!(["singlechecks", "encode", "café", 7, {"locale":"fr","version":2}]),
        json!([["café", "7"], [7], {"locale":"fr","version":2}]),
        json!([]),
    );
    push(
        &mut rows,
        "SVAL01",
        json!(["singlechecks", "decode", "items", 0, {"mode":"strict","legacy":false}]),
        json!([["items", "0"], [0], {"mode":"strict","legacy":false}]),
        json!([]),
    );
    check(rows);
}
