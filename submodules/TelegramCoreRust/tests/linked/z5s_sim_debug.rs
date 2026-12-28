use serde_json::{json, Value};

const SUITE: &str = "linked-z5s_sim_debug";

fn run(ui: &str, prompt: &str, role: &str) -> Value {
    super::require_linked_backend();
    crate::common::invoke(
        SUITE,
        json!({"saved": {
            "SimBindDebug.uiOverride": ui,
            "SimBindDebug.simulatedPrompt": prompt,
            "SimBindDebug.simulatedRole": role
        }}),
    )
}

#[test]
fn saved_simulation_choices_are_restored_at_launch() {
    let restored = json!(["onNative", "warning", "anotherDevice"]);
    assert_eq!(
        run("onNative", "warning", "anotherDevice"),
        json!([restored.clone(), restored])
    );
}

#[test]
fn unknown_saved_simulation_choices_are_dropped_at_launch() {
    let dropped = json!(["-", "-", "-"]);
    assert_eq!(
        run("off", "nag", "tablet"),
        json!([dropped.clone(), dropped])
    );
}
