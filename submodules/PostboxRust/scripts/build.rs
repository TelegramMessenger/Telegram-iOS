use std::{collections::BTreeSet, env, fs, path::PathBuf};

fn main() {
    let output = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    println!("cargo:rerun-if-changed=tests/domains");
    for entry in fs::read_dir("tests/domains").unwrap() {
        let path = entry.unwrap().path();
        if path.extension().and_then(|s| s.to_str()) != Some("axes") {
            continue;
        }
        let module = path.file_stem().unwrap().to_str().unwrap();
        let axes = fs::read_to_string(&path).unwrap();
        let mut labels = BTreeSet::new();
        let mut cases = vec![Vec::new()];
        for line in axes.lines().filter(|line| !line.trim().is_empty()) {
            let mut words = line.split_whitespace();
            let label = words.next().unwrap();
            assert!(labels.insert(label), "duplicate axis {label} in {module}");
            let options: Vec<_> = words.collect();
            assert!(options.len() >= 2, "missing choices for {module}.{label}");
            let mut expanded = Vec::new();
            for case in cases {
                for &option in &options {
                    assert!(
                        option
                            .bytes()
                            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_'),
                        "invalid {module}.{label} choice {option}"
                    );
                    let mut next = case.clone();
                    next.push(option);
                    expanded.push(next);
                }
            }
            cases = expanded;
        }
        assert!(!labels.is_empty(), "empty matrix {module}");
        let mut source = String::new();
        let mut names = BTreeSet::new();
        for case in cases {
            let name = format!("case_{}", case.join("_"));
            assert!(names.insert(name.clone()), "duplicate {module}.{name}");
            let args = case.iter().map(|v| format!(", {v:?}")).collect::<String>();
            source.push_str(&format!(
                "#[test] fn {name}() {{ scenario(\"{module}.{name}\"{args}); }}\n"
            ));
        }
        fs::write(output.join(format!("{module}.rs")), source).unwrap();
    }
}
