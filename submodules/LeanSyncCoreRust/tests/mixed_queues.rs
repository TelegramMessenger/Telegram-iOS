mod common;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum Request {
    Fill(&'static str, u32, u32),
    Read(&'static str, u32),
    Confirm(&'static [&'static str]),
}

use Request::{Confirm, Fill, Read};

impl Request {
    fn enqueue(self) -> String {
        match self {
            Fill(key, lo, hi) => format!("fill/{key}/{lo}/{hi}"),
            Read(key, version) => format!("read/{key}/{version}"),
            Confirm(_) => unreachable!("confirmations arrive through visibility timers"),
        }
    }

    fn send(self, token: u32) -> String {
        match self {
            Fill(key, lo, hi) => format!("{token}/F[{key},{lo},{hi}]"),
            Read(key, version) => format!("{token}/R[{key},{version}]"),
            Confirm(keys) => format!("{token}/C[{}]", keys.join(",")),
        }
    }

    fn commit(self, token: u32) -> String {
        match self {
            Fill(key, lo, hi) => format!("{token}/filled[{key},{lo},{hi}]=payload"),
            Read(key, version) => format!("{token}/read[{key},{version}]=payload"),
            Confirm(keys) => format!("{token}/confirmed[{}]=payload", keys.join(",")),
        }
    }

    fn queued(self) -> String {
        match self {
            Fill(key, lo, hi) => format!("F[{key},{lo},{hi}]"),
            Read(key, version) => format!("R[{key},{version}]"),
            Confirm(keys) => keys.join(","),
        }
    }
}

#[derive(Default)]
struct History(Vec<(String, String)>);

impl History {
    fn expect(&mut self, input: impl Into<String>, observation: impl Into<String>) {
        self.0.push((input.into(), observation.into()));
    }

    fn queue(&mut self, wants: &[Request]) {
        let entries: Vec<_> = wants.iter().map(|want| want.queued()).collect();
        self.expect("queue", entries.join(","));
    }

    fn dispatch(&mut self, input: impl Into<String>, token: u32, next: Option<Request>) {
        self.expect(input, next.map_or_else(String::new, |job| job.send(token)));
    }

    fn complete(&mut self, active: (u32, Request), token: u32, next: Option<Request>) {
        self.expect(format!("ok/{}/payload", active.0), active.1.commit(token));
        self.dispatch(format!("done/{token}/-/-"), token + 1, next);
    }

    fn drain(
        &mut self,
        mut active: (u32, Request),
        mut token: u32,
        mut queued: Vec<Request>,
        dispatch_order: &[Request],
    ) -> u32 {
        for &next in dispatch_order {
            self.complete(active, token, Some(next));
            remove_dispatched(&mut queued, next);
            self.queue(&queued);
            active = (token + 1, next);
            token += 2;
        }
        self.complete(active, token, None);
        self.queue(&[]);
        token + 1
    }
}

fn remove_dispatched(queue: &mut Vec<Request>, job: Request) {
    queue.retain(|want| match (job, *want) {
        (Confirm(batch), Confirm(keys)) => !keys.iter().all(|key| batch.contains(key)),
        _ => *want != job,
    });
}

fn assert_histories(histories: &[History]) {
    let scripts: Vec<_> = histories
        .iter()
        .map(|history| {
            history
                .0
                .iter()
                .map(|(input, _)| input.as_str())
                .collect::<Vec<_>>()
                .join(";")
        })
        .collect();
    let inputs: Vec<_> = scripts.iter().map(String::as_str).collect();
    let outputs = common::run("CounterBoundaryCalls", &inputs);
    for ((history, script), output) in histories.iter().zip(scripts).zip(outputs) {
        let rows: Vec<_> = output.split(';').collect();
        assert_eq!(rows.len(), history.0.len(), "{script}");
        for (index, ((input, expected), actual)) in history.0.iter().zip(rows).enumerate() {
            assert_eq!(actual, expected, "step {} ({input}) in {script}", index + 1);
        }
    }
}

fn permutations<T: Copy, const N: usize>(values: [T; N]) -> Vec<[T; N]> {
    let mut orders = vec![values];
    for index in 1..N {
        orders = orders
            .into_iter()
            .flat_map(|order| {
                (0..=index).map(move |position| {
                    let mut next = order;
                    next.swap(index, position);
                    next
                })
            })
            .collect();
    }
    orders
}

const BLOCKERS: [Request; 3] = [Fill("r.10.0", 1, 9), Read("r.10.0", 10), Fill("m.40", 2, 8)];

fn saturated() -> History {
    let mut history = History::default();
    for (token, blocker) in (0..3).zip(BLOCKERS) {
        history.expect(blocker.enqueue(), blocker.send(token));
    }
    history
}

#[test]
fn saturated_counters_drain_mixed_wants_by_priority_and_fifo() {
    let fills = [Fill("p.20", 7, 49), Fill("p.21", 8, 51)];
    let reads = [Read("p.20", 22), Read("m.22", 31)];
    let arrivals = [
        Confirm(&["p.20"]),
        Confirm(&["m.50.8"]),
        Confirm(&["r.60.0"]),
        Confirm(&["p.50.9"]),
        Confirm(&["m.61"]),
    ];
    let confirmations = [
        Confirm(&["m.50.8", "p.50.9"]),
        Confirm(&["r.60.0"]),
        Confirm(&["p.20", "m.61"]),
    ];
    let visible = arrivals.map(Request::queued).join(",");
    let arrivals_and_wants = [
        Some(fills[0]),
        Some(fills[1]),
        Some(reads[0]),
        Some(reads[1]),
        None,
    ];
    let mut histories = Vec::new();
    for arrival_order in permutations(arrivals_and_wants) {
        let mut dispatch_order: Vec<_> = arrival_order.into_iter().flatten().collect();
        dispatch_order.sort_by_key(|want| reads.contains(want));
        dispatch_order.extend(confirmations);
        for (arrival_timer, stale_timer) in [(3, 4), (4, 3)] {
            let mut history = saturated();
            let mut queued = Vec::new();
            for event in arrival_order {
                if let Some(want) = event {
                    history.expect(want.enqueue(), "");
                    queued.push(want);
                } else {
                    history.expect(format!("show/{visible}"), "3/timer/300+4/timer/1000");
                    history.expect(format!("fire/{arrival_timer}"), "");
                    history.expect(format!("fire/{stale_timer}"), "");
                    queued.extend(arrivals);
                }
                history.queue(&queued);
            }
            let token = history.drain((0, BLOCKERS[0]), 5, queued, &dispatch_order);
            history.complete((1, BLOCKERS[1]), token, None);
            history.complete((2, BLOCKERS[2]), token + 1, None);
            history.expect("waiting", "");
            histories.push(history);
        }
    }
    assert_histories(&histories);
}

#[test]
fn retry_expiry_read_replacement_and_capacity_release_compose_in_every_order() {
    #[derive(Clone, Copy)]
    enum Event {
        ReplaceRead,
        RetryTimer,
        ReleaseSlot,
    }
    use Event::{ReleaseSlot, ReplaceRead, RetryTimer};

    let original_read = BLOCKERS[1];
    let replacement = Read("r.10.0", 11);
    let other_read = Read("p.20", 22);
    let other_fill = Fill("p.20", 7, 49);
    let topic = Confirm(&["r.10.0"]);
    let chat = Confirm(&["p.20"]);
    let mut histories = Vec::new();

    for order in permutations([ReplaceRead, RetryTimer, ReleaseSlot]) {
        let first_read = match order {
            [RetryTimer, ReleaseSlot, ReplaceRead] => original_read,
            _ => other_read,
        };
        for partial in [false, true] {
            let mut history = saturated();
            history.expect("show/r.10.0,p.20", "3/timer/300+4/timer/1000");
            history.expect("fire/3", "");
            history.expect("fail/1", format!("5/timer/200+{}", topic.send(6)));
            history.expect(other_read.enqueue(), "");
            history.expect(other_fill.enqueue(), "");
            history.queue(&[chat, original_read, other_read, other_fill]);
            history.complete((2, BLOCKERS[2]), 7, Some(other_fill));
            history.expect("ok/8/payload", other_fill.commit(9));
            let mut queued = vec![chat, original_read, other_read];
            let mut retry = "R:r.10.0=5/1";
            history.expect("waiting", retry);

            for event in order {
                match event {
                    ReplaceRead => {
                        history.expect(replacement.enqueue(), "");
                        remove_dispatched(&mut queued, original_read);
                        queued.push(replacement);
                    }
                    RetryTimer => {
                        history.expect("fire/5", "");
                        retry = "R:r.10.0=-/1";
                    }
                    ReleaseSlot => {
                        history.dispatch("done/9/-/-", 10, Some(first_read));
                        remove_dispatched(&mut queued, first_read);
                    }
                }
                history.queue(&queued);
                history.expect("waiting", retry);
            }

            history.expect("fire/5", "");
            history.expect("ok/1/stale", "");
            history.expect("done/10/-/-", "");
            history.expect("ok/10/payload", first_read.commit(11));
            let mut reads = if first_read == original_read {
                vec![other_read, replacement]
            } else {
                vec![replacement]
            };
            if partial && first_read == other_read {
                reads.push(other_read);
                queued.push(other_read);
            }
            history.dispatch(
                if partial { "more/11" } else { "done/11/-/-" },
                12,
                Some(reads[0]),
            );
            remove_dispatched(&mut queued, reads[0]);
            history.queue(&queued);
            history.expect(
                "waiting",
                if first_read == original_read {
                    ""
                } else {
                    retry
                },
            );

            let active = (12, reads.remove(0));
            reads.push(chat);
            let token = history.drain(active, 13, queued, &reads);
            history.complete((0, BLOCKERS[0]), token, None);
            history.complete((6, topic), token + 1, None);
            history.expect("waiting", "");
            histories.push(history);
        }
    }
    assert_histories(&histories);
}
