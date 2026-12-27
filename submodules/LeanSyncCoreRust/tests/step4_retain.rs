mod common;
mod step4_cases;

use step4_cases::{Case, CASES};

fn retained(policy: u32) {
    let runs: Vec<(&Case, String)> = CASES
        .iter()
        .flat_map(|case| {
            case.variants()
                .iter()
                .map(move |variant| (case, case.input(&policy.to_string(), variant)))
        })
        .collect();
    let inputs: Vec<&str> = runs.iter().map(|run| run.1.as_str()).collect();
    for ((case, input), seen) in runs.iter().zip(common::run("Step4Retain", &inputs)) {
        let expected: Vec<&str> = case.steps.iter().map(|step| step.1).collect();
        assert_eq!(seen, expected.join("|"), "{}: {input}", case.name);
    }
}

#[test]
fn step4_retained_states_inputs_and_effects_stay_as_observed() {
    retained(1);
}

#[test]
fn step4_retained_machines_stay_as_observed_while_the_host_state_is_consumed() {
    retained(2);
}

#[test]
fn step4_retained_queue_entries_stay_as_observed_while_the_state_is_consumed() {
    retained(3);
}

#[test]
fn step4_retained_entry_fields_stay_as_observed_while_the_state_is_consumed() {
    retained(5);
}

#[test]
fn step4_retained_queues_stay_as_observed_while_the_state_is_consumed() {
    retained(6);
}
