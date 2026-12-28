pub fn check(probe: &str, inputs: &[&str], expect: impl Fn(&str, u32, &str)) {
    for (input, output) in inputs.iter().zip(super::common::run(probe, inputs)) {
        let (name, seed) = input.split_once(':').unwrap();
        let fields: Vec<_> = output.split('\t').collect();
        assert_eq!(fields.len(), 3, "{input}");
        assert_eq!(
            fields[2], "true",
            "{input}: held input changed or full state diverged"
        );
        for (mode, value) in ["unique", "shared"].into_iter().zip(&fields) {
            eprintln!("{probe} {input} {mode}");
            let normalized = value.replace("\\n", " ").replace("SyncCore.", "");
            let text = normalized.split_whitespace().collect::<Vec<_>>().join(" ");
            expect(name, seed.parse().unwrap(), &text);
        }
        assert_eq!(fields[0], fields[1], "{input}: ownership changed result");
    }
}

pub fn tokens<'a>(text: &'a str, prefix: &str) -> Vec<&'a str> {
    text.split(prefix)
        .skip(1)
        .map(|part| {
            let n = part
                .find(|c: char| !c.is_ascii_alphanumeric())
                .unwrap_or(part.len());
            assert!(n > 0, "missing token after {prefix}");
            &part[..n]
        })
        .collect()
}

pub fn numbers(text: &str, prefix: &str) -> Vec<u32> {
    tokens(text, prefix)
        .into_iter()
        .map(|n| n.parse().unwrap())
        .collect()
}
