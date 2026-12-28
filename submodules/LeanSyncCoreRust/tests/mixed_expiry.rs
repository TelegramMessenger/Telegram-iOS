mod common;

#[derive(Clone, Default)]
struct Trace {
    commands: Vec<&'static str>,
    observations: Vec<String>,
}

impl Trace {
    fn step(&mut self, command: &'static str, observation: impl Into<String>) {
        self.commands.push(command);
        self.observations.push(observation.into());
    }
}

fn check_traces(probe: &str, prefix: &str, separator: &str, traces: &[Trace]) {
    let inputs: Vec<_> = traces
        .iter()
        .map(|trace| format!("{prefix}{}", trace.commands.join(separator)))
        .collect();
    let args: Vec<_> = inputs.iter().map(String::as_str).collect();
    for ((trace, input), observed) in traces
        .iter()
        .zip(inputs.iter())
        .zip(common::run(probe, &args))
    {
        let frames: Vec<_> = observed.split('|').collect();
        assert_eq!(frames.len(), trace.observations.len(), "{input}");
        for (index, (actual, expected)) in frames.iter().zip(&trace.observations).enumerate() {
            assert_eq!(
                *actual,
                expected,
                "step {} ({}) in {input}",
                index + 1,
                trace.commands[index],
            );
        }
    }
}

const ORDERS: [[usize; 3]; 6] = [
    [0, 1, 2],
    [0, 2, 1],
    [1, 0, 2],
    [1, 2, 0],
    [2, 0, 1],
    [2, 1, 0],
];

fn hold_state(held: bool, queued: usize, resume: &str) -> String {
    let kept = if held { 2 } else { 0 };
    format!("{held}/{held}/true/{resume}/true Q{queued}.0 K0.{kept}.0.0.0 Pfalse.0")
}

#[test]
fn priority_cap_and_idle_release_kept_work_once_across_foreground_orderings() {
    let mut setup = Trace::default();
    for (command, expected) in [
        ("stored:1", "[]"),
        ("enable", "[]"),
        ("launch", "[+,+,launch/true]"),
        ("run", "[hold,refresh/true,+,wake/-/100]"),
        ("run", "[chain,page/-,poll/0]"),
        ("1:validate:9:1:50", "[]"),
        ("2:validate:6:-:40", "[]"),
        ("3:validate:9:1:51", "[]"),
    ] {
        setup.step(command, expected);
    }
    setup.step("state", hold_state(true, 0, "-"));

    let inputs = ["foreground", "4:idle", "at:12001:10001:100:wake"];
    let capped = "[release/true,R/6.-,R/9.1,refresh/false,done/true,+]";
    let idle_release = "[idle,release/false,R/6.-,R/9.1,refresh/false,done/false,+]";
    let capped_with_wake = "[release/true,R/6.-,R/9.1,refresh/false,done/true,+,wake/-/-]";
    let idle_with_wake = "[idle,release/false,R/6.-,R/9.1,refresh/false,done/false,+,wake/-/-]";
    let cases: [[(&str, usize, &str); 3]; 6] = [
        [
            ("[+]", 1, "100"),
            ("[+]", 2, "100"),
            ("[+,+,wake/-/-]", 4, "-"),
        ],
        [
            ("[+]", 1, "100"),
            ("[+,+,wake/-/-]", 3, "-"),
            ("[+]", 4, "-"),
        ],
        [
            ("[+]", 1, "-"),
            ("[+]", 2, "100"),
            ("[+,+,wake/-/-]", 4, "-"),
        ],
        [
            ("[+]", 1, "-"),
            ("[+,wake/-/-]", 2, "-"),
            ("[+,wake/-/200]", 3, "200"),
        ],
        [
            ("[+,wake/-/-]", 1, "-"),
            ("[+,wake/-/200]", 2, "200"),
            ("[+]", 3, "200"),
        ],
        [
            ("[+,wake/-/-]", 1, "-"),
            ("[+]", 2, "-"),
            ("[+,wake/-/200]", 3, "200"),
        ],
    ];
    let drains: [&[&str]; 6] = [
        &["[+]", idle_release, "[+]", "[]"],
        &["[+]", capped, "[+]", "[idle]"],
        &[idle_release, "[+]", "[+]", "[]"],
        &[idle_with_wake, "[+]", "[]"],
        &[capped_with_wake, "[+]", "[idle]"],
        &[capped_with_wake, "[idle,+]", "[]"],
    ];

    let traces = ORDERS
        .into_iter()
        .zip(cases)
        .zip(drains)
        .map(|((order, queued), drain)| {
            let mut trace = setup.clone();
            let mut previous_state = hold_state(true, 0, "-");
            for (event, (effects, count, resume)) in order.into_iter().zip(queued) {
                if event == 2 {
                    trace.step("at:12000:10000:99:wake", "[]");
                    trace.step("state", previous_state);
                }
                trace.step(inputs[event], effects);
                previous_state = hold_state(true, count, resume);
                trace.step("state", previous_state.clone());
            }
            let release_index = usize::from(order[0] == 0);
            for (index, effects) in drain.iter().enumerate() {
                trace.step("run", *effects);
                trace.step(
                    "state",
                    hold_state(index < release_index, drain.len() - index - 1, "-"),
                );
            }
            trace.step("at:500:10002:200:wake", "[]");
            trace.step("5:timer:0", "[+]");
            trace.step("run", "[]");
            trace.step("6:validate:6:-:40", "[+]");
            trace.step("run", "[validate/0/6.-]");
            trace.step("state", hold_state(false, 0, "-"));
            trace
        })
        .collect::<Vec<_>>();
    check_traces("HoldCalls", "main:70:37:100:1000;", ";", &traces);
}

fn refresh_send(token: u32, entry: &str, hash: bool) -> String {
    format!(
        "send:{token}:{entry}:{}+timer:{token}:30000",
        u8::from(hash)
    )
}

#[test]
fn refresh_hold_period_and_lease_order_selects_the_request_that_fills_the_slot() {
    let mut setup = Trace::default();
    setup.step("quiet", "quiet");
    for (command, token, entry) in [
        ("due:transcriptionModels", 91, "transcriptionModels"),
        ("due:appUpdate", 92, "appUpdate"),
        ("due:promoData", 93, "promoData"),
        ("due:contactBirthdays", 94, "contactBirthdays"),
    ] {
        setup.step(command, refresh_send(token, entry, false));
    }
    setup.step("due:archiveStats", "-");
    setup.step("state", "state:1:0:95:4:4:1");
    setup.step(
        "inspect:appConfiguration",
        "entry:appConfiguration:0:-:0:4:0",
    );

    let inputs = ["hold:on", "tick:4", "tick:91"];
    let config = refresh_send(95, "appConfiguration", true);
    let archive = refresh_send(95, "archiveStats", false);
    let cases = [
        [
            ("-", "1:95:4:4:1"),
            ("-", "1:95:4:4:2"),
            ("-", "1:95:4:3:2"),
        ],
        [
            ("-", "1:95:4:4:1"),
            ("-", "1:95:4:3:1"),
            ("-", "1:95:4:3:2"),
        ],
        [
            ("-", "0:95:4:4:2"),
            ("-", "1:95:4:4:2"),
            ("-", "1:95:4:3:2"),
        ],
        [
            ("-", "0:95:4:4:2"),
            (&config, "0:96:5:4:1"),
            ("-", "1:96:5:4:1"),
        ],
        [
            (&archive, "0:96:5:4:0"),
            ("-", "1:96:5:4:0"),
            ("-", "1:96:5:4:1"),
        ],
        [
            (&archive, "0:96:5:4:0"),
            ("-", "0:96:5:4:1"),
            ("-", "1:96:5:4:1"),
        ],
    ];

    let traces = ORDERS
        .into_iter()
        .zip(cases)
        .enumerate()
        .map(|(index, (order, outcomes))| {
            let mut trace = setup.clone();
            for (event, (effects, state)) in order.into_iter().zip(outcomes) {
                trace.step(inputs[event], effects);
                trace.step("state", format!("state:1:{state}"));
            }

            let (config_before_open, archive_before_open, on_open, config_token, archive_token) =
                match index {
                    0..=2 => ("1:-", "1:-", config.as_str(), 95, 97),
                    3 => ("0:95", "1:-", "-", 95, 97),
                    _ => ("1:-", "0:95", "-", 97, 95),
                };
            trace.step("tick:4", "-");
            trace.step("tick:91", "-");
            trace.step(
                "inspect:transcriptionModels",
                "entry:transcriptionModels:0:91:0:-:1",
            );
            trace.step(
                "inspect:appConfiguration",
                format!("entry:appConfiguration:{config_before_open}:0:-:0"),
            );
            trace.step(
                "inspect:archiveStats",
                format!("entry:archiveStats:{archive_before_open}:0:-:0"),
            );
            trace.step("hold:off", on_open);
            trace.step("state", "state:1:0:96:5:4:1");
            trace.step("answer:91:default", "-");
            trace.step(
                "inspect:transcriptionModels",
                "entry:transcriptionModels:0:-:0:-:0",
            );
            trace.step("state", "state:1:0:96:4:4:1");
            let next = if config_token == 97 {
                refresh_send(97, "appConfiguration", true)
            } else {
                refresh_send(97, "archiveStats", false)
            };
            trace.step("answer:92:900", format!("timer:96:900+{next}"));
            trace.step("answer:91:default", "-");
            trace.step("inspect:appUpdate", "entry:appUpdate:0:-:0:96:0");
            trace.step(
                "inspect:appConfiguration",
                format!("entry:appConfiguration:0:{config_token}:0:-:0"),
            );
            trace.step(
                "inspect:archiveStats",
                format!("entry:archiveStats:0:{archive_token}:0:-:0"),
            );
            trace.step("state", "state:1:0:98:4:4:0");
            trace
        })
        .collect::<Vec<_>>();
    check_traces("Refresh", "", ",", &traces);
}
