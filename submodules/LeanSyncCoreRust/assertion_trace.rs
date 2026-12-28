use std::collections::BTreeMap;

#[derive(Default)]
struct Counts(BTreeMap<(&'static str, u32, u32), usize>);

impl Drop for Counts {
    fn drop(&mut self) {
        let thread = std::thread::current();
        let name = thread.name().expect("named test thread");
        let out = std::path::PathBuf::from(std::env::var_os("ASSERTION_DIR").unwrap());
        let mut rows = String::new();
        for ((file, line, column), count) in &self.0 {
            let file = file
                .strip_prefix(env!("CARGO_MANIFEST_DIR"))
                .unwrap_or(file);
            rows.push_str(&format!(
                "{}:{line}:{column}\t{count}\n",
                file.trim_start_matches('/')
            ));
        }
        std::fs::write(out.join(name), rows).unwrap();
    }
}

thread_local! {
    static COUNTS: std::cell::RefCell<Counts> = Default::default();
}

pub fn record(file: &'static str, line: u32, column: u32) {
    if !file.ends_with("common/mod.rs") {
        COUNTS.with(|counts| {
            *counts
                .borrow_mut()
                .0
                .entry((file, line, column))
                .or_default() += 1;
        });
    }
}
