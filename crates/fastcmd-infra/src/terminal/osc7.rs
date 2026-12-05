use std::path::PathBuf;

const PREFIX_AFTER_ESC: &[u8] = b"]7;file://";
const MAX_URI_BYTES: usize = 8192;
const ESC: u8 = 0x1b;
const BEL: u8 = 0x07;

#[derive(Clone, Copy, Debug, Default)]
enum State {
    #[default]
    Ground,
    Prefix(usize),
    Uri,
    EscInUri,
}

/// Extracts working-directory notifications from successive chunks of PTY output.
#[derive(Debug, Default)]
pub struct Osc7Parser {
    state: State,
    uri: Vec<u8>,
}

impl Osc7Parser {
    pub fn new() -> Self {
        Self::default()
    }

    /// Returns the last valid path whose BEL or ST terminator arrived in this chunk.
    pub fn feed(&mut self, chunk: &[u8]) -> Option<PathBuf> {
        let mut latest = None;
        for &byte in chunk {
            self.state = match (self.state, byte) {
                (State::Uri, BEL) | (State::EscInUri, b'\\') => {
                    if let Some(path) = decode_path(&self.uri) {
                        latest = Some(path);
                    }
                    State::Ground
                }
                (State::Uri, ESC) => State::EscInUri,
                (_, ESC) => State::Prefix(0),
                // An ESC inside a malformed URI may start the next notification.
                (State::EscInUri, b']') => State::Prefix(1),
                (State::Prefix(i), _) if byte == PREFIX_AFTER_ESC[i] => {
                    if i + 1 == PREFIX_AFTER_ESC.len() {
                        self.uri.clear();
                        State::Uri
                    } else {
                        State::Prefix(i + 1)
                    }
                }
                (State::Uri, _) if !byte.is_ascii_control() && self.uri.len() < MAX_URI_BYTES => {
                    self.uri.push(byte);
                    State::Uri
                }
                _ => State::Ground,
            };
        }
        latest
    }
}

fn decode_path(uri: &[u8]) -> Option<PathBuf> {
    // The shell reports its hostname even for a local directory.
    let slash = uri.iter().position(|&b| b == b'/')?;
    let authority = std::str::from_utf8(&uri[..slash]).ok()?;
    if authority.contains([' ', '?', '#', '\\', '@']) {
        return None;
    }

    let mut decoded = Vec::with_capacity(uri.len() - slash);
    let mut bytes = uri[slash..].iter().copied();
    while let Some(byte) = bytes.next() {
        let byte = if byte == b'%' {
            let high = char::from(bytes.next()?).to_digit(16)?;
            let low = char::from(bytes.next()?).to_digit(16)?;
            ((high << 4) | low) as u8
        } else {
            byte
        };
        if byte == 0 {
            return None;
        }
        decoded.push(byte);
    }

    let path = std::str::from_utf8(&decoded).ok()?;
    let drive_path =
        matches!(decoded.as_slice(), [b'/', drive, b':', b'/', ..] if drive.is_ascii_alphabetic());
    Some(PathBuf::from(if drive_path { &path[1..] } else { path }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_windows_and_utf8_paths_across_split_chunks() {
        let mut parser = Osc7Parser::new();
        assert_eq!(parser.feed(b"\x1b]7;file:///C:/Users/"), None);
        assert_eq!(
            parser.feed(b"%E6%B5%8B%E8%AF%95/Work\x07PS> "),
            Some(PathBuf::from("C:/Users/测试/Work"))
        );
        assert_eq!(
            parser.feed(b"\x1b]7;file://localhost/D:/Code/PopTools\x1b\\"),
            Some(PathBuf::from("D:/Code/PopTools"))
        );
    }

    #[test]
    fn ignores_malformed_authority_or_nul_bytes() {
        let mut parser = Osc7Parser::new();
        assert_eq!(parser.feed(b"\x1b]7;file://bad host/C:/Temp\x07"), None);
        assert_eq!(parser.feed(b"\x1b]7;file:///C:/Temp%00bad\x07"), None);
    }
}
