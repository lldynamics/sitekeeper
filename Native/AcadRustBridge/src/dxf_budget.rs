use acadrust::error::DxfError;
use acadrust::io::dxf::GroupCodeValueType;

use crate::cancellation::SkCadCancellation;

const BINARY_SENTINEL: &[u8] = b"AutoCAD Binary DXF\r\n\x1a\0";
const MAX_PAIRS: usize = 750_000;
const MAX_RECORDS: usize = 75_000;
const MAX_PAIRS_PER_RECORD: usize = 50_000;
const MAX_VALUE_BYTES: usize = 256 * 1024;
const MAX_DECLARED_ITEMS: usize = 500_000;

#[derive(Default)]
struct Budget<'a> {
    pairs: usize,
    records: usize,
    pairs_in_record: usize,
    declared_items: usize,
    record_kind: &'a [u8],
    in_section: bool,
}

impl<'a> Budget<'a> {
    fn visit(&mut self, code: i32, value: Option<&'a [u8]>, integer: Option<i64>) -> Result<(), DxfError> {
        self.pairs += 1;
        if code == 0 {
            self.records += 1;
            self.pairs_in_record = 0;
            self.record_kind = value.unwrap_or_default().trim_ascii();
            if self.record_kind.is_empty()
                || self.record_kind.iter().any(|byte| !byte.is_ascii_graphic() || matches!(byte, b'\\' | b'^')) {
                return Err(invalid());
            }
        }
        self.pairs_in_record += 1;
        if self.pairs > MAX_PAIRS || self.records > MAX_RECORDS || self.pairs_in_record > MAX_PAIRS_PER_RECORD {
            return Err(limit());
        }
        if value.is_some_and(|bytes| bytes.len() > MAX_VALUE_BYTES) {
            return Err(limit());
        }
        // Budget declared collection sizes separately from the number of pairs actually present.
        let hatch = self.record_kind.eq_ignore_ascii_case(b"HATCH")
            || self.record_kind.eq_ignore_ascii_case(b"MPOLYGON");
        let dgn_component = self.record_kind.eq_ignore_ascii_case(b"LSPOINTCOMPONENT")
            || self.record_kind.eq_ignore_ascii_case(b"LSSTROKEPATTERNCOMPONENT")
            || self.record_kind.eq_ignore_ascii_case(b"LSINTERNALCOMPONENT");
        let object_with_index = self.record_kind.get(..5).is_some_and(|p| p.eq_ignore_ascii_case(b"ASSOC"))
            || self.record_kind.get(..9).is_some_and(|p| p.eq_ignore_ascii_case(b"ACDBASSOC"))
            || self.record_kind.get(..6).is_some_and(|p| p.eq_ignore_ascii_case(b"ACDBSY"))
            || self.record_kind.eq_ignore_ascii_case(b"ACDBVIEWREP");
        if (hatch && matches!(code, 91 | 93 | 95 | 96 | 97))
            || (dgn_component && code == 93)
            || (object_with_index && matches!(code, 70 | 90)) {
            let count = integer.or_else(|| value.and_then(|bytes| {
                std::str::from_utf8(bytes.trim_ascii()).ok()?.parse().ok()
            })).ok_or_else(invalid)?;
            if hatch && count < 0 { return Err(invalid()); }
            let count = usize::try_from(count.max(0)).map_err(|_| limit())?;
            self.declared_items = self.declared_items.checked_add(count).ok_or_else(limit)?;
            if count > MAX_PAIRS_PER_RECORD || self.declared_items > MAX_DECLARED_ITEMS {
                return Err(limit());
            }
        }
        Ok(())
    }

    fn reached_end(&mut self, code: i32, value: Option<&[u8]>) -> bool {
        if code != 0 { return false; }
        match value {
            Some(b"SECTION") => self.in_section = true,
            Some(b"ENDSEC") => self.in_section = false,
            Some(b"EOF") => return !self.in_section,
            _ => {}
        }
        false
    }
}

fn invalid() -> DxfError {
    DxfError::Parse("Invalid DXF record".to_string())
}

fn limit() -> DxfError {
    DxfError::Parse("DXF record or parsing budget exceeded".to_string())
}

/// Inspect both supported encodings before the upstream parser builds objects.
pub fn validate(bytes: &[u8], cancellation: &SkCadCancellation) -> Result<(), DxfError> {
    cancellation.checkpoint();
    if bytes.starts_with(b"AutoCAD Binary DXF") {
        return validate_binary(bytes.strip_prefix(BINARY_SENTINEL).ok_or_else(invalid)?, cancellation);
    }

    let mut lines = bytes.split(|b| *b == b'\n').peekable();
    let mut budget = Budget::default();
    while let Some(code) = lines.next() {
        cancellation.checkpoint();
        if code.is_empty() && lines.peek().is_none() { break; }
        let code = std::str::from_utf8(code).ok().and_then(|s| s.trim().parse().ok()).ok_or_else(invalid)?;
        let value = lines.next().ok_or_else(invalid)?;
        budget.visit(code, Some(value), None)?;
        if budget.reached_end(code, Some(value.strip_suffix(b"\r").unwrap_or(value))) {
            break;
        }
    }
    Ok(())
}

fn take<'a>(tail: &mut &'a [u8], count: usize) -> Result<&'a [u8], DxfError> {
    let (head, rest) = tail.split_at_checked(count).ok_or_else(invalid)?;
    *tail = rest;
    Ok(head)
}

fn word<const N: usize>(tail: &mut &[u8]) -> Result<[u8; N], DxfError> {
    take(tail, N)?.try_into().map_err(|_| invalid())
}

fn validate_binary(mut tail: &[u8], cancellation: &SkCadCancellation) -> Result<(), DxfError> {
    let probe = tail.get(..2).ok_or_else(invalid)?;
    let single_byte = probe[0] == 0 && (0x20..0x7f).contains(&probe[1]);
    let mut budget = Budget::default();
    use GroupCodeValueType::*;
    while !tail.is_empty() {
        cancellation.checkpoint();
        let code = if single_byte {
            match take(&mut tail, 1)?[0] {
                255 => i16::from_le_bytes(word(&mut tail)?) as i32,
                code => i32::from(code),
            }
        } else {
            i16::from_le_bytes(word(&mut tail)?) as i32
        };
        let (value, integer) = match GroupCodeValueType::from_raw_code(code) {
            Int16 | Byte => (Option::None, Some(i64::from(i16::from_le_bytes(word(&mut tail)?)))),
            Int32 => (Option::None, Some(i64::from(i32::from_le_bytes(word(&mut tail)?)))),
            Int64 => (Option::None, Some(i64::from_le_bytes(word(&mut tail)?))),
            Double => { take(&mut tail, 8)?; (Option::None, Option::None) }
            Bool => { take(&mut tail, 1)?; (Option::None, Option::None) }
            BinaryData => {
                let length = usize::from(take(&mut tail, 1)?[0]);
                take(&mut tail, length)?;
                (Option::None, Option::None)
            }
            _ => {
                let length = tail.iter().take(MAX_VALUE_BYTES + 1).position(|byte| *byte == 0).ok_or_else(limit)?;
                let value = take(&mut tail, length + 1)?;
                (Some(&value[..length]), Option::None)
            }
        };
        budget.visit(code, value, integer)?;
        if budget.reached_end(code, value) {
            break;
        }
    }
    Ok(())
}


#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn accepts_normal_text_and_binary_record_pairs() {
        let cancellation = SkCadCancellation::default();
        validate(b"0\nSECTION\n2\nENTITIES\n0\nENDSEC\n0\nEOF\n\n", &cancellation).unwrap();
        let mut bytes = BINARY_SENTINEL.to_vec();
        bytes.extend_from_slice(b"\0\0SECTION\0\x02\0ENTITIES\0\0\0ENDSEC\0\0\0EOF\0");
        validate(&bytes, &cancellation).unwrap();
    }

    #[test]
    fn accounts_for_strokes_and_point_symbols_in_the_shared_declaration_budget() {
        let mut budget = Budget::default();
        for record in [b"LSPOINTCOMPONENT".as_slice(), b"LSSTROKEPATTERNCOMPONENT", b"LSINTERNALCOMPONENT"] {
            budget.visit(0, Some(record), None).unwrap();
            budget.visit(93, Some(b"3"), None).unwrap();
        }
        assert_eq!(budget.declared_items, 9);
    }

    #[test]
    fn checks_record_limit_before_admitting_another_record() {
        let mut budget = Budget { records: MAX_RECORDS, ..Default::default() };
        assert!(budget.visit(0, Some(b"LINE"), None).is_err());
    }
}
