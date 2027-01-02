mod cancellation;
mod color_resolve;
mod dxf_budget;
mod ffi_types;
mod proxy_graphics;
mod tessellate;
mod text_clean;
mod xref_resolve;

use std::collections::HashMap;
use std::ffi::CStr;
use std::fs::File;
use std::io::{Cursor, Read, Seek, SeekFrom};
use std::os::raw::c_char;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::OnceLock;

use acadrust::document::{Preview, PreviewFormat};
use acadrust::entities::{
    Arc, Circle, EntityType, Insert, Line, LwPolyline, LwVertex, MText, Text,
};
use acadrust::error::DxfError;
use acadrust::io::dwg::DwgReadOptions;
use acadrust::io::dxf::DxfReaderConfiguration;
use acadrust::tables::{BlockRecord, Layer};
use acadrust::types::{Color, Vector3};
use acadrust::{CadDocument, DwgReader, DwgWriter, DxfReader, DxfWriter};

pub use ffi_types::{
    SkCadBlockInsertEntry, SkCadEntityKind, SkCadEntityMeta, SkCadLayerEntry, SkCadLayoutSlice,
    SkCadLineInstance, SkCadPreviewFormat, SkCadStatusCode, SkCadTextEntry, SkCadTileChunk,
    SkCadTriangleVertex,
};
pub use cancellation::SkCadCancellation;
use cancellation::CancellableStream;
use tessellate::tessellate_document;
use xref_resolve::{parse_xref_aliases, resolve_document_xrefs};

pub struct SkCadOpenResult {
    status: SkCadStatusCode,
    error_utf8: Vec<u8>,
    compatibility_utf8: Vec<u8>,
    format_version_utf8: Vec<u8>,
    preview_bytes: Vec<u8>,
    preview_format: SkCadPreviewFormat,
    string_table: Vec<u8>,
    layers: Vec<SkCadLayerEntry>,
    layouts: Vec<SkCadLayoutSlice>,
    chunks: Vec<SkCadTileChunk>,
    lines: Vec<SkCadLineInstance>,
    line_entity_indices: Vec<u32>,
    triangles: Vec<SkCadTriangleVertex>,
    texts: Vec<SkCadTextEntry>,
    entities: Vec<SkCadEntityMeta>,
    block_inserts: Vec<SkCadBlockInsertEntry>,
    missing_xref_count: u32,
    resolved_xref_count: u32,
    unsupported_entity_count: u32,
    insunits: i16,
}

impl SkCadOpenResult {
    fn error(
        status: SkCadStatusCode,
        message: impl Into<String>,
        preview: Option<Preview>,
        format_version: String,
    ) -> Self {
        let (preview_bytes, preview_format) = encode_preview(preview);
        Self {
            status,
            error_utf8: message.into().into_bytes(),
            compatibility_utf8: Vec::new(),
            format_version_utf8: format_version.into_bytes(),
            preview_bytes,
            preview_format,
            string_table: Vec::new(),
            layers: Vec::new(),
            layouts: Vec::new(),
            chunks: Vec::new(),
            lines: Vec::new(),
            line_entity_indices: Vec::new(),
            triangles: Vec::new(),
            texts: Vec::new(),
            entities: Vec::new(),
            block_inserts: Vec::new(),
            missing_xref_count: 0,
            resolved_xref_count: 0,
            unsupported_entity_count: 0,
            insunits: 0,
        }
    }
}

fn rayon_pool() -> Option<&'static rayon::ThreadPool> {
    static POOL: OnceLock<Option<rayon::ThreadPool>> = OnceLock::new();
    POOL.get_or_init(|| {
        let threads = std::thread::available_parallelism()
            .map(|n| n.get().clamp(2, 4))
            .unwrap_or(3);
        rayon::ThreadPoolBuilder::new()
            .num_threads(threads)
            .build()
            .ok()
    })
    .as_ref()
}

fn cstr_to_opt_str<'a>(ptr: *const c_char) -> Option<&'a str> {
    if ptr.is_null() {
        return None;
    }
    unsafe { CStr::from_ptr(ptr) }.to_str().ok()
}

pub(crate) fn is_dwg_file(path: &Path, cancellation: &SkCadCancellation) -> bool {
    if let Ok(file) = File::open(path) {
        let mut file = CancellableStream::new(file, cancellation);
        let mut magic = [0u8; 4];
        if file.read_exact(&mut magic).is_ok() && &magic == b"AC10" {
            // Both binary DWG and ASCII/binary DXF can carry AC10xx, so verify non-text bytes
            let mut probe = [0u8; 64];
            if file.seek(SeekFrom::Start(0)).is_ok() {
                if let Ok(n) = file.read(&mut probe) {
                    if probe[..n].contains(&0) {
                        return true;
                    }
                }
            }
        }
    }
    path.extension()
        .and_then(|e| e.to_str())
        .is_some_and(|ext| ext.eq_ignore_ascii_case("dwg"))
}

fn encode_preview(preview: Option<Preview>) -> (Vec<u8>, SkCadPreviewFormat) {
    let Some(preview) = preview else {
        return (Vec::new(), SkCadPreviewFormat::None);
    };
    match preview.format {
        PreviewFormat::Png => (preview.data, SkCadPreviewFormat::Png),
        PreviewFormat::Bmp => {
            if preview.data.len() < 4 {
                return (Vec::new(), SkCadPreviewFormat::None);
            }
            if preview.data.starts_with(b"BM") {
                return (preview.data, SkCadPreviewFormat::Bmp);
            }
            // Prepend 14-byte BITMAPFILEHEADER to DIB payload
            let dib = &preview.data;
            let Some(file_size_usize) = 14usize.checked_add(dib.len()) else {
                return (Vec::new(), SkCadPreviewFormat::None);
            };
            let Ok(file_size) = u32::try_from(file_size_usize) else {
                return (Vec::new(), SkCadPreviewFormat::None);
            };
            let header_size = u32::from_le_bytes([dib[0], dib[1], dib[2], dib[3]]);
            let bit_count = if dib.len() >= 16 {
                u16::from_le_bytes([dib[14], dib[15]])
            } else {
                0
            };
            let colors_used = if dib.len() >= 36 {
                u32::from_le_bytes([dib[32], dib[33], dib[34], dib[35]])
            } else {
                0
            };
            let palette_entries = if colors_used > 0 {
                colors_used
            } else if bit_count <= 8 && bit_count > 0 {
                1u32 << bit_count
            } else {
                0
            };
            let palette_bytes = palette_entries.saturating_mul(4);
            let pixel_offset = 14u32
                .saturating_add(header_size)
                .saturating_add(palette_bytes)
                .min(file_size);
            let mut out = Vec::with_capacity(file_size_usize);
            out.extend_from_slice(b"BM");
            out.extend_from_slice(&file_size.to_le_bytes());
            out.extend_from_slice(&0u32.to_le_bytes());
            out.extend_from_slice(&pixel_offset.to_le_bytes());
            out.extend_from_slice(dib);
            (out, SkCadPreviewFormat::Bmp)
        }
        PreviewFormat::Wmf => (Vec::new(), SkCadPreviewFormat::None),
    }
}

fn cancellable_dwg_reader(
    path: &Path,
    options: DwgReadOptions,
    cancellation: &SkCadCancellation,
) -> Result<DwgReader<CancellableStream<File>>, DxfError> {
    let stream = CancellableStream::new(File::open(path)?, cancellation);
    let mut reader = DwgReader::from_stream_with_options(stream, options);
    let cancellation = cancellation.clone();
    reader.set_progress_callback(std::sync::Arc::new(move |_| cancellation.checkpoint()));
    Ok(reader)
}

const MAX_DWG_BYTES: u64 = 64 * 1024 * 1024;
const MAX_DWG_DECOMPRESSED_BYTES: usize = 192 * 1024 * 1024;
const MAX_DWG_PREVIEW_BYTES: usize = 16 * 1024 * 1024;

fn extract_dwg_preview_best_effort(path: &Path, cancellation: &SkCadCancellation) -> Option<Preview> {
    let opts = DwgReadOptions::default().with_max_decompressed_bytes(MAX_DWG_DECOMPRESSED_BYTES);
    let mut reader = cancellable_dwg_reader(path, opts, cancellation).ok()?;
    let info = reader.read_file_header().ok()?;
    if info.preview_address <= 0 {
        return None;
    }
    let base = info.preview_address as u64;
    let raw_file = File::open(path).ok()?;
    let file_len = raw_file.metadata().ok()?.len();
    let mut file = CancellableStream::new(raw_file, cancellation);
    file.seek(SeekFrom::Start(base)).ok()?;
    let mut head = [0u8; 20];
    file.read_exact(&mut head).ok()?;
    let overall = acadrust::io::dwg::preview::overall_size(&head)?;
    if overall == 0 || overall >= MAX_DWG_PREVIEW_BYTES {
        return None;
    }
    let total = acadrust::io::dwg::preview::container_len(overall);
    if !base.checked_add(total as u64).is_some_and(|end| end <= file_len) {
        return None;
    }
    let mut buf = vec![0u8; total];
    file.seek(SeekFrom::Start(base)).ok()?;
    file.read_exact(&mut buf).ok()?;
    acadrust::io::dwg::preview::parse_preview(&buf, base)
}

pub(crate) fn dwg_is_password_protected(path: &Path, cancellation: &SkCadCancellation) -> bool {
    let opts = DwgReadOptions::default().with_max_decompressed_bytes(MAX_DWG_DECOMPRESSED_BYTES);
    let Ok(mut reader) = cancellable_dwg_reader(path, opts, cancellation) else {
        return false;
    };
    let Ok(info) = reader.read_file_header() else {
        return false;
    };
    info.security_type != 0
        || info
            .section_descriptors
            .iter()
            .any(|s| s.name == "AcDb:Security")
}

fn open_dwg(
    path: &Path,
    _password: Option<&str>,
    xref_aliases: &HashMap<String, PathBuf>,
    cancellation: &SkCadCancellation,
) -> SkCadOpenResult {
    let metadata = match File::open(path).and_then(|file| file.metadata()) {
        Ok(meta) => meta,
        Err(err) => {
            return SkCadOpenResult::error(
                SkCadStatusCode::UnsupportedOrCorrupt,
                err.to_string(),
                None,
                "DWG".to_string(),
            );
        }
    };
    if !metadata.is_file() || metadata.len() > MAX_DWG_BYTES {
        return SkCadOpenResult::error(
            SkCadStatusCode::UnsupportedOrCorrupt,
            "DWG is too large to preview",
            None,
            "DWG".to_string(),
        );
    }

    if dwg_is_password_protected(path, cancellation) {
        return SkCadOpenResult::error(
            SkCadStatusCode::PasswordRequired,
            "Drawing is password-protected or encrypted",
            None,
            "DWG".to_string(),
        );
    }

    let opts = DwgReadOptions::failsafe().with_max_decompressed_bytes(MAX_DWG_DECOMPRESSED_BYTES);

    let read_doc = || -> Result<CadDocument, DxfError> {
        let mut reader = cancellable_dwg_reader(path, opts.clone(), cancellation)?;
        let mut doc = reader.read()?;
        cancellation.checkpoint();
        doc.source_path = Some(path.to_string_lossy().into_owned());
        Ok(doc)
    };

    let result = if let Some(pool) = rayon_pool() {
        pool.install(read_doc)
    } else {
        read_doc()
    };

    match result {
        Ok(doc) => build_success_result(path, doc, xref_aliases, cancellation),
        Err(err) => {
            cancellation.checkpoint();
            let preview = extract_dwg_preview_best_effort(path, cancellation);
            SkCadOpenResult::error(
                SkCadStatusCode::UnsupportedOrCorrupt,
                err.to_string(),
                preview,
                "DWG".to_string(),
            )
        }
    }
}

fn open_dxf(
    path: &Path,
    xref_aliases: &HashMap<String, PathBuf>,
    cancellation: &SkCadCancellation,
) -> SkCadOpenResult {
    let config = DxfReaderConfiguration {
        failsafe: true,
        default_encoding: Some("GBK".to_string()),
    };
    const MAX_DXF_BYTES: u64 = 32 * 1024 * 1024;
    let read_input = || -> std::io::Result<Vec<u8>> {
        let file = File::open(path)?;
        let metadata = file.metadata()?;
        if !metadata.is_file() || metadata.len() > MAX_DXF_BYTES {
            return Err(std::io::Error::new(std::io::ErrorKind::InvalidData, "DXF is too large to preview"));
        }
        let mut bytes = Vec::new();
        CancellableStream::new(file, cancellation).take(MAX_DXF_BYTES + 1).read_to_end(&mut bytes)?;
        if bytes.len() as u64 > MAX_DXF_BYTES {
            return Err(std::io::Error::new(std::io::ErrorKind::InvalidData, "DXF is too large to preview"));
        }
        Ok(bytes)
    };
    let doc = (|| -> Result<CadDocument, DxfError> {
        let bytes = read_input()?;
        dxf_budget::validate(&bytes, cancellation)?;
        let mut doc = DxfReader::from_reader(CancellableStream::new(Cursor::new(bytes), cancellation))
            .map(|reader| reader.with_configuration(config))
            .and_then(|reader| reader.read())?;
        doc.source_path = Some(path.to_string_lossy().into_owned());
        Ok(doc)
    })();

    match doc {
        Ok(doc) => build_success_result(path, doc, xref_aliases, cancellation),
        Err(err) => SkCadOpenResult::error(
            SkCadStatusCode::UnsupportedOrCorrupt,
            err.to_string(),
            None,
            "DXF".to_string(),
        ),
    }
}

fn compatibility_report(doc: &CadDocument, refs: &xref_resolve::ResolvedXrefs, proxies: u32) -> Vec<u8> {
    let mut rows = std::collections::BTreeSet::new();
    rows.insert(format!("P\t{proxies}"));
    for style in doc.text_styles.iter().take(4096) {
        for file in [&style.font_file, &style.big_font_file] {
            let leaf = file.rsplit(['/', '\\']).next().unwrap_or("").trim();
            if leaf.to_ascii_lowercase().ends_with(".shx") && leaf.len() <= 255 && !leaf.contains(char::is_control) {
                rows.insert(format!("F\t{leaf}"));
            }
        }
    }
    for block in doc.block_records.iter().filter(|b|
        (b.flags.is_xref || b.flags.is_xref_overlay || !b.xref_path.is_empty()) && b.entity_handles.is_empty()
    ).take(256) {
        if let Some(name) = xref_resolve::candidate_leaf_names(&block.xref_path, &block.name).first() {
            if name.len() <= 255 && !name.contains(char::is_control) {
                let status = if refs.docs.contains_key(&block.name.to_uppercase()) { "R" } else { "M" };
                rows.insert(format!("{status}\t{name}"));
            }
        }
    }
    rows.into_iter().collect::<Vec<_>>().join("\n").into_bytes()
}

fn build_success_result(
    main_path: &Path,
    doc: CadDocument,
    xref_aliases: &HashMap<String, PathBuf>,
    cancellation: &SkCadCancellation,
) -> SkCadOpenResult {
    cancellation.checkpoint();
    let format_version = format!("{:?}", doc.version);
    let preview = doc.preview.clone();
    let (preview_bytes, preview_format) = encode_preview(preview);
    let resolved_xrefs = resolve_document_xrefs(main_path, &doc, xref_aliases, cancellation);
    let tess = tessellate_document(&doc, &resolved_xrefs, cancellation);

    if tess.lines.is_empty() && tess.triangles.is_empty() && tess.texts.is_empty() {
        return SkCadOpenResult {
            status: SkCadStatusCode::UnsupportedOrCorrupt,
            error_utf8: b"No displayable geometry found in CAD file".to_vec(),
            compatibility_utf8: Vec::new(),
            format_version_utf8: format_version.into_bytes(),
            preview_bytes,
            preview_format,
            string_table: Vec::new(),
            layers: tess.layers,
            layouts: Vec::new(),
            chunks: Vec::new(),
            lines: Vec::new(),
            line_entity_indices: Vec::new(),
            triangles: Vec::new(),
            texts: Vec::new(),
            entities: Vec::new(),
            block_inserts: Vec::new(),
            missing_xref_count: tess.missing_xref_count,
            resolved_xref_count: tess.resolved_xref_count,
            unsupported_entity_count: tess.unsupported_entity_count,
            insunits: tess.insunits,
        };
    }

    SkCadOpenResult {
        status: SkCadStatusCode::Ok,
        error_utf8: Vec::new(),
        compatibility_utf8: compatibility_report(&doc, &resolved_xrefs, tess.proxy_count),
        format_version_utf8: format_version.into_bytes(),
        preview_bytes,
        preview_format,
        string_table: tess.string_table,
        layers: tess.layers,
        layouts: tess.layouts,
        chunks: tess.chunks,
        lines: tess.lines,
        line_entity_indices: tess.line_entity_indices,
        triangles: tess.triangles,
        texts: tess.texts,
        entities: tess.entities,
        block_inserts: tess.block_inserts,
        missing_xref_count: tess.missing_xref_count,
        resolved_xref_count: tess.resolved_xref_count,
        unsupported_entity_count: tess.unsupported_entity_count,
        insunits: tess.insunits,
    }
}

fn build_sample_document() -> Result<CadDocument, DxfError> {
    let mut doc = CadDocument::new();
    doc.header.insertion_units = 4; // Millimeters

    for (lt_name, pattern_len) in [("CENTER", 12.0), ("DASHED", 8.0)] {
        if doc.line_types.get(lt_name).is_none() {
            let mut lt = acadrust::tables::LineType::new(lt_name);
            lt.pattern_length = pattern_len;
            doc.line_types.add(lt)?;
        }
    }

    for (name, color, line_type, line_weight) in [
        ("WALL", Color::Index(7), "Continuous", acadrust::types::LineWeight::Value(50)),
        ("AXIS", Color::Index(1), "CENTER", acadrust::types::LineWeight::Default),
        ("MEP", Color::Index(3), "DASHED", acadrust::types::LineWeight::Value(25)),
    ] {
        if doc.layers.get(name).is_none() {
            let mut layer = Layer::new(name);
            layer.color = color;
            layer.line_type = line_type.to_string();
            layer.line_weight = line_weight;
            doc.layers.add(layer)?;
        }
    }

    let mut frame = LwPolyline::new();
    frame.common.layer = "WALL".to_string();
    frame.is_closed = true;
    frame.vertices = vec![
        LwVertex::from_coords(0.0, 0.0),
        LwVertex::from_coords(12000.0, 0.0),
        LwVertex::from_coords(12000.0, 8000.0),
        LwVertex::from_coords(0.0, 8000.0),
    ];
    doc.add_entity(EntityType::LwPolyline(frame))?;

    let mut axis = Line::from_coords(-1000.0, 4000.0, 0.0, 13000.0, 4000.0, 0.0);
    axis.common.layer = "AXIS".to_string();
    doc.add_entity(EntityType::Line(axis))?;

    let mut circle = Circle::from_center_radius(Vector3::new(6000.0, 4000.0, 0.0), 1200.0);
    circle.common.layer = "MEP".to_string();
    doc.add_entity(EntityType::Circle(circle))?;

    let mut arc = Arc::new();
    arc.common.layer = "MEP".to_string();
    arc.center = Vector3::new(2000.0, 2000.0, 0.0);
    arc.radius = 900.0;
    arc.start_angle = 0.0;
    arc.end_angle = std::f64::consts::FRAC_PI_2;
    doc.add_entity(EntityType::Arc(arc))?;

    let mut title = Text::with_value("轴网 A-1", Vector3::new(600.0, 4300.0, 0.0));
    title.common.layer = "AXIS".to_string();
    title.height = 350.0;
    doc.add_entity(EntityType::Text(title))?;

    let mut mtext = MText::with_value(
        r"{\fSimSun;\A1;配电箱 AL1\P%%c12@200 %%13216@150}",
        Vector3::new(5200.0, 5600.0, 0.0),
    );
    mtext.common.layer = "MEP".to_string();
    mtext.height = 300.0;
    doc.add_entity(EntityType::MText(Box::new(mtext)))?;

    // Reusable MEP symbol block for block counting & entity inspection tests
    if doc.block_records.get("LED_PANEL").is_none() {
        let mut sym = BlockRecord::new("LED_PANEL");
        let mut box_outline = LwPolyline::new();
        box_outline.is_closed = true;
        box_outline.vertices = vec![
            LwVertex::from_coords(-300.0, -300.0),
            LwVertex::from_coords(300.0, -300.0),
            LwVertex::from_coords(300.0, 300.0),
            LwVertex::from_coords(-300.0, 300.0),
        ];
        let h_box = doc.add_entity(EntityType::LwPolyline(box_outline))?;
        let diag = Line::from_coords(-300.0, -300.0, 0.0, 300.0, 300.0, 0.0);
        let h_diag = doc.add_entity(EntityType::Line(diag))?;
        sym.entity_handles.push(h_box);
        sym.entity_handles.push(h_diag);
        doc.block_records.add(sym)?;
    }
    for (x, y) in [(3000.0, 2000.0), (6000.0, 2000.0), (9000.0, 2000.0)] {
        let mut ins = Insert::new("LED_PANEL", Vector3::new(x, y, 0.0));
        ins.common.layer = "MEP".to_string();
        doc.add_entity(EntityType::Insert(ins))?;
    }

    let mut sheet_border = Line::from_coords(0.0, 0.0, 0.0, 297.0, 210.0, 0.0);
    sheet_border.common.layer = "WALL".to_string();
    doc.add_entity_to_layout(EntityType::Line(sheet_border), "Layout1")?;

    let mut sheet_note = Text::with_value("平面图出图页", Vector3::new(20.0, 180.0, 0.0));
    sheet_note.common.layer = "AXIS".to_string();
    sheet_note.height = 8.0;
    doc.add_entity_to_layout(EntityType::Text(sheet_note), "Layout1")?;

    Ok(doc)
}

/// # Safety
/// Pointer arguments must remain valid for the duration of the call.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_open_file(
    path_utf8: *const c_char,
    password_utf8: *const c_char,
) -> *const SkCadOpenResult {
    unsafe { sk_cad_open_file_cancellable(path_utf8, password_utf8, std::ptr::null()) }
}

/// # Safety
/// Pointer arguments must remain valid for the duration of the call.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_open_file_cancellable(
    path_utf8: *const c_char,
    password_utf8: *const c_char,
    token: *const SkCadCancellation,
) -> *const SkCadOpenResult {
    unsafe { sk_cad_open_file_with_xrefs(path_utf8, password_utf8, std::ptr::null(), token) }
}

/// # Safety
/// Pointer arguments must remain valid for the duration of the call.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_open_file_with_xrefs(
    path_utf8: *const c_char,
    password_utf8: *const c_char,
    xref_aliases_utf8: *const c_char,
    token: *const SkCadCancellation,
) -> *const SkCadOpenResult {
    let cancellation = unsafe { token.as_ref() }.cloned().unwrap_or_default();
    let res = std::panic::catch_unwind(|| {
        cancellation.checkpoint();
        let Some(path_str) = cstr_to_opt_str(path_utf8) else {
            return SkCadOpenResult::error(
                SkCadStatusCode::FileMissing,
                "Invalid path",
                None,
                String::new(),
            );
        };
        let path = Path::new(path_str);
        if !path.is_file() {
            return SkCadOpenResult::error(
                SkCadStatusCode::FileMissing,
                "CAD file does not exist",
                None,
                String::new(),
            );
        }
        let password = cstr_to_opt_str(password_utf8);
        let xref_aliases = parse_xref_aliases(cstr_to_opt_str(xref_aliases_utf8));
        if is_dwg_file(path, &cancellation) {
            open_dwg(path, password, &xref_aliases, &cancellation)
        } else {
            open_dxf(path, &xref_aliases, &cancellation)
        }
    });

    if cancellation.is_cancelled() {
        return Box::into_raw(Box::new(SkCadOpenResult::error(
            SkCadStatusCode::Cancelled, "", None, String::new(),
        )));
    }
    let boxed = match res {
        Ok(value) => Box::new(value),
        Err(_) => Box::new(SkCadOpenResult::error(
            SkCadStatusCode::UnsupportedOrCorrupt,
            "Unexpected panic while decoding CAD file",
            None,
            String::new(),
        )),
    };
    Box::into_raw(boxed)
}

/// # Safety
/// `res` must be null or a live pointer returned by `sk_cad_open_file*`.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_status(res: *const SkCadOpenResult) -> SkCadStatusCode {
    if res.is_null() {
        return SkCadStatusCode::UnsupportedOrCorrupt;
    }
    unsafe { (*res).status }
}

/// # Safety
/// `res` and `out_len` must be null or valid pointers.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_error_utf8(
    res: *const SkCadOpenResult,
    out_len: *mut usize,
) -> *const u8 {
    unsafe {
        if res.is_null() {
            if !out_len.is_null() {
                *out_len = 0;
            }
            return std::ptr::null();
        }
        let slice = &(*res).error_utf8;
        if !out_len.is_null() {
            *out_len = slice.len();
        }
        if slice.is_empty() {
            std::ptr::null()
        } else {
            slice.as_ptr()
        }
    }
}

/// # Safety
/// `res` and `out_len` must be null or valid pointers.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_format_version_utf8(
    res: *const SkCadOpenResult,
    out_len: *mut usize,
) -> *const u8 {
    unsafe {
        if res.is_null() {
            if !out_len.is_null() {
                *out_len = 0;
            }
            return std::ptr::null();
        }
        let slice = &(*res).format_version_utf8;
        if !out_len.is_null() {
            *out_len = slice.len();
        }
        if slice.is_empty() {
            std::ptr::null()
        } else {
            slice.as_ptr()
        }
    }
}

/// # Safety
/// `res`, `out_len`, and `out_format` must be null or valid pointers.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_preview_image_bytes(
    res: *const SkCadOpenResult,
    out_len: *mut usize,
    out_format: *mut u8,
) -> *const u8 {
    unsafe {
        if res.is_null() {
            if !out_len.is_null() {
                *out_len = 0;
            }
            if !out_format.is_null() {
                *out_format = SkCadPreviewFormat::None as u8;
            }
            return std::ptr::null();
        }
        let slice = &(*res).preview_bytes;
        if !out_len.is_null() {
            *out_len = slice.len();
        }
        if !out_format.is_null() {
            *out_format = (*res).preview_format as u8;
        }
        if slice.is_empty() {
            std::ptr::null()
        } else {
            slice.as_ptr()
        }
    }
}

/// # Safety
/// `res` and `out_len` must be null or valid pointers.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_string_table(
    res: *const SkCadOpenResult,
    out_len: *mut usize,
) -> *const u8 {
    unsafe {
        if res.is_null() {
            if !out_len.is_null() {
                *out_len = 0;
            }
            return std::ptr::null();
        }
        let slice = &(*res).string_table;
        if !out_len.is_null() {
            *out_len = slice.len();
        }
        if slice.is_empty() {
            std::ptr::null()
        } else {
            slice.as_ptr()
        }
    }
}

/// # Safety
/// `res` and `out_count` must be null or valid pointers.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_layers(
    res: *const SkCadOpenResult,
    out_count: *mut usize,
) -> *const SkCadLayerEntry {
    unsafe {
        if res.is_null() {
            if !out_count.is_null() {
                *out_count = 0;
            }
            return std::ptr::null();
        }
        let slice = &(*res).layers;
        if !out_count.is_null() {
            *out_count = slice.len();
        }
        if slice.is_empty() {
            std::ptr::null()
        } else {
            slice.as_ptr()
        }
    }
}

/// # Safety
/// `res` and `out_count` must be null or valid pointers.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_layouts(
    res: *const SkCadOpenResult,
    out_count: *mut usize,
) -> *const SkCadLayoutSlice {
    unsafe {
        if res.is_null() {
            if !out_count.is_null() {
                *out_count = 0;
            }
            return std::ptr::null();
        }
        let slice = &(*res).layouts;
        if !out_count.is_null() {
            *out_count = slice.len();
        }
        if slice.is_empty() {
            std::ptr::null()
        } else {
            slice.as_ptr()
        }
    }
}

/// # Safety
/// `res` and `out_count` must be null or valid pointers.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_chunks(
    res: *const SkCadOpenResult,
    out_count: *mut usize,
) -> *const SkCadTileChunk {
    unsafe {
        if res.is_null() {
            if !out_count.is_null() {
                *out_count = 0;
            }
            return std::ptr::null();
        }
        let slice = &(*res).chunks;
        if !out_count.is_null() {
            *out_count = slice.len();
        }
        if slice.is_empty() {
            std::ptr::null()
        } else {
            slice.as_ptr()
        }
    }
}

/// # Safety
/// `res` and `out_count` must be null or valid pointers.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_lines(
    res: *const SkCadOpenResult,
    out_count: *mut usize,
) -> *const SkCadLineInstance {
    unsafe {
        if res.is_null() {
            if !out_count.is_null() {
                *out_count = 0;
            }
            return std::ptr::null();
        }
        let slice = &(*res).lines;
        if !out_count.is_null() {
            *out_count = slice.len();
        }
        if slice.is_empty() {
            std::ptr::null()
        } else {
            slice.as_ptr()
        }
    }
}

/// # Safety
/// `res` and `out_count` must be null or valid pointers.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_triangles(
    res: *const SkCadOpenResult,
    out_count: *mut usize,
) -> *const SkCadTriangleVertex {
    unsafe {
        if res.is_null() {
            if !out_count.is_null() {
                *out_count = 0;
            }
            return std::ptr::null();
        }
        let slice = &(*res).triangles;
        if !out_count.is_null() {
            *out_count = slice.len();
        }
        if slice.is_empty() {
            std::ptr::null()
        } else {
            slice.as_ptr()
        }
    }
}

/// # Safety
/// `res` and `out_count` must be null or valid pointers.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_texts(
    res: *const SkCadOpenResult,
    out_count: *mut usize,
) -> *const SkCadTextEntry {
    unsafe {
        if res.is_null() {
            if !out_count.is_null() {
                *out_count = 0;
            }
            return std::ptr::null();
        }
        let slice = &(*res).texts;
        if !out_count.is_null() {
            *out_count = slice.len();
        }
        if slice.is_empty() {
            std::ptr::null()
        } else {
            slice.as_ptr()
        }
    }
}

/// # Safety
/// `res` and `out_count` must be null or valid pointers.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_line_entity_indices(
    res: *const SkCadOpenResult,
    out_count: *mut usize,
) -> *const u32 {
    unsafe {
        if res.is_null() {
            if !out_count.is_null() {
                *out_count = 0;
            }
            return std::ptr::null();
        }
        let slice = &(*res).line_entity_indices;
        if !out_count.is_null() {
            *out_count = slice.len();
        }
        if slice.is_empty() {
            std::ptr::null()
        } else {
            slice.as_ptr()
        }
    }
}

/// # Safety
/// `res` and `out_count` must be null or valid pointers.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_entities(
    res: *const SkCadOpenResult,
    out_count: *mut usize,
) -> *const SkCadEntityMeta {
    unsafe {
        if res.is_null() {
            if !out_count.is_null() {
                *out_count = 0;
            }
            return std::ptr::null();
        }
        let slice = &(*res).entities;
        if !out_count.is_null() {
            *out_count = slice.len();
        }
        if slice.is_empty() {
            std::ptr::null()
        } else {
            slice.as_ptr()
        }
    }
}

/// # Safety
/// `res` and `out_count` must be null or valid pointers.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_block_inserts(
    res: *const SkCadOpenResult,
    out_count: *mut usize,
) -> *const SkCadBlockInsertEntry {
    unsafe {
        if res.is_null() {
            if !out_count.is_null() {
                *out_count = 0;
            }
            return std::ptr::null();
        }
        let slice = &(*res).block_inserts;
        if !out_count.is_null() {
            *out_count = slice.len();
        }
        if slice.is_empty() {
            std::ptr::null()
        } else {
            slice.as_ptr()
        }
    }
}

/// # Safety
/// `res` must be null or a live pointer returned by `sk_cad_open_file*`.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_missing_xref_count(res: *const SkCadOpenResult) -> u32 {
    if res.is_null() {
        return 0;
    }
    unsafe { (*res).missing_xref_count }
}

/// # Safety
/// `res` must be null or a live pointer returned by `sk_cad_open_file*`.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_resolved_xref_count(res: *const SkCadOpenResult) -> u32 {
    if res.is_null() {
        return 0;
    }
    unsafe { (*res).resolved_xref_count }
}

/// # Safety
/// `res` must be null or a live pointer returned by `sk_cad_open_file*`.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_unsupported_entity_count(res: *const SkCadOpenResult) -> u32 {
    if res.is_null() {
        return 0;
    }
    unsafe { (*res).unsupported_entity_count }
}

/// # Safety
/// `res` must be null or a live pointer returned by `sk_cad_open_file*`.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_insunits(res: *const SkCadOpenResult) -> i16 {
    if res.is_null() {
        return 0;
    }
    unsafe { (*res).insunits }
}

/// # Safety
/// `res` must be null or a pointer returned by `sk_cad_open_file*` that has not been freed.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_free(res: *const SkCadOpenResult) {
    if !res.is_null() {
        unsafe {
            drop(Box::from_raw(res as *mut SkCadOpenResult));
        }
    }
}

/// # Safety
/// `path_utf8` must be null or a valid NUL-terminated C string.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_write_sample_dwg(path_utf8: *const c_char) -> bool {
    std::panic::catch_unwind(|| {
        let Some(path) = cstr_to_opt_str(path_utf8) else {
            return false;
        };
        let Ok(doc) = build_sample_document() else {
            return false;
        };
        DwgWriter::write_to_file(path, &doc).is_ok()
    })
    .unwrap_or(false)
}

/// # Safety
/// `path_utf8` must be null or a valid NUL-terminated C string.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_write_sample_dxf(path_utf8: *const c_char) -> bool {
    std::panic::catch_unwind(|| {
        let Some(path) = cstr_to_opt_str(path_utf8) else {
            return false;
        };
        let Ok(doc) = build_sample_document() else {
            return false;
        };
        DxfWriter::new(&doc).write_to_file(path).is_ok()
    })
    .unwrap_or(false)
}

fn unescape_tsv_field(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    let mut chars = raw.chars();
    while let Some(ch) = chars.next() {
        if ch == '\\' {
            match chars.next() {
                Some('n') => out.push('\n'),
                Some('t') => out.push('\t'),
                Some('\\') => out.push('\\'),
                Some(other) => {
                    out.push('\\');
                    out.push(other);
                }
                None => out.push('\\'),
            }
        } else {
            out.push(ch);
        }
    }
    out
}

fn parse_markup_points(raw: &str) -> Vec<(f64, f64)> {
    raw.split(';')
        .take(512)
        .filter_map(|pair| {
            let (xs, ys) = pair.split_once(',')?;
            let x: f64 = xs.parse().ok()?;
            let y: f64 = ys.parse().ok()?;
            if x.is_finite() && y.is_finite() && x.abs() < 1e15 && y.abs() < 1e15 {
                Some((x, y))
            } else {
                None
            }
        })
        .collect()
}

fn add_markup_entity(
    doc: &mut CadDocument,
    entity: EntityType,
    layout_name: &str,
) -> Result<(), DxfError> {
    if layout_name.is_empty() || layout_name.eq_ignore_ascii_case("Model") {
        doc.add_entity(entity)?;
    } else {
        doc.add_entity_to_layout(entity, layout_name)?;
    }
    Ok(())
}

pub struct SkCadExportResult {
    status: SkCadStatusCode,
    error_utf8: Vec<u8>,
    written_count: u32,
    failed_count: u32,
}

impl SkCadExportResult {
    fn ok(written_count: u32, failed_count: u32) -> Self {
        Self {
            status: SkCadStatusCode::Ok,
            error_utf8: Vec::new(),
            written_count,
            failed_count,
        }
    }

    fn error(
        status: SkCadStatusCode,
        message: impl Into<String>,
        written_count: u32,
        failed_count: u32,
    ) -> Self {
        Self {
            status,
            error_utf8: message.into().into_bytes(),
            written_count,
            failed_count,
        }
    }
}

struct TempOutputGuard(Option<PathBuf>);

impl TempOutputGuard {
    fn new(output_path: &Path) -> Result<Self, String> {
        static TEMP_SEQ: AtomicU64 = AtomicU64::new(1);
        let parent = output_path
            .parent()
            .filter(|p| !p.as_os_str().is_empty())
            .unwrap_or_else(|| Path::new("."));
        if !parent.is_dir() {
            return Err("Output parent directory does not exist".to_string());
        }
        let seq = TEMP_SEQ.fetch_add(1, Ordering::Relaxed);
        let temp_name = format!(".sk_cad_export_{}_{}.tmp.dxf", std::process::id(), seq);
        Ok(Self(Some(parent.join(temp_name))))
    }

    fn path(&self) -> &Path {
        self.0.as_deref().unwrap_or_else(|| Path::new(""))
    }

    fn commit(mut self, destination: &Path) -> std::io::Result<()> {
        if let Some(temp_path) = self.0.take() {
            if let Err(err) = std::fs::rename(&temp_path, destination) {
                let _ = std::fs::remove_file(&temp_path);
                return Err(err);
            }
        }
        Ok(())
    }
}

impl Drop for TempOutputGuard {
    fn drop(&mut self) {
        if let Some(temp_path) = self.0.take() {
            let _ = std::fs::remove_file(temp_path);
        }
    }
}

fn load_document_for_markup_export(
    src_path: &Path,
    cancellation: &SkCadCancellation,
) -> Result<CadDocument, (SkCadStatusCode, String)> {
    if is_dwg_file(src_path, cancellation) {
        let meta = File::open(src_path)
            .and_then(|f| f.metadata())
            .map_err(|e| (SkCadStatusCode::UnsupportedOrCorrupt, e.to_string()))?;
        if !meta.is_file() || meta.len() > MAX_DWG_BYTES {
            return Err((
                SkCadStatusCode::UnsupportedOrCorrupt,
                "DWG is too large to export markups".to_string(),
            ));
        }
        if dwg_is_password_protected(src_path, cancellation) {
            return Err((
                SkCadStatusCode::PasswordRequired,
                "Drawing is password-protected or encrypted".to_string(),
            ));
        }
        let opts = DwgReadOptions::failsafe().with_max_decompressed_bytes(MAX_DWG_DECOMPRESSED_BYTES);
        let mut reader = cancellable_dwg_reader(src_path, opts, cancellation)
            .map_err(|e| (SkCadStatusCode::UnsupportedOrCorrupt, e.to_string()))?;
        let read_result = if let Some(pool) = rayon_pool() {
            pool.install(|| reader.read())
        } else {
            reader.read()
        };
        return read_result.map_err(|e| (SkCadStatusCode::UnsupportedOrCorrupt, e.to_string()));
    }

    const MAX_DXF_BYTES: u64 = 32 * 1024 * 1024;
    let file = File::open(src_path)
        .map_err(|e| (SkCadStatusCode::UnsupportedOrCorrupt, e.to_string()))?;
    let meta = file
        .metadata()
        .map_err(|e| (SkCadStatusCode::UnsupportedOrCorrupt, e.to_string()))?;
    if !meta.is_file() || meta.len() > MAX_DXF_BYTES {
        return Err((
            SkCadStatusCode::UnsupportedOrCorrupt,
            "DXF is too large to export markups".to_string(),
        ));
    }
    let mut bytes = Vec::new();
    CancellableStream::new(file, cancellation)
        .take(MAX_DXF_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(|e| (SkCadStatusCode::UnsupportedOrCorrupt, e.to_string()))?;
    if bytes.len() as u64 > MAX_DXF_BYTES {
        return Err((
            SkCadStatusCode::UnsupportedOrCorrupt,
            "DXF is too large to export markups".to_string(),
        ));
    }
    dxf_budget::validate(&bytes, cancellation)
        .map_err(|e| (SkCadStatusCode::UnsupportedOrCorrupt, e.to_string()))?;
    let config = DxfReaderConfiguration {
        failsafe: true,
        default_encoding: Some("GBK".to_string()),
    };
    let reader = DxfReader::from_reader(CancellableStream::new(Cursor::new(bytes), cancellation))
        .map(|r| r.with_configuration(config))
        .map_err(|e| (SkCadStatusCode::UnsupportedOrCorrupt, e.to_string()))?;
    reader
        .read()
        .map_err(|e| (SkCadStatusCode::UnsupportedOrCorrupt, e.to_string()))
}

fn sanitize_dxf_layer_name(raw: &str) -> String {
    let cleaned: String = raw
        .trim()
        .chars()
        .filter(|c| !c.is_control() && !matches!(c, '<' | '>' | '\\' | '/' | '"' | ':' | ';' | '?' | '*' | '|' | '=' | ',' | '`'))
        .take(128)
        .collect();
    let trimmed = cleaned.trim();
    if trimmed.is_empty() {
        "SITEKEEPER_MARKUP".to_string()
    } else {
        trimmed.to_string()
    }
}

fn export_dxf_with_markups_impl(
    src_str: &str,
    out_str: &str,
    markups_tsv: &str,
    layer_name_raw: &str,
    cancellation: &SkCadCancellation,
) -> SkCadExportResult {
    cancellation.checkpoint();
    let layer_name_owned = sanitize_dxf_layer_name(layer_name_raw);
    let layer_name = layer_name_owned.as_str();
    let src_path = Path::new(src_str);
    if !src_path.is_file() {
        return SkCadExportResult::error(
            SkCadStatusCode::FileMissing,
            "Source CAD file does not exist",
            0,
            0,
        );
    }
    let out_path = Path::new(out_str);
    let temp_guard = match TempOutputGuard::new(out_path) {
        Ok(guard) => guard,
        Err(msg) => {
            return SkCadExportResult::error(SkCadStatusCode::UnsupportedOrCorrupt, msg, 0, 0);
        }
    };

    let mut doc = match load_document_for_markup_export(src_path, cancellation) {
        Ok(d) => d,
        Err((status, msg)) => return SkCadExportResult::error(status, msg, 0, 0),
    };
    cancellation.checkpoint();

    if doc.layers.get(layer_name).is_none() {
        let mut layer = Layer::new(layer_name);
        layer.color = Color::Index(1);
        let _ = doc.layers.add(layer);
    }

    let mut written_count: u32 = 0;
    let mut failed_count: u32 = 0;
    for (index, raw_line) in markups_tsv.lines().enumerate() {
        if index >= 5_000 {
            failed_count = failed_count.saturating_add(1);
            continue;
        }
        cancellation.checkpoint();
        let mut fields = raw_line.splitn(6, '\t');
        let (Some(kind), Some(layout), Some(aci_str), Some(height_str), Some(text_raw), Some(pts_raw)) = (
            fields.next(),
            fields.next(),
            fields.next(),
            fields.next(),
            fields.next(),
            fields.next(),
        ) else {
            failed_count = failed_count.saturating_add(1);
            continue;
        };
        let aci = aci_str.parse::<u8>().ok().filter(|&v| v >= 1).unwrap_or(1);
        let text_h = height_str
            .parse::<f64>()
            .ok()
            .filter(|h| h.is_finite() && *h > 1e-4)
            .unwrap_or(200.0);
        let pts = parse_markup_points(pts_raw);
        if pts.is_empty() || pts.len() != pts_raw.split(';').count() {
            failed_count = failed_count.saturating_add(1);
            continue;
        }
        let layout_name = unescape_tsv_field(layout);
        match kind {
            "POLYLINE" | "CLOSED_POLYLINE" => {
                if pts.len() < 2 || (kind == "CLOSED_POLYLINE" && pts.len() < 3) {
                    failed_count = failed_count.saturating_add(1);
                    continue;
                }
                let mut pl = LwPolyline::new();
                pl.common.layer = layer_name.to_string();
                pl.common.color = Color::Index(aci);
                pl.is_closed = kind == "CLOSED_POLYLINE" && pts.len() >= 3;
                pl.vertices = pts.into_iter().map(|(x, y)| LwVertex::from_coords(x, y)).collect();
                if add_markup_entity(&mut doc, EntityType::LwPolyline(pl), &layout_name).is_ok() {
                    written_count = written_count.saturating_add(1);
                } else {
                    failed_count = failed_count.saturating_add(1);
                }
            }
            "LINE" | "ARROW" => {
                if pts.len() < 2 {
                    failed_count = failed_count.saturating_add(1);
                    continue;
                }
                let (x0, y0) = pts[0];
                let (x1, y1) = pts[pts.len() - 1];
                let mut line = Line::from_coords(x0, y0, 0.0, x1, y1, 0.0);
                line.common.layer = layer_name.to_string();
                line.common.color = Color::Index(aci);
                let mut item_ok = add_markup_entity(&mut doc, EntityType::Line(line), &layout_name).is_ok();
                if kind == "ARROW" {
                    let dx = x1 - x0;
                    let dy = y1 - y0;
                    let len = dx.hypot(dy);
                    if len > 1e-6 {
                        let head = (len * 0.16).min(text_h * 2.5).max(len * 0.04);
                        let ux = dx / len;
                        let uy = dy / len;
                        for sign in [-1.0f64, 1.0f64] {
                            let wx = x1 - ux * head + (-uy) * sign * head * 0.45;
                            let wy = y1 - uy * head + ux * sign * head * 0.45;
                            let mut wing = Line::from_coords(x1, y1, 0.0, wx, wy, 0.0);
                            wing.common.layer = layer_name.to_string();
                            wing.common.color = Color::Index(aci);
                            if add_markup_entity(&mut doc, EntityType::Line(wing), &layout_name).is_err() {
                                item_ok = false;
                            }
                        }
                    }
                }
                if item_ok {
                    written_count = written_count.saturating_add(1);
                } else {
                    failed_count = failed_count.saturating_add(1);
                }
            }
            "TEXT" => {
                let value = unescape_tsv_field(text_raw);
                if value.trim().is_empty() {
                    failed_count = failed_count.saturating_add(1);
                    continue;
                }
                let (x, y) = pts[0];
                let mut txt = Text::with_value(value, Vector3::new(x, y, 0.0));
                txt.common.layer = layer_name.to_string();
                txt.common.color = Color::Index(aci);
                txt.height = text_h;
                let entity = if txt.value.contains(['\r', '\n']) {
                    let value = txt.value.replace('\\', "\\\\").replace('{', "\\{").replace('}', "\\}")
                        .replace("\r\n", "\n").replace(['\r', '\n'], "\\P");
                    let mut multi = MText::with_value(value, Vector3::new(x, y, 0.0));
                    multi.height = text_h;
                    multi.common = txt.common;
                    EntityType::MText(Box::new(multi))
                } else { EntityType::Text(txt) };
                if add_markup_entity(&mut doc, entity, &layout_name).is_ok() {
                    written_count = written_count.saturating_add(1);
                } else {
                    failed_count = failed_count.saturating_add(1);
                }
            }
            _ => failed_count = failed_count.saturating_add(1),
        }
    }

    if written_count == 0 && failed_count > 0 {
        return SkCadExportResult::error(
            SkCadStatusCode::UnsupportedOrCorrupt,
            "Failed to attach markup entities to CAD document",
            written_count,
            failed_count,
        );
    }

    cancellation.checkpoint();
    if let Err(err) = DxfWriter::new(&doc).write_to_file(temp_guard.path()) {
        return SkCadExportResult::error(
            SkCadStatusCode::UnsupportedOrCorrupt,
            err.to_string(),
            written_count,
            failed_count,
        );
    }
    cancellation.checkpoint();
    if let Err(err) = temp_guard.commit(out_path) {
        return SkCadExportResult::error(
            SkCadStatusCode::UnsupportedOrCorrupt,
            err.to_string(),
            written_count,
            failed_count,
        );
    }

    SkCadExportResult::ok(written_count, failed_count)
}

/// # Safety
/// All pointer arguments must be null or valid NUL-terminated UTF-8 C strings; `token` must be null or live.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_export_dxf_with_markups_ex(
    source_path_utf8: *const c_char,
    output_path_utf8: *const c_char,
    markups_tsv_utf8: *const c_char,
    layer_name_utf8: *const c_char,
    token: *const SkCadCancellation,
) -> *const SkCadExportResult {
    let cancellation = unsafe { token.as_ref() }.cloned().unwrap_or_default();
    let res = std::panic::catch_unwind(|| {
        cancellation.checkpoint();
        let Some(src_str) = cstr_to_opt_str(source_path_utf8) else {
            return SkCadExportResult::error(SkCadStatusCode::FileMissing, "Invalid source path", 0, 0);
        };
        let Some(out_str) = cstr_to_opt_str(output_path_utf8) else {
            return SkCadExportResult::error(
                SkCadStatusCode::UnsupportedOrCorrupt,
                "Invalid output path",
                0,
                0,
            );
        };
        let markups_tsv = cstr_to_opt_str(markups_tsv_utf8).unwrap_or("");
        let layer_name_raw = cstr_to_opt_str(layer_name_utf8)
            .unwrap_or("SITEKEEPER_MARKUP")
            .trim();
        export_dxf_with_markups_impl(src_str, out_str, markups_tsv, layer_name_raw, &cancellation)
    });

    let boxed = match res {
        Ok(value) => {
            if value.status == SkCadStatusCode::Ok {
                Box::new(value)
            } else if cancellation.is_cancelled() {
                Box::new(SkCadExportResult::error(
                    SkCadStatusCode::Cancelled,
                    "",
                    0,
                    0,
                ))
            } else {
                Box::new(value)
            }
        }
        Err(_) => {
            if cancellation.is_cancelled() {
                Box::new(SkCadExportResult::error(
                    SkCadStatusCode::Cancelled,
                    "",
                    0,
                    0,
                ))
            } else {
                Box::new(SkCadExportResult::error(
                    SkCadStatusCode::UnsupportedOrCorrupt,
                    "Unexpected panic while exporting CAD markups",
                    0,
                    0,
                ))
            }
        }
    };
    Box::into_raw(boxed)
}

/// # Safety
/// `res` must be null or a live pointer returned by `sk_cad_export_dxf_with_markups_ex`.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_export_result_status(res: *const SkCadExportResult) -> SkCadStatusCode {
    if res.is_null() {
        return SkCadStatusCode::UnsupportedOrCorrupt;
    }
    unsafe { (*res).status }
}

/// # Safety
/// `res` and `out_len` must be null or valid pointers.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_export_result_error_utf8(
    res: *const SkCadExportResult,
    out_len: *mut usize,
) -> *const u8 {
    unsafe {
        if res.is_null() {
            if !out_len.is_null() {
                *out_len = 0;
            }
            return std::ptr::null();
        }
        let slice = &(*res).error_utf8;
        if !out_len.is_null() {
            *out_len = slice.len();
        }
        if slice.is_empty() {
            std::ptr::null()
        } else {
            slice.as_ptr()
        }
    }
}

/// # Safety
/// `res` must be null or a live pointer returned by `sk_cad_export_dxf_with_markups_ex`.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_export_result_written_count(res: *const SkCadExportResult) -> u32 {
    if res.is_null() {
        return 0;
    }
    unsafe { (*res).written_count }
}

/// # Safety
/// `res` must be null or a live pointer returned by `sk_cad_export_dxf_with_markups_ex`.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_export_result_failed_count(res: *const SkCadExportResult) -> u32 {
    if res.is_null() {
        return 0;
    }
    unsafe { (*res).failed_count }
}

/// # Safety
/// `res` must be null or a pointer returned by `sk_cad_export_dxf_with_markups_ex` that has not been freed.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_export_result_free(res: *const SkCadExportResult) {
    if !res.is_null() {
        unsafe {
            drop(Box::from_raw(res as *mut SkCadExportResult));
        }
    }
}

/// # Safety
/// All pointer arguments must be null or valid NUL-terminated UTF-8 C strings.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_export_dxf_with_markups(
    source_path_utf8: *const c_char,
    output_path_utf8: *const c_char,
    markups_tsv_utf8: *const c_char,
    layer_name_utf8: *const c_char,
) -> bool {
    unsafe {
        let res = sk_cad_export_dxf_with_markups_ex(
            source_path_utf8,
            output_path_utf8,
            markups_tsv_utf8,
            layer_name_utf8,
            std::ptr::null(),
        );
        let ok = sk_cad_export_result_status(res) == SkCadStatusCode::Ok;
        sk_cad_export_result_free(res);
        ok
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::cancellation::{
        sk_cad_cancellation_create, sk_cad_cancellation_free, sk_cad_cancellation_request,
        sk_cad_cancellation_requested,
    };
    use std::ffi::CString;

    #[test]
    fn dwg_progress_callback_can_stop_an_active_decode() {
        let bytes = DwgWriter::write_to_vec(&build_sample_document().unwrap()).unwrap();
        let cancellation = SkCadCancellation::default();
        let stream = CancellableStream::new(Cursor::new(bytes), &cancellation);
        let mut reader = DwgReader::from_stream_with_options(stream, DwgReadOptions::failsafe());
        let token = cancellation.clone();
        reader.set_progress_callback(std::sync::Arc::new(move |progress| {
            if progress >= 55 {
                token.cancel();
            }
            token.checkpoint();
        }));

        assert!(reader.read().is_err());
        assert!(cancellation.is_cancelled());
    }

    #[test]
    fn roundtrips_sample_dwg_and_dxf_through_ffi() {
        let temp_dir = std::env::temp_dir().join(format!("acadrust_bridge_test_{}", std::process::id()));
        std::fs::create_dir_all(&temp_dir).unwrap();

        for ext in ["dwg", "dxf"] {
            let file_path = temp_dir.join(format!("sample.{ext}"));
            let c_path = CString::new(file_path.to_string_lossy().as_bytes()).unwrap();
            let wrote = unsafe {
                if ext == "dwg" {
                    sk_cad_write_sample_dwg(c_path.as_ptr())
                } else {
                    sk_cad_write_sample_dxf(c_path.as_ptr())
                }
            };
            assert!(wrote, "failed to write sample {ext}");

            unsafe {
                let token = sk_cad_cancellation_create();
                assert!(!sk_cad_cancellation_requested(token));
                sk_cad_cancellation_request(token);
                let cancelled = sk_cad_open_file_cancellable(c_path.as_ptr(), std::ptr::null(), token);
                sk_cad_cancellation_free(token);
                assert_eq!(sk_cad_result_status(cancelled), SkCadStatusCode::Cancelled);
                sk_cad_result_free(cancelled);

                let res = sk_cad_open_file(c_path.as_ptr(), std::ptr::null());
                assert_eq!(sk_cad_result_status(res), SkCadStatusCode::Ok);

                let mut layer_count = 0usize;
                let _layers = sk_cad_result_layers(res, &mut layer_count);
                assert!(layer_count >= 3, "{ext} should have >= 3 layers");

                let mut layout_count = 0usize;
                let _layouts = sk_cad_result_layouts(res, &mut layout_count);
                assert!(layout_count >= 2, "{ext} should have Model + Layout1");

                let mut line_count = 0usize;
                let lines_ptr = sk_cad_result_lines(res, &mut line_count);
                assert!(line_count > 10, "{ext} should tessellate lines/circle/arc");
                let lines_slice = std::slice::from_raw_parts(lines_ptr, line_count);
                assert!(
                    lines_slice.iter().any(|l| (l.flags & 0x0F) != 0),
                    "{ext} should carry non-continuous linetype flags on AXIS/MEP"
                );
                assert!(
                    lines_slice.iter().any(|l| (l.flags >> 4) != 0),
                    "{ext} should carry quantized lineweight flags on WALL/MEP"
                );
                assert_eq!(sk_cad_result_insunits(res), 4, "{ext} should preserve INSUNITS=4 (mm)");
                assert_eq!(sk_cad_result_missing_xref_count(res), 0);
                assert_eq!(sk_cad_result_unsupported_entity_count(res), 0);

                let mut text_count = 0usize;
                let texts_ptr = sk_cad_result_texts(res, &mut text_count);
                assert!(text_count >= 3, "{ext} should preserve cleaned texts");

                let mut str_len = 0usize;
                let str_ptr = sk_cad_result_string_table(res, &mut str_len);
                let str_table = std::slice::from_raw_parts(str_ptr, str_len);
                let texts_slice = std::slice::from_raw_parts(texts_ptr, text_count);
                let decoded_texts: Vec<&str> = texts_slice
                    .iter()
                    .map(|t| {
                        let s = t.text_utf8_offset as usize;
                        let e = s + t.text_utf8_len as usize;
                        std::str::from_utf8(&str_table[s..e]).unwrap()
                    })
                    .collect();
                assert!(decoded_texts.iter().any(|t| t.contains("轴网 A-1")));
                assert!(decoded_texts.iter().any(|t| t.contains("配电箱 AL1")));
                assert!(decoded_texts.iter().any(|t| t.contains("⌀12@200")));
                assert!(decoded_texts.iter().any(|t| t.contains("ΦⅢ16@150")));

                let mut entity_idx_count = 0usize;
                let _entity_indices = sk_cad_result_line_entity_indices(res, &mut entity_idx_count);
                assert_eq!(entity_idx_count, line_count, "{ext} line entity indices must match lines");

                let mut entity_count = 0usize;
                let entities_ptr = sk_cad_result_entities(res, &mut entity_count);
                assert!(entity_count >= 5, "{ext} should emit entity metadata");
                let entities = std::slice::from_raw_parts(entities_ptr, entity_count);
                assert!(
                    entities.iter().any(|e| e.kind == SkCadEntityKind::Polyline as u8
                        && e.is_closed == 1
                        && (e.total_length - 40_000.0).abs() < 10.0
                        && (e.area - 96_000_000.0).abs() < 1000.0),
                    "{ext} should compute closed polyline perimeter & area"
                );
                assert!(
                    entities.iter().any(|e| e.kind == SkCadEntityKind::Circle as u8
                        && (e.radius - 1200.0).abs() < 1.0),
                    "{ext} should compute circle radius"
                );

                let mut insert_count = 0usize;
                let inserts_ptr = sk_cad_result_block_inserts(res, &mut insert_count);
                assert_eq!(insert_count, 3, "{ext} should record 3 LED_PANEL inserts");
                let inserts = std::slice::from_raw_parts(inserts_ptr, insert_count);
                for bi in inserts {
                    let s = bi.name_utf8_offset as usize;
                    let e = s + bi.name_utf8_len as usize;
                    assert_eq!(std::str::from_utf8(&str_table[s..e]).unwrap(), "LED_PANEL");
                }

                sk_cad_result_free(res);
            }
        }

        let _ = std::fs::remove_dir_all(&temp_dir);
    }

    #[test]
    fn exports_dxf_with_markups_on_dedicated_layer() {
        let temp_dir = std::env::temp_dir().join(format!("acadrust_markup_export_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&temp_dir);
        std::fs::create_dir_all(&temp_dir).unwrap();
        let src_path = temp_dir.join("src.dxf");
        let out_path = temp_dir.join("out.dxf");
        let c_src = CString::new(src_path.to_string_lossy().as_bytes()).unwrap();
        let c_out = CString::new(out_path.to_string_lossy().as_bytes()).unwrap();
        let c_layer = CString::new("SITEKEEPER_MARKUP").unwrap();
        let tsv = "ARROW\tModel\t1\t300\t\t0,0;2000,0\nCLOSED_POLYLINE\tModel\t2\t300\t\t100,100;500,100;500,400;100,400\nTEXT\tModel\t3\t250\t现场核查\\nOK\t1000,1000\n";
        let c_tsv = CString::new(tsv).unwrap();

        unsafe {
            assert!(sk_cad_write_sample_dxf(c_src.as_ptr()));
            assert!(sk_cad_export_dxf_with_markups(c_src.as_ptr(), c_out.as_ptr(), c_tsv.as_ptr(), c_layer.as_ptr()));
            let res = sk_cad_open_file(c_out.as_ptr(), std::ptr::null());
            assert_eq!(sk_cad_result_status(res), SkCadStatusCode::Ok);
            let mut str_len = 0usize;
            let str_ptr = sk_cad_result_string_table(res, &mut str_len);
            let str_table = std::slice::from_raw_parts(str_ptr, str_len);
            let mut layer_count = 0usize;
            let layers = std::slice::from_raw_parts(sk_cad_result_layers(res, &mut layer_count), layer_count);
            assert!(layers.iter().any(|l| {
                let s = l.name_utf8_offset as usize;
                let e = s + l.name_utf8_len as usize;
                &str_table[s..e] == b"SITEKEEPER_MARKUP"
            }));
            let mut text_count = 0usize;
            let texts = std::slice::from_raw_parts(sk_cad_result_texts(res, &mut text_count), text_count);
            assert!(texts.iter().any(|t| {
                let s = t.text_utf8_offset as usize;
                let e = s + t.text_utf8_len as usize;
                std::str::from_utf8(&str_table[s..e]).unwrap_or("").contains("现场核查")
            }));
            sk_cad_result_free(res);
        }

        let _ = std::fs::remove_dir_all(&temp_dir);
    }

    #[test]
    fn bridge_requires_panic_unwind_for_cancellation() {
        assert!(cfg!(panic = "unwind"));
    }

    #[test]
    fn export_dxf_with_markups_ex_reports_counts_cancellation_and_missing_source() {
        let temp_dir = std::env::temp_dir().join(format!(
            "acadrust_markup_export_ex_{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&temp_dir);
        std::fs::create_dir_all(&temp_dir).unwrap();
        let src_path = temp_dir.join("src.dxf");
        let missing_path = temp_dir.join("does-not-exist.dxf");
        let out_path = temp_dir.join("out.dxf");
        let c_src = CString::new(src_path.to_string_lossy().as_bytes()).unwrap();
        let c_missing = CString::new(missing_path.to_string_lossy().as_bytes()).unwrap();
        let c_out = CString::new(out_path.to_string_lossy().as_bytes()).unwrap();
        let c_layer = CString::new("SITEKEEPER_MARKUP").unwrap();
        let tsv = "ARROW\tModel\t1\t300\t\t0,0;2000,0\nCLOSED_POLYLINE\tModel\t2\t300\t\t100,100;500,100;500,400;100,400\nTEXT\tModel\t3\t250\t现场核查\\nOK\t1000,1000\n";
        let c_tsv = CString::new(tsv).unwrap();

        unsafe {
            assert!(sk_cad_write_sample_dxf(c_src.as_ptr()));

            // Pre-cancelled export leaves no output or temp files.
            let token = sk_cad_cancellation_create();
            sk_cad_cancellation_request(token);
            let cancelled = sk_cad_export_dxf_with_markups_ex(
                c_src.as_ptr(),
                c_out.as_ptr(),
                c_tsv.as_ptr(),
                c_layer.as_ptr(),
                token,
            );
            sk_cad_cancellation_free(token);
            assert_eq!(sk_cad_export_result_status(cancelled), SkCadStatusCode::Cancelled);
            sk_cad_export_result_free(cancelled);
            assert!(!out_path.exists());

            // Missing source reports FileMissing with diagnostic error text.
            let missing_res = sk_cad_export_dxf_with_markups_ex(
                c_missing.as_ptr(),
                c_out.as_ptr(),
                c_tsv.as_ptr(),
                c_layer.as_ptr(),
                std::ptr::null(),
            );
            assert_eq!(sk_cad_export_result_status(missing_res), SkCadStatusCode::FileMissing);
            let mut err_len = 0usize;
            let err_ptr = sk_cad_export_result_error_utf8(missing_res, &mut err_len);
            assert!(!err_ptr.is_null() && err_len > 0);
            sk_cad_export_result_free(missing_res);

            // Successful export reports written/failed counts and leaves no temp sidecars.
            let ok_res = sk_cad_export_dxf_with_markups_ex(
                c_src.as_ptr(),
                c_out.as_ptr(),
                c_tsv.as_ptr(),
                c_layer.as_ptr(),
                std::ptr::null(),
            );
            assert_eq!(sk_cad_export_result_status(ok_res), SkCadStatusCode::Ok);
            assert_eq!(sk_cad_export_result_written_count(ok_res), 3);
            assert_eq!(sk_cad_export_result_failed_count(ok_res), 0);
            sk_cad_export_result_free(ok_res);
            assert!(out_path.is_file());
            let mixed = CString::new("LINE\tModel\t1\t10\t\t0,0;1,1\nLINE\tAbsent\t1\t10\t\t2,2;3,3\nbad\nTEXT\tModel\t1\t10\t\t3,3\nLINE\tModel\t1\t10\t\t1,1;bad\n").unwrap();
            let partial = sk_cad_export_dxf_with_markups_ex(
                c_src.as_ptr(), c_out.as_ptr(), mixed.as_ptr(), c_layer.as_ptr(), std::ptr::null());
            assert_eq!(sk_cad_export_result_written_count(partial), 1);
            assert_eq!(sk_cad_export_result_failed_count(partial), 4);
            sk_cad_export_result_free(partial);
            let leftovers: Vec<_> = std::fs::read_dir(&temp_dir)
                .unwrap()
                .filter_map(|e| e.ok())
                .filter(|e| e.file_name().to_string_lossy().starts_with(".sk_cad_export_"))
                .collect();
            assert!(leftovers.is_empty(), "temp files must be cleaned up");
        }

        let _ = std::fs::remove_dir_all(&temp_dir);
    }

    #[test]
    fn mounts_external_xref_only_via_alias_map() {
        let temp_dir = std::env::temp_dir().join(format!("acadrust_xref_test_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&temp_dir);
        std::fs::create_dir_all(&temp_dir).unwrap();

        let mut xref_doc = CadDocument::new();
        let mut wall = Layer::new("ARCH_WALL");
        wall.color = Color::Index(3);
        xref_doc.layers.add(wall).unwrap();
        let mut xline = Line::from_coords(0.0, 0.0, 0.0, 5000.0, 0.0, 0.0);
        xline.common.layer = "ARCH_WALL".to_string();
        xref_doc.add_entity(EntityType::Line(xline)).unwrap();

        let stored_xref = temp_dir.join("uuid-stored-arch.dxf");
        DxfWriter::new(&xref_doc).write_to_file(&stored_xref).unwrap();

        let mut host_doc = CadDocument::new();
        let mut host_line = Line::from_coords(0.0, 1000.0, 0.0, 2000.0, 1000.0, 0.0);
        host_line.common.layer = "0".to_string();
        host_doc.add_entity(EntityType::Line(host_line)).unwrap();

        let mut xref_block = BlockRecord::new("ARCH_BASE");
        xref_block.flags.is_xref = true;
        xref_block.xref_path = r"C:\Projects\Drawings\arch_base.dxf".to_string();
        host_doc.block_records.add(xref_block).unwrap();
        let ins = Insert::new("ARCH_BASE", Vector3::new(100.0, 200.0, 0.0));
        host_doc.add_entity(EntityType::Insert(ins)).unwrap();

        let host_path = temp_dir.join("host.dxf");
        DxfWriter::new(&host_doc).write_to_file(&host_path).unwrap();

        let c_host = CString::new(host_path.to_string_lossy().as_bytes()).unwrap();
        std::fs::copy(&stored_xref, temp_dir.join("arch_base.dxf")).unwrap();
        let alias_line = format!("arch_base.dxf\t{}\n", stored_xref.to_string_lossy());
        let c_aliases = CString::new(alias_line).unwrap();

        unsafe {
            let res_missing = sk_cad_open_file(c_host.as_ptr(), std::ptr::null());
            assert_eq!(sk_cad_result_status(res_missing), SkCadStatusCode::Ok);
            assert_eq!(sk_cad_result_missing_xref_count(res_missing), 1);
            assert_eq!(sk_cad_result_resolved_xref_count(res_missing), 0);
            sk_cad_result_free(res_missing);

            let res_mounted = sk_cad_open_file_with_xrefs(
                c_host.as_ptr(),
                std::ptr::null(),
                c_aliases.as_ptr(),
                std::ptr::null(),
            );
            assert_eq!(sk_cad_result_status(res_mounted), SkCadStatusCode::Ok);
            assert_eq!(sk_cad_result_missing_xref_count(res_mounted), 0);
            assert_eq!(sk_cad_result_resolved_xref_count(res_mounted), 1);
            let mut line_count = 0usize;
            let _ = sk_cad_result_lines(res_mounted, &mut line_count);
            assert!(line_count >= 2, "mounted Xref should contribute geometry");
            sk_cad_result_free(res_mounted);
        }

        let _ = std::fs::remove_dir_all(&temp_dir);
    }
}

/// # Safety
/// `res` and `out_len` must be null or valid pointers.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_result_compatibility_utf8(
    res: *const SkCadOpenResult,
    out_len: *mut usize,
) -> *const u8 {
    unsafe {
        if res.is_null() {
            if !out_len.is_null() {
                *out_len = 0;
            }
            return std::ptr::null();
        }
        let slice = &(*res).compatibility_utf8;
        if !out_len.is_null() {
            *out_len = slice.len();
        }
        if slice.is_empty() {
            std::ptr::null()
        } else {
            slice.as_ptr()
        }
    }
}
