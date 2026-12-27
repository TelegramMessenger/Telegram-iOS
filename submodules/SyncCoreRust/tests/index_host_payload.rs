mod common;

const READ: &str = concat!(
    "{ anchor := some 5, newest := some 10, lowestAboveAnchor := some 9, ",
    "space := { thread := 4, tag := 3, custom := 1 }, spaceNewest := some 11, mark := 12, closed := "
);
const ITEMS: &str = concat!(
    ", items := [{ id := 17, stored := false, thread := 4, tags := [3], custom := [0] }, ",
    "{ id := 14, stored := true, thread := 4, tags := [], custom := [] }] }"
);

#[test]
fn host_range_conversion_keeps_closed_endpoints_item_order_and_custom_tag_zero() {
    let actual = common::run(
        "IndexHostPayload",
        &["range", "read", "view", "mark", "markView"],
    );
    assert_eq!(actual[0], "{ lo := 15, hi := 20 }");
    assert_eq!(actual[1], format!("{READ}{{ lo := 15, hi := 20 }}{ITEMS}"));
    assert_eq!(actual[2], format!("{READ}(15, 20){ITEMS}"));
    assert_eq!(actual[3], "{ anchor := some 5, mark := 8, closed := [{ lo := 14, hi := 16 }, { lo := 9, hi := 10 }], holes := [{ lo := 11, hi := 13 }] }");
    assert_eq!(
        actual[4],
        "{ anchor := some 5, mark := 8, closed := [(14, 16), (9, 10)], holes := [(11, 13)] }"
    );
}

fn compare(kind: &str, changes: &[&str]) {
    let cases: Vec<_> = changes
        .iter()
        .flat_map(|field| {
            [
                format!("{kind}:base:{field}"),
                format!("{kind}:{field}:base"),
                format!("{kind}:{field}:{field}"),
            ]
        })
        .collect();
    let args: Vec<_> = cases.iter().map(String::as_str).collect();
    let actual = common::run("IndexHostPayload", &args);
    for (field, values) in changes.iter().zip(actual.as_chunks::<3>().0) {
        assert_eq!(
            values.as_slice(),
            ["false", "false", "true"],
            "{kind} {field}"
        );
    }
}

#[test]
fn fill_read_identity_distinguishes_local_floor_inputs_and_both_range_endpoints() {
    assert_eq!(
        common::run(
            "IndexHostPayload",
            &["range:15:20", "range:16:20", "range:15:19"]
        ),
        ["true", "false", "false"]
    );
    compare(
        "fill",
        &[
            "anchor", "newest", "lowest", "space", "floor", "mark", "lo", "hi", "custom", "order",
            "empty",
        ],
    );
}

#[test]
fn mark_identity_keeps_range_order_but_advancement_depends_on_complete_coverage() {
    compare(
        "mark",
        &[
            "anchor",
            "mark",
            "order",
            "short",
            "gap",
            "bridge",
            "onlyHoles",
        ],
    );
    let actual = common::run(
        "IndexHostPayload",
        &[
            "raise:base",
            "raise:order",
            "raise:bridge",
            "raise:gap",
            "raise:short",
            "raise:onlyHoles",
            "raise:anchor",
            "raise:mark",
        ],
    );
    let raised = "#[SyncCore.Index.Prim.setMark 4 16]";
    assert_eq!(
        actual,
        [raised, raised, raised, "#[]", "#[]", "#[]", "#[]", "#[]"]
    );
}

fn writes(steps: &[&str]) -> String {
    let steps: Vec<_> = steps
        .iter()
        .map(|s| format!("SyncCore.Index.Prim.{s}"))
        .collect();
    format!("#[{}]", steps.join(", "))
}

fn hole(action: &str, thread: u32, tag: u32, custom: u32, lo: u32, hi: u32) -> String {
    format!("{action} {{ thread := {thread}, tag := {tag}, custom := {custom} }} {lo} {hi}")
}

#[test]
fn custom_thread_fill_excludes_own_space_from_sibling_holes_and_seeds_it_last() {
    let actual = common::run(
        "IndexHostPayload",
        &[
            "fill:base",
            "fill:floor",
            "fill:mark",
            "fill:lo",
            "fill:hi",
            "fill:order",
        ],
    );
    for (result, (lo, hi)) in
        actual
            .iter()
            .zip([(13, 14), (17, 14), (12, 14), (13, 13), (13, 14), (13, 14)])
    {
        assert_eq!(
            *result,
            writes(&[
                "setAnchor 8",
                "noteStored 17",
                &hole("add", 0, 0, 0, 9, 16),
                &hole("add", 4, 0, 0, 9, 16),
                &hole("add", 4, 3, 0, 9, 16),
                &hole("add", 0, 0, 1, 9, 16),
                &hole("add", 0, 3, 1, 9, 16),
                &hole("add", 4, 0, 1, 9, 16),
                &hole("add", 0, 3, 0, 9, 16),
                &hole("addIn", 4, 3, 1, lo, hi)
            ])
        );
    }
}

#[test]
fn empty_and_preexisting_pages_seed_the_specific_space_without_storing_rows() {
    let actual = common::run("IndexHostPayload", &["fill:empty", "fill:existing"]);
    assert_eq!(
        actual,
        [
            writes(&["setAnchor 8", &hole("addIn", 4, 3, 1, 13, 0)]),
            writes(&["setAnchor 8", &hole("addIn", 4, 3, 1, 13, 13)])
        ]
    );
}

#[test]
fn adjacent_thread_fill_raises_anchor_after_store_while_a_gap_blocks_it() {
    let actual = common::run(
        "IndexHostPayload",
        &["fill:adjacent", "fill:gap", "fill:main"],
    );
    assert_eq!(
        actual,
        [
            writes(&[
                "setAnchor 6",
                "noteStored 7",
                &hole("addIn", 4, 0, 0, 7, 6),
                "setAnchor 7"
            ]),
            writes(&[
                "setAnchor 6",
                "noteStored 8",
                &hole("add", 0, 0, 0, 7, 7),
                &hole("addIn", 4, 0, 0, 7, 7)
            ]),
            writes(&[
                "setAnchor 8",
                "noteStored 17",
                &hole("add", 0, 0, 0, 11, 14),
                &hole("add", 4, 0, 0, 9, 14),
                &hole("add", 4, 3, 0, 9, 14),
                &hole("add", 0, 3, 0, 9, 14)
            ])
        ]
    );
}

#[test]
fn history_start_retag_and_sent_in_place_choose_distinct_write_scopes() {
    let actual = common::run(
        "IndexHostPayload",
        &["start:0", "start:4", "retag", "sent:yes", "sent:no"],
    );
    assert_eq!(
        actual,
        [
            writes(&[
                "removeEverywhere 1 16",
                &hole("removeIn", 4, 0, 0, 1, 16),
                &hole("removeIn", 0, 3, 0, 1, 16)
            ]),
            writes(&["removeThreadEverywhere 4 0 1 16"]),
            writes(&[&hole("add", 4, 3, 1, 6, 13), &hole("add", 0, 3, 1, 6, 13)]),
            writes(&["noteStored 17"]),
            writes(&[
                &hole("add", 0, 0, 0, 6, 16),
                "noteStored 17",
                &hole("add", 4, 0, 0, 6, 16)
            ])
        ]
    );
}
