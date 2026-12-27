mod common;

#[test]
fn step4_mixed_traces_observe_the_same_retained_and_consumed() {
    let inputs: Vec<String> = MIXES
        .iter()
        .flat_map(|(config, steps)| {
            POLICIES.map(|policy| format!("{policy};{config};{}", steps.join(";")))
        })
        .collect();
    let inputs: Vec<&str> = inputs.iter().map(String::as_str).collect();
    let seen = common::run("Step4Retain", &inputs);
    for ((_, steps), runs) in MIXES.iter().zip(seen.chunks(POLICIES.len())) {
        let consumed = &runs[0];
        assert_eq!(consumed.split('|').count(), steps.len(), "{consumed}");
        for (policy, retained) in POLICIES.iter().zip(runs) {
            assert_eq!(retained, consumed, "policy {policy}: {steps:?}");
        }
    }
}

const POLICIES: [u32; 6] = [0, 1, 2, 3, 5, 6];

const MIXES: &[(&str, &[&str])] = &[
    (
        "main:70:37:100:1000",
        &[
            "call:l:channels:step:watch:3",
            "call:l:channels:step:timer:0",
            "call:v:channels:viewTimer:3:40",
        ],
    ),
    (
        "main:70:37:100:1000",
        &[
            "call:v:channels:onAnswer:5:dialog.5:20/20:0:dialog:-:-:-",
            "call:l:channels:onCommitted:5:20:reset:applied",
        ],
    ),
    (
        "main:70:37:100:1000",
        &[
            "call:v:one:onHost:launch",
            "call:l:one:release:0",
            "call:l:one:statusGlue:idle",
            "call:l:one:holdPost:r:validate:4.-:9",
            "call:v:one:holdPost:o:add:stickers@g:2:2:0",
        ],
    ),
    (
        "main:70:37:100:1000",
        &[
            "m:n:visible:m.1.-,r.1.5",
            "m:n:visible:m.1.-,r.1.5,v.2.-",
            "m:n:timer:2",
            "m:n:ans:3",
            "m:n:ans:4",
            "m:n:stats:m.1.-:0",
            "m:n:done:6:-:-",
            "m:n:stats:m.1.-:1",
            "m:n:done:5:r.1.5:-",
            "m:n:visible:m.1.-,r.1.5,v.2.-",
        ],
    ),
    (
        "main:70:37:100:1000",
        &[
            "m:n:visible:m.1.-,m.2.-",
            "m:n:timer:1",
            "m:n:fail:2:t",
            "m:n:visible:m.1.-",
            "m:n:all:m.1.-:1",
        ],
    ),
];
