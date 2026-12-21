//! Minimal ECMAScript whitespace helpers used to preserve exact product-name trimming parity
//! with upstream `battery-hub`.

/// Returns `true` for characters treated as whitespace by ECMAScript `String.prototype.trim`.
pub fn is_ws(c: char) -> bool {
    matches!(
        c,
        '\t' | '\n'
            | '\u{0B}'
            | '\u{0C}'
            | '\r'
            | ' '
            | '\u{A0}'
            | '\u{1680}'
            | '\u{2000}'..='\u{200A}'
            | '\u{2028}'
            | '\u{2029}'
            | '\u{202F}'
            | '\u{205F}'
            | '\u{3000}'
            | '\u{FEFF}'
    )
}

/// Trims leading and trailing ECMAScript whitespace from `s`.
pub fn trim(s: &str) -> &str {
    s.trim_matches(is_ws)
}
