use std::collections::HashMap;
use std::fs::File;
use std::io::{Cursor, Read};
use std::path::{Path, PathBuf};
use std::sync::Arc;

use acadrust::io::dwg::DwgReadOptions;
use acadrust::io::dxf::DxfReaderConfiguration;
use acadrust::{CadDocument, DwgReader, DxfReader};

use crate::cancellation::{CancellableStream, SkCadCancellation};
use crate::dxf_budget;

const MAX_RESOLVED_XREFS: usize = 16;
const MAX_XREF_DWG_BYTES: u64 = 32 * 1024 * 1024;
const MAX_XREF_DXF_BYTES: u64 = 24 * 1024 * 1024;
const MAX_XREF_DWG_DECOMPRESSED_BYTES: usize = 96 * 1024 * 1024;
const MAX_TOTAL_XREF_DECOMPRESSED_BYTES: usize = 192 * 1024 * 1024;

#[derive(Default)]
pub struct ResolvedXrefs {
    pub docs: HashMap<String, Arc<CadDocument>>,
    pub resolved_count: u32,
    pub missing_count: u32,
}

fn is_supported_cad_filename(name: &str) -> bool {
    let lower = name.to_ascii_lowercase();
    lower.ends_with(".dwg") || lower.ends_with(".dxf")
}

fn is_supported_cad_path(path: &Path) -> bool {
    path.file_name()
        .and_then(|n| n.to_str())
        .map(is_supported_cad_filename)
        .unwrap_or(false)
}

pub fn parse_xref_aliases(raw: Option<&str>) -> HashMap<String, PathBuf> {
    let mut map = HashMap::new();
    let Some(raw) = raw else {
        return map;
    };
    for line in raw.lines().take(512) {
        let Some((alias, path)) = line.split_once('\t') else {
            continue;
        };
        let key = alias.trim().to_lowercase();
        let target = path.trim();
        if key.is_empty()
            || target.is_empty()
            || key.contains(['\0', '\r', '\n', '\t'])
            || target.contains(['\0', '\r', '\n', '\t'])
        {
            continue;
        }
        let target_path = PathBuf::from(target);
        if !is_supported_cad_path(&target_path) {
            continue;
        }
        map.insert(key, target_path);
    }
    map
}

pub fn resolve_document_xrefs(
    main_path: &Path,
    doc: &CadDocument,
    aliases: &HashMap<String, PathBuf>,
    cancellation: &SkCadCancellation,
) -> ResolvedXrefs {
    let mut out = ResolvedXrefs::default();
    let main_canon = std::fs::canonicalize(main_path).ok();
    // Cache failures too, so a bad file is never parsed repeatedly under aliases.
    let mut loaded: HashMap<PathBuf, Option<Arc<CadDocument>>> = HashMap::new();

    let mut remaining_decompressed_budget = MAX_TOTAL_XREF_DECOMPRESSED_BYTES;

    for block in doc.block_records.iter() {
        cancellation.checkpoint();
        let is_xref = (block.flags.is_xref
            || block.flags.is_xref_overlay
            || !block.xref_path.is_empty())
            && block.entity_handles.is_empty();
        if !is_xref {
            continue;
        }
        if out.docs.len() >= MAX_RESOLVED_XREFS {
            out.missing_count = out.missing_count.saturating_add(1);
            continue;
        }
        let candidates = candidate_leaf_names(&block.xref_path, &block.name);
        // Only the host can authorize another file. A matching sibling name is insufficient.
        let Some(xref_path) = candidates.iter().find_map(|leaf| aliases.get(leaf)) else {
            out.missing_count = out.missing_count.saturating_add(1);
            continue;
        };
        if !is_supported_cad_path(&xref_path) {
            out.missing_count = out.missing_count.saturating_add(1);
            continue;
        }
        let Ok(canon) = std::fs::canonicalize(&xref_path) else {
            out.missing_count = out.missing_count.saturating_add(1);
            continue;
        };
        if !is_supported_cad_path(&canon) || main_canon.as_ref() == Some(&canon) {
            out.missing_count = out.missing_count.saturating_add(1);
            continue;
        }
        let entry = loaded.entry(canon).or_insert_with_key(|path| {
            let allowance = MAX_XREF_DWG_DECOMPRESSED_BYTES.min(remaining_decompressed_budget);
            if allowance == 0 { return None; }
            let (doc, cost) = load_xref_document(path, allowance, cancellation)?;
            remaining_decompressed_budget = remaining_decompressed_budget.saturating_sub(cost);
            Some(Arc::new(doc))
        });
        if let Some(xref_doc) = entry {
            out.docs.insert(block.name.to_uppercase(), Arc::clone(xref_doc));
            out.resolved_count = out.resolved_count.saturating_add(1);
        } else {
            out.missing_count = out.missing_count.saturating_add(1);
        }
    }
    out
}

pub(crate) fn candidate_leaf_names(xref_path: &str, block_name: &str) -> Vec<String> {
    let mut out = Vec::new();
    let trimmed = xref_path.trim();
    if !trimmed.is_empty() {
        let leaf = trimmed
            .rsplit(['/', '\\'])
            .next()
            .unwrap_or(trimmed)
            .trim();
        if !leaf.is_empty() && leaf != "." && leaf != ".." && !leaf.contains('\0') {
            let lower = leaf.to_lowercase();
            if is_supported_cad_filename(&lower) {
                out.push(lower);
            } else {
                out.push(format!("{lower}.dwg"));
                out.push(format!("{lower}.dxf"));
            }
        }
    }
    let b = block_name.trim();
    if !b.is_empty() && !b.starts_with('*') && !b.contains(['/', '\\', '\0']) {
        let lower = b.to_lowercase();
        let block_candidates = if is_supported_cad_filename(&lower) {
            vec![lower]
        } else {
            vec![format!("{lower}.dwg"), format!("{lower}.dxf")]
        };
        for cand in block_candidates {
            if !out.contains(&cand) {
                out.push(cand);
            }
        }
    }
    out
}

fn dwg_allowance(size: usize, remaining: usize) -> usize {
    size.saturating_mul(16).max(12 * 1024 * 1024).min(MAX_XREF_DWG_DECOMPRESSED_BYTES).min(remaining)
}

fn load_xref_document(
    path: &Path,
    decompressed_budget: usize,
    cancellation: &SkCadCancellation,
) -> Option<(CadDocument, usize)> {
    cancellation.checkpoint();
    let meta = File::open(path).and_then(|f| f.metadata()).ok()?;
    if !meta.is_file() {
        return None;
    }
    let is_dwg = crate::is_dwg_file(path, cancellation);
    if is_dwg {
        if meta.len() > MAX_XREF_DWG_BYTES || decompressed_budget == 0 {
            return None;
        }
        if crate::dwg_is_password_protected(path, cancellation) {
            return None;
        }
        // Charge the full expansion allowance given to the reader, even for highly compressed files.
        let decompressed_budget = dwg_allowance(meta.len() as usize, decompressed_budget);
        let opts = DwgReadOptions::failsafe().with_max_decompressed_bytes(decompressed_budget);
        let stream = CancellableStream::new(File::open(path).ok()?, cancellation);
        let mut reader = DwgReader::from_stream_with_options(stream, opts);
        let token = cancellation.clone();
        reader.set_progress_callback(std::sync::Arc::new(move |_| token.checkpoint()));
        let mut read = || reader.read().ok();
        let doc = if let Some(pool) = crate::rayon_pool() { pool.install(read) } else { read() }?;
        cancellation.checkpoint();
        Some((doc, decompressed_budget))
    } else {
        if meta.len() > MAX_XREF_DXF_BYTES {
            return None;
        }
        let file = File::open(path).ok()?;
        let mut bytes = Vec::new();
        CancellableStream::new(file, cancellation)
            .take(MAX_XREF_DXF_BYTES + 1)
            .read_to_end(&mut bytes)
            .ok()?;
        if bytes.len() as u64 > MAX_XREF_DXF_BYTES {
            return None;
        }
        let decoded = dxf_budget::validate(&bytes, cancellation).ok()?;
        let estimated = decoded.saturating_add(bytes.len()).max(1024 * 1024);
        if estimated > decompressed_budget {
            return None;
        }
        let config = DxfReaderConfiguration {
            failsafe: true,
            default_encoding: Some("GBK".to_string()),
        };
        let read = || DxfReader::from_reader(CancellableStream::new(Cursor::new(bytes), cancellation))
            .ok()?.with_configuration(config).read().ok();
        let doc = if let Some(pool) = crate::rayon_pool() { pool.install(read) } else { read() }?;
        cancellation.checkpoint();
        Some((doc, estimated))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use acadrust::tables::BlockRecord;

    fn make_minimal_dxf() -> &'static str {
        "0\nSECTION\n2\nENTITIES\n0\nLINE\n8\n0\n10\n0.0\n20\n0.0\n11\n10.0\n21\n0.0\n0\nENDSEC\n0\nEOF\n"
    }

    fn make_doc_with_xref(block_name: &str, xref_path: &str) -> CadDocument {
        let mut doc = CadDocument::new();
        let mut rec = BlockRecord::new(block_name.to_string());
        rec.flags.is_xref = true;
        rec.xref_path = xref_path.to_string();
        doc.block_records.add(rec).unwrap();
        doc
    }

    #[test]
    fn candidate_leaf_names_only_emit_cad_extensions() {
        let cands = candidate_leaf_names("../../../etc/passwd", "secret");
        assert!(cands.iter().all(|c| c.ends_with(".dwg") || c.ends_with(".dxf")));
        assert!(!cands.contains(&"passwd".to_string()));
        assert!(!cands.contains(&"secret".to_string()));
    }

    #[test]
    fn parse_xref_aliases_rejects_non_cad_and_control_chars() {
        let raw = "good.dxf\t/tmp/a.dxf\nbad.json\t/tmp/secret.json\ninject\r.dxf\t/tmp/b.dxf\n";
        let map = parse_xref_aliases(Some(raw));
        assert_eq!(map.len(), 1);
        assert!(map.contains_key("good.dxf"));
    }

    #[test]
    fn resolve_document_xrefs_blocks_non_cad_siblings_and_symlinks() {
        let base = std::env::temp_dir().join(format!(
            "sk_xref_test_{}_{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let work_dir = base.join("work");
        let outside_dir = base.join("outside");
        std::fs::create_dir_all(&work_dir).unwrap();
        std::fs::create_dir_all(&outside_dir).unwrap();

        let main_path = work_dir.join("main.dxf");
        std::fs::write(&main_path, make_minimal_dxf()).unwrap();
        let valid_sibling = work_dir.join("grid.dxf");
        std::fs::write(&valid_sibling, make_minimal_dxf()).unwrap();
        let non_cad_sibling = work_dir.join("notes.json");
        std::fs::write(&non_cad_sibling, "{\"secret\":1}").unwrap();

        let outside_dxf = outside_dir.join("escaped.dxf");
        std::fs::write(&outside_dxf, make_minimal_dxf()).unwrap();
        #[cfg(unix)]
        std::os::unix::fs::symlink(&outside_dxf, work_dir.join("escaped.dxf")).unwrap();

        let mut doc = make_doc_with_xref("GRID", "C:\\old\\path\\grid.dxf");
        let mut sym_rec = BlockRecord::new("ESCAPED".to_string());
        sym_rec.flags.is_xref = true;
        sym_rec.xref_path = "escaped.dxf".to_string();
        doc.block_records.add(sym_rec).unwrap();
        let mut json_rec = BlockRecord::new("NOTES".to_string());
        json_rec.flags.is_xref = true;
        json_rec.xref_path = "notes.json".to_string();
        doc.block_records.add(json_rec).unwrap();

        let cancel = SkCadCancellation::default();
        let implicit = resolve_document_xrefs(&main_path, &doc, &HashMap::new(), &cancel);
        assert_eq!(implicit.resolved_count, 0);
        assert_eq!(implicit.missing_count, 3);
        let aliases = HashMap::from([("grid.dxf".to_string(), valid_sibling)]);
        let resolved = resolve_document_xrefs(&main_path, &doc, &aliases, &cancel);

        assert_eq!(resolved.resolved_count, 1);
        assert!(resolved.docs.contains_key("GRID"));
        assert!(!resolved.docs.contains_key("ESCAPED"));
        assert!(!resolved.docs.contains_key("NOTES"));
        assert_eq!(resolved.missing_count, 2);

        let mut second = BlockRecord::new("SECOND_GRID");
        second.flags.is_xref = true;
        second.xref_path = "grid.dxf".into();
        doc.block_records.add(second).unwrap();
        let shared = resolve_document_xrefs(&main_path, &doc, &aliases, &cancel);
        assert_eq!(shared.resolved_count, 2);
        assert_eq!(shared.missing_count, 2);
        assert!(Arc::ptr_eq(&shared.docs["GRID"], &shared.docs["SECOND_GRID"]));

        let recursive_alias = HashMap::from([("grid.dxf".to_string(), main_path.clone())]);
        let recursive = resolve_document_xrefs(&main_path, &doc, &recursive_alias, &cancel);
        assert_eq!(recursive.resolved_count, 0);
        assert_eq!(recursive.missing_count, 4);

        let _ = std::fs::remove_dir_all(&base);
    }
}

#[test]
fn external_readers_cannot_overbook_shared_expansion_budget() {
    let mut left = MAX_TOTAL_XREF_DECOMPRESSED_BYTES;
    for size in [100, 4000, 12 << 20, 12 << 20] {
        let allowed = dwg_allowance(size, left);
        assert!(allowed <= MAX_XREF_DWG_DECOMPRESSED_BYTES && allowed <= left);
        left -= allowed;
    }
    assert_eq!(left, 0);
}
