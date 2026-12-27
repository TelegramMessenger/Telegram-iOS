use std::collections::{BTreeMap, BTreeSet};
use std::fmt::Write;
use std::fs;

#[derive(Default)]
struct Counts {
    mapped: usize,
    missed: usize,
    skipped: usize,
}

impl Counts {
    fn row(&self, task: &str) -> String {
        let hit = self.mapped - self.missed;
        let eligible = self.mapped - self.skipped;
        let rate = |total| {
            if total == 0 {
                "Unmapped".to_string()
            } else {
                format!("{:.2}%", 100.0 * hit as f64 / total as f64)
            }
        };
        format!(
            "| {task} | {hit} | {} | {} | {} | {eligible} | {} | {} |",
            self.mapped,
            rate(self.mapped),
            self.skipped,
            self.missed - self.skipped,
            rate(eligible)
        )
    }
}

fn count(value: &str) -> usize {
    if value.is_empty() {
        0
    } else {
        value.parse().expect("Invalid line count")
    }
}

fn expand(ranges: &str) -> impl Iterator<Item = usize> + '_ {
    ranges.split_whitespace().flat_map(|part| {
        let (a, b) = part.split_once('-').unwrap_or((part, part));
        let start: usize = a.parse().unwrap();
        let end: usize = b.parse().unwrap();
        assert!(start > 0 && start <= end, "Invalid range {part}");
        start..=end
    })
}

fn report(coverage: &str, misses: &str, baseline: &str, skips: &str) -> String {
    let hashes: BTreeMap<_, _> = baseline
        .lines()
        .skip(1)
        .map(|r| r.split_once(',').unwrap())
        .collect();
    let mut remaining = BTreeMap::new();
    for row in misses.lines().skip(1) {
        let fields: Vec<_> = row.splitn(5, ',').collect();
        let lines: BTreeSet<_> = expand(fields[3]).collect();
        assert_eq!(lines.len(), count(fields[2]));
        assert!(remaining.insert(fields[1], lines).is_none());
    }
    let mut files = BTreeMap::new();
    for row in coverage.lines().skip(1) {
        let fields: Vec<_> = row.splitn(7, ',').collect();
        let mapped = count(fields[4]);
        let missed = count(fields[5]);
        assert!(mapped >= missed);
        assert_eq!(remaining.get(fields[1]).map_or(0, BTreeSet::len), missed);
        assert!(files
            .insert(fields[1], (fields[0], mapped, missed))
            .is_none());
    }
    assert!(remaining.keys().all(|file| files.contains_key(file)));
    let mut notes = String::new();
    assert_eq!(
        skips.lines().next(),
        Some("source\tline_ranges\tcomment\tsource_sha256")
    );
    for row in skips.lines().skip(1) {
        let fields: Vec<_> = row.split('\t').collect();
        let [source, ranges, comment, hash] = fields[..] else {
            panic!("Invalid skip record {row}")
        };
        assert!(!comment.trim().is_empty() && !ranges.trim().is_empty());
        assert_eq!(hashes.get(source), Some(&hash), "Recheck source {source}");
        let lines = remaining.get_mut(source).expect("Review obsolete skip");
        for line in expand(ranges) {
            assert!(
                lines.remove(&line),
                "Duplicate, covered or unmapped skip at {source} line {line}"
            );
        }
        let name = source.strip_prefix("Sources/").unwrap();
        let first = expand(ranges).next().unwrap();
        writeln!(
            notes,
            "| {} | [{name}](../../Postbox/{source}#L{first}) | {ranges} | {comment} |",
            files[source].0
        )
        .unwrap();
    }
    let mut totals = BTreeMap::<_, Counts>::new();
    for (file, (task, mapped, missed)) in files {
        for key in [task, "Overall"] {
            let counts = totals.entry(key).or_default();
            counts.mapped += mapped;
            counts.missed += missed;
            counts.skipped += missed - remaining.get(file).map_or(0, BTreeSet::len);
        }
    }
    let mut out = String::from("# Adjusted Postbox line coverage\n\nThe [raw report](progress.md) counts every mapped line. The adjusted rate divides the same executed lines by mapped lines minus the reviewed skips below. Skipped lines receive no execution credit. The strict gate still uses raw coverage.\n\n| Domain | Hit | Mapped | Raw | Skipped | Eligible | Still missed | Adjusted |\n|---|---:|---:|---:|---:|---:|---:|---:|\n");
    for (task, counts) in totals {
        writeln!(out, "{}", counts.row(task)).unwrap();
    }
    out.push_str("\n## Reviewed skips for the current Swift Debug build\n\nEach [review entry](../resources/skips.tsv) records a source fingerprint and a reason. Recheck caller assumptions when updating Postbox. Do not skip a line solely because the adapter lacks an operation or a failure is difficult to reproduce.\n\n| Domain | Source | Lines | Reason |\n|---|---|---|---|\n");
    out.push_str(&notes);
    out
}

fn main() {
    let read = |name| fs::read_to_string(name).unwrap();
    let output = report(
        &read("reports/coverage.csv"),
        &read("reports/misses.csv"),
        &read("resources/baseline.csv"),
        &read("resources/skips.tsv"),
    );
    println!(
        "{}",
        output
            .lines()
            .find(|r| r.starts_with("| Overall "))
            .unwrap()
    );
    fs::write("reports/adjusted.md", output).unwrap();
}

#[cfg(test)]
mod tests {
    use super::*;

    fn example(rows: &str) -> String {
        report("header\nD01,Sources/A.swift,10,swift-debug,10,3,test\nD02,Sources/B.swift,10,swift-debug,10,0,test",
            "header\nD01,Sources/A.swift,3,2-3 7,", "header\nSources/A.swift,abc",
            &format!("source\tline_ranges\tcomment\tsource_sha256\n{rows}"))
    }

    #[test]
    fn skips_keep_the_raw_numerator_and_weight_domains_by_line_count() {
        let output = example("Sources/A.swift\t2-3\tNo caller\tabc");
        assert!(output.contains("| D01 | 7 | 10 | 70.00% | 2 | 8 | 1 | 87.50% |"));
        assert!(output.contains("| Overall | 17 | 20 | 85.00% | 2 | 18 | 1 | 94.44% |"));
    }

    #[test]
    #[should_panic(expected = "Duplicate, covered or unmapped")]
    fn rejects_duplicate_ranges() {
        example("Sources/A.swift\t2-3 3\tNo caller\tabc");
    }

    #[test]
    #[should_panic(expected = "Duplicate, covered or unmapped")]
    fn rejects_executed_lines() {
        example("Sources/A.swift\t1\tNo caller\tabc");
    }

    #[test]
    #[should_panic(expected = "Recheck source")]
    fn rejects_stale_reviews() {
        example("Sources/A.swift\t2\tNo caller\told");
    }
}
