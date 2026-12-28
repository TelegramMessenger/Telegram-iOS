use serde_json::Value;

pub fn compare(expected: &[Value], observed: &[Value]) -> Result<(), String> {
    for (i, want) in expected.iter().enumerate() {
        if observed.get(i) != Some(want) {
            return Err(format!(
                "{}/{} expected {} observed {}",
                want["case"],
                want["step"],
                want,
                observed.get(i).unwrap_or(&Value::Null)
            ));
        }
    }
    if observed.len() != expected.len() {
        return Err("extra reply".into());
    }
    Ok(())
}
