pub fn clean_cad_text(raw: &str) -> String {
    if raw.is_empty() {
        return String::new();
    }

    let normalized = raw.replace("\r\n", "\n").replace('\r', "\n");
    let decoded_unicode = decode_acad_unicode(&normalized);
    let decoded_percent = decode_percent_codes(&decoded_unicode);
    let stripped = strip_mtext_formatting(&decoded_percent);

    let mut lines: Vec<String> = Vec::new();
    for line in stripped.split('\n') {
        let trimmed_end = line.trim_end();
        lines.push(trimmed_end.to_string());
    }
    while lines.last().is_some_and(|l| l.is_empty()) {
        lines.pop();
    }
    while lines.first().is_some_and(|l| l.is_empty()) {
        lines.remove(0);
    }
    lines.join("\n")
}

fn decode_acad_unicode(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = String::with_capacity(input.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'\\'
            && i + 7 <= bytes.len()
            && (bytes[i + 1] == b'U' || bytes[i + 1] == b'u')
            && bytes[i + 2] == b'+'
        {
            if let Ok(hex) = std::str::from_utf8(&bytes[i + 3..i + 7]) {
                if let Ok(code) = u32::from_str_radix(hex, 16) {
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
                    b"200" => Some("²"),
                    b"201" => Some("³"),
                    _ => None,
                };
                if let Some(symbol) = mapped {
                    out.push_str(symbol);
                    i += 5;
                    continue;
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
    let chars: Vec<char> = input.chars().collect();
    let mut i = 0;
    while i < chars.len() {
        let ch = chars[i];
        if ch == '{' || ch == '}' {
            i += 1;
            continue;
        }
        if ch == '\\' && i + 1 < chars.len() {
            let next = chars[i + 1];
            match next {
                '\\' | '{' | '}' => {
                    out.push(next);
                    i += 2;
                    continue;
                }
                'P' | 'N' => {
                    out.push('\n');
                    i += 2;
                    continue;
                }
                '~' => {
                    out.push(' ');
                    i += 2;
                    continue;
                }
                'L' | 'l' | 'O' | 'o' | 'K' | 'k' => {
                    i += 2;
                    continue;
                }
                'S' => {
                    // Stacked text \Stop^bottom; or \Snum/den; or \Sa#b;
                    i += 2;
                    let start = i;
                    while i < chars.len() && chars[i] != ';' {
                        i += 1;
                    }
                    let stack: String = chars[start..i].iter().collect();
                    let cleaned_stack = format_stacked_text(&stack);
                    out.push_str(&cleaned_stack);
                    if i < chars.len() && chars[i] == ';' {
                        i += 1;
                    }
                    continue;
                }
                'f' | 'F' | 'H' | 'W' | 'C' | 'c' | 'Q' | 'q' | 'T' | 't' | 'A' | 'p' | 'w' => {
                    i += 2;
                    while i < chars.len() && chars[i] != ';' {
                        i += 1;
                    }
                    if i < chars.len() && chars[i] == ';' {
                        i += 1;
                    }
                    continue;
                }
                _ => {}
            }
        }
        out.push(ch);
        i += 1;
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
