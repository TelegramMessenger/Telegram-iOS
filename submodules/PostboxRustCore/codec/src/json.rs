use std::fmt;

const DEEPEST: usize = 512;

#[derive(Clone, PartialEq, Debug)]
pub enum Json {
    Null,
    Bool(bool),
    Number(String),
    Text(String),
    List(Vec<Json>),
    Map(Vec<(String, Json)>),
}

impl Json {
    pub fn parse(text: &str) -> Option<Json> {
        let mut parser = Parser { rest: text.strip_prefix('\u{feff}').unwrap_or(text) };
        let value = parser.value(0)?;
        parser.skip_spaces();
        parser.rest.is_empty().then_some(value)
    }

    pub fn map<const N: usize>(fields: [(&str, Json); N]) -> Json {
        Json::Map(fields.map(|(key, value)| (key.into(), value)).into())
    }

    pub fn get(&self, key: &str) -> Option<&Json> {
        let Json::Map(fields) = self else { return None };
        fields.iter().find(|(name, _)| name == key).map(|(_, value)| value)
    }

    pub fn as_i64(&self) -> Option<i64> {
        let Json::Number(text) = self else { return None };
        text.parse().ok().or_else(|| {
            let number: f64 = text.parse().ok()?;
            let is_whole = number.fract() == 0.0 && (i64::MIN as f64..i64::MAX as f64).contains(&number);
            is_whole.then_some(number as i64)
        })
    }

    pub fn as_i32(&self) -> Option<i32> {
        self.as_i64()?.try_into().ok()
    }

    pub fn as_f64(&self) -> Option<f64> {
        let Json::Number(text) = self else { return None };
        text.parse().ok().filter(|number: &f64| number.is_finite())
    }

    pub fn as_bool(&self) -> Option<bool> {
        let Json::Bool(value) = self else { return None };
        Some(*value)
    }

    pub fn as_str(&self) -> Option<&str> {
        let Json::Text(text) = self else { return None };
        Some(text)
    }

    pub fn as_list(&self) -> Option<&[Json]> {
        let Json::List(items) = self else { return None };
        Some(items)
    }
}

struct Parser<'a> {
    rest: &'a str,
}

impl Parser<'_> {
    fn skip_spaces(&mut self) {
        self.rest = self.rest.trim_start_matches([' ', '\t', '\n', '\r']);
    }

    fn eat(&mut self, text: &str) -> bool {
        let rest = self.rest.strip_prefix(text);
        self.rest = rest.unwrap_or(self.rest);
        rest.is_some()
    }

    fn next(&mut self) -> Option<char> {
        let mut characters = self.rest.chars();
        let character = characters.next()?;
        self.rest = characters.as_str();
        Some(character)
    }

    fn value(&mut self, depth: usize) -> Option<Json> {
        self.skip_spaces();
        match self.rest.bytes().next()? {
            b'"' => self.text().map(Json::Text),
            b'[' if depth < DEEPEST => self.items("[", "]", |parser| parser.value(depth + 1)).map(Json::List),
            b'{' if depth < DEEPEST => self.items("{", "}", |parser| parser.field(depth + 1)).map(Json::Map),
            b'-' | b'0'..=b'9' => self.number().map(Json::Number),
            _ if self.eat("null") => Some(Json::Null),
            _ if self.eat("true") => Some(Json::Bool(true)),
            _ if self.eat("false") => Some(Json::Bool(false)),
            _ => None,
        }
    }

    fn items<T>(&mut self, open: &str, close: &str, read: impl Fn(&mut Self) -> Option<T>) -> Option<Vec<T>> {
        self.eat(open);
        let mut items = Vec::new();
        loop {
            self.skip_spaces();
            if self.eat(close) {
                return Some(items);
            }
            items.push(read(self)?);
            self.skip_spaces();
            if !self.eat(",") {
                return self.eat(close).then_some(items);
            }
        }
    }

    fn field(&mut self, depth: usize) -> Option<(String, Json)> {
        let key = self.text()?;
        self.skip_spaces();
        if !self.eat(":") {
            return None;
        }
        Some((key, self.value(depth)?))
    }

    fn number(&mut self) -> Option<String> {
        let start = self.rest;
        self.eat("-");
        if !self.eat("0") {
            self.digits()?;
        }
        if self.eat(".") {
            self.digits()?;
        }
        if self.eat("e") || self.eat("E") {
            let _ = self.eat("+") || self.eat("-");
            self.digits()?;
        }
        Some(start[..start.len() - self.rest.len()].into())
    }

    fn digits(&mut self) -> Option<()> {
        let rest = self.rest.trim_start_matches(|character: char| character.is_ascii_digit());
        let found = rest.len() < self.rest.len();
        self.rest = rest;
        found.then_some(())
    }

    fn text(&mut self) -> Option<String> {
        if !self.eat("\"") {
            return None;
        }
        let mut text = String::new();
        loop {
            let end = self.rest.find(|character| matches!(character, '"' | '\\' | '\0'..'\x20'))?;
            text.push_str(&self.rest[..end]);
            self.rest = &self.rest[end..];
            match self.next()? {
                '"' => return Some(text),
                '\\' => text.push(self.escaped()?),
                _ => return None,
            }
        }
    }

    fn escaped(&mut self) -> Option<char> {
        Some(match self.next()? {
            character @ ('"' | '\\' | '/') => character,
            'b' => '\x08',
            'f' => '\x0c',
            'n' => '\n',
            'r' => '\r',
            't' => '\t',
            'u' => {
                let unit = self.unit()?;
                let is_pair = (0xd800..0xdc00).contains(&unit) && self.eat("\\u");
                let units = [unit, if is_pair { self.unit()? } else { 0 }];
                char::decode_utf16(units).next()?.ok()?
            }
            _ => return None,
        })
    }

    fn unit(&mut self) -> Option<u16> {
        let (digits, rest) = self.rest.split_at_checked(4)?;
        self.rest = rest;
        digits.bytes().all(|digit| digit.is_ascii_hexdigit()).then(|| u16::from_str_radix(digits, 16).ok())?
    }
}

impl fmt::Display for Json {
    fn fmt(&self, output: &mut fmt::Formatter) -> fmt::Result {
        match self {
            Json::Null => output.write_str("null"),
            Json::Bool(value) => write!(output, "{value}"),
            Json::Number(text) => output.write_str(text),
            Json::Text(text) => write_text(output, text),
            Json::List(items) => write_items(output, ['[', ']'], items, |output, item| write!(output, "{item}")),
            Json::Map(fields) => write_items(output, ['{', '}'], fields, |output, (key, value)| {
                write_text(output, key)?;
                write!(output, ":{value}")
            }),
        }
    }
}

fn write_items<T>(
    output: &mut fmt::Formatter,
    [open, close]: [char; 2],
    items: &[T],
    write: impl Fn(&mut fmt::Formatter, &T) -> fmt::Result,
) -> fmt::Result {
    write!(output, "{open}")?;
    for (index, item) in items.iter().enumerate() {
        if index > 0 {
            output.write_str(",")?;
        }
        write(output, item)?;
    }
    write!(output, "{close}")
}

fn write_text(output: &mut fmt::Formatter, text: &str) -> fmt::Result {
    output.write_str("\"")?;
    for character in text.chars() {
        match character {
            '"' | '\\' | '/' => write!(output, "\\{character}")?,
            '\x08' => output.write_str("\\b")?,
            '\x0c' => output.write_str("\\f")?,
            '\n' => output.write_str("\\n")?,
            '\r' => output.write_str("\\r")?,
            '\t' => output.write_str("\\t")?,
            '\0'..'\x20' => write!(output, "\\u{:04x}", character as u32)?,
            _ => write!(output, "{character}")?,
        }
    }
    output.write_str("\"")
}

macro_rules! numbers {
    ($($number:ty)*) => {$(
        impl From<$number> for Json {
            fn from(value: $number) -> Self {
                Json::Number(value.to_string())
            }
        }
    )*};
}

numbers!(i32 i64 u32 usize);

impl From<bool> for Json {
    fn from(value: bool) -> Self {
        Json::Bool(value)
    }
}

impl From<&str> for Json {
    fn from(value: &str) -> Self {
        Json::Text(value.into())
    }
}

impl From<String> for Json {
    fn from(value: String) -> Self {
        Json::Text(value)
    }
}

impl<T: Into<Json>> From<Option<T>> for Json {
    fn from(value: Option<T>) -> Self {
        value.map_or(Json::Null, Into::into)
    }
}

impl<T: Into<Json>> From<Vec<T>> for Json {
    fn from(values: Vec<T>) -> Self {
        Json::List(values.into_iter().map(Into::into).collect())
    }
}
