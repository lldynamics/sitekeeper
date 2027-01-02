pub fn clean_cad_text(raw: &str) -> String {
    if raw.is_empty() {
        return String::new();
    }

    // Bound temporary Unicode buffers before applying formatting and escape expansion.
    let raw = &raw[..raw.floor_char_boundary(raw.len().min(16 * 1024))];
    let normalized = raw.replace("\r\n", "\n").replace('\r', "\n");
    let stripped = strip_mtext_formatting(&normalized);
    let decoded_unicode = decode_acad_unicode(&stripped);
    let decoded_percent = decode_percent_codes(&decoded_unicode);

    let mut lines: Vec<&str> = Vec::new();
    for line in decoded_percent.split('\n') {
        lines.push(line.trim_end());
    }
    while lines.last().is_some_and(|l| l.is_empty()) {
        lines.pop();
    }
    let first = lines.iter().position(|l| !l.is_empty()).unwrap_or(lines.len());
    lines[first..].join("\n")
}

fn decode_acad_unicode(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = String::with_capacity(input.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'\\' && i + 1 < bytes.len() && bytes[i + 1] == b'\\' {
            out.push('\\');
            out.push('\\');
            i += 2;
            continue;
        }
        if bytes[i] == b'\\'
            && i + 8 <= bytes.len()
            && (bytes[i + 1] == b'M' || bytes[i + 1] == b'm')
            && bytes[i + 2] == b'+'
            && matches!(bytes[i + 3], b'1'..=b'5')
        {
            if let Ok(hex) = std::str::from_utf8(&bytes[i + 4..i + 8]) {
                if let Ok(code) = u16::from_str_radix(hex, 16) {
                    let pair = [(code >> 8) as u8, (code & 0xFF) as u8];
                    let encoding = match bytes[i + 3] {
                        b'1' | b'5' => Some(encoding_rs::GB18030),
                        b'2' => Some(encoding_rs::SHIFT_JIS),
                        b'3' => Some(encoding_rs::BIG5),
                        b'4' => Some(encoding_rs::EUC_KR),
                        _ => None,
                    };
                    if let Some(enc) = encoding {
                        let (decoded, _, had_errors) = enc.decode(&pair);
                        if !had_errors && !decoded.is_empty() {
                            out.push_str(&decoded);
                            i += 8;
                            continue;
                        }
                    }
                }
            }
        }
        if bytes[i] == b'\\'
            && i + 7 <= bytes.len()
            && (bytes[i + 1] == b'U' || bytes[i + 1] == b'u')
            && bytes[i + 2] == b'+'
        {
            if let Ok(hex) = std::str::from_utf8(&bytes[i + 3..i + 7]) {
                if let Ok(code) = u32::from_str_radix(hex, 16) {
                    if (0xd800..=0xdbff).contains(&code) && i + 14 <= bytes.len()
                        && bytes[i+7..i+10].eq_ignore_ascii_case(b"\\U+") {
                        if let Some(low @ 0xdc00..=0xdfff) = std::str::from_utf8(&bytes[i+10..i+14])
                            .ok().and_then(|s| u32::from_str_radix(s, 16).ok()) {
                            if let Some(ch) = char::from_u32(0x10000 + ((code - 0xd800) << 10) + low - 0xdc00) {
                                out.push(ch);
                                i += 14;
                                continue;
                            }
                        }
                    }
                    if let Some(ch) = char::from_u32(code) {
                        out.push(ch);
                        i += 7;
                        continue;
                    }
                }
            }
        }
        let ch = input[i..].chars().next().unwrap();
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

fn decode_percent_codes(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = String::with_capacity(input.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() && bytes[i + 1] == b'%' {
            // Handle 3-digit Chinese SHX steel & engineering codes (e.g. %%130..%%139, %%127..%%129, %%200..%%201)
            if i + 5 <= bytes.len()
                && bytes[i + 2].is_ascii_digit()
                && bytes[i + 3].is_ascii_digit()
                && bytes[i + 4].is_ascii_digit()
            {
                let three = &bytes[i + 2..i + 5];
                let mapped = match three {
                    b"127" => Some("°"),
                    b"128" => Some("⌀"),
                    b"129" => Some("±"),
                    b"130" => Some("Φ"),
                    b"131" => Some("ΦⅡ"),
                    b"132" => Some("ΦⅢ"),
                    b"133" => Some("Φᴿ"),
                    b"134" => Some("ΦⅣ"),
                    b"135" => Some("ΦⅢE"),
                    b"136" => Some("L"),
                    b"137" => Some("H"),
                    b"138" => Some("["),
                    b"139" => Some("I"),
                    b"176" => Some("°"),
                    b"177" => Some("±"),
                    b"178" => Some("²"),
                    b"179" => Some("³"),
                    b"181" => Some("µ"),
                    b"200" => Some("²"),
                    b"201" => Some("³"),
                    b"215" => Some("×"),
                    b"216" => Some("Ø"),
                    b"247" => Some("÷"),
                    b"248" => Some("ø"),
                    _ => None,
                };
                if let Some(symbol) = mapped {
                    out.push_str(symbol);
                    i += 5;
                    continue;
                }
                if let Ok(digits) = std::str::from_utf8(three) {
                    if let Ok(code) = digits.parse::<u8>() {
                        if (32..=126).contains(&code) {
                            out.push(code as char);
                            i += 5;
                            continue;
                        }
                    }
                }
            }

            let code = bytes[i + 2];
            match code {
                b'c' | b'C' => {
                    out.push('⌀');
                    i += 3;
                    continue;
                }
                b'd' | b'D' => {
                    out.push('°');
                    i += 3;
                    continue;
                }
                b'p' | b'P' => {
                    out.push('±');
                    i += 3;
                    continue;
                }
                b'%' => {
                    out.push('%');
                    i += 3;
                    continue;
                }
                b'u' | b'U' | b'o' | b'O' | b'k' | b'K' => {
                    i += 3;
                    continue;
                }
                _ => {}
            }
        }
        let ch = input[i..].chars().next().unwrap();
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

fn strip_mtext_formatting(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let bytes = input.as_bytes();
    let mut i = 0usize;
    while i < bytes.len() {
        let b = bytes[i];
        if b == b'{' || b == b'}' {
            i += 1;
            continue;
        }
        if b == b'\\' && i + 1 < bytes.len() {
            let next = bytes[i + 1];
            match next {
                b'\\' | b'{' | b'}' => {
                    if next == b'\\'
                        && i + 4 < bytes.len()
                        && matches!(bytes[i + 2], b'U' | b'u' | b'M' | b'm')
                        && bytes[i + 3] == b'+'
                    {
                        out.push_str("\\\\");
                    } else {
                        out.push(next as char);
                    }
                    i += 2;
                    continue;
                }
                b'P' | b'N' => {
                    out.push('\n');
                    i += 2;
                    continue;
                }
                b'~' => {
                    out.push(' ');
                    i += 2;
                    continue;
                }
                b'L' | b'l' | b'O' | b'o' | b'K' | b'k' => {
                    i += 2;
                    continue;
                }
                b'S' => {
                    // Stacked text \Stop^bottom; or \Snum/den; or \Sa#b;
                    let start = i + 2;
                    if let Some(rel_end) = bytes[start..]
                        .iter()
                        .take(128)
                        .position(|&c| c == b';' || c == b'\n')
                        .filter(|&p| bytes[start + p] == b';')
                    {
                        let end = start + rel_end;
                        let cleaned_stack = format_stacked_text(&input[start..end]);
                        out.push_str(&cleaned_stack);
                        i = end + 1;
                        continue;
                    }
                }
                b'f' | b'F' | b'H' | b'W' | b'C' | b'c' | b'Q' | b'q' | b'T' | b't' | b'A'
                | b'p' | b'w' => {
                    let start = i + 2;
                    if let Some(rel_end) = bytes[start..]
                        .iter()
                        .take(128)
                        .position(|&c| c == b';' || c == b'\n')
                        .filter(|&p| bytes[start + p] == b';')
                    {
                        i = start + rel_end + 1;
                        continue;
                    }
                }
                _ => {}
            }
        }
        let ch = input[i..].chars().next().unwrap();
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

fn format_stacked_text(stack: &str) -> String {
    let cleaned = stack.trim();
    if let Some((a, b)) = cleaned.split_once('^') {
        let a = a.trim();
        let b = b.trim();
        if b.is_empty() {
            a.to_string()
        } else if a.is_empty() {
            b.to_string()
        } else {
            format!("{a}/{b}")
        }
    } else if let Some((a, b)) = cleaned.split_once('#') {
        format!("{}/{}", a.trim(), b.trim())
    } else {
        cleaned.to_string()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cleans_chinese_mtext_and_engineering_symbols() {
        let raw = r"{\fSimSun|b0|i0|c134|p2;\H0.7x;\c16711680;\A1;配电箱 AL1\P%%c12@200 ±0.00 \U+2300}";
        let cleaned = clean_cad_text(raw);
        assert_eq!(cleaned, "配电箱 AL1\n⌀12@200 ±0.00 ⌀");
    }

    #[test]
    fn cleans_stacked_tolerance() {
        let raw = r"\A1;1200\S+0.5^-0.2;";
        assert_eq!(clean_cad_text(raw), "1200+0.5/-0.2");
    }

    #[test]
    fn cleans_chinese_rebar_and_steel_codes() {
        let raw = r"KL1(2) 2%%13222+%%13112\N\pxqc;A=100mm%%200";
        assert_eq!(clean_cad_text(raw), "KL1(2) 2ΦⅢ22+ΦⅡ12\nA=100mm²");
    }
}

#[test]
fn keeps_rare_cjk_and_unknown_shx_codes() {
    assert_eq!(clean_cad_text(r"\U+D840\U+DC00%%999"), "𠀀%%999");
    assert_eq!(clean_cad_text(r"\U+D840线"), r"\U+D840线");
}

#[test]
fn preserves_escaped_unicode_and_unterminated_format_codes() {
    assert_eq!(clean_cad_text(r"\\U+2300"), r"\\U+2300");
    assert_eq!(clean_cad_text(r"\U+007B\fSimSun;文本\U+007D"), "{文本}");
    assert_eq!(clean_cad_text(r"\A1 保留文本"), r"\A1 保留文本");
}

#[test]
fn decodes_mif_east_asian_and_latin1_percent_codes() {
    // GBK 0xB0A1 = '啊'
    assert_eq!(clean_cad_text(r"\M+5B0A1"), "啊");
    assert_eq!(clean_cad_text(r"%%216100 %%215 2 %%176 %%178 %%065"), "Ø100 × 2 ° ² A");
}
