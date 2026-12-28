mod common;
#[path = "common/retained.rs"]
mod retained;
use retained::{numbers, tokens};

#[test]
fn retain_cov_index_writes_unique_and_shared_match() {
    let inputs = [
        "otherSpaces:1",
        "r2:1",
        "threadOccurrences:1",
        "inOrderHoles:1",
        "decideRandom:1",
        "decideInOrder:1",
        "decideUpper:1",
        "decideFill:1",
        "decideClear:1",
        "decideRetag:1",
        "decideSentInPlace:1",
        "writesFill:1",
        "writesHost:1",
        "writesPrev:1",
        "smoke:1",
        "otherSpaces:2",
        "decideFill:2",
        "decideClear:2",
        "writesFill:2",
        "writesHost:2",
    ];
    retained::check("RetainCovIndexWrites", &inputs, |name, k, text| {
        let ops = tokens(text, "Index.Prim.");
        let tags = ["add", "addThreadTags"].repeat(3);
        let secondary = 23;
        let cross_product = secondary + 1;
        match name {
            "otherSpaces" | "threadOccurrences" => {
                let mut spaces = Vec::new();
                for (thread, custom) in [
                    (k + 3, 0),
                    (0, k + 5),
                    (k + 3, k + 5),
                    (0, k + 6),
                    (k + 3, k + 6),
                ] {
                    for tag in [0, k + 1, k + 2, k + 3] {
                        spaces.push((thread, tag, custom));
                    }
                }
                if name == "threadOccurrences" {
                    assert_eq!(
                        text,
                        format!(
                            "{:?}",
                            spaces.iter().map(|&(t, _, c)| (t, c)).collect::<Vec<_>>()
                        )
                    );
                } else {
                    spaces.extend([k + 1, k + 2, k + 3].map(|tag| (0, tag, 0)));
                    assert_eq!(
                        numbers(text, "thread := "),
                        spaces.iter().map(|s| s.0).collect::<Vec<_>>()
                    );
                    assert_eq!(
                        numbers(text, "tag := "),
                        spaces.iter().map(|s| s.1).collect::<Vec<_>>()
                    );
                    assert_eq!(
                        numbers(text, "custom := "),
                        spaces.iter().map(|s| s.2).collect::<Vec<_>>()
                    );
                }
            }
            "r2" | "decideSentInPlace" => {
                let mut expected = vec!["add", "noteStored"];
                expected.extend(vec!["add"; secondary]);
                if name == "decideSentInPlace" {
                    expected.push("noteStored");
                }
                assert_eq!(ops, expected);
            }
            "inOrderHoles" => {
                let mut expected = vec!["removeEverywhere"];
                expected.extend(vec!["removeThreadEverywhere"; 60]);
                expected.push("addEverywhere");
                expected.extend(tags);
                assert_eq!(ops, expected);
            }
            "decideRandom" | "decideUpper" => {
                let mut expected = vec!["setAnchor", "add", "noteStored"];
                expected.extend(vec!["add"; cross_product]);
                expected.push("noteStored");
                expected.extend(vec!["add"; secondary]);
                assert_eq!(ops, expected);
                assert_eq!(numbers(text, "setAnchor "), [40]);
            }
            "decideInOrder" => {
                assert_eq!(
                    ops,
                    [
                        &[
                            "setAnchor",
                            "noteStored",
                            "noteStored",
                            "setAnchor",
                            "addEverywhere"
                        ][..],
                        &tags,
                        &["noteStored", "noteStored", "setAnchor", "setAnchor"]
                    ]
                    .concat()
                );
                assert_eq!(numbers(text, "setAnchor "), [40, 40, 31, 45]);
            }
            "decideFill" => {
                let mut pass = vec!["setAnchor", "noteStored", "noteStored"];
                pass.extend(vec!["add"; cross_product]);
                assert_eq!(
                    ops,
                    [pass.clone(), vec!["setAnchor"], pass, vec!["addIn"]].concat()
                );
                assert_eq!(numbers(text, "setAnchor "), [k + 15, k + 30, k + 15]);
            }
            "decideClear" => {
                let mut expected = vec!["dropMarks", "addEverywhere"];
                expected.extend(tags);
                expected.extend(["noteCleared", "dropMarks"]);
                expected.extend(vec!["add"; 3 * cross_product]);
                expected.extend(["noteDeleted"; 3]);
                assert_eq!(ops, expected);
            }
            "decideRetag" => {
                assert_eq!(ops, ["add"; 3]);
                assert_eq!(numbers(text, "thread := "), [2, 4, 0]);
                assert_eq!(numbers(text, "tag := "), [3, 0, 6]);
                assert_eq!(numbers(text, "custom := "), [0, 5, 0]);
            }
            "writesFill" => {
                assert_eq!(
                    tokens(text, "L1Call."),
                    [
                        vec!["addHole"; 5],
                        vec!["closeRange"; 4],
                        vec!["raiseMark"],
                        vec!["addHoleEverywhere"; 3],
                        vec!["setAnchor"]
                    ]
                    .concat()
                );
                assert_eq!(numbers(text, "setAnchor "), [k + 70]);
            }
            "writesHost" => {
                assert_eq!(
                    tokens(text, "Writes.Call."),
                    [
                        ["storeUpper", "raiseMark"].repeat(2),
                        ["setAnchor", "addHoleEverywhere", "deleteIds", "dropAnchor"].repeat(5)
                    ]
                    .concat()
                );
                assert_eq!(numbers(text, "setAnchor "), [1, 2, 3, 4, 5].map(|n| k + n));
            }
            "writesPrev" => {
                assert_eq!(tokens(text, "L1Call."), ["addHole"; 5]);
                assert_eq!(numbers(text, "tag := "), [0, 2, 3, 4, 5]);
                assert_eq!(text.matches("3 2147483646").count(), 5);
            }
            "smoke" => assert_eq!(text, "\"2,3,4,5\""),
            _ => panic!("{name}"),
        }
    });
}
