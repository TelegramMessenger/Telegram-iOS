use serde_json::{json, Value};

#[path = "part_content.rs"]
mod part_content;
#[path = "part_core.rs"]
mod part_core;
#[path = "part_social.rs"]
mod part_social;

pub type Case = (&'static str, Vec<(Value, Value)>);

pub fn cases() -> Vec<Case> {
    let mut all = part_core::cases();
    all.extend(part_social::cases());
    all.extend(part_content::cases());
    all
}
