use serde_json::{json, Value};

const MAX: usize = 2 * 1024 * 1024;
const MAX_SHORT: usize = 1024 * 1024;

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-net_log", &[json!({"actions": actions})]);
    out[0].as_array().unwrap().clone()
}

fn digits(value: &str, separator: char) -> Vec<usize> {
    value
        .split(separator)
        .map(|part| {
            assert!(
                !part.is_empty() && part.bytes().all(|byte| byte.is_ascii_digit()),
                "{value}"
            );
            part.len()
        })
        .collect()
}

fn after_stamp(line: &str) -> &str {
    let (date, rest) = line.split_once(' ').unwrap();
    let (time, message) = rest.split_once(' ').unwrap();
    assert_eq!(digits(date, '-')[0], 4, "{line}");
    let (clock, milliseconds) = time.split_once('.').unwrap();
    assert_eq!(digits(clock, ':'), vec![2, 2, 2], "{line}");
    assert_eq!(milliseconds.len(), 3, "{line}");
    message
}

fn tagged<'a>(line: &'a str, tag: &str) -> &'a str {
    after_stamp(line.strip_prefix(&format!("[{tag}] ")).unwrap())
}

fn bytes(value: &Value) -> Vec<u8> {
    value
        .as_array()
        .unwrap()
        .iter()
        .map(|byte| byte.as_u64().unwrap() as u8)
        .collect()
}

fn lines(value: &Value) -> Vec<String> {
    let text = String::from_utf8(bytes(value)).unwrap();
    assert!(text.ends_with('\n'), "{text}");
    text.lines().map(str::to_owned).collect()
}

fn created(name: &str, prefix: &str) {
    let stamp = name
        .strip_prefix(prefix)
        .and_then(|rest| rest.strip_suffix(".txt"))
        .unwrap_or_else(|| panic!("{name}"));
    let (date, time) = stamp.split_once('_').unwrap();
    assert_eq!(digits(date, '-')[0], 4, "{name}");
    let (clock, milliseconds) = time.split_once('.').unwrap();
    assert_eq!(digits(clock, '-'), vec![2, 2, 2], "{name}");
    assert_eq!(milliseconds.len(), 3, "{name}");
}

fn names(value: &Value) -> Vec<String> {
    value
        .as_array()
        .unwrap()
        .iter()
        .map(|name| name.as_str().unwrap().to_owned())
        .collect()
}

fn entry(timestamp: f64, text: &[u8]) -> Vec<u8> {
    let mut data = 0xcadebabef00dcafe_u64.to_le_bytes().to_vec();
    data.extend((8 + text.len() as i32).to_le_bytes());
    data.extend(timestamp.to_le_bytes());
    data.extend_from_slice(text);
    data
}

fn events(value: &Value) -> Vec<(f64, String)> {
    serde_json::from_value(value.clone()).unwrap()
}

fn parsed(data: &[u8]) -> Vec<(f64, String)> {
    let mut rest = data;
    let mut entries = Vec::new();
    while !rest.is_empty() {
        assert_eq!(rest[..8], 0xcadebabef00dcafe_u64.to_le_bytes());
        let length = i32::from_le_bytes(rest[8..12].try_into().unwrap()) as usize;
        let timestamp = f64::from_le_bytes(rest[12..20].try_into().unwrap());
        let text = String::from_utf8(rest[20..12 + length].to_vec()).unwrap();
        entries.push((timestamp, text));
        rest = &rest[12 + length..];
    }
    entries
}

#[test]
fn lines_are_tagged_stamped_and_appended_to_one_file() {
    let trace = run(vec![
        json!(["log", "a", "Sync", "first"]),
        json!(["log", "a", "", "second"]),
        json!(["files", "a"]),
        json!(["read", "a", 0]),
        json!(["evaluations"]),
    ]);
    let files = names(&trace[0]);
    assert_eq!(files.len(), 1);
    created(&files[0], "log-");
    let written = lines(&trace[1]);
    assert_eq!(written.len(), 2);
    assert_eq!(tagged(&written[0], "Sync"), "first");
    assert_eq!(tagged(&written[1], ""), "second");
    assert_eq!(trace[2], 2);
}

#[test]
fn a_silent_logger_neither_builds_the_line_nor_writes_it() {
    let trace = run(vec![
        json!(["flags", "a", false, false]),
        json!(["log", "a", "Sync", "unused"]),
        json!(["sync", "a"]),
        json!(["files", "a"]),
        json!(["evaluations"]),
    ]);
    assert_eq!(trace, vec![json!([]), json!(0)]);
}

#[test]
fn tapped_tags_are_passed_on_even_when_nothing_is_written() {
    let trace = run(vec![
        json!(["flags", "a", false, false]),
        json!(["tap", "a", ["Count"]]),
        json!(["log", "a", "Count", "kept"]),
        json!(["log", "a", "Other", "dropped"]),
        json!(["tapped"]),
        json!(["evaluations"]),
        json!(["flags", "a", true, false]),
        json!(["log", "a", "Count", "both"]),
        json!(["tapped"]),
        json!(["evaluations"]),
        json!(["read", "a", 0]),
    ]);
    assert_eq!(trace[0], json!([["Count", "kept"]]));
    assert_eq!(trace[1], 1);
    assert_eq!(trace[2], json!([["Count", "kept"], ["Count", "both"]]));
    assert_eq!(trace[3], 2);
    let written = lines(&trace[4]);
    assert_eq!(written.len(), 1);
    assert_eq!(tagged(&written[0], "Count"), "both");
}

#[test]
fn console_lines_match_the_lines_written_to_the_file() {
    let trace = run(vec![
        json!(["flags", "a", true, true]),
        json!(["printed", ["log", "a", "Sync", "shown"]]),
        json!(["read", "a", 0]),
    ]);
    let printed = trace[0].as_str().unwrap();
    assert_eq!(tagged(printed.trim_end_matches('\n'), "Sync"), "shown");
    assert_eq!(String::from_utf8(bytes(&trace[1])).unwrap(), printed);
}

#[test]
fn network_logging_follows_whether_anything_listens() {
    let trace = run(vec![
        json!(["wire"]),
        json!(["toConsole", "a", true]),
        json!(["toFile", "a", false]),
        json!(["toConsole", "a", false]),
        json!(["toFile", "a", false]),
        json!(["toConsole", "a", true]),
        json!(["toFile", "a", true]),
        json!(["toConsole", "a", false]),
        json!(["toFile", "a", false]),
        json!(["toFile", "a", true]),
    ]);
    assert_eq!(
        trace,
        vec![
            json!(true),
            json!(true),
            json!(false),
            json!(false),
            json!(true),
            json!(true),
            json!(true),
            json!(false),
            json!(true),
        ]
    );
}

#[test]
fn a_new_logger_continues_the_newest_file_until_it_is_full() {
    let trace = run(vec![
        json!(["write", "a", "log-old.txt", 5]),
        json!(["write", "a", "log-new.txt", MAX - 1]),
        json!(["write", "a", "other.txt", 3]),
        json!(["log", "a", "T", "fills"]),
        json!(["pause", "a"]),
        json!(["log", "a", "T", "overflows"]),
        json!(["files", "a"]),
        json!(["size", "a", 0]),
        json!(["read", "a", 3]),
    ]);
    let files = names(&trace[0]);
    assert_eq!(files[..3], ["log-old.txt", "log-new.txt", "other.txt"]);
    assert_eq!(files.len(), 4);
    created(&files[3], "log-");
    assert_eq!(trace[1], 5);
    let written = lines(&trace[2]);
    assert_eq!(written.len(), 1);
    assert_eq!(tagged(&written[0], "T"), "overflows");
}

#[test]
fn a_full_newest_file_is_left_alone() {
    let trace = run(vec![
        json!(["write", "a", "log-full.txt", MAX]),
        json!(["log", "a", "T", "elsewhere"]),
        json!(["files", "a"]),
        json!(["size", "a", 0]),
        json!(["read", "a", 1]),
    ]);
    assert_eq!(names(&trace[0]).len(), 2);
    assert_eq!(trace[1], MAX);
    assert_eq!(tagged(&lines(&trace[2])[0], "T"), "elsewhere");
}

fn kept(prefix: &str, count: usize) -> Vec<String> {
    (0..count).map(|i| format!("{prefix}{i:02}.txt")).collect()
}

#[test]
fn the_oldest_log_is_removed_once_there_are_twenty() {
    for (count, first_kept) in [(19, 0), (20, 1)] {
        let mut actions: Vec<Value> = kept("log-", count)
            .iter()
            .map(|name| json!(["write", "a", name, 2]))
            .collect();
        actions.push(json!(["log", "a", "T", "x"]));
        actions.push(json!(["files", "a"]));
        let trace = run(actions);
        assert_eq!(names(&trace[0]), kept("log-", count)[first_kept..]);
    }
}

#[test]
fn logs_are_collected_oldest_first_from_the_chosen_directory() {
    let trace = run(vec![
        json!(["write", "a", "log-b.txt", 1]),
        json!(["write", "a", "log-a.txt", 1]),
        json!(["write", "a", "critlog-c.txt", 1]),
        json!(["write", "a", "notes.txt", 1]),
        json!(["write", "elsewhere", "log-z.txt", 1]),
        json!(["collect", "a", null]),
        json!(["collect", "a", "elsewhere"]),
        json!(["collectAt", "a", "elsewhere"]),
        json!(["collect", "a", "missing"]),
        json!(["collectAt", "a", "missing"]),
        json!(["collectShortFiles", "a"]),
        json!(["collectShortFiles", "empty"]),
    ]);
    let elsewhere = json!([["log-z.txt", "elsewhere", "log-z.txt"]]);
    assert_eq!(
        trace,
        vec![
            json!([
                ["log-b.txt", "a", "log-b.txt"],
                ["log-a.txt", "a", "log-a.txt"]
            ]),
            elsewhere.clone(),
            elsewhere,
            json!([]),
            json!([]),
            json!([["critlog-c.txt", "a", "critlog-c.txt"]]),
            json!([]),
        ]
    );
}

#[test]
fn short_lines_are_stored_as_marked_binary_records() {
    let trace = run(vec![
        json!(["short", "a", "T", "one"]),
        json!(["short", "a", "T", "caf\u{e9}"]),
        json!(["files", "a"]),
        json!(["read", "a", 0]),
        json!(["collectShort", "a"]),
    ]);
    let files = names(&trace[0]);
    assert_eq!(files.len(), 1);
    created(&files[0], "critlog-");
    let records = parsed(&bytes(&trace[1]));
    let texts: Vec<&str> = records.iter().map(|record| record.1.as_str()).collect();
    assert_eq!(texts, ["one", "caf\u{e9}"]);
    assert!(records[0].0 > 1.7e9 && records[1].0 >= records[0].0);
    let collected = events(&trace[2]);
    assert_eq!(collected.len(), 2);
    for (collected, stored) in collected.iter().zip(records.iter().rev()) {
        assert_eq!(collected.1, stored.1);
        assert!((collected.0 - stored.0).abs() < 0.001);
    }
}

#[test]
fn damaged_short_records_are_skipped_and_newest_entries_come_first() {
    let older = [
        entry(1.0, b"one"),
        b"noise".to_vec(),
        entry(2.0, b"two"),
        0xcadebabef00dcafe_u64.to_le_bytes().to_vec(),
        100_000_i32.to_le_bytes().to_vec(),
        0.0_f64.to_le_bytes().to_vec(),
        entry(3.0, b"three"),
        0xcadebabef00dcafe_u64.to_le_bytes().to_vec(),
        (-1_i32).to_le_bytes().to_vec(),
        0.0_f64.to_le_bytes().to_vec(),
        entry(4.0, b"four"),
    ]
    .concat();
    let newer = [
        entry(5.0, &[0xff, 0xfe]),
        entry(6.0, b"six"),
        b"cut short".to_vec(),
    ]
    .concat();
    let trace = run(vec![
        json!(["write", "a", "critlog-1.txt", older]),
        json!(["write", "a", "critlog-2.txt", newer]),
        json!(["write", "a", "log-1.txt", entry(9.0, b"not short")]),
        json!(["collectShort", "a"]),
    ]);
    let expected = [
        (6.0, "six"),
        (4.0, "four"),
        (3.0, "three"),
        (2.0, "two"),
        (1.0, "one"),
    ]
    .map(|(timestamp, text)| (timestamp, text.to_owned()));
    assert_eq!(events(&trace[0]), expected);
}

#[test]
fn only_the_thousand_newest_short_entries_are_returned() {
    let file = |from: usize, count: usize| -> Vec<u8> {
        (from..from + count)
            .flat_map(|i| entry(i as f64, b"e"))
            .collect()
    };
    let trace = run(vec![
        json!(["write", "a", "critlog-0.txt", file(0, 10)]),
        json!(["write", "a", "critlog-1.txt", file(10, 600)]),
        json!(["write", "a", "critlog-2.txt", file(610, 600)]),
        json!(["collectShort", "a"]),
    ]);
    let expected: Vec<(f64, String)> = (210..1210)
        .rev()
        .map(|i| (i as f64, "e".to_owned()))
        .collect();
    assert_eq!(events(&trace[0]), expected);
}

#[test]
fn a_new_logger_continues_the_newest_short_file_until_it_is_full() {
    let trace = run(vec![
        json!(["write", "a", "critlog-old.txt", 5]),
        json!(["write", "a", "critlog-new.txt", MAX_SHORT - 1]),
        json!(["short", "a", "T", "fills"]),
        json!(["pause", "a"]),
        json!(["short", "a", "T", "overflows"]),
        json!(["files", "a"]),
        json!(["read", "a", 2]),
        json!(["size", "a", 1]),
    ]);
    let files = names(&trace[0]);
    assert_eq!(files[..2], ["critlog-old.txt", "critlog-new.txt"]);
    assert_eq!(files.len(), 3);
    assert_eq!(parsed(&bytes(&trace[1]))[0].1, "overflows");
    assert_eq!(trace[2], MAX_SHORT - 1 + 25);
}

#[test]
fn the_oldest_short_log_is_removed_once_there_are_twenty() {
    for (count, first_kept) in [(19, 0), (20, 1)] {
        let mut actions: Vec<Value> = kept("critlog-", count)
            .iter()
            .map(|name| json!(["write", "a", name, 2]))
            .collect();
        actions.push(json!(["short", "a", "T", "x"]));
        actions.push(json!(["files", "a"]));
        let trace = run(actions);
        assert_eq!(names(&trace[0]), kept("critlog-", count)[first_kept..]);
    }
}

#[test]
fn a_full_newest_short_file_is_left_alone() {
    let trace = run(vec![
        json!(["write", "a", "critlog-full.txt", MAX_SHORT]),
        json!(["short", "a", "T", "elsewhere"]),
        json!(["files", "a"]),
        json!(["size", "a", 0]),
        json!(["read", "a", 1]),
    ]);
    assert_eq!(names(&trace[0]).len(), 2);
    assert_eq!(trace[1], MAX_SHORT);
    assert_eq!(parsed(&bytes(&trace[2]))[0].1, "elsewhere");
}

#[test]
fn postbox_and_api_messages_reach_both_logs_of_the_shared_logger() {
    let trace = run(vec![
        json!(["shared", "a"]),
        json!(["register"]),
        json!(["postbox", "from postbox"]),
        json!(["api", "from api"]),
        json!(["sync", "a"]),
        json!(["files", "a"]),
        json!(["read", "a", 0]),
        json!(["read", "a", 1]),
    ]);
    let files = names(&trace[0]);
    assert_eq!(files.len(), 2);
    let full = lines(&trace[1]);
    assert_eq!(tagged(&full[0], "Postbox"), "from postbox");
    assert_eq!(tagged(&full[1], "Api"), "from api");
    let short = parsed(&bytes(&trace[2]));
    let texts: Vec<&str> = short.iter().map(|record| record.1.as_str()).collect();
    assert_eq!(texts, ["from postbox", "from api"]);
}

#[test]
fn network_library_messages_are_written_under_their_domain() {
    let trace = run(vec![
        json!(["wire"]),
        json!(["shared", "a"]),
        json!(["register"]),
        json!(["gzip", [1, 2, 3, 4]]),
        json!(["files", "a"]),
        json!(["read", "a", 0]),
    ]);
    assert_eq!(trace[0], true);
    assert_eq!(names(&trace[1]).len(), 1);
    let written = lines(&trace[2]);
    assert_eq!(written.len(), 1);
    assert_eq!(
        tagged(&written[0], "MT"),
        "[MTGzip inflate() failed with error -3]"
    );
}

#[test]
fn trace_helpers_print_a_stamped_line() {
    let trace = run(vec![
        json!(["printed", ["trace1", "Domain", "async line"]]),
        json!(["printed", ["trace2", "sync line"]]),
    ]);
    let first = trace[0].as_str().unwrap().trim_end_matches('\n');
    let (date, rest) = first
        .strip_prefix("[Domain] ")
        .unwrap()
        .split_once(' ')
        .unwrap();
    let (time, message) = rest.split_once(' ').unwrap();
    assert_eq!(digits(date, '-')[0], 4);
    let (clock, milliseconds) = time.split_once('.').unwrap();
    assert_eq!(digits(clock, ':'), vec![2, 2, 10]);
    assert_eq!(milliseconds.len(), 3);
    assert_eq!(message, "async line");
    let second = trace[1].as_str().unwrap().trim_end_matches('\n');
    let (date, rest) = second.split_once(' ').unwrap();
    let (time, message) = rest.split_once(' ').unwrap();
    assert_eq!(digits(date, '-')[0], 4);
    assert_eq!(digits(time, ':'), vec![2, 2, 3]);
    assert_eq!(message, "sync line");
}
