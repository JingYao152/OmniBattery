//! Cross-transport hardware identity helpers (Bluetooth MAC address normalization).

/// Formats a bare 12-character lowercase hexadecimal Bluetooth address as `"mac:<hex>"`.
///
/// Returns `None` if `text` is not strictly 12 lowercase ASCII hex characters.
pub fn address(text: &str) -> Option<String> {
    let ok = text.len() == 12
        && text
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b));
    ok.then(|| format!("mac:{text}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn addresses_require_12_lowercase_hex_chars() {
        assert_eq!(address("143a9ae2ea5c"), Some("mac:143a9ae2ea5c".into()));
        assert_eq!(address("143A9AE2EA5C"), None);
        assert_eq!(address("0123456789"), None);
    }
}
