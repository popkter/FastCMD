//! Console output decoding for Windows ANSI/OEM code pages.
//!
//! Windows converts multibyte console output through `MultiByteToWideChar`.
//! Non-Windows builds provide a portable UTF-8 lossy fallback so callers stay
//! compilable everywhere while retaining the same function surface.

/// The active ANSI code page, or `None` where the platform has none.
pub fn active_ansi_code_page() -> Option<u32> {
    #[cfg(target_os = "windows")]
    {
        // SAFETY: `GetACP` takes no arguments and has no preconditions.
        Some(unsafe { windows_sys::Win32::Globalization::GetACP() })
    }
    #[cfg(not(target_os = "windows"))]
    {
        None
    }
}

/// The active OEM code page, or `None` where the platform has none.
pub fn active_oem_code_page() -> Option<u32> {
    #[cfg(target_os = "windows")]
    {
        // SAFETY: `GetOEMCP` takes no arguments and has no preconditions.
        Some(unsafe { windows_sys::Win32::Globalization::GetOEMCP() })
    }
    #[cfg(not(target_os = "windows"))]
    {
        None
    }
}

/// Decode a byte slice in the given Windows code page into a `String`.
///
/// Invalid sequences degrade per-byte instead of failing, mirroring
/// `String::from_utf16_lossy` semantics on the Win32 path and
/// `from_utf8_lossy` on the portable fallback.
pub fn decode_code_page(page: u32, bytes: &[u8]) -> String {
    #[cfg(target_os = "windows")]
    {
        win_decode_code_page(page, bytes)
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = page;
        String::from_utf8_lossy(bytes).into_owned()
    }
}

/// Length of the longest prefix of `bytes` that ends on a complete character
/// boundary for the given code page.
///
/// Callers keep undecoded tail bytes buffered across reads so a character
/// split between two stream chunks is never lost.
pub fn complete_code_page_prefix(page: u32, bytes: &[u8]) -> usize {
    #[cfg(target_os = "windows")]
    {
        win_complete_code_page_prefix(page, bytes)
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = page;
        match std::str::from_utf8(bytes) {
            Ok(_) => bytes.len(),
            Err(error) => error.valid_up_to(),
        }
    }
}

#[cfg(target_os = "windows")]
fn win_decode_code_page(page: u32, bytes: &[u8]) -> String {
    if bytes.is_empty() {
        return String::new();
    }
    let Ok(length) = i32::try_from(bytes.len()) else {
        return String::from_utf8_lossy(bytes).into_owned();
    };
    // SAFETY: the input slice has `length` bytes; a null output with zero
    // capacity requests the required size. The second call owns that buffer.
    let needed = unsafe {
        windows_sys::Win32::Globalization::MultiByteToWideChar(
            page,
            0,
            bytes.as_ptr(),
            length,
            std::ptr::null_mut(),
            0,
        )
    };
    if needed > 0 {
        let mut units = vec![0; needed as usize];
        // SAFETY: `units` holds `needed` UTF-16 units as reported above.
        let written = unsafe {
            windows_sys::Win32::Globalization::MultiByteToWideChar(
                page,
                0,
                bytes.as_ptr(),
                length,
                units.as_mut_ptr(),
                needed,
            )
        };
        if written > 0 {
            return String::from_utf16_lossy(&units[..written as usize]);
        }
    }
    String::from_utf8_lossy(bytes).into_owned()
}

#[cfg(target_os = "windows")]
fn win_complete_code_page_prefix(page: u32, bytes: &[u8]) -> usize {
    let mut offset = 0;
    while offset < bytes.len() {
        let first = bytes[offset];
        let remaining = &bytes[offset..];
        let length = if page == 54936 && (0x81..=0xFE).contains(&first) {
            if remaining.get(1).is_some_and(u8::is_ascii_digit) {
                4
            } else {
                2
            }
        // SAFETY: this function accepts a code page and a single byte by value.
        } else if unsafe { windows_sys::Win32::Globalization::IsDBCSLeadByteEx(page, first) } != 0 {
            2
        } else {
            1
        };
        if remaining.len() < length {
            break;
        }
        offset += length;
    }
    offset
}

#[cfg(test)]
mod tests {
    use super::{
        active_ansi_code_page, active_oem_code_page, complete_code_page_prefix, decode_code_page,
    };

    #[test]
    fn decodes_ascii_in_any_page() {
        assert_eq!(decode_code_page(936, b"hello\n"), "hello\n");
        assert_eq!(decode_code_page(0, b""), "");
    }

    #[cfg(target_os = "windows")]
    #[test]
    fn decodes_code_page_multibyte_text() {
        // GBK bytes for "测试中文".
        let bytes = [0xB2, 0xE2, 0xCA, 0xD4, 0xD6, 0xD0, 0xCE, 0xC4];
        assert_eq!(decode_code_page(936, &bytes), "测试中文");
        // A truncated trailing sequence degrades to replacement characters.
        let text = decode_code_page(936, &bytes[..7]);
        assert!(text.starts_with("测试中"));
    }

    #[cfg(target_os = "windows")]
    #[test]
    fn code_page_prefix_stops_before_partial_characters() {
        // GBK: every character is two bytes, so an odd prefix is incomplete.
        let bytes = [0xB2, 0xE2, 0xCA];
        assert_eq!(complete_code_page_prefix(936, &bytes), 2);
        assert_eq!(complete_code_page_prefix(936, &bytes[..2]), 2);
        assert_eq!(complete_code_page_prefix(936, b"abc"), 3);
        // GB18030 four-byte sequences start with 0x81..=0xFE then an ASCII digit.
        let sequence = [0x90, 0x30, 0x81, 0x30];
        assert_eq!(complete_code_page_prefix(54936, &sequence[..3]), 0);
        assert_eq!(complete_code_page_prefix(54936, &sequence), 4);
    }

    #[cfg(not(target_os = "windows"))]
    #[test]
    fn code_page_prefix_stops_before_partial_utf8_sequences() {
        let text = "测试".as_bytes();
        assert_eq!(complete_code_page_prefix(65001, text), text.len());
        assert_eq!(complete_code_page_prefix(65001, &text[..4]), 3);
        assert_eq!(complete_code_page_prefix(65001, b"abc"), 3);
    }

    #[test]
    fn active_code_pages_are_reported_where_available() {
        #[cfg(target_os = "windows")]
        {
            assert!(active_ansi_code_page().is_some_and(|page| page != 0));
            assert!(active_oem_code_page().is_some_and(|page| page != 0));
        }
        #[cfg(not(target_os = "windows"))]
        {
            assert_eq!(active_ansi_code_page(), None);
            assert_eq!(active_oem_code_page(), None);
        }
    }
}
