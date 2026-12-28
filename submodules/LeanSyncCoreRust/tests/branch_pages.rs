mod common;

const TOP: u64 = 2_147_483_646;

fn check(probe: &str, rows: &[(String, String)]) {
    for chunk in rows.chunks(256) {
        let commands: Vec<_> = chunk.iter().map(|(cmd, _)| cmd.as_str()).collect();
        for ((cmd, expected), observed) in chunk.iter().zip(common::run(probe, &commands)) {
            assert_eq!(&observed, expected, "{cmd}");
        }
    }
}

fn pages(ids: &[u64], current: &mut Vec<u64>, out: &mut Vec<Vec<u64>>) {
    out.push(current.clone());
    for id in ids {
        if !current.contains(id) {
            current.push(*id);
            pages(ids, current, out);
            current.pop();
        }
    }
}

fn encode(ids: &[u64]) -> String {
    if ids.is_empty() {
        return "-".to_owned();
    }
    ids.iter().map(u64::to_string).collect::<Vec<_>>().join(",")
}

#[test]
fn page_order_with_total_and_offset_hints_at_both_id_edges() {
    let mut rows = Vec::new();
    for anchor in [2, TOP - 1] {
        let mut orders = Vec::new();
        pages(
            &[anchor - 1, anchor, anchor + 1],
            &mut Vec::new(),
            &mut orders,
        );
        assert_eq!(orders.len(), 16);
        for ids in orders {
            let mut descending = ids.clone();
            descending.sort_unstable_by(|a, b| b.cmp(a));
            let position = descending
                .iter()
                .position(|id| *id == anchor)
                .map(|i| i + 1);
            let mut span = descending.clone();
            span.push(anchor);
            span.sort_unstable();
            let lo = span[0];
            let hi = span.last().unwrap();
            for total in ["-", "0", "1", "2", "3", "4"] {
                for offset in ["-", "0", "1", "2", "3"] {
                    for accuracy in ["exact", "inexact"] {
                        let page = format!("{}:{total}:{offset}:{accuracy}", encode(&ids));
                        let result = if ids.is_empty() {
                            "-".to_owned()
                        } else if accuracy == "exact" && total.parse().ok() == Some(ids.len()) {
                            format!("1..{TOP}")
                        } else if accuracy == "exact"
                            && position.is_some()
                            && offset.parse().ok() == position
                        {
                            format!("{lo}..{TOP}")
                        } else {
                            format!("{lo}..{hi}")
                        };
                        let main = if ids.is_empty() {
                            format!("1..{TOP}")
                        } else {
                            result.clone()
                        };
                        let thread = match ids.len() {
                            0 => format!("{}..{TOP}", TOP + 1),
                            1 => format!("1..{TOP}"),
                            _ => format!("{lo}..{hi}"),
                        };
                        rows.push((format!("direct;around:{anchor}:{page};closed:1/-/0/{anchor}/4/infer:{page};closed:1/9/0/{anchor}/4/sparse+occupied:{page}"),format!("{result}|{main}|{thread}")));
                    }
                }
            }
        }
    }
    check("HistoryCalls", &rows);
}

#[test]
fn a_concurrent_newer_store_preserves_every_subset_of_interior_holes() {
    let mut rows = Vec::new();
    for mask in 0..16 {
        let kept: Vec<_> = (4..=7).filter(|id| mask & (1 << (id - 4)) != 0).collect();
        let holes = if kept.is_empty() {
            "-".into()
        } else {
            kept.iter()
                .map(|id| format!("{id}:{id}"))
                .collect::<Vec<_>>()
                .join(",")
        };
        for newest in [3, 7, 8, 9] {
            for space in ["9/0/0", "9/1/0", "9/0/1", "0/0/0"] {
                for channel in [0, 1] {
                    let mut parts = Vec::new();
                    let mut start = None;
                    for id in 1..=9 {
                        if id == 9 || (newest < 8 && kept.contains(&id)) {
                            if let Some(lo) = start.take() {
                                parts.push(format!("{lo}..{}", id - 1));
                            }
                        } else if start.is_none() {
                            start = Some(id);
                        }
                    }
                    let mut calls: Vec<_> =
                        parts.iter().map(|r| format!("close:{space}:{r}")).collect();
                    if channel == 1 && space == "9/0/0" {
                        calls.push(format!("mark:9:{}:3", parts.join(",")));
                    }
                    rows.push((
                        format!("close {space} 1:8 {newest} 8 {channel} 3,1,2 {holes}"),
                        calls.join("+"),
                    ));
                }
            }
        }
    }
    check("WriteHost", &rows);
}
