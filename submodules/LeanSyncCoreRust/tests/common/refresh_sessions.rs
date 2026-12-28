use super::refresh_rules::RULES;

#[derive(Clone, Copy, Default)]
struct Entry {
    due: bool,
    running: Option<u32>,
    expired: bool,
    failures: u32,
    timer: Option<u32>,
}

#[derive(Clone, Copy, PartialEq)]
enum Kind {
    Request,
    Lease,
    Retry,
    Period,
}

#[derive(Clone, Copy)]
enum Action {
    Launch(bool),
    Due(usize),
    Reset,
    Hold(bool),
    Answer(u32, Option<u32>),
    Fail(u32),
    Tick(u32),
}

use Action::*;
use Kind::*;

struct Seed(u64);
impl Seed {
    fn draw(&mut self, limit: usize) -> usize {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (self.0 >> 33) as usize % limit
    }

    fn action(&mut self, pending: &[(u32, Kind)], delivered: &[u32]) -> Action {
        let roll = self.draw(100);
        match roll {
            26..86 => {
                let wanted = match roll {
                    26..52 => Request,
                    52..64 => Retry,
                    64..76 => Lease,
                    _ => Period,
                };
                let tokens: Vec<_> = pending
                    .iter()
                    .filter(|(_, k)| *k == wanted)
                    .map(|p| p.0)
                    .collect();
                if !tokens.is_empty() {
                    let token = tokens[self.draw(tokens.len())];
                    return if wanted == Request {
                        match self.draw(5) {
                            0 => Fail(token),
                            1 => Answer(token, Some(7200000)),
                            _ => Answer(token, None),
                        }
                    } else {
                        Tick(token)
                    };
                }
            }
            86..96 if !delivered.is_empty() => {
                let token = delivered[self.draw(delivered.len())];
                return match self.draw(3) {
                    0 => Answer(token, None),
                    1 => Fail(token),
                    _ => Tick(token),
                };
            }
            96.. => return Answer(1000000 + self.draw(3) as u32, None),
            _ => {}
        }
        match self.draw(10) {
            0 => Launch(self.draw(3) == 0),
            1 => Reset,
            2 => Hold(self.draw(3) == 0),
            _ => Due([0, 1, 2, 3, 4, 5, 6, 10, 12, 48][self.draw(10)]),
        }
    }
}

#[derive(Clone)]
struct Session {
    entries: Vec<Entry>,
    launched: bool,
    held: bool,
    next: u32,
    pending: Vec<(u32, Kind)>,
    delivered: Vec<u32>,
    commands: Vec<String>,
    expected: Vec<String>,
}

impl Session {
    fn timer(&mut self, index: usize, millis: u64, effects: &mut Vec<String>) {
        let t = self.next;
        self.next += 1;
        self.entries[index].timer = Some(t);
        self.pending
            .push((t, if millis <= 5000 { Retry } else { Period }));
        effects.push(format!("timer:{t}:{millis}"));
    }

    fn step(&mut self, action: Action) {
        let mut effects = vec![];
        let mut touched = Vec::new();
        if let Answer(token, _) | Fail(token) | Tick(token) = action {
            if self.pending.iter().any(|p| p.0 == token) {
                self.delivered.insert(0, token);
                self.pending.retain(|p| p.0 != token);
            }
        }
        let input = match action {
            Launch(held) => {
                self.launched = true;
                self.held = held;
                for entry in &mut self.entries {
                    entry.due = true;
                }
                if held { "launch:held" } else { "launch:open" }.to_owned()
            }
            Reset => {
                for (entry, rule) in self.entries.iter_mut().zip(RULES) {
                    entry.due |= rule.2;
                }
                "reset".to_owned()
            }
            Hold(on) => {
                self.held = on;
                if on { "hold:on" } else { "hold:off" }.to_owned()
            }
            Due(i) => {
                self.entries[i].due = true;
                touched.push(i);
                format!("due:{}", RULES[i].0)
            }
            Answer(t, _) | Fail(t) => {
                if let Some(i) = self.entries.iter().position(|e| e.running == Some(t)) {
                    touched.push(i);
                    let entry = &mut self.entries[i];
                    entry.running = None;
                    entry.expired = false;
                    if let Answer(_, period) = action {
                        entry.failures = 0;
                        if let Some(ms) = period.map(u64::from).or(RULES[i].1) {
                            self.timer(i, ms, &mut effects);
                        }
                    } else {
                        entry.failures += 1;
                        let delay = u64::from(entry.failures.min(25)) * 200;
                        self.timer(i, delay, &mut effects);
                    }
                }
                match action {
                    Answer(_, Some(ms)) => format!("answer:{t}:{ms}"),
                    Answer(_, None) => format!("answer:{t}:default"),
                    _ => format!("fail:{t}"),
                }
            }
            Tick(t) => {
                if let Some(i) = self.entries.iter().position(|e| e.timer == Some(t)) {
                    touched.push(i);
                    self.entries[i].due = true;
                    self.entries[i].timer = None;
                } else if let Some(i) = self.entries.iter().position(|e| e.running == Some(t)) {
                    touched.push(i);
                    self.entries[i].expired = true;
                }
                format!("tick:{t}")
            }
        };
        let mut active = self
            .entries
            .iter()
            .filter(|e| e.running.is_some() && !e.expired)
            .count();
        if self.launched && !self.held {
            for (i, e) in self.entries.iter_mut().enumerate() {
                if active == 4 {
                    break;
                }
                if !e.due || e.running.is_some() {
                    continue;
                }
                let t = self.next;
                self.next += 1;
                e.running = Some(t);
                e.due = false;
                active += 1;
                touched.push(i);
                self.pending.extend([(t, Request), (t, Lease)]);
                effects.push(format!("send:{t}:{}:{}", RULES[i].0, RULES[i].3 as u8));
                effects.push(format!("timer:{t}:30000"));
            }
        }
        self.commands.extend([input, "state".into()]);
        self.expected.push(if effects.is_empty() {
            "-".into()
        } else {
            effects.join("+")
        });
        self.expected.push(format!(
            "state:{}:{}:{}:{}:{}:{}",
            self.launched as u8,
            self.held as u8,
            self.next,
            self.entries.iter().filter(|e| e.running.is_some()).count(),
            active,
            self.entries.iter().filter(|e| e.due).count()
        ));
        touched.sort_unstable();
        touched.dedup();
        for i in touched {
            let name = RULES[i].0;
            let e = self.entries[i];
            let token = |t: Option<u32>| t.map_or_else(|| "-".into(), |n| n.to_string());
            self.commands.push(format!("inspect:{name}"));
            self.expected.push(format!(
                "entry:{name}:{}:{}:{}:{}:{}",
                e.due as u8,
                token(e.running),
                e.failures,
                token(e.timer),
                e.expired as u8
            ));
        }
    }

    fn divergent(&self) -> bool {
        self.entries
            .iter()
            .any(|e| e.timer.is_some() && e.failures > 0 && (e.due || e.running.is_some()))
    }
}

pub fn generate() -> (Vec<(String, String)>, Vec<Vec<usize>>) {
    let mut masks = vec![vec![]; 100];
    let mut cases = vec![];
    for seed in 1..=100 {
        for reconstruct in [false, true] {
            let mut rng = Seed(seed);
            let mut state = Session {
                entries: vec![Entry::default(); RULES.len()],
                launched: false,
                held: true,
                next: 0,
                pending: vec![],
                delivered: vec![],
                commands: vec![],
                expected: vec![],
            };
            for step in 0..40 {
                let action = rng.action(&state.pending, &state.delivered);
                let mut after = state.clone();
                after.step(action);
                if reconstruct && after.divergent() {
                    masks[seed as usize - 1].push(step);
                    cases.push((after.commands.join(","), after.expected.join("|")));
                    state.step(Tick(2000000));
                } else {
                    state = after;
                }
            }
            cases.push((state.commands.join(","), state.expected.join("|")));
        }
    }
    (cases, masks)
}
