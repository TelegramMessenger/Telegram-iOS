pub fn cases() -> Vec<(usize, bool, usize, usize, &'static str)> {
    let rows = [
        ["dddddd", "gagggg", "ggaggg", "gggagg", "ggggag"],
        ["dddddd", "dddddd", "gagggg", "ggaggg", "gggagg"],
        ["dddddd", "dddddd", "dddddd", "gagggg", "ggaggg"],
        ["dddddd", "dddddd", "dddddd", "dddddd", "gagggg"],
        ["dddddd", "dddddd", "dddddd", "dddddd", "dddddd"],
    ];
    let mut cases = Vec::new();
    for (cursor, row) in rows.iter().enumerate() {
        for (end, outcomes) in row.iter().enumerate() {
            for (count, code) in outcomes.chars().enumerate() {
                for hole in [false, true] {
                    let expected = match code {
                        'd' => "alreadyApplied",
                        'a' if !hole => "apply",
                        'a' | 'g' => "gap",
                        _ => unreachable!(),
                    };
                    cases.push((cursor, hole, end, count, expected));
                }
            }
        }
    }
    cases
}
