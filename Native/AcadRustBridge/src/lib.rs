mod cancellation;
mod color_resolve;
mod dxf_budget;
mod ffi_types;
mod tessellate;
mod text_clean;

use std::ffi::CStr;
use std::fs::File;
use std::io::{Cursor, Read, Seek, SeekFrom};
use std::os::raw::c_char;
use std::path::Path;
use std::sync::OnceLock;

use acadrust::document::{Preview, PreviewFormat};
use acadrust::entities::{
    Arc, Circle, EntityType, Line, LwPolyline, LwVertex, MText, Text,
};
use acadrust::error::DxfError;
use acadrust::io::dwg::DwgReadOptions;
use acadrust::io::dxf::DxfReaderConfiguration;
use acadrust::tables::Layer;
use acadrust::types::{Color, Vector3};
use acadrust::{CadDocument, DwgReader, DwgWriter, DxfReader, DxfWriter};

pub use ffi_types::{
    SkCadLayerEntry, SkCadLayoutSlice, SkCadLineInstance, SkCadPreviewFormat, SkCadStatusCode,
    SkCadTextEntry, SkCadTileChunk, SkCadTriangleVertex,
};
pub use cancellation::SkCadCancellation;
use cancellation::CancellableStream;
use tessellate::tessellate_document;

pub struct SkCadOpenResult {
    status: SkCadStatusCode,
    error_utf8: Vec<u8>,
    format_version_utf8: Vec<u8>,
    preview_bytes: Vec<u8>,
    preview_format: SkCadPreviewFormat,
    string_table: Vec<u8>,
    layers: Vec<SkCadLayerEntry>,
    layouts: Vec<SkCadLayoutSlice>,
    chunks: Vec<SkCadTileChunk>,
    lines: Vec<SkCadLineInstance>,
    triangles: Vec<SkCadTriangleVertex>,
    texts: Vec<SkCadTextEntry>,
    missing_xref_count: u32,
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
            format_version_utf8: format_version.into_bytes(),
            preview_bytes,
            preview_format,
            string_table: Vec::new(),
            layers: Vec::new(),
            layouts: Vec::new(),
            chunks: Vec::new(),
            lines: Vec::new(),
            triangles: Vec::new(),
            texts: Vec::new(),
            missing_xref_count: 0,
            unsupported_entity_count: 0,
            insunits: 0,
        }
    }
}

fn rayon_pool() -> Option<&'static rayon::ThreadPool> {
    static POOL: OnceLock<Option<rayon::ThreadPool>> = OnceLock::new();
    POOL.get_or_init(|| {
        rayon::ThreadPoolBuilder::new()
            .num_threads(3)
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

fn is_dwg_file(path: &Path, cancellation: &SkCadCancellation) -> bool {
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

fn extract_dwg_preview_best_effort(path: &Path, cancellation: &SkCadCancellation) -> Option<Preview> {
    let mut reader = cancellable_dwg_reader(path, DwgReadOptions::default(), cancellation).ok()?;
    let info = reader.read_file_header().ok()?;
    if info.preview_address <= 0 {
        return None;
    }
    let base = info.preview_address as u64;
    let mut file = CancellableStream::new(File::open(path).ok()?, cancellation);
    file.seek(SeekFrom::Start(base)).ok()?;
    let mut head = [0u8; 20];
    file.read_exact(&mut head).ok()?;
    let overall = acadrust::io::dwg::preview::overall_size(&head)?;
    if overall == 0 || overall >= 32 * 1024 * 1024 {
        return None;
    }
    let total = acadrust::io::dwg::preview::container_len(overall);
    let mut buf = vec![0u8; total];
    file.seek(SeekFrom::Start(base)).ok()?;
    file.read_exact(&mut buf).ok()?;
    acadrust::io::dwg::preview::parse_preview(&buf, base)
}

fn dwg_is_password_protected(path: &Path, cancellation: &SkCadCancellation) -> bool {
    let Ok(mut reader) = cancellable_dwg_reader(path, DwgReadOptions::default(), cancellation) else {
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

fn open_dwg(path: &Path, _password: Option<&str>, cancellation: &SkCadCancellation) -> SkCadOpenResult {
    if dwg_is_password_protected(path, cancellation) {
        return SkCadOpenResult::error(
            SkCadStatusCode::PasswordRequired,
            "Drawing is password-protected or encrypted",
            None,
            "DWG".to_string(),
        );
    }

    let opts = DwgReadOptions::failsafe().with_max_decompressed_bytes(512 * 1024 * 1024);

    let read_doc = || -> Result<CadDocument, DxfError> {
        let mut reader = cancellable_dwg_reader(path, opts.clone(), cancellation)?;
        let mut doc = match reader.read() {
            Ok(doc) => doc,
            Err(primary_err) => {
                cancellation.checkpoint();
                let mut rec_reader = cancellable_dwg_reader(path, opts.clone(), cancellation)?;
                rec_reader.recover().map_err(|_| primary_err)?.document
            }
        };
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
        Ok(doc) => build_success_result(doc, cancellation),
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

fn open_dxf(path: &Path, cancellation: &SkCadCancellation) -> SkCadOpenResult {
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
        // Clone the shared buffer handle for the recovery pass, not the file bytes.
        #[derive(Clone)]
        struct Input(std::sync::Arc<Vec<u8>>);
        impl AsRef<[u8]> for Input {
            fn as_ref(&self) -> &[u8] { self.0.as_slice() }
        }
        let bytes = Input(std::sync::Arc::new(bytes));
        let result = DxfReader::from_reader(CancellableStream::new(Cursor::new(bytes.clone()), cancellation))
            .map(|reader| reader.with_configuration(config.clone()))
            .and_then(|reader| reader.read());
        let mut doc = match result {
            Ok(doc) => doc,
            Err(primary_err) => {
                cancellation.checkpoint();
                DxfReader::from_reader(CancellableStream::new(Cursor::new(bytes), cancellation))
                    .map(|reader| reader.with_configuration(config))
                    .and_then(|reader| reader.recover())
                    .map(|outcome| outcome.document)
                    .map_err(|_| primary_err)?
            }
        };
        doc.source_path = Some(path.to_string_lossy().into_owned());
        Ok(doc)
    })();

    match doc {
        Ok(doc) => build_success_result(doc, cancellation),
        Err(err) => SkCadOpenResult::error(
            SkCadStatusCode::UnsupportedOrCorrupt,
            err.to_string(),
            None,
            "DXF".to_string(),
        ),
    }
}

fn build_success_result(doc: CadDocument, cancellation: &SkCadCancellation) -> SkCadOpenResult {
    cancellation.checkpoint();
    let format_version = format!("{:?}", doc.version);
    let preview = doc.preview.clone();
    let (preview_bytes, preview_format) = encode_preview(preview);
    let tess = tessellate_document(&doc, cancellation);

    if tess.lines.is_empty() && tess.triangles.is_empty() && tess.texts.is_empty() {
        return SkCadOpenResult {
            status: SkCadStatusCode::UnsupportedOrCorrupt,
            error_utf8: b"No displayable geometry found in CAD file".to_vec(),
            format_version_utf8: format_version.into_bytes(),
            preview_bytes,
            preview_format,
            string_table: Vec::new(),
            layers: tess.layers,
            layouts: Vec::new(),
            chunks: Vec::new(),
            lines: Vec::new(),
            triangles: Vec::new(),
            texts: Vec::new(),
            missing_xref_count: tess.missing_xref_count,
            unsupported_entity_count: tess.unsupported_entity_count,
            insunits: tess.insunits,
        };
    }

    SkCadOpenResult {
        status: SkCadStatusCode::Ok,
        error_utf8: Vec::new(),
        format_version_utf8: format_version.into_bytes(),
        preview_bytes,
        preview_format,
        string_table: tess.string_table,
        layers: tess.layers,
        layouts: tess.layouts,
        chunks: tess.chunks,
        lines: tess.lines,
        triangles: tess.triangles,
        texts: tess.texts,
        missing_xref_count: tess.missing_xref_count,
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

    let mut sheet_border = Line::from_coords(0.0, 0.0, 0.0, 297.0, 210.0, 0.0);
    sheet_border.common.layer = "WALL".to_string();
    doc.add_entity_to_layout(EntityType::Line(sheet_border), "Layout1")?;

    let mut sheet_note = Text::with_value("平面图出图页", Vector3::new(20.0, 180.0, 0.0));
    sheet_note.common.layer = "AXIS".to_string();
    sheet_note.height = 8.0;
    doc.add_entity_to_layout(EntityType::Text(sheet_note), "Layout1")?;

    Ok(doc)
}

#[no_mangle]
pub extern "C" fn sk_cad_open_file(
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
        if is_dwg_file(path, &cancellation) {
            open_dwg(path, password, &cancellation)
        } else {
            open_dxf(path, &cancellation)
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

#[no_mangle]
pub extern "C" fn sk_cad_result_status(res: *const SkCadOpenResult) -> SkCadStatusCode {
    if res.is_null() {
        return SkCadStatusCode::UnsupportedOrCorrupt;
    }
    unsafe { (*res).status }
}

#[no_mangle]
pub extern "C" fn sk_cad_result_error_utf8(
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
        slice.as_ptr()
    }
}

#[no_mangle]
pub extern "C" fn sk_cad_result_format_version_utf8(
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
        slice.as_ptr()
    }
}

#[no_mangle]
pub extern "C" fn sk_cad_result_preview_image_bytes(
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
        slice.as_ptr()
    }
}

#[no_mangle]
pub extern "C" fn sk_cad_result_string_table(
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
        slice.as_ptr()
    }
}

#[no_mangle]
pub extern "C" fn sk_cad_result_layers(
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
        slice.as_ptr()
    }
}

#[no_mangle]
pub extern "C" fn sk_cad_result_layouts(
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
        slice.as_ptr()
    }
}

#[no_mangle]
pub extern "C" fn sk_cad_result_chunks(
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
        slice.as_ptr()
    }
}

#[no_mangle]
pub extern "C" fn sk_cad_result_lines(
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
        slice.as_ptr()
    }
}

#[no_mangle]
pub extern "C" fn sk_cad_result_triangles(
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
        slice.as_ptr()
    }
}

#[no_mangle]
pub extern "C" fn sk_cad_result_texts(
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
        slice.as_ptr()
    }
}

#[no_mangle]
pub extern "C" fn sk_cad_result_missing_xref_count(res: *const SkCadOpenResult) -> u32 {
    if res.is_null() {
        return 0;
    }
    unsafe { (*res).missing_xref_count }
}

#[no_mangle]
pub extern "C" fn sk_cad_result_unsupported_entity_count(res: *const SkCadOpenResult) -> u32 {
    if res.is_null() {
        return 0;
    }
    unsafe { (*res).unsupported_entity_count }
}

#[no_mangle]
pub extern "C" fn sk_cad_result_insunits(res: *const SkCadOpenResult) -> i16 {
    if res.is_null() {
        return 0;
    }
    unsafe { (*res).insunits }
}

#[no_mangle]
pub extern "C" fn sk_cad_result_free(res: *const SkCadOpenResult) {
    if !res.is_null() {
        unsafe {
            drop(Box::from_raw(res as *mut SkCadOpenResult));
        }
    }
}

#[no_mangle]
pub extern "C" fn sk_cad_write_sample_dwg(path_utf8: *const c_char) -> bool {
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

#[no_mangle]
pub extern "C" fn sk_cad_write_sample_dxf(path_utf8: *const c_char) -> bool {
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
            let wrote = if ext == "dwg" {
                sk_cad_write_sample_dwg(c_path.as_ptr())
            } else {
                sk_cad_write_sample_dxf(c_path.as_ptr())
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
            }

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
            let lines_slice = unsafe { std::slice::from_raw_parts(lines_ptr, line_count) };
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
            let str_table = unsafe { std::slice::from_raw_parts(str_ptr, str_len) };
            let texts_slice = unsafe { std::slice::from_raw_parts(texts_ptr, text_count) };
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

            sk_cad_result_free(res);
        }

        let _ = std::fs::remove_dir_all(&temp_dir);
    }
}
