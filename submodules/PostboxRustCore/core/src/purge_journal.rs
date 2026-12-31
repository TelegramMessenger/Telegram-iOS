use std::collections::BTreeSet;
use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::iter::Peekable;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::str::Chars;
use std::sync::{Mutex, MutexGuard, PoisonError};

use postbox_sqlite::system::process_start;

use crate::media_content::{random_name, replace_file};

static LIVE_INSTANCES: Mutex<BTreeSet<String>> = Mutex::new(BTreeSet::new());

fn live_instances() -> MutexGuard<'static, BTreeSet<String>> {
    LIVE_INSTANCES.lock().unwrap_or_else(PoisonError::into_inner)
}

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
struct Entry {
    name: String,
    instance: String,
    process: i32,
    started: i64,
}

enum Field {
    Text(String),
    Number(i64),
}

fn parse_unit(characters: &mut Peekable<Chars>) -> Option<u16> {
    let digits: String = characters.by_ref().take(4).collect();
    let is_unit = digits.len() == 4 && digits.bytes().all(|byte| byte.is_ascii_hexdigit());
    is_unit.then(|| u16::from_str_radix(&digits, 16).ok()).flatten()
}

fn parse_text(characters: &mut Peekable<Chars>) -> Option<String> {
    let mut text = String::new();
    loop {
        let character = match characters.next()? {
            '"' => return Some(text),
            '\\' => match characters.next()? {
                'b' => '\u{8}',
                'f' => '\u{c}',
                'n' => '\n',
                'r' => '\r',
                't' => '\t',
                'u' => {
                    let mut units = vec![parse_unit(characters)?];
                    if (0xd800..0xdc00).contains(&units[0]) {
                        characters.next_if_eq(&'\\')?;
                        characters.next_if_eq(&'u')?;
                        units.push(parse_unit(characters)?);
                    }
                    text.push_str(&String::from_utf16(&units).ok()?);
                    continue;
                }
                character @ ('"' | '\\' | '/') => character,
                _ => return None,
            },
            character => character,
        };
        text.push(character);
    }
}

fn parse_fields(line: &str) -> Option<Vec<Field>> {
    let mut characters = line.trim().strip_prefix('[')?.strip_suffix(']')?.chars().peekable();
    let mut fields = Vec::new();
    loop {
        while characters.next_if(char::is_ascii_whitespace).is_some() {}
        fields.push(if characters.next_if_eq(&'"').is_some() {
            Field::Text(parse_text(&mut characters)?)
        } else {
            let is_digit = |character: &char| character.is_ascii_digit() || *character == '-';
            Field::Number(std::iter::from_fn(|| characters.next_if(is_digit)).collect::<String>().parse().ok()?)
        });
        while characters.next_if(char::is_ascii_whitespace).is_some() {}
        match characters.next() {
            None => return Some(fields),
            Some(',') => {}
            Some(_) => return None,
        }
    }
}

impl Entry {
    fn parse(line: &str) -> Option<Self> {
        let mut fields = parse_fields(line)?.into_iter();
        let fields = [fields.next(), fields.next(), fields.next(), fields.next(), fields.next()];
        let (name, process, started, instance) = match fields {
            [Some(Field::Text(name)), None, ..] => (name, 0, 0, String::new()),
            [Some(Field::Text(name)), Some(Field::Number(process)), Some(Field::Text(instance)), None, _] => {
                (name, process, 0, instance)
            }
            [Some(Field::Text(name)), Some(Field::Number(process)), Some(Field::Number(started)), Some(Field::Text(instance)), None] => {
                (name, process, started, instance)
            }
            _ => return None,
        };
        Some(Self { name, instance, process: i32::try_from(process).unwrap_or(0), started })
    }

    fn write(&self, text: &mut String) {
        let quoted = |text: &str| {
            let quote = |character: char| match character {
                '"' | '\\' => format!("\\{character}"),
                '\0'..='\u{1f}' => format!("\\u{:04x}", u32::from(character)),
                _ => character.to_string(),
            };
            format!("\"{}\"", text.chars().map(quote).collect::<String>())
        };
        let (name, instance) = (quoted(&self.name), quoted(&self.instance));
        *text += &format!("[{name},{},{},{instance}]\n", self.process, self.started);
    }

    fn is_abandoned(&self) -> bool {
        if self.process <= 0 || self.started == 0 || process_start(self.process) != Some(self.started) {
            return true;
        }
        self.process as u32 == std::process::id() && !live_instances().contains(&self.instance)
    }
}

pub struct PurgeJournal {
    folder: PathBuf,
    path: PathBuf,
    process: i32,
    started: i64,
    instance: String,
    lock: Mutex<()>,
}

impl Drop for PurgeJournal {
    fn drop(&mut self) {
        live_instances().remove(&self.instance);
    }
}

impl PurgeJournal {
    pub fn new(folder: &Path) -> Self {
        let process = std::process::id() as i32;
        let instance = random_name();
        live_instances().insert(instance.clone());
        Self {
            folder: folder.to_owned(),
            path: folder.join("pending"),
            process,
            started: process_start(process).unwrap_or(0),
            instance,
            lock: Mutex::default(),
        }
    }

    pub fn abandoned(&self) -> BTreeSet<String> {
        let mut names = BTreeSet::new();
        if self.path.exists() {
            self.update(|entries| {
                names.extend(entries.iter().filter(|entry| entry.is_abandoned()).map(|entry| entry.name.clone()));
            });
        }
        names
    }

    pub fn add(&self, names: &BTreeSet<String>) {
        if names.is_empty() {
            return;
        }
        let entry = |name: &String| Entry {
            name: name.clone(),
            instance: self.instance.clone(),
            process: self.process,
            started: self.started,
        };
        self.update(|entries| entries.extend(names.iter().map(entry)));
    }

    pub fn remove(&self, names: &BTreeSet<String>, including_abandoned: bool, is_removed: impl Fn(&str) -> bool) {
        if names.is_empty() {
            return;
        }
        let is_kept = |entry: &Entry| {
            let is_ours = entry.instance == self.instance || including_abandoned && entry.is_abandoned();
            !(names.contains(&entry.name) && is_ours && is_removed(&entry.name))
        };
        self.update(|entries| entries.retain(is_kept));
    }

    fn update(&self, change: impl FnOnce(&mut BTreeSet<Entry>)) {
        let _guard = self.lock.lock().unwrap_or_else(PoisonError::into_inner);
        let _ = fs::create_dir_all(&self.folder);
        let mut options = OpenOptions::new();
        let file = options.write(true).create(true).truncate(false).mode(0o600).open(self.folder.join("pending.lock"));
        let _lock = file.ok().filter(|file: &File| file.lock().is_ok());
        let bytes = fs::read(&self.path).unwrap_or_default();
        let lines: Vec<_> = match std::str::from_utf8(&bytes) {
            Ok(text) => text.split('\n').filter(|line| !line.is_empty()).map(Entry::parse).collect(),
            Err(_) => vec![None],
        };
        let is_damaged = lines.iter().any(Option::is_none);
        let stored: BTreeSet<_> = lines.into_iter().flatten().collect();
        let mut entries = stored.clone();
        change(&mut entries);
        if entries == stored && !is_damaged {
            return;
        }
        if entries.is_empty() {
            let _ = fs::remove_file(&self.path);
            return;
        }
        let mut text = String::new();
        entries.iter().for_each(|entry| entry.write(&mut text));
        let _ = replace_file(&self.path, |file| file.write_all(text.as_bytes()));
    }
}
