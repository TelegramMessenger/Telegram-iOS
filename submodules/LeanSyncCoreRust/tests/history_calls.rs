mod common;

fn check(mode: &str, cases: &[&[(&str, &str)]]) {
    let inputs: Vec<_> = cases
        .iter()
        .map(|calls| {
            std::iter::once(mode)
                .chain(calls.iter().map(|(input, _)| *input))
                .collect::<Vec<_>>()
                .join(";")
        })
        .collect();
    let arguments: Vec<_> = inputs.iter().map(String::as_str).collect();
    let traces = common::run("HistoryCalls", &arguments);
    for (calls, trace) in cases.iter().zip(traces) {
        let observations: Vec<_> = trace.split('|').collect();
        assert_eq!(observations.len(), calls.len(), "{trace}");
        for ((input, expected), observation) in calls.iter().zip(observations) {
            assert_eq!(observation, *expected, "{mode}: {input}");
        }
    }
}

#[test]
fn request_offsets_keep_exclusive_limits_in_both_directions() {
    check(
        "direct",
        &[&[
            (
                "bounds:2147483647..2147483645:101",
                "2147483647,0,100,2147483647,2147483645,2147483645,2147483646",
            ),
            ("bounds:44..45:0", "43,0,0,46,43,44,45"),
            ("bounds:45..44:1", "46,0,1,46,44,44,45"),
            ("bounds:41..1:2", "42,0,2,42,0,1,41"),
            ("bounds:1..41:2", "1,-2,2,42,0,1,41"),
        ]],
    );
}

#[test]
fn exact_position_inference_requires_the_count_to_match_messages_above_the_anchor() {
    check(
        "direct",
        &[&[
            ("around:40:53,40,38,52:11:3:exact", "38..2147483646"),
            ("around:40:53,40,38,52:11:2:exact", "38..53"),
            ("around:40:53,41,38,52:11:4:exact", "38..53"),
            ("around:40:53,40,38,52:4:2:exact", "1..2147483646"),
            ("around:40:53,40,38,52:4:3:inexact", "38..53"),
            (
                "closed:4/18/2/40/9/infer+sparse:53,40,38,52:11:2:exact",
                "38..53",
            ),
            (
                "closed:4/18/2/40/10/infer+sparse:53,40,38,52:11:2:exact",
                "1..2147483646",
            ),
            (
                "closed:4/18/2/40/9/infer+sparse:53,40,38,52:11:3:exact",
                "38..2147483646",
            ),
        ]],
    );
}

#[test]
fn confirmation_order_preserves_duplicates_and_uses_the_closed_range_edge() {
    check(
        "direct",
        &[&[
            ("insert:65:63:63,67,61,69", "63,63,67,61,69"),
            ("insert:65:67:63,61,69", "63,67,61,69"),
            ("order:65:69,67,63,61,63", "63,63,67,61,69"),
            ("plan:65:52..79:69,67,63,61,63:2", "63,63:62..66"),
            ("plan:80..50:52..79:76,71,78,64:2", "78,76:72..79"),
            ("plan:50..80:52..79:76,71,78,64:2", "64,71:52..75"),
        ]],
    );
}

#[test]
fn host_preserves_the_request_bounds_and_closed_range_for_an_unchanged_page() {
    check(
        "host",
        &[&[
            (
                "want:view:18/4/2/2147483647..2147483645/101/occupied",
                "[send:0:18/4/2/2147483647..2147483645/101/occupied:2147483647,0,100,2147483647,2147483645,2147483645,2147483646]",
            ),
            (
                "unchanged:0",
                "[commit:1:18/4/2/2147483647..2147483645/101/occupied:2147483645..2147483646:-:-]",
            ),
            ("committed:0:applied", "[]"),
            ("committed:1:guarded", "[timer:2:20000]"),
            (
                "status:view:18/4/2/2147483647..2147483645/101/occupied",
                "3:false:true:false:0:0:false",
            ),
            ("fire:1", "[]"),
            (
                "fire:2",
                "[send:3:18/4/2/2147483647..2147483645/101/occupied:2147483647,0,100,2147483647,2147483645,2147483645,2147483646]",
            ),
        ]],
    );
}

#[test]
fn host_cancels_candidate_reads_on_preemption_and_when_the_last_source_withdraws() {
    check(
        "host",
        &[&[
            (
                "want:sparse:7/14/2/80..40/59/check+validate",
                "[send:0:7/14/2/80..40/59/check+validate:81,0,59,81,40,40,80]",
            ),
            (
                "unchanged:0",
                "[read:1:7/14/2/80..40/59/check+validate:40..80:-:-]",
            ),
            (
                "want:view:7/14/2/70..60/1/check+validate",
                "[cancel:1&send:2:7/14/2/70..60/1/check+validate:71,0,1,71,60,60,70]",
            ),
            ("candidates:1:62", "[]"),
            (
                "unchanged:2",
                "[read:3:7/14/2/70..60/1/check+validate:60..70:-:-]",
            ),
            ("drop:view:7/14/2/70..60/1/check+validate", "[]"),
            ("drop:sparse:7/14/2/80..40/59/check+validate", "[cancel:3]"),
            ("candidates:3:63", "[]"),
            ("confirmed:3:63", "[]"),
            (
                "want:sparse:7/14/2/80..40/59/check+validate",
                "[send:4:7/14/2/80..40/59/check+validate:81,0,59,81,40,40,80]",
            ),
            (
                "unchanged:4",
                "[read:5:7/14/2/80..40/59/check+validate:40..80:-:-]",
            ),
            (
                "candidates:5:-",
                "[commit:6:7/14/2/80..40/59/check+validate:40..80:-:-]",
            ),
        ]],
    );
}

#[test]
fn host_preload_slots_remain_busy_through_confirmation_and_a_withdrawn_commit() {
    check(
        "host",
        &[&[
            (
                "want:preload:1/-/0/10/5/check",
                "[send:0:1/-/0/10/5/check:10,-2,5,2147483647,0,1,2147483646]",
            ),
            (
                "want:preload:2/-/0/20/6/-",
                "[send:1:2/-/0/20/6/-:20,-3,6,2147483647,0,1,2147483646]",
            ),
            (
                "want:preload:3/-/0/30/7/-",
                "[send:2:3/-/0/30/7/-:30,-3,7,2147483647,0,1,2147483646]",
            ),
            ("want:preload:4/-/0/40/8/-", "[]"),
            ("want:preload:5/-/0/50/9/-", "[]"),
            (
                "status:preload:4/-/0/40/8/-",
                "3:false:false:false:0:3:false",
            ),
            ("unchanged:0", "[read:3:1/-/0/10/5/check:1..2147483646:-:-]"),
            (
                "candidates:3:12,9,11",
                "[confirm:4:1/-/0/10/5/check:9,11,12:-]",
            ),
            (
                "status:preload:5/-/0/50/9/-",
                "5:false:false:false:0:3:false",
            ),
            (
                "confirmed:4:11",
                "[commit:5:1/-/0/10/5/check:1..2147483646:11:-]",
            ),
            ("drop:preload:1/-/0/10/5/check", "[]"),
            ("committed:4:stale", "[]"),
            (
                "committed:5:stale",
                "[timer:6:20000&send:7:5/-/0/50/9/-:50,-4,9,2147483647,0,1,2147483646]",
            ),
            ("fire:6", "[]"),
            (
                "unavailable:1",
                "[timer:8:20000&send:9:4/-/0/40/8/-:40,-4,8,2147483647,0,1,2147483646]",
            ),
            ("fire:8", "[]"),
            (
                "status:preload:2/-/0/20/6/-",
                "10:false:false:false:0:3:false",
            ),
            (
                "want:view:6/-/0/60/10/-",
                "[send:10:6/-/0/60/10/-:60,-5,10,2147483647,0,1,2147483646]",
            ),
            (
                "drop:preload:3/-/0/30/7/-",
                "[cancel:2&send:11:2/-/0/20/6/-:20,-3,6,2147483647,0,1,2147483646]",
            ),
        ]],
    );
}

#[test]
fn host_tracks_pauses_and_backoff_per_entry_even_for_a_shared_key() {
    check(
        "host",
        &[&[
            (
                "want:opener:9/4/2/25/8/-",
                "[send:0:9/4/2/25/8/-:25,-4,8,2147483647,0,1,2147483646]",
            ),
            ("unavailable:0", "[timer:1:20000]"),
            ("want:opener:9/4/2/25/8/-", "[]"),
            ("status:opener:9/4/2/25/8/-", "2:false:true:false:0:0:false"),
            (
                "want:view:9/4/2/25/9/-",
                "[send:2:9/4/2/25/9/-:25,-4,9,2147483647,0,1,2147483646]",
            ),
            ("fire:1", "[]"),
            (
                "unavailable:2",
                "[timer:3:20000&send:4:9/4/2/25/8/-:25,-4,8,2147483647,0,1,2147483646]",
            ),
            ("drop:opener:9/4/2/25/8/-", "[]"),
            ("failed:4:flood:41", "[timer:5:200]"),
            (
                "reset:9",
                "[send:6:9/4/2/25/9/-:25,-4,9,2147483647,0,1,2147483646]",
            ),
            ("status:view:9/4/2/25/8/-", "7:true:false:true:1:0:false"),
            ("fire:3", "[]"),
            ("fire:5", "[]"),
            ("status:view:9/4/2/25/8/-", "7:true:false:false:1:0:false"),
            ("want:view:9/4/2/25/8/-", "[]"),
            ("drop:view:9/4/2/25/9/-", "[]"),
            (
                "unavailable:6",
                "[timer:7:20000&send:8:9/4/2/25/8/-:25,-4,8,2147483647,0,1,2147483646]",
            ),
            ("failed:8:transient", "[timer:9:400]"),
            ("drop:view:9/4/2/25/8/-", "[]"),
            ("fire:9", "[]"),
            (
                "want:view:9/4/2/25/8/-",
                "[send:10:9/4/2/25/8/-:25,-4,8,2147483647,0,1,2147483646]",
            ),
            ("failed:10:transient", "[timer:11:200]"),
        ]],
    );
}

fn ids_text(ids: impl IntoIterator<Item = u32>) -> String {
    ids.into_iter()
        .map(|id| id.to_string())
        .collect::<Vec<_>>()
        .join(",")
}

#[test]
fn host_projection_keeps_payloads_and_the_cut_from_the_production_confirmation_limit() {
    let unordered = ids_text([601, 399].into_iter().chain(501..=600).chain(400..500));
    let nearest = ids_text((1..=100).flat_map(|radius| [500 - radius, 500 + radius]));
    let candidates = format!("candidates:1:{unordered}");
    let confirmation = format!("[confirm:2:55/9/3/500/101/infer+check+occupied:{nearest}:0]");
    check(
        "project",
        &[&[
            (
                "want:thread:55/9/3/500/101/infer+check+occupied",
                "[send:0:55/9/3/500/101/infer+check+occupied:500,-50,100,2147483647,0,1,2147483646]",
            ),
            (
                "page:0:0:800,200,500:900:2:exact",
                "[read:1:55/9/3/500/101/infer+check+occupied:200..2147483646:800,200,500:0]",
            ),
            (&candidates, &confirmation),
            (
                "confirmed:2:501,400",
                "[commit:3:55/9/3/500/101/infer+check+occupied:400..600:501,400:0]",
            ),
            ("committed:3:raced", "[timer:4:200]"),
            ("confirmFailed:2:flood:99", "[]"),
            (
                "fire:4",
                "[send:5:55/9/3/500/101/infer+check+occupied:500,-50,100,2147483647,0,1,2147483646]",
            ),
            (
                "page:5:73:-:0:-:exact",
                "[read:6:55/9/3/500/101/infer+check+occupied:2147483647..2147483646:-:73]",
            ),
            (
                "candidates:6:-",
                "[commit:7:55/9/3/500/101/infer+check+occupied:2147483647..2147483646:-:73]",
            ),
            ("committed:7:applied", "[timer:8:20000]"),
        ]],
    );
}
