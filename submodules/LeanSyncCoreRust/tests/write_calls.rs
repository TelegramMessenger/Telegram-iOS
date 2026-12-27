mod common;

type Call<'a> = (&'a str, &'a str);

fn check(cases: &[(&str, &[Call<'_>])]) {
    let inputs: Vec<_> = cases
        .iter()
        .map(|(header, calls)| {
            std::iter::once(*header)
                .chain(calls.iter().map(|(command, _)| *command))
                .collect::<Vec<_>>()
                .join(";")
        })
        .collect();
    let inputs: Vec<_> = inputs.iter().map(String::as_str).collect();
    for ((header, calls), trace) in cases.iter().zip(common::run("WriteCalls", &inputs)) {
        let actual: Vec<_> = trace.split('|').collect();
        assert_eq!(actual.len(), calls.len(), "{header}: {trace}");
        for ((command, expected), output) in calls.iter().zip(actual) {
            assert_eq!(output, *expected, "{header}: {command}");
        }
    }
}

struct Fill<'a> {
    gap: u8,
    invalidated: u8,
    shape: u8,
    filled: &'a str,
    reconciles: u8,
    candidates_read: u8,
    candidates: &'a str,
    batch: &'a str,
    confirmed: u8,
    answer: &'a str,
    next: u32,
    space: &'a str,
    page: &'a str,
    gone: &'a str,
    newest: u32,
    reopened: &'a str,
}

impl Fill<'_> {
    fn command(&self, prefix: &str) -> String {
        format!(
            "{prefix}:{}:{}:{}:{}:{}:{}:{}:{}:{}:{}:{}:{}:{}:{}:{}:{}",
            self.gap,
            self.invalidated,
            self.shape,
            self.filled,
            self.reconciles,
            self.candidates_read,
            self.candidates,
            self.batch,
            self.confirmed,
            self.answer,
            self.next,
            self.space,
            self.page,
            self.gone,
            self.newest,
            self.reopened
        )
    }
}

fn fill() -> Fill<'static> {
    Fill {
        gap: 0,
        invalidated: 0,
        shape: 1,
        filled: "6-22",
        reconciles: 0,
        candidates_read: 0,
        candidates: "-",
        batch: "-",
        confirmed: 0,
        answer: "8,12",
        next: 23,
        space: "0.0.0",
        page: "8,12",
        gone: "-",
        newest: 12,
        reopened: "-",
    }
}

#[test]
fn a_candidate_read_is_required_even_when_the_confirmation_batch_is_empty() {
    let confirming = Fill {
        reconciles: 1,
        candidates: "5,23",
        ..fill()
    };
    let commit = "fill:6-22:12/-:-/-";
    let a = confirming.command(commit);
    let b = Fill {
        candidates_read: 1,
        ..confirming
    }
    .command(commit);
    let c = Fill {
        candidates_read: 1,
        candidates: "5,6,22,23",
        batch: "6",
        confirmed: 1,
        ..confirming
    }
    .command(commit);
    let d = Fill {
        candidates_read: 1,
        candidates: "5,6,22,23",
        batch: "6,22",
        confirmed: 1,
        gone: "22",
        reopened: "5,6,22,23",
        ..confirming
    }
    .command(commit);
    check(&[(
        "direct",
        &[
            (&a, "guarded"),
            (&b, "applied[store(0.0.0,6-22,8,12);delete();close(0.0.0,6-22)]"),
            (&c, "guarded"),
            (&d, "applied[store(0.0.0,6-22,8,12);delete(22);close(0.0.0,6-22);hole(0.0.0,6-6);hole(0.0.0,22-22)]"),
        ],
    )]);
}

#[test]
fn a_gap_requires_invalidation_and_a_strictly_older_close_even_with_a_valid_page() {
    let ordinary = "fill:6-22:12/-:-/-";
    let signaled = Fill {
        invalidated: 1,
        ..fill()
    }
    .command(ordinary);
    let raced = Fill { gap: 1, ..fill() }.command(ordinary);
    let stale = Fill {
        gap: 1,
        invalidated: 1,
        ..fill()
    };
    let older = stale.command(ordinary);
    let boundary = Fill { next: 22, ..stale }.command(ordinary);
    let over_max = Fill {
        filled: "6-2147483648",
        ..fill()
    }
    .command("fill:6-2147483648:12/-:-/-");
    check(&[(
        "direct",
        &[
            (
                &signaled,
                "applied[store(0.0.0,6-22,8,12);delete();close(0.0.0,6-22)]",
            ),
            (&raced, "raced"),
            (
                &older,
                "stale[store(0.0.0,6-22,8,12);stale(8,12);close(0.0.0,6-22)]",
            ),
            (&boundary, "raced"),
            (&over_max, "guarded"),
        ],
    )]);
}

#[test]
fn a_thread_close_keeps_a_newer_store_window_and_raises_its_mark_over_the_actual_parts() {
    let read = Fill {
        filled: "9-20",
        space: "7.0.0",
        answer: "20,17",
        page: "20,17",
        newest: 18,
        ..fill()
    };
    let adjacent = read.command("fill:9-20:21/18-20:-/-");
    let empty_page = Fill {
        answer: "-",
        page: "-",
        ..read
    };
    let all_kept = empty_page.command("fill:9-20:22/9-20:-/-");
    let boundary = Fill {
        filled: "9-25",
        ..read
    };
    let uncovered = boundary.command("fill:9-25:25/21-24:-/-");
    let same_top = boundary.command("fill:9-25:18/21-24:-/-");
    check(&[(
        "direct",
        &[
            (&adjacent, "applied[store(7.0.0,9-20,20,17);delete();close(7.0.0,9-20);mark(7,20,9-20)]"),
            (&all_kept, "applied[store(7.0.0,9-20,);delete()]"),
            (&uncovered, "applied[store(7.0.0,9-25,20,17);delete();close(7.0.0,9-20);close(7.0.0,25-25);mark(7,20,9-20,25-25)]"),
            (&same_top, "applied[store(7.0.0,9-25,20,17);delete();close(7.0.0,9-25);mark(7,20,9-25)]"),
        ],
    )]);
}

#[test]
fn reset_passes_distinguish_equal_anchors_newer_rows_and_first_channel_storage() {
    check(&[(
        "direct",
        &[
            (
                "reset:28:29:29:past:24:25,24",
                "[all(1-2147483646)]/[upper(25,24)]/[]/[]/[]",
            ),
            (
                "reset:25:25:-:at:24:25,24",
                "[all(1-2147483646)]/[upper(25,24)]/[]/[]/[close(0.0.0,25-2147483646)]",
            ),
            (
                "reset:28:26:26:at:24:25,24",
                "[all(1-2147483646)]/[upper(25,24)]/[]/[]/[]",
            ),
            (
                "reset:28:25:-:at:24:25,24",
                "[all(1-2147483646)]/[upper(25,24)]/[]/[]/[close(0.0.0,25-2147483646);anchor(25)]",
            ),
            (
                "reset:-:-:-:moved:24:25,24:1:0",
                "[all(1-2147483646)]/[upper(25,24)]/[]/[anchor(24)]/[]",
            ),
            (
                "reset:-:20:-:moved:24:25,24:1:1",
                "[all(1-2147483646)]/[upper(25,24)]/[]/[anchor(24)]/[invalidate]",
            ),
            (
                "reset:25:25:25:chat:0:-:1",
                "[all(1-2147483646);drop]/[]/[]/[anchor(25)]/[]",
            ),
            (
                "reset:25:25:25:chat:0:-:0",
                "[all(1-2147483646);drop]/[]/[received(25)]/[]/[]",
            ),
            (
                "reset:-:-:-:chat:0:-:1",
                "[all(1-2147483646);drop]/[]/[]/[]/[]",
            ),
        ],
    )]);
}

#[test]
fn previous_state_and_dialog_tops_keep_boundary_holes_and_monotonic_anchors() {
    check(&[(
        "direct",
        &[
            ("previous:10:9:10", "[anchor(10)]"),
            ("previous:10:10:10", "[]"),
            (
                "previous:10:-:11",
                "[all(10-10);hole(0.1024.0,1-10);anchor(11)]",
            ),
            (
                "previous:2147483646:19:0",
                "[all(2147483646-2147483646);hole(0.1024.0,1-2147483646)]",
            ),
            ("previous:2147483647:19:0", "[]"),
            ("top:-:19:18:1:0", "[upper(18);hole(0.0.0,19-2147483646)]"),
            ("top:-:19:18:0:1", "[upper(18);all(1-17);anchor(18)]"),
            ("top:21:-:18:0:1", "[upper(18)]"),
        ],
    )]);
}

#[test]
fn a_confirming_fill_waits_for_its_real_plan_while_background_wants_stay_held() {
    let read = Fill {
        filled: "6-11",
        reconciles: 1,
        candidates_read: 1,
        candidates: "7,9,10",
        batch: "7,9",
        confirmed: 1,
        answer: "8,11",
        page: "8,11",
        ..fill()
    };
    let commit = read.command("write:3:12/-:-/-");
    check(&[(
        "flow;main:125:41:1000:750;1000:20:30",
        &[
            ("stored:1", "[]"),
            ("chain:1", "[more]"),
            ("run", "[hold;wake(-,1030)]"),
            ("history:2:want:preload:82/-/0/40/45/4/0.0.0.0.0.0", "[]"),
            ("history:3:want:preload:83/-/0/50/55/4/0.0.0.0.0.0", "[]"),
            ("history:4:drop:preload:83/-/0/50/55/4/0.0.0.0.0.0", "[]"),
            ("history:5:want:view:81/-/0/6/20/10/0.0.0.1.0.0", "[more]"),
            ("run", "[send(0,81/-/0/6-20/10,5,-10,10,21,5,6-20)]"),
            ("history:6:page:0:90:8,11:-:-:0", "[more]"),
            ("run", "[candidates(1,81/-/0/6-20/10,6-11,90,8,11)]"),
            ("history:7:candidates:1:7,9", "[more]"),
            ("run", "[confirm(2,81/-/0/6-20/10,90,7,9)]"),
            (&commit, "no-plan"),
            ("history:8:confirmed:1:9", "[more]"),
            ("run", "[]"),
            (
                "state",
                "true/true/1/3;run=2/view/confirming/6-11/90/0;wait=;pause=",
            ),
            ("history:9:confirmed:2:9", "[more]"),
            ("run", "[commit(3,81/-/0/6-20/10,6-11,90,9)]"),
            (&commit, "guarded"),
            ("history:10:done:3:guarded", "[more]"),
            ("run", "[wake(20020,1030)]"),
            ("state", "true/true/1/5;run=;wait=;pause=81/-/0/6-20/10/4"),
            ("wake:1001:21:1030", "[more;wake(20020,-)]"),
            (
                "run",
                "[release(true);offer(preload,82/-/0/40-45/4);released(true)]",
            ),
            (
                "history:11:want:preload:82/-/0/40/45/4/0.0.0.0.0.0",
                "[more]",
            ),
            ("run", "[send(5,82/-/0/40-45/4,39,-4,4,46,39,40-45)]"),
            (
                "state",
                "true/false/0/6;run=5/preload/request/0;wait=;pause=81/-/0/6-20/10/4",
            ),
        ],
    )]);
}

#[test]
fn a_raced_commit_backs_off_then_a_stale_channel_write_marks_only_retained_rows() {
    let read = Fill {
        gap: 1,
        filled: "23-30",
        space: "7.0.0",
        answer: "28,23",
        page: "23",
        next: 31,
        newest: 24,
        ..fill()
    };
    let raced = read.command("write:1:31/29-29:-/-");
    let stale = Fill {
        invalidated: 1,
        ..read
    }
    .command("write:4:31/29-29:-/-");
    check(&[(
        "flow;ext:125:41:1000:750;1000:20:5",
        &[
            ("history:1:want:thread:44/7/0/30/20/10/0.0.0.0.0.0", "[more]"),
            ("run", "[send(0,44/7/0/30-20/10,31,0,10,31,20,20-30)]"),
            ("history:2:page:0:97:28,23:-:-:0", "[more]"),
            ("run", "[commit(1,44/7/0/30-20/10,23-30,97,)]"),
            (&raced, "raced"),
            ("history:3:done:0:applied", "[more]"),
            ("run", "[]"),
            ("state", "true/false/0/2;run=1/thread/committing;wait=;pause="),
            ("history:4:done:1:raced", "[more]"),
            ("run", "[wake(220,-)]"),
            ("state", "true/false/0/3;run=;wait=44/7/0/30-20/10/2/1;pause="),
            ("wake:1199:219:5", "[]"),
            ("wake:1200:220:5", "[more;wake(-,-)]"),
            ("run", "[send(3,44/7/0/30-20/10,31,0,10,31,20,20-30)]"),
            ("history:5:page:3:98:28,23:-:-:0", "[more]"),
            ("run", "[commit(4,44/7/0/30-20/10,23-30,98,)]"),
            (&stale, "stale[store(7.0.0,23-30,23);stale(23);close(7.0.0,23-28);close(7.0.0,30-30);mark(7,28,23-28,30-30)]"),
            ("history:6:drop:thread:44/7/0/30/20/10/0.0.0.0.0.0", "[more]"),
            ("run", "[]"),
            ("history:7:done:4:applied", "[more]"),
            ("run", "[wake(20220,-)]"),
            ("state", "true/false/0/6;run=;wait=;pause=44/7/0/30-20/10/5"),
        ],
    )]);
}
