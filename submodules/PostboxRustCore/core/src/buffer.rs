pub struct Reader<'a> {
    bytes: &'a [u8],
}

impl<'a> Reader<'a> {
    pub fn new(bytes: &'a [u8]) -> Self {
        Self { bytes }
    }

    pub fn take(&mut self, length: usize) -> Option<&'a [u8]> {
        let (head, tail) = self.bytes.split_at_checked(length)?;
        self.bytes = tail;
        Some(head)
    }

    fn part<const N: usize>(&mut self) -> Option<[u8; N]> {
        self.take(N)?.try_into().ok()
    }

    pub fn i8(&mut self) -> Option<i8> {
        self.part().map(i8::from_le_bytes)
    }

    pub fn i32(&mut self) -> Option<i32> {
        self.part().map(i32::from_le_bytes)
    }

    pub fn u32(&mut self) -> Option<u32> {
        self.part().map(u32::from_le_bytes)
    }

    pub fn block(&mut self) -> Option<&'a [u8]> {
        let length = usize::try_from(self.i32()?).ok()?;
        self.take(length)
    }

    pub fn i64(&mut self) -> Option<i64> {
        self.part().map(i64::from_le_bytes)
    }

    pub fn rest(&self) -> &'a [u8] {
        self.bytes
    }

    pub fn is_empty(&self) -> bool {
        self.bytes.is_empty()
    }
}
