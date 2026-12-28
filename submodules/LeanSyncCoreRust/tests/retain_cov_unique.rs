mod common;
#[path = "common/retained.rs"]
mod retained;
use retained::{numbers, tokens};

#[test]
fn retain_cov_unique_unshared_vs_retained_match() {
    let inputs = [
        "spannedOf:1",
        "groupPtsSpans:1",
        "groupContainers:1",
        "chanOnStateRead:1",
        "chanOnAnswer:1",
        "chanOnCommitted:1",
        "chanOnTimerFired:1",
        "refsWantMerge:1",
        "refsWantMergeGt:1",
        "refsStarted:1",
        "readWantMerge:1",
        "readWantMergeGt:1",
        "readToPush:1",
        "chatOnUnwanted:1",
        "holdHistWant:1",
        "holdHistUnwant:1",
        "holdReadVal:1",
        "holdRefsWant:1",
        "holdRefsDrop:1",
        "holdOutAdd:1",
        "holdOutRem:1",
        "oneGlueEffects:1",
        "oneFireResume:1",
        "oneHead:1",
        "oneWithWake:1",
        "onePace:1",
        "histAroundRange:1",
        "histAroundRangeMiss:1",
        "histClosedBy:1",
    ];
    retained::check("RetainCovUnique", &inputs, |name, k, text| {
        let exact = match name {
            "spannedOf" | "groupPtsSpans" | "groupContainers" => "1",
            "holdHistWant" => "c:2:0:1:1",
            "holdHistUnwant" => "c:0:0:1:1",
            "holdReadVal" => "c:1:1:1:1",
            "holdRefsWant" => "p:2:1",
            "holdRefsDrop" => "p:0:1",
            "holdOutAdd" => "c:1:0:2:1",
            "holdOutRem" => "p:1:0",
            "oneGlueEffects" => "3",
            "oneFireResume" => "false/1",
            "oneHead" => "some (One.Head.posted 78)",
            "oneWithWake" => "(some 201, some 101)/2",
            "onePace" => "1/0",
            "histAroundRange" => "some (11, 2147483646)",
            "histAroundRangeMiss" => "some (11, 31)",
            "histClosedBy" => "(2, 21)",
            "refsWantMerge" | "refsWantMergeGt" => {
                assert_eq!(
                    numbers(text, "gen := "),
                    [if name.ends_with("Gt") { k + 20 } else { k + 9 }]
                );
                assert!(text.ends_with("visible := true }"));
                return;
            }
            "readWantMerge" | "readWantMergeGt" => {
                assert_eq!(
                    numbers(text, "mark := "),
                    [if name.ends_with("Gt") { k + 20 } else { k + 9 }]
                );
                assert!(text.ends_with("push := true }"));
                return;
            }
            "refsStarted" => {
                assert_eq!(numbers(text, "peer := "), [k + 2, k + 1]);
                assert_eq!(numbers(text, "gen := "), [k + 6, k + 5]);
                assert_eq!(tokens(text, ".Stage."), ["request"]);
                return;
            }
            "readToPush" => {
                assert_eq!(tokens(text, ".Effect."), ["send"]);
                assert_eq!(numbers(text, "ReadState.Request.push "), [k + 5]);
                return;
            }
            "chatOnUnwanted" => {
                assert_eq!(tokens(text, ".Effect."), ["cancel"]);
                assert!(text.contains("wanted := [], running := none, waiting := []"));
                return;
            }
            _ => {
                let (effect, pts) = match name {
                    "chanOnStateRead" => ("send", vec![11, 11, 16]),
                    "chanOnAnswer" => ("commit", vec![11, 16, 16, 11, 16]),
                    "chanOnCommitted" => ("resetsSettled", vec![16, 16]),
                    "chanOnTimerFired" => ("readState", vec![11, 16]),
                    _ => panic!("{name}"),
                };
                assert_eq!(tokens(text, ".Effect."), [effect]);
                assert_eq!(numbers(text, "pts := "), pts);
                return;
            }
        };
        assert_eq!(text, exact);
    });
}
