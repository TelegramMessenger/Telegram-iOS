use super::{Damage, Kind, Objects};

type Read<T> = Result<T, Damage>;

#[derive(Clone, Copy)]
pub struct Cursor<'a> {
    pub data: &'a [u8],
    pub place: i64,
}

impl<'a> Cursor<'a> {
    pub fn new(data: &'a [u8]) -> Self {
        Cursor { data, place: 0 }
    }

    pub fn end(&self) -> i64 {
        self.data.len() as i64
    }

    pub fn rest(&self) -> Read<&'a [u8]> {
        let place = usize::try_from(self.place).map_err(|_| Damage::Before)?;
        self.data.get(place..).ok_or(Damage::Outside)
    }

    pub fn take(&mut self, count: usize) -> Read<&'a [u8]> {
        let bytes = self.rest()?.get(..count).ok_or(Damage::Outside)?;
        self.place += count as i64;
        Ok(bytes)
    }

    pub fn array<const N: usize>(&mut self) -> Read<[u8; N]> {
        let bytes = *self.rest()?.first_chunk().ok_or(Damage::Outside)?;
        self.place += N as i64;
        Ok(bytes)
    }

    pub fn i32(&mut self) -> Read<i32> {
        self.array().map(i32::from_le_bytes)
    }

    pub fn u32(&mut self) -> Read<u32> {
        self.array().map(u32::from_le_bytes)
    }

    pub fn i64(&mut self) -> Read<i64> {
        self.array().map(i64::from_le_bytes)
    }

    pub fn length(&mut self) -> Read<usize> {
        usize::try_from(self.i32()?).map_err(|_| Damage::NegativeLength)
    }

    pub fn sized(&mut self) -> Read<&'a [u8]> {
        let length = self.length()?;
        self.take(length)
    }

    pub fn skip(&mut self, kind: Kind) -> Read<()> {
        match kind {
            Kind::Nil => {}
            Kind::Bool => drop(self.take(1)?),
            Kind::Int32 => drop(self.take(4)?),
            Kind::Int64 | Kind::Double => drop(self.take(8)?),
            Kind::String | Kind::Bytes => drop(self.sized()?),
            Kind::Object => drop(self.coded_object()?),
            Kind::Int32Array => drop(self.numbers::<4>()?),
            Kind::Int64Array => drop(self.numbers::<8>()?),
            Kind::ObjectArray => {
                for _ in 0..self.i32()? {
                    self.coded_object()?;
                }
            }
            Kind::ObjectDictionary => {
                for _ in 0..self.i32()? {
                    self.coded_object()?;
                    self.coded_object()?;
                }
            }
            Kind::StringArray | Kind::BytesArray => {
                for _ in 0..self.i32()? {
                    self.sized()?;
                }
            }
        }
        Ok(())
    }

    pub fn numbers<const N: usize>(&mut self) -> Read<&'a [[u8; N]]> {
        let count = self.length()?;
        let bytes = self.take(count.saturating_mul(N))?;
        Ok(bytes.as_chunks().0)
    }

    pub fn strings(&mut self) -> Read<Vec<&'a str>> {
        let count = self.length()?;
        self.pieces(count, |bytes| std::str::from_utf8(bytes).map_err(|_| Damage::Text))
    }

    pub fn coded_byte_arrays(&mut self) -> Read<Vec<&'a [u8]>> {
        let count = self.length()?;
        self.pieces(count, Ok)
    }

    pub fn byte_arrays(&mut self) -> Read<Vec<&'a [u8]>> {
        let count = self.i32()?.max(0);
        self.pieces(count as usize, Ok)
    }

    fn pieces<T>(&mut self, count: usize, read: impl Fn(&'a [u8]) -> Read<T>) -> Read<Vec<T>> {
        if count > self.rest()?.len() / 4 {
            return Err(Damage::Outside);
        }
        let mut pieces = Vec::with_capacity(count);
        for _ in 0..count {
            pieces.push(read(self.sized()?)?);
        }
        Ok(pieces)
    }

    pub fn coded_object(&mut self) -> Read<(i32, &'a [u8])> {
        Ok((self.i32()?, self.sized()?))
    }

    pub fn object(&mut self) -> Read<(i32, &'a [u8])> {
        let (hash, length) = (self.i32()?, self.i32()?);
        if length < 0 {
            self.place += i64::from(length);
            return Ok((hash, &[]));
        }
        Ok((hash, self.take(length as usize)?))
    }

    pub fn coded_objects(&mut self, per_item: usize) -> Read<Objects<'a>> {
        let count = self.length()? * per_item;
        let start = *self;
        for _ in 0..count {
            if self.rest()?.len() < 8 {
                return Err(Damage::Outside);
            }
            let length_place = self.place + 4;
            self.coded_object().inspect_err(|_| self.place = length_place)?;
        }
        Ok(Objects::new(start, count))
    }

    pub fn objects(&mut self, per_item: usize) -> Read<Objects<'a>> {
        let count = self.i32()?.max(0) as usize * per_item;
        let start = *self;
        for index in 0..count {
            if index > self.data.len() {
                return Err(Damage::Count);
            }
            self.object()?;
        }
        Ok(Objects::new(start, count))
    }
}
