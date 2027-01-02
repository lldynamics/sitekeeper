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
    dimensions: [usize; 2],
    record_kind: &'a [u8],
    subclass: &'a [u8],
    class_short_fields: usize,
    class_long_fields: usize,
    table_cell: bool,
    table_group: bool,
}

impl<'a> Budget<'a> {
    fn visit(&mut self, code: i32, value: Option<&'a [u8]>, integer: Option<i64>) -> Result<(), DxfError> {
        self.pairs += 1;
        if code == 0 {
            if self.table_group {
                return Err(invalid());
            }
            self.records += 1;
            self.dimensions = [0; 2];
            self.subclass = &[];
            self.class_short_fields = 0;
            self.class_long_fields = 0;
            self.table_cell = false;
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
        let kind = |name: &[u8]| self.record_kind.eq_ignore_ascii_case(name);
        let table = kind(b"ACAD_TABLE") || kind(b"TABLE");
        if table && !self.table_cell {
            let tag = value.unwrap_or_default().trim_ascii();
            // read_table_entity skips application-defined groups wholesale. Do not let a
            // cell marker in one of those groups end the dimension checks prematurely.
            if self.table_group {
                if code == 102 && tag == b"}" {
                    self.table_group = false;
                }
            } else {
                self.table_group = code == 102 && tag.starts_with(b"{");
                self.table_cell = code == 171;
            }
        }
        if code == 100 {
            let raw = value.unwrap_or_default();
            self.subclass = raw.strip_suffix(b"\r").unwrap_or(raw);
        }
        // acadrust 0.6.8 queues fields by subclass and group code. Repeating
        // a subclass marker does not start a new header. Unknown layouts keep
        // the conservative count checks below.
        if kind(b"ACDBVIEWREP") && self.subclass == b"AcDbViewRep" {
            if code == 70 {
                self.class_short_fields += 1;
                if self.class_short_fields <= 2 { return Ok(()); } // GUID words
            } else if code == 90 {
                self.class_long_fields += 1;
                if self.class_long_fields <= 12 { return Ok(()); } // header incl. GUID
            }
        }
        if (kind(b"ACDBSECTIONVIEWSTYLE") || kind(b"SECTIONVIEWSTYLE")) && code == 90 {
            if self.subclass == b"AcDbModelDocViewStyle" { return Ok(()); } // flags
            if self.subclass == b"AcDbSectionViewStyle" {
                self.class_long_fields += 1;
                if self.class_long_fields <= 8 { return Ok(()); } // flags through transparency
            }
        }
        let dimension = if (kind(b"DATATABLE") || kind(b"ACDBDATATABLE")) && matches!(code, 90 | 91) {
            Some((code - 90) as usize)
        } else if table && (code == 91 || (code == 92 && !self.table_cell && self.subclass != b"AcDbEntity")) {
            // In AcDbEntity 92 is the proxy size; after group 171 it holds cell flags.
            Some((code - 91) as usize)
        } else {
            None
        };
        let hatch = self.record_kind.eq_ignore_ascii_case(b"HATCH")
            || self.record_kind.eq_ignore_ascii_case(b"MPOLYGON");
        let table_content = self.record_kind.eq_ignore_ascii_case(b"TABLECONTENT");
        let section_line = self.record_kind.eq_ignore_ascii_case(b"SECTIONLINE")
            || self.record_kind.eq_ignore_ascii_case(b"ACDBSECTIONSYMBOL");
        let ltype = self.record_kind.eq_ignore_ascii_case(b"LTYPE");
        let dgn_component = self.record_kind.eq_ignore_ascii_case(b"LSPOINTCOMPONENT")
            || self.record_kind.eq_ignore_ascii_case(b"LSSTROKEPATTERNCOMPONENT")
            || self.record_kind.eq_ignore_ascii_case(b"LSINTERNALCOMPONENT");
        let object_with_index = self.record_kind.get(..5).is_some_and(|p| p.eq_ignore_ascii_case(b"ASSOC"))
            || self.record_kind.get(..9).is_some_and(|p| p.eq_ignore_ascii_case(b"ACDBASSOC"))
            || self.record_kind.get(..6).is_some_and(|p| p.eq_ignore_ascii_case(b"ACDBSY"))
            || self.record_kind.eq_ignore_ascii_case(b"ACDBVIEWREP")
            || self.record_kind.eq_ignore_ascii_case(b"ACDBCENTERMARKACTIONBODY")
            || self.record_kind.eq_ignore_ascii_case(b"ACDBCENTERLINEACTIONBODY");
        // Only count collection lengths: the same group codes also carry IDs and colours.
        let class_count = (kind(b"CONTEXTDATAMANAGER") && matches!(code, 90 | 91))
            || ((kind(b"POINTCLOUDCOLORMAP") || kind(b"ACDBPOINTCLOUDCOLORMAP")
                || kind(b"LAYERFILTER") || kind(b"PARTIAL_VIEWING_INDEX")
                || kind(b"LIGHTLIST") || kind(b"SPATIAL_INDEX") || kind(b"SECTION_MANAGER")
                || kind(b"ACDBPERSSUBENTMANAGER") || kind(b"PERSUBENTMGR")
                || kind(b"ACDBSECTIONVIEWSTYLE") || kind(b"SECTIONVIEWSTYLE")) && code == 90)
            || (kind(b"SECTION_SETTINGS") && matches!(code, 90..=93))
            || ((kind(b"ACDBVIEWREP") || kind(b"SUNSTUDY")) && code == 91)
            || (kind(b"DATALINK") && code == 94)
            || ((kind(b"FIELD") || kind(b"ACDBFIELD")) && code == 93)
            || ((kind(b"ACDB_MTEXTOBJECTCONTEXTDATA_CLASS")
                || kind(b"ACDB_MTEXTATTRIBUTEOBJECTCONTEXTDATA_CLASS")) && code == 72)
            || (kind(b"ACDB_LEADEROBJECTCONTEXTDATA_CLASS") && code == 70)
            || ((kind(b"ACDB_HATCHSCALECONTEXTDATA_CLASS") || kind(b"ACDB_HATCHVIEWCONTEXTDATA_CLASS"))
                && matches!(code, 78 | 79 | 90 | 93 | 95 | 96 | 97));
        if class_count || dimension.is_some() || (hatch && matches!(code, 78 | 79 | 91 | 93 | 95 | 96 | 97 | 98))
            || (table_content && code == 92)
            || (section_line && code == 90)
            || (ltype && code == 73)
            || (dgn_component && code == 93)
            || (object_with_index && matches!(code, 70 | 90)) {
            let count = integer.or_else(|| value.and_then(|bytes| {
                std::str::from_utf8(bytes.trim_ascii()).ok()?.parse().ok()
            })).ok_or_else(invalid)?;
            if count < 0 { return Err(invalid()); }
            let count = usize::try_from(count).map_err(|_| limit())?;
            // Charge the largest rectangle declared in this record, regardless of field order.
            let mut charge = count;
            if let Some(i) = dimension {
                let growth = count.saturating_sub(self.dimensions[i]);
                self.dimensions[i] += growth;
                if self.dimensions[0].saturating_mul(self.dimensions[1]) > MAX_PAIRS_PER_RECORD {
                    return Err(limit());
                }
                charge = charge.saturating_add(growth.saturating_mul(self.dimensions[1 - i]));
            }
            self.declared_items = self.declared_items.checked_add(charge).ok_or_else(limit)?;
            if count > MAX_PAIRS_PER_RECORD || self.declared_items > MAX_DECLARED_ITEMS {
                return Err(limit());
            }
        }
        Ok(())
    }
}

fn invalid() -> DxfError {
    DxfError::Parse("Invalid DXF record".to_string())
}

fn limit() -> DxfError {
    DxfError::Parse("DXF record or parsing budget exceeded".to_string())
}

/// Inspect both supported encodings before the upstream parser builds objects.
impl Budget<'_> {
    fn decoded_cost(&self) -> usize {
        self.pairs.saturating_mul(64).saturating_add(self.records.saturating_mul(512))
            .saturating_add(self.declared_items.saturating_mul(96))
    }
}

pub fn validate(bytes: &[u8], cancellation: &SkCadCancellation) -> Result<usize, DxfError> {
    cancellation.checkpoint();
    if bytes.starts_with(b"AutoCAD Binary DXF") {
        return validate_binary(bytes.strip_prefix(BINARY_SENTINEL).ok_or_else(invalid)?, cancellation);
    }

    let mut lines = bytes.split(|b| *b == b'\n').peekable();
    let mut budget = Budget::default();
    while let Some(code) = lines.next() {
        cancellation.checkpoint();
        if code.trim_ascii().is_empty() && lines.clone().all(|rest| rest.trim_ascii().is_empty()) {
            break;
        }
        let code = std::str::from_utf8(code).ok().and_then(|s| s.trim().parse().ok()).ok_or_else(invalid)?;
        let value = lines.next().ok_or_else(invalid)?;
        budget.visit(code, Some(value), None)?;
    }
    Ok(budget.decoded_cost())
}

fn take<'a>(tail: &mut &'a [u8], count: usize) -> Result<&'a [u8], DxfError> {
    let (head, rest) = tail.split_at_checked(count).ok_or_else(invalid)?;
    *tail = rest;
    Ok(head)
}

fn word<const N: usize>(tail: &mut &[u8]) -> Result<[u8; N], DxfError> {
    take(tail, N)?.try_into().map_err(|_| invalid())
}

fn validate_binary(mut tail: &[u8], cancellation: &SkCadCancellation) -> Result<usize, DxfError> {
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
    }
    Ok(budget.decoded_cost())
}


#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn enforces_table_cell_budget_for_both_names_and_dimension_orders() {
        let token = SkCadCancellation::default();
        for name in ["DATATABLE", "ACDBDATATABLE"] {
            validate(format!("0\n{name}\n90\n8\n91\n16\n").as_bytes(), &token).unwrap();
            assert!(validate(format!("0\n{name}\n91\n256\n90\n256\n").as_bytes(), &token).is_err());
        }
    }

    #[test]
    fn entity_table_dimensions_apply_to_text_and_binary_headers_only() {
        let token = SkCadCancellation::default();
        for name in ["ACAD_TABLE", "TABLE"] {
            let header = format!("0\n{name}\n100\nAcDbEntity\n92\n65536\n100\nAcDbTable\n");
            validate(format!("{header}91\n8\n92\n16\n171\n1\n92\n65536\n").as_bytes(), &token).unwrap();
            for fields in ["91\n50001\n", "91\n250\n92\n201\n", "92\n201\n91\n250\n",
                "102\n{APP\n171\n1\n102\n}\n91\n50001\n"] {
                assert!(validate(format!("{header}{fields}").as_bytes(), &token).is_err());
            }
            let mut binary = BINARY_SENTINEL.to_vec();
            binary.extend_from_slice(format!("\0\0{name}\0").as_bytes());
            binary.extend_from_slice(&91i16.to_le_bytes());
            binary.extend_from_slice(&50001i32.to_le_bytes());
            assert!(validate(&binary, &token).is_err());
        }
    }

    #[test]
    fn field_aliases_share_one_declaration_budget() {
        let token = SkCadCancellation::default();
        let entries = "0\nFIELD\n93\n20000\n0\nACDBFIELD\n93\n20000\n";
        validate(entries.repeat(12).as_bytes(), &token).unwrap();
        assert!(validate(entries.repeat(13).as_bytes(), &token).is_err());
    }

    #[test]
    fn separates_class_header_values_from_following_collection_sizes() {
        let token = SkCadCancellation::default();
        let view = format!("0\nACDBVIEWREP\n100\nAcDbViewRep\n{}90\n-135791357\n70\n-3\n70\n-9\n{}",
            "90\n1\n".repeat(8), "90\n1\n".repeat(3));
        let style = format!("0\nSECTIONVIEWSTYLE\n100\nAcDbModelDocViewStyle\n90\n1\n100\nAcDbSectionViewStyle\n{}90\n33554687\n",
            "90\n1\n".repeat(7));
        for (header, subclass) in [(view, "AcDbViewRep"), (style, "AcDbSectionViewStyle")] {
            validate(format!("{header}90\n4\n").as_bytes(), &token).unwrap();
            assert!(validate(format!("{header}100\n{subclass}\n90\n50001\n").as_bytes(), &token).is_err());
        }
    }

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

    #[test]
    fn hatch_eof_spoof_does_not_bypass_budget() {
        let cancellation = SkCadCancellation::default();
        let payload = b"0\nSECTION\n2\nENTITIES\n0\nHATCH\n97\n2\n0\nENDSEC\n0\nEOF\n0\nTABLECONTENT\n92\n2000000000\n";
        assert!(validate(payload, &cancellation).is_err());
    }

    #[test]
    fn rejects_tablecontent_hatch98_sectionline_ltype_and_centermark_bombs() {
        let cancellation = SkCadCancellation::default();
        let cases: &[&[u8]] = &[
            b"0\nTABLECONTENT\n92\n1000000\n0\nEOF\n",
            b"0\nHATCH\n98\n1000000\n0\nEOF\n",
            b"0\nSECTIONLINE\n90\n1000000\n0\nEOF\n",
            b"0\nLTYPE\n73\n-1\n0\nEOF\n",
            b"0\nLTYPE\n73\n1000000\n0\nEOF\n",
            b"0\nACDBCENTERMARKACTIONBODY\n90\n1000000\n0\nEOF\n",
            b"0\nLIGHTLIST\n90\n1000000\n0\nEOF\n",
            b"0\nDATALINK\n94\n1000000\n0\nEOF\n",
            b"0\nSPATIAL_INDEX\n90\n1000000\n0\nEOF\n",
            b"0\nSECTION_MANAGER\n90\n1000000\n0\nEOF\n",
            b"0\nACDBPERSSUBENTMANAGER\n90\n1000000\n0\nEOF\n",
            b"0\nPERSUBENTMGR\n90\n1000000\n0\nEOF\n",
            b"0\nACDBSECTIONVIEWSTYLE\n90\n1000000\n0\nEOF\n",
            b"0\nSECTIONVIEWSTYLE\n90\n1000000\n0\nEOF\n",
            b"0\nSUNSTUDY\n91\n1000000\n0\nEOF\n",
            b"0\nACDB_MTEXTOBJECTCONTEXTDATA_CLASS\n72\n1000000\n0\nEOF\n",
            b"0\nACDB_MTEXTATTRIBUTEOBJECTCONTEXTDATA_CLASS\n72\n1000000\n0\nEOF\n",
            b"0\nACDB_LEADEROBJECTCONTEXTDATA_CLASS\n70\n1000000\n0\nEOF\n",
            b"0\nFIELD\n93\n1000000\n0\nEOF\n",
            b"0\nACDB_HATCHSCALECONTEXTDATA_CLASS\n95\n1000000\n0\nEOF\n",
            b"0\nACDB_HATCHVIEWCONTEXTDATA_CLASS\n96\n1000000\n0\nEOF\n",
            b"0\nACDB_HATCHVIEWCONTEXTDATA_CLASS\n97\n1000000\n0\nEOF\n",
        ];
        for payload in cases {
            assert!(validate(payload, &cancellation).is_err(), "expected error for {:?}", String::from_utf8_lossy(payload));
        }
    }
}

#[test]
fn class_sizes_are_cumulative_but_other_ids_are_not_sizes() {
    let token = SkCadCancellation::default();
    for (kind, code) in [("CONTEXTDATAMANAGER", 91), ("ACDBPOINTCLOUDCOLORMAP", 90),
        ("POINTCLOUDCOLORMAP", 90), ("ACDB_HATCHSCALECONTEXTDATA_CLASS", 78),
        ("ACDB_HATCHVIEWCONTEXTDATA_CLASS", 93), ("SECTION_SETTINGS", 92), ("ACDBVIEWREP", 91)] {
        let record = format!("0\n{kind}\n{code}\n50000\n");
        assert!(validate(record.as_bytes(), &token).is_ok());
        assert!(validate(record.repeat(11).as_bytes(), &token).is_err());
    }
    assert!(validate(b"0\nLINE\n90\n500001\n", &token).is_ok());
}
