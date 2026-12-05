/// Keep only an incomplete trailing scalar between pipe reads.
#[derive(Default)]
pub(crate) struct Utf8Stream(Vec<u8>);
impl Utf8Stream {
    pub fn push(&mut self, bytes: &[u8]) -> String {
        self.0.extend_from_slice(bytes);
        let mut rest = &self.0[..];
        let mut text = String::new();
        loop {
            match std::str::from_utf8(rest) {
                Ok(valid) => {
                    text.push_str(valid);
                    rest = &[];
                    break;
                }
                Err(error) => {
                    let (valid, after) = rest.split_at(error.valid_up_to());
                    text.push_str(&String::from_utf8_lossy(valid));
                    rest = after;
                    if let Some(len) = error.error_len() {
                        text.push(char::REPLACEMENT_CHARACTER);
                        rest = &rest[len..]
                    } else {
                        break;
                    }
                }
            }
        }
        let used = self.0.len() - rest.len();
        self.0.drain(..used);
        text
    }
    pub fn finish(&mut self) -> String {
        String::from_utf8_lossy(&std::mem::take(&mut self.0)).into_owned()
    }
}
