mod common;

#[test]
fn request_bounds_preserve_adjacent_ids_and_the_degenerate_open_top_marker() {
    let actual = common::run(
        "HistoryEdges",
        &[
            "bounds 2147483647/2147483647 0",
            "bounds 2147483646/2147483646 101",
            "bounds 2/1 1",
            "bounds 3/2 100",
            "bounds 2147483646 0",
        ],
    );
    assert_eq!(
        actual,
        [
            "2147483646,0,0,2147483647,2147483646,2147483647,2147483647",
            "2147483645,-100,100,2147483647,2147483645,2147483646,2147483646",
            "3,0,1,3,0,1,2",
            "4,0,100,4,2,2,3",
            "2147483646,0,0,2147483647,0,1,2147483646",
        ]
    );
}

#[test]
fn around_inference_requires_a_nonempty_page_and_a_positive_offset_for_top_only_closure() {
    let actual = common::run(
        "HistoryEdges",
        &[
            "around 30 - 0 0 exact",
            "around 30 29,18 9 1 exact",
            "around 30 45,44 9 - exact",
            "around 30 30 2 0 exact",
            "around 30 30 2 1 exact",
            "around 30 30 2 - exact",
            "around 30 45,44 2 0 exact",
            "around 30 45,44 2 0 inexact",
        ],
    );
    assert_eq!(
        actual,
        [
            "none",
            "18..30",
            "30..45",
            "30..30",
            "30..2147483646",
            "30..30",
            "1..2147483646",
            "30..45",
        ]
    );
}

fn ids_text(ids: impl IntoIterator<Item = u32>) -> String {
    ids.into_iter()
        .map(|id| id.to_string())
        .collect::<Vec<_>>()
        .join(",")
}

#[test]
fn closure_normalizes_off_side_pages_and_uses_the_original_sparse_request_count() {
    let ids = ids_text(320..380);
    let capped = format!("close 300 150 sparseOccupied {ids} - - inexact");
    let below = format!("close 300 100 sparseOccupied {ids} - - inexact");
    let actual = common::run(
        "HistoryEdges",
        &[
            "close 50/80 12 plain 29,18,48 - - exact",
            "close 80/50 12 plain 90,89 - - exact",
            "close 80/50 12 implicitOccupied 90,89 - - exact",
            "close 80/50 12 implicitOccupied - - - exact",
            "close 300 150 sparseOccupied - - - inexact",
            &capped,
            &below,
        ],
    );
    assert_eq!(
        actual,
        [
            "48..50",
            "80..89",
            "50..80",
            "81..80",
            "2147483647..2147483646",
            "1..2147483646",
            "300..379",
        ]
    );
}

fn confirmation_ids() -> (String, String) {
    let unsorted = ids_text(
        [401, 199, 400, 200].into_iter().chain(
            (1..100)
                .rev()
                .flat_map(|offset| [300 + offset, 300 - offset]),
        ),
    );
    let nearest = ids_text((1..=100).flat_map(|offset| [300 - offset, 300 + offset]));
    (unsorted, nearest)
}

#[test]
fn confirmation_cuts_only_the_sides_with_candidates_beyond_the_budget() {
    let (candidates, nearest) = confirmation_ids();
    let at_limit = format!("confirm 300 190 410 200 {candidates}");
    let one_left = format!("confirm 300 190 410 201 {candidates}");
    let all = format!("confirm 300 190 410 202 {candidates}");
    let actual = common::run("HistoryEdges", &[&at_limit, &one_left, &all]);
    assert_eq!(
        actual,
        [
            format!("{nearest}:200..400"),
            format!("{nearest},199:190..400"),
            format!("{nearest},199,401:190..410"),
        ]
    );
}

#[test]
fn confirmation_callback_commits_the_cut_range_and_keeps_the_page_handle() {
    let (candidates, nearest) = confirmation_ids();
    let trace =
        format!("flow want/check;page/0/0/190,300,410;stored/1/{candidates};gone/2/299,400");
    let actual = common::run("HistoryEdges", &[&trace]);
    assert_eq!(
        actual,
        [format!(
            "send:0:19/-/0:300;read:1:19/-/0:190..410:190,300,410:0;confirm:2:19/-/0:{nearest}:0;\
             commit:3:19/-/0:200..400:299,400:0|R=3:19/-/0:commit|P=|W=|N=4"
        )]
    );
}

#[test]
fn resetting_a_peer_restarts_its_paused_keys_and_preserves_other_peers_and_backoff() {
    let reset = concat!(
        "flow want/a;want/b;want/c;want/d;unavailable/0;page/1/11/-;commit/5/stale;",
        "unchanged/2;commit/7/guarded;fail/3;reset/7;fire/4;fire/6"
    );
    let elapsed = format!("{reset};fire/8;fire/9");
    let actual = common::run("HistoryEdges", &[reset, &elapsed]);
    let effects = concat!(
        "send:0:7/-/0:30;send:1:7/0/0:40;send:2:8/-/0:50;send:3:7/-/1:60;timer:4:20000;",
        "commit:5:7/0/0:1..2147483646::11;timer:6:20000;commit:7:8/-/0:1..2147483646::-;",
        "timer:8:20000;timer:9:200;send:10:7/0/0:40;send:11:7/-/0:30"
    );
    assert_eq!(
        actual,
        [
            format!("{effects}|R=11:7/-/0:request/0;10:7/0/0:request/0|P=8/-/0:8|W=7/-/1:9:1|N=12"),
            format!(
                "{effects};send:12:8/-/0:50;send:13:7/-/1:60|R=13:7/-/1:request/1;12:8/-/0:request/0;\
                 11:7/-/0:request/0;10:7/0/0:request/0|P=|W=7/-/1:-:1|N=14"
            ),
        ]
    );
}

#[test]
fn commit_identity_distinguishes_stale_and_guarded_results_from_a_raced_write() {
    let names = ["applied", "stale", "guarded", "raced"];
    let args: Vec<_> = names
        .into_iter()
        .flat_map(|left| names.map(move |right| format!("commit {left} {right}")))
        .collect();
    let refs: Vec<_> = args.iter().map(String::as_str).collect();
    let actual = common::run("HistoryEdges", &refs);
    assert_eq!(
        actual,
        [
            "true", "false", "false", "false", "false", "true", "false", "false", "false", "false",
            "true", "false", "false", "false", "false", "true",
        ]
    );
}
