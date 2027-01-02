mod annotations_and_blocks;
mod curves_and_fills;
mod geometry;
mod layout_build;
#[cfg(test)]
mod tests;

use std::collections::{HashMap, HashSet};
use std::f64::consts::TAU;

use acadrust::entities::hatch::{BoundaryEdge, BoundaryPath, HatchStyleType};
use acadrust::entities::{
    Arc, AttributeEntity, Circle, Dimension, Ellipse, EntityCommon, EntityType, Face3D, Hatch,
    Insert, Leader, Line, LwPolyline, MLine, MText, Mesh, MultiLeader, Point, Polyline,
    Polyline2D, Polyline3D, Ray, Solid, Spline, Table, Text, TextHorizontalAlignment,
    TextVerticalAlignment, Viewport, Wipeout, XLine,
};
use acadrust::objects::ObjectType;
use acadrust::types::{Color, Handle, LineWeight, Matrix3, Transform, Vector2, Vector3};
use acadrust::CadDocument;

use rayon::prelude::*;

use crate::cancellation::SkCadCancellation;
use crate::color_resolve::resolve_color_pair;
use crate::ffi_types::{
    SkCadBlockInsertEntry, SkCadEntityKind, SkCadEntityMeta, SkCadLayerEntry, SkCadLayoutSlice,
    SkCadLineInstance, SkCadTextEntry, SkCadTileChunk, SkCadTriangleVertex,
};
use crate::proxy_graphics::{emit_proxy_graphics, ProxySink};
use crate::text_clean::clean_cad_text;
use crate::xref_resolve::ResolvedXrefs;


use geometry::*;
use layout_build::finalize_layout;

const MAX_INSERT_DEPTH: usize = 10;
const MAX_TOTAL_LINES: usize = 1_500_000;
const MAX_TOTAL_TRIANGLES: usize = 750_000;
const MAX_TEXTS_PER_LAYOUT: usize = 12_000;
const MAX_DOC_TEXTS: usize = 48_000;
const MAX_ENTITIES_PER_LAYOUT: usize = 120_000;
const MAX_BLOCK_INSERTS_PER_LAYOUT: usize = 16_000;
const MAX_COLLECTOR_OPS: usize = 2_000_000;
const MAX_VIEWPORTS_PER_LAYOUT: usize = 256;
const MAX_STRING_TABLE_BYTES: usize = 64 * 1024 * 1024;
const MAX_SOLID_EARCLIP_VERTS: usize = 96;
const MAX_HATCH_WORK_PER_DOCUMENT: usize = 2_000_000;
const SPATIAL_GRID_DIM: usize = 8;

pub struct StringPool {
    pub bytes: Vec<u8>,
    dedup: HashMap<String, (u32, u32)>,
}

impl StringPool {
    pub fn new() -> Self {
        Self {
            bytes: Vec::with_capacity(4096),
            dedup: HashMap::new(),
        }
    }

    pub fn intern(&mut self, value: &str) -> (u32, u32) {
        if let Some(&existing) = self.dedup.get(value) {
            return existing;
        }
        let raw = value.as_bytes();
        let Some(end) = self.bytes.len().checked_add(raw.len()) else {
            return (0, 0);
        };
        if end > MAX_STRING_TABLE_BYTES {
            return (0, 0);
        }
        let Ok(offset) = u32::try_from(self.bytes.len()) else {
            return (0, 0);
        };
        let Ok(len) = u32::try_from(raw.len()) else {
            return (0, 0);
        };
        self.bytes.extend_from_slice(raw);
        let pair = (offset, len);
        if self.dedup.len() < 262_144 {
            self.dedup.insert(value.to_string(), pair);
        }
        pair
    }
}

pub struct TessellatedDocument {
    pub string_table: Vec<u8>,
    pub layers: Vec<SkCadLayerEntry>,
    pub layouts: Vec<SkCadLayoutSlice>,
    pub chunks: Vec<SkCadTileChunk>,
    pub lines: Vec<SkCadLineInstance>,
    pub line_entity_indices: Vec<u32>,
    pub triangles: Vec<SkCadTriangleVertex>,
    pub texts: Vec<SkCadTextEntry>,
    pub entities: Vec<SkCadEntityMeta>,
    pub block_inserts: Vec<SkCadBlockInsertEntry>,
    pub missing_xref_count: u32,
    pub resolved_xref_count: u32,
    pub proxy_count: u32,
    pub unsupported_entity_count: u32,
    pub insunits: i16,
}

#[derive(Clone, Copy)]
struct RawSegment {
    p0: [f64; 2],
    p1: [f64; 2],
    color_dark: u32,
    color_light: u32,
    layer_index: u16,
    flags: u16,
    entity_index: u32,
    dash_offset: f64,
    dash_period: f32,
}

struct RawEntityMeta {
    kind: SkCadEntityKind,
    layer_index: u16,
    is_closed: bool,
    total_length: f64,
    area: f64,
    radius: f64,
    min_x: f64,
    min_y: f64,
    max_x: f64,
    max_y: f64,
    block_name: Option<String>,
    has_bounds: bool,
    override_length: Option<f64>,
}

struct RawBlockInsert {
    name: String,
    pos: [f64; 2],
    min_x: f64,
    min_y: f64,
    max_x: f64,
    max_y: f64,
    layer_index: u16,
}

#[derive(Clone, Copy)]
struct RawTriVertex {
    p: [f64; 2],
    color_dark: u32,
    color_light: u32,
    layer_index: u16,
    flags: u16,
}

#[derive(Clone)]
struct RawText {
    pos: [f64; 2],
    height: f32,
    rotation_rad: f32,
    width_factor: f32,
    text: String,
    color_dark: u32,
    color_light: u32,
    layer_index: u16,
    h_align: u8,
    v_align: u8,
}

struct CachedBlockGeometry {
    segments: Vec<RawSegment>,
    triangles: Vec<RawTriVertex>,
    texts: Vec<RawText>,
    is_closed: bool,
    area: f64,
    radius: f64,
    override_length: Option<f64>,
}

struct ModelSpaceRaw {
    segments: Vec<RawSegment>,
    triangles: Vec<RawTriVertex>,
    texts: Vec<RawText>,
}

struct LayerCatalog {
    entries: Vec<SkCadLayerEntry>,
    colors: Vec<Color>,
    line_types: Vec<String>,
    line_weights: Vec<LineWeight>,
    name_to_index: HashMap<String, u16>,
    handle_to_index: HashMap<Handle, u16>,
}

impl LayerCatalog {
    fn from_document(doc: &CadDocument, strings: &mut StringPool) -> Self {
        let mut entries = Vec::new();
        let mut colors = Vec::new();
        let mut line_types = Vec::new();
        let mut line_weights = Vec::new();
        let mut name_to_index = HashMap::new();
        let mut handle_to_index = HashMap::new();

        for layer in doc.layers.iter() {
            if entries.len() >= u16::MAX as usize {
                break;
            }
            let idx = entries.len() as u16;
            let key = layer.name.to_uppercase();
            if name_to_index.contains_key(&key) {
                continue;
            }
            let (name_off, name_len) = strings.intern(&layer.name);
            let (dark, light) = resolve_color_pair(layer.color, layer.color, Color::ByBlock);
            let default_visible = if layer.flags.off || layer.flags.frozen {
                0
            } else {
                1
            };
            entries.push(SkCadLayerEntry {
                name_utf8_offset: name_off,
                name_utf8_len: name_len,
                color_dark_rgba: dark,
                color_light_rgba: light,
                layer_index: idx,
                default_visible,
                pad: 0,
            });
            colors.push(layer.color);
            line_types.push(layer.line_type.clone());
            line_weights.push(layer.line_weight);
            name_to_index.insert(key, idx);
            if !layer.handle.is_null() {
                handle_to_index.insert(layer.handle, idx);
            }
        }

        if !name_to_index.contains_key("0") {
            let idx = entries.len() as u16;
            let (name_off, name_len) = strings.intern("0");
            let (dark, light) = resolve_color_pair(Color::Index(7), Color::Index(7), Color::ByBlock);
            entries.push(SkCadLayerEntry {
                name_utf8_offset: name_off,
                name_utf8_len: name_len,
                color_dark_rgba: dark,
                color_light_rgba: light,
                layer_index: idx,
                default_visible: 1,
                pad: 0,
            });
            colors.push(Color::Index(7));
            line_types.push("Continuous".to_string());
            line_weights.push(LineWeight::Default);
            name_to_index.insert("0".to_string(), idx);
        }

        Self {
            entries,
            colors,
            line_types,
            line_weights,
            name_to_index,
            handle_to_index,
        }
    }

    fn register_xref_layers(&mut self, xref_prefix: &str, xref_doc: &CadDocument, strings: &mut StringPool) {
        for layer in xref_doc.layers.iter() {
            if self.entries.len() >= u16::MAX as usize {
                break;
            }
            let prefixed = format!("{xref_prefix}|{}", layer.name);
            let key = prefixed.to_uppercase();
            if self.name_to_index.contains_key(&key) {
                continue;
            }
            let idx = self.entries.len() as u16;
            let (name_off, name_len) = strings.intern(&prefixed);
            let (dark, light) = resolve_color_pair(layer.color, layer.color, Color::ByBlock);
            let default_visible = if layer.flags.off || layer.flags.frozen { 0 } else { 1 };
            self.entries.push(SkCadLayerEntry {
                name_utf8_offset: name_off,
                name_utf8_len: name_len,
                color_dark_rgba: dark,
                color_light_rgba: light,
                layer_index: idx,
                default_visible,
                pad: 0,
            });
            self.colors.push(layer.color);
            self.line_types.push(layer.line_type.clone());
            self.line_weights.push(layer.line_weight);
            self.name_to_index.insert(key, idx);
        }
    }

    fn resolve_layer(&mut self, name: &str, strings: &mut StringPool) -> (u16, Color, &str, LineWeight) {
        let trimmed = name.trim();
        let effective_name = if trimmed.is_empty() { "0" } else { trimmed };
        let key = effective_name.to_uppercase();
        if let Some(&idx) = self.name_to_index.get(&key) {
            let i = idx as usize;
            return (idx, self.colors[i], self.line_types[i].as_str(), self.line_weights[i]);
        }
        if self.entries.len() < u16::MAX as usize {
            let idx = self.entries.len() as u16;
            let (name_off, name_len) = strings.intern(effective_name);
            let (dark, light) = resolve_color_pair(Color::Index(7), Color::Index(7), Color::ByBlock);
            self.entries.push(SkCadLayerEntry {
                name_utf8_offset: name_off,
                name_utf8_len: name_len,
                color_dark_rgba: dark,
                color_light_rgba: light,
                layer_index: idx,
                default_visible: 1,
                pad: 0,
            });
            self.colors.push(Color::Index(7));
            self.line_types.push("Continuous".to_string());
            self.line_weights.push(LineWeight::Default);
            self.name_to_index.insert(key, idx);
            let i = idx as usize;
            return (idx, Color::Index(7), self.line_types[i].as_str(), self.line_weights[i]);
        }
        (0, self.colors[0], self.line_types[0].as_str(), self.line_weights[0])
    }
}

struct LayoutCollector<'a> {
    doc: &'a CadDocument,
    xrefs: &'a ResolvedXrefs,
    cancellation: &'a SkCadCancellation,
    layers: &'a mut LayerCatalog,
    strings: &'a mut StringPool,
    linetypes_by_handle: HashMap<Handle, (String, f64)>,
    linetype_periods_by_name: HashMap<String, f64>,
    doc_ltscale: f64,
    segments: Vec<RawSegment>,
    triangles: Vec<RawTriVertex>,
    texts: Vec<RawText>,
    text_bytes_left: usize,
    entities: Vec<RawEntityMeta>,
    block_inserts: Vec<RawBlockInsert>,
    active_entity: Option<u32>,
    enclosing_block_name: Option<String>,
    layer_prefix: Option<String>,
    clip_rect: Option<[f64; 4]>,
    clip_polys: Vec<Vec<[f64; 2]>>,
    sort_tables: Option<&'a HashMap<Handle, HashMap<Handle, u64>>>,
    frozen_layers: HashSet<u16>,
    active_flags: u16,
    active_dash_offset: f64,
    active_dash_period: f32,
    proxy_count: u32,
    unsupported_entity_count: u32,
    visited_ops: usize,
    max_ops: usize,
    hatch_work_remaining: usize,
    active_blocks: Vec<String>,
    block_cache: HashMap<(String, String, u64), CachedBlockGeometry>,
    max_lines: usize,
    max_tris: usize,
    max_texts: usize,
}

impl<'a> LayoutCollector<'a> {
    #[allow(clippy::too_many_arguments)]
    fn new_with_budget(
        doc: &'a CadDocument,
        xrefs: &'a ResolvedXrefs,
        cancellation: &'a SkCadCancellation,
        layers: &'a mut LayerCatalog,
        strings: &'a mut StringPool,
        max_lines: usize,
        max_tris: usize,
        max_texts: usize,
        hatch_work_remaining: usize,
    ) -> Self {
        let linetypes_by_handle: HashMap<Handle, (String, f64)> = doc
            .line_types
            .iter()
            .filter(|lt| !lt.handle.is_null())
            .map(|lt| (lt.handle, (lt.name.clone(), lt.pattern_length)))
            .collect();
        let linetype_periods_by_name: HashMap<String, f64> = doc
            .line_types
            .iter()
            .filter(|lt| lt.pattern_length.is_finite() && lt.pattern_length > 1e-6)
            .map(|lt| (lt.name.to_uppercase(), lt.pattern_length))
            .collect();
        let doc_ltscale = if doc.header.linetype_scale.is_finite() && doc.header.linetype_scale > 1e-6 {
            doc.header.linetype_scale
        } else {
            1.0
        };
        Self {
            doc,
            xrefs,
            cancellation,
            layers,
            strings,
            linetypes_by_handle,
            linetype_periods_by_name,
            doc_ltscale,
            segments: Vec::new(),
            triangles: Vec::new(),
            texts: Vec::new(),
            text_bytes_left: 8 * 1024 * 1024,
            entities: Vec::new(),
            block_inserts: Vec::new(),
            active_entity: None,
            enclosing_block_name: None,
            layer_prefix: None,
            clip_rect: None,
            clip_polys: Vec::new(),
            sort_tables: None,
            frozen_layers: HashSet::new(),
            active_flags: 0,
            active_dash_offset: 0.0,
            active_dash_period: 0.0,
            proxy_count: 0,
            unsupported_entity_count: 0,
            visited_ops: 0,
            max_ops: MAX_COLLECTOR_OPS,
            hatch_work_remaining,
            active_blocks: Vec::new(),
            block_cache: HashMap::new(),
            max_lines,
            max_tris,
            max_texts,
        }
    }

    fn begin_entity(&mut self, kind: SkCadEntityKind, block_name: Option<String>) -> Option<u32> {
        if self.active_entity.is_some() || self.entities.len() >= MAX_ENTITIES_PER_LAYOUT {
            return None;
        }
        let id = self.entities.len() as u32;
        self.entities.push(RawEntityMeta {
            kind,
            layer_index: 0,
            is_closed: false,
            total_length: 0.0,
            area: 0.0,
            radius: 0.0,
            min_x: f64::INFINITY,
            min_y: f64::INFINITY,
            max_x: f64::NEG_INFINITY,
            max_y: f64::NEG_INFINITY,
            block_name: block_name.or_else(|| self.enclosing_block_name.clone()),
            has_bounds: false,
            override_length: None,
        });
        self.active_entity = Some(id);
        Some(id)
    }

    fn finish_entity(&mut self, opened: Option<u32>) {
        let Some(id) = opened else { return };
        self.active_entity = None;
        if self.entities.len() == (id as usize) + 1 && !self.entities[id as usize].has_bounds {
            self.entities.pop();
        }
    }

    fn update_active_entity_geometry(
        &mut self,
        layer_index: u16,
        is_closed: bool,
        area: f64,
        radius: f64,
        override_length: Option<f64>,
    ) {
        if let Some(id) = self.active_entity {
            if let Some(meta) = self.entities.get_mut(id as usize) {
                meta.layer_index = layer_index;
                if is_closed {
                    meta.is_closed = true;
                }
                if area.is_finite() && area > 0.0 {
                    meta.area += area;
                }
                if radius.is_finite() && radius > 0.0 && meta.radius == 0.0 {
                    meta.radius = radius;
                }
                if let Some(len) = override_length {
                    if len.is_finite() && len > 0.0 {
                        meta.override_length = Some(len);
                    }
                }
            }
        }
    }

    fn at_budget(&self) -> bool {
        self.cancellation.checkpoint();
        self.visited_ops >= self.max_ops
            || self.segments.len() >= self.max_lines
            || self.triangles.len() >= self.max_tris.saturating_mul(3)
    }

    fn resolve_props(
        &mut self,
        common: &EntityCommon,
        parent_layer: &str,
        parent_color: Color,
    ) -> (u16, u32, u32) {
        let raw_layer = if common.layer.is_empty() || common.layer == "0" {
            if parent_layer.is_empty() {
                "0"
            } else {
                parent_layer
            }
        } else {
            common.layer.as_str()
        };
        let owned_prefixed;
        let layer_name = if let Some(ref prefix) = self.layer_prefix {
            if raw_layer.contains('|') {
                raw_layer
            } else {
                owned_prefixed = format!("{prefix}|{raw_layer}");
                owned_prefixed.as_str()
            }
        } else {
            raw_layer
        };
        let (layer_idx, layer_color, layer_lt, layer_lw) =
            self.layers.resolve_layer(layer_name, self.strings);
        let (dark, light) = resolve_color_pair(common.color, layer_color, parent_color);
        let entity_lt_entry = common
            .linetype_handle
            .and_then(|h| self.linetypes_by_handle.get(&h));
        let entity_lt = entity_lt_entry
            .map(|(name, _)| name.as_str())
            .unwrap_or(common.linetype.as_str());
        let lt_pattern = resolve_linetype_pattern(entity_lt, layer_lt);
        let lw_code = resolve_lineweight_code(common.line_weight, layer_lw);
        self.active_flags = (lt_pattern & 0x0F) | ((lw_code & 0x3F) << 4);
        self.active_dash_offset = 0.0;
        self.active_dash_period = if (lt_pattern & 0x0F) == 0 {
            0.0
        } else {
            let base_period = entity_lt_entry
                .and_then(|(_, len)| if len.is_finite() && *len > 1e-6 { Some(*len) } else { None })
                .or_else(|| {
                    let chosen = if entity_lt.is_empty()
                        || entity_lt.eq_ignore_ascii_case("BYLAYER")
                        || entity_lt.eq_ignore_ascii_case("BYBLOCK")
                    {
                        layer_lt
                    } else {
                        entity_lt
                    };
                    self.linetype_periods_by_name.get(&chosen.to_uppercase()).copied()
                });
            let entity_scale = if common.linetype_scale.is_finite() && common.linetype_scale > 1e-6 {
                common.linetype_scale
            } else {
                1.0
            };
            match base_period {
                Some(p) => {
                    let scaled = p * self.doc_ltscale * entity_scale;
                    if scaled.is_finite() && scaled > 1e-5 && scaled < 1e7 {
                        scaled as f32
                    } else {
                        0.0
                    }
                }
                None => 0.0,
            }
        };
        (layer_idx, dark, light)
    }

    fn push_segment(
        &mut self,
        p0: [f64; 2],
        p1: [f64; 2],
        color_dark: u32,
        color_light: u32,
        layer_index: u16,
    ) {
        self.cancellation.checkpoint();
        if self.segments.len() >= self.max_lines || self.frozen_layers.contains(&layer_index) {
            return;
        }
        if !valid_xy(p0) || !valid_xy(p1) {
            return;
        }
        if !self.clip_polys.is_empty() {
            let full_len = (p1[0] - p0[0]).hypot(p1[1] - p0[1]);
            let base_offset = self.active_dash_offset;
            let mut spans = vec![(0.0_f64, 1.0_f64)];
            if let Some(rect) = self.clip_rect {
                let Some((a, b)) = clip_segment(p0, p1, rect) else {
                    self.active_dash_offset += full_len;
                    return;
                };
                if full_len > 1e-12 {
                    let t0 = (a[0] - p0[0]).hypot(a[1] - p0[1]) / full_len;
                    let t1 = (b[0] - p0[0]).hypot(b[1] - p0[1]) / full_len;
                    spans = vec![(t0.clamp(0.0, 1.0), t1.clamp(0.0, 1.0))];
                }
            }
            for poly in &self.clip_polys {
                spans = clip_param_spans_to_polygon(p0, p1, spans, poly);
                if spans.is_empty() {
                    self.active_dash_offset += full_len;
                    return;
                }
            }
            for (t0, t1) in spans {
                if self.segments.len() >= self.max_lines {
                    break;
                }
                let a = [p0[0] + (p1[0] - p0[0]) * t0, p0[1] + (p1[1] - p0[1]) * t0];
                let b = [p0[0] + (p1[0] - p0[0]) * t1, p0[1] + (p1[1] - p0[1]) * t1];
                self.push_clipped_segment(
                    a,
                    b,
                    base_offset + t0 * full_len,
                    color_dark,
                    color_light,
                    layer_index,
                );
            }
            self.active_dash_offset = base_offset + full_len;
            return;
        }
        let (a, b) = if let Some(rect) = self.clip_rect {
            match clip_segment(p0, p1, rect) {
                Some(pair) => pair,
                None => {
                    self.active_dash_offset += (p1[0] - p0[0]).hypot(p1[1] - p0[1]);
                    return;
                }
            }
        } else {
            (p0, p1)
        };
        let seg_dash_offset = self.active_dash_offset + (a[0] - p0[0]).hypot(a[1] - p0[1]);
        let full_len = (p1[0] - p0[0]).hypot(p1[1] - p0[1]);
        self.active_dash_offset += full_len;
        self.push_clipped_segment(a, b, seg_dash_offset, color_dark, color_light, layer_index);
    }

    fn push_clipped_segment(
        &mut self,
        a: [f64; 2],
        b: [f64; 2],
        seg_dash_offset: f64,
        color_dark: u32,
        color_light: u32,
        layer_index: u16,
    ) {
        let entity_index = self.active_entity.unwrap_or(u32::MAX);
        if let Some(eid) = self.active_entity {
            if let Some(meta) = self.entities.get_mut(eid as usize) {
                if !meta.has_bounds {
                    meta.layer_index = layer_index;
                }
                meta.min_x = meta.min_x.min(a[0]).min(b[0]);
                meta.min_y = meta.min_y.min(a[1]).min(b[1]);
                meta.max_x = meta.max_x.max(a[0]).max(b[0]);
                meta.max_y = meta.max_y.max(a[1]).max(b[1]);
                meta.total_length += (b[0] - a[0]).hypot(b[1] - a[1]);
                meta.has_bounds = true;
            }
        }
        self.segments.push(RawSegment {
            p0: a,
            p1: b,
            color_dark,
            color_light,
            layer_index,
            flags: self.active_flags,
            entity_index,
            dash_offset: seg_dash_offset,
            dash_period: self.active_dash_period,
        });
    }

    fn push_triangle(
        &mut self,
        a: [f64; 2],
        b: [f64; 2],
        c: [f64; 2],
        color_dark: u32,
        color_light: u32,
        layer_index: u16,
    ) {
        self.push_triangle_flagged(a, b, c, color_dark, color_light, layer_index, 0);
    }

    #[allow(clippy::too_many_arguments)]
    fn push_triangle_flagged(
        &mut self,
        a: [f64; 2],
        b: [f64; 2],
        c: [f64; 2],
        color_dark: u32,
        color_light: u32,
        layer_index: u16,
        flags: u16,
    ) {
        self.cancellation.checkpoint();
        if self.triangles.len() + 3 > self.max_tris.saturating_mul(3)
            || self.frozen_layers.contains(&layer_index)
        {
            return;
        }
        if !valid_xy(a) || !valid_xy(b) || !valid_xy(c) {
            return;
        }
        if let Some(rect) = self.clip_rect {
            let min_x = a[0].min(b[0]).min(c[0]);
            let max_x = a[0].max(b[0]).max(c[0]);
            let min_y = a[1].min(b[1]).min(c[1]);
            let max_y = a[1].max(b[1]).max(c[1]);
            if max_x < rect[0] || min_x > rect[2] || max_y < rect[1] || min_y > rect[3] {
                return;
            }
        }
        if !self.clip_polys.is_empty()
            && !self.clip_polys.iter().all(|poly| triangle_intersects_polygon(a, b, c, poly))
        {
            return;
        }
        for p in [a, b, c] {
            self.triangles.push(RawTriVertex {
                p,
                color_dark,
                color_light,
                layer_index,
                flags,
            });
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn push_text(
        &mut self,
        pos: [f64; 2],
        height: f64,
        rotation_rad: f64,
        width_factor: f64,
        raw_text: &str,
        color_dark: u32,
        color_light: u32,
        layer_index: u16,
        h_align: u8,
        v_align: u8,
    ) {
        self.push_text_wrapped(
            pos,
            height,
            rotation_rad,
            width_factor,
            raw_text,
            color_dark,
            color_light,
            layer_index,
            h_align,
            v_align,
            None,
        );
    }

    #[allow(clippy::too_many_arguments)]
    fn push_text_wrapped(
        &mut self,
        pos: [f64; 2],
        height: f64,
        rotation_rad: f64,
        width_factor: f64,
        raw_text: &str,
        color_dark: u32,
        color_light: u32,
        layer_index: u16,
        h_align: u8,
        v_align: u8,
        max_chars_per_line: Option<usize>,
    ) {
        if self.text_bytes_left == 0 || self.texts.len() >= self.max_texts || self.frozen_layers.contains(&layer_index) {
            return;
        }
        let height = height as f32;
        if !valid_xy(pos) || !height.is_finite() || height <= 0.0 {
            return;
        }
        if let Some(rect) = self.clip_rect {
            if pos[0] < rect[0] || pos[0] > rect[2] || pos[1] < rect[1] || pos[1] > rect[3] {
                return;
            }
        }
        if !self.clip_polys.is_empty()
            && !self.clip_polys.iter().all(|poly| point_in_polygon(pos, poly))
        {
            return;
        }
        let cleaned = clean_cad_text(raw_text);
        if cleaned.trim().is_empty() {
            return;
        }
        let final_text = match max_chars_per_line {
            Some(max_chars) if max_chars >= 4 => wrap_cleaned_text(&cleaned, max_chars),
            _ => cleaned,
        };
        if final_text.len() > self.text_bytes_left {
            self.text_bytes_left = 0;
            return;
        }
        self.text_bytes_left -= final_text.len();
        let rot = if (rotation_rad as f32).is_finite() {
            rotation_rad as f32
        } else {
            0.0
        };
        let wf = if width_factor.is_finite() && width_factor > 0.05 {
            width_factor.clamp(0.1, 4.0) as f32
        } else {
            1.0
        };
        self.texts.push(RawText {
            pos,
            height,
            rotation_rad: rot,
            width_factor: wf,
            text: final_text,
            color_dark,
            color_light,
            layer_index,
            h_align,
            v_align,
        });
    }

    fn collect_entity(
        &mut self,
        entity: &EntityType,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
        depth: usize,
    ) {
        self.visited_ops = self.visited_ops.saturating_add(1);
        if self.at_budget() || entity.common().invisible {
            return;
        }
        match entity {
            EntityType::Block(_)
            | EntityType::BlockEnd(_)
            | EntityType::Seqend(_)
            | EntityType::AttributeDefinition(_)
            | EntityType::Viewport(_) => {}
            EntityType::Line(line) => {
                let scope = self.begin_entity(SkCadEntityKind::Line, None);
                self.collect_line(line, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::Arc(arc) => {
                let scope = self.begin_entity(SkCadEntityKind::Arc, None);
                self.collect_arc(arc, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::Circle(circle) => {
                let scope = self.begin_entity(SkCadEntityKind::Circle, None);
                self.collect_circle(circle, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::Ellipse(ellipse) => {
                let scope = self.begin_entity(SkCadEntityKind::Ellipse, None);
                self.collect_ellipse(ellipse, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::Spline(spline) => {
                let scope = self.begin_entity(SkCadEntityKind::Spline, None);
                self.collect_spline(spline, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::Helix(helix) => {
                let scope = self.begin_entity(SkCadEntityKind::Spline, None);
                self.collect_spline(&helix.spline, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::Solid(solid) => {
                let scope = self.begin_entity(SkCadEntityKind::Other, None);
                self.collect_solid(solid, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::Face3D(face) => {
                let scope = self.begin_entity(SkCadEntityKind::Other, None);
                self.collect_face3d(face, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::Point(point) => {
                self.collect_point(point, transform, parent_layer, parent_color);
            }
            EntityType::Ray(ray) => {
                let scope = self.begin_entity(SkCadEntityKind::Other, None);
                self.collect_ray(ray, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::XLine(xline) => {
                let scope = self.begin_entity(SkCadEntityKind::Other, None);
                self.collect_xline(xline, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::Text(text) => {
                self.collect_text(text, transform, parent_layer, parent_color);
            }
            EntityType::MText(mtext) => {
                self.collect_mtext(mtext, transform, parent_layer, parent_color);
            }
            EntityType::AttributeEntity(attr) => {
                self.collect_attribute(attr, transform, parent_layer, parent_color);
            }
            EntityType::LwPolyline(pl) => {
                let scope = self.begin_entity(SkCadEntityKind::Polyline, None);
                self.collect_lwpolyline(pl, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::Polyline2D(pl) => {
                let scope = self.begin_entity(SkCadEntityKind::Polyline, None);
                self.collect_polyline2d(pl, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::Polyline(pl) => {
                let scope = self.begin_entity(SkCadEntityKind::Polyline, None);
                self.collect_polyline(pl, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::Polyline3D(pl) => {
                let scope = self.begin_entity(SkCadEntityKind::Polyline, None);
                self.collect_polyline3d(pl, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::Insert(insert) => {
                self.collect_insert(insert, transform, parent_layer, parent_color, depth);
            }
            EntityType::Hatch(hatch) => {
                let scope = self.begin_entity(SkCadEntityKind::Hatch, None);
                self.collect_hatch(hatch, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::Dimension(dim) => {
                let scope = self.begin_entity(SkCadEntityKind::Dimension, None);
                self.collect_dimension(dim, transform, parent_layer, parent_color, depth);
                self.finish_entity(scope);
            }
            EntityType::Leader(leader) => {
                let scope = self.begin_entity(SkCadEntityKind::Other, None);
                self.collect_leader(leader, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::MultiLeader(mleader) => {
                let scope = self.begin_entity(SkCadEntityKind::Other, None);
                self.collect_multileader(mleader, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::MLine(mline) => {
                let scope = self.begin_entity(SkCadEntityKind::Polyline, None);
                self.collect_mline(mline, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::Table(table) => {
                let scope = self.begin_entity(SkCadEntityKind::Other, None);
                self.collect_table(table, transform, parent_layer, parent_color, depth);
                self.finish_entity(scope);
            }
            EntityType::Wipeout(wipeout) => {
                let scope = self.begin_entity(SkCadEntityKind::Other, None);
                self.collect_wipeout(wipeout, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            EntityType::Mesh(mesh) => {
                let scope = self.begin_entity(SkCadEntityKind::Other, None);
                self.collect_mesh(mesh, transform, parent_layer, parent_color);
                self.finish_entity(scope);
            }
            _ => {
                let scope = self.begin_entity(SkCadEntityKind::Other, None);
                let seg_before = self.segments.len();
                let tri_before = self.triangles.len();
                let txt_before = self.texts.len();
                self.collect_proxy_graphics(entity.common(), transform, parent_layer, parent_color);
                self.finish_entity(scope);
                if self.segments.len() == seg_before
                    && self.triangles.len() == tri_before
                    && self.texts.len() == txt_before
                {
                    self.unsupported_entity_count = self.unsupported_entity_count.saturating_add(1);
                } else {
                    self.proxy_count = self.proxy_count.saturating_add(1);
                }
            }
        }
    }

}

pub fn tessellate_document(
    doc: &CadDocument,
    xrefs: &ResolvedXrefs,
    cancellation: &SkCadCancellation,
) -> TessellatedDocument {
    cancellation.checkpoint();
    let mut strings = StringPool::new();
    let mut layers = LayerCatalog::from_document(doc, &mut strings);

    let mut layout_defs: Vec<(i16, bool, String, String)> = Vec::new();
    let mut seen_blocks: HashSet<String> = HashSet::new();

    let sort_tables = build_sort_tables(doc);
    let block_by_handle: HashMap<Handle, &str> = doc
        .block_records
        .iter()
        .map(|br| (br.handle, br.name.as_str()))
        .collect();

    for obj in doc.objects.values() {
        cancellation.checkpoint();
        if let ObjectType::Layout(layout) = obj {
            if let Some(&block_name) = block_by_handle.get(&layout.block_record) {
                let is_model = block_name.eq_ignore_ascii_case("*Model_Space");
                let display_name = if layout.name.trim().is_empty() {
                    if is_model {
                        "Model".to_string()
                    } else {
                        block_name.to_string()
                    }
                } else {
                    layout.name.clone()
                };
                if seen_blocks.insert(block_name.to_uppercase()) {
                    layout_defs.push((
                        layout.tab_order,
                        is_model,
                        display_name,
                        block_name.to_string(),
                    ));
                }
            }
        }
    }

    if !seen_blocks.contains("*MODEL_SPACE") {
        layout_defs.push((-1000, true, "Model".to_string(), "*Model_Space".to_string()));
    }

    layout_defs.sort_by(|a, b| match (a.1, b.1) {
        (true, false) => std::cmp::Ordering::Less,
        (false, true) => std::cmp::Ordering::Greater,
        _ => a.0.cmp(&b.0).then_with(|| a.2.cmp(&b.2)),
    });

    let mut layouts_out = Vec::new();
    let mut chunks_out = Vec::new();
    let mut lines_out = Vec::new();
    let mut line_entities_out = Vec::new();
    let mut tris_out = Vec::new();
    let mut texts_out = Vec::new();
    let mut entities_out = Vec::new();
    let mut block_inserts_out = Vec::new();
    let mut proxy_count = 0u32;
    let mut unsupported_entity_count = 0u32;

    let has_paper_layouts = layout_defs.iter().any(|d| !d.1);
    let mut model_raw: Option<ModelSpaceRaw> = None;
    let mut hatch_work_remaining = MAX_HATCH_WORK_PER_DOCUMENT;
    let mut viewport_work_remaining = MAX_COLLECTOR_OPS;
    for (_, is_model, display_name, block_name) in layout_defs {
        cancellation.checkpoint();
        let rem_lines = MAX_TOTAL_LINES.saturating_sub(lines_out.len());
        let rem_tris = MAX_TOTAL_TRIANGLES.saturating_sub(tris_out.len() / 3);
        let rem_texts = MAX_DOC_TEXTS.saturating_sub(texts_out.len()).min(MAX_TEXTS_PER_LAYOUT);
        if rem_lines == 0 && rem_tris == 0 && rem_texts == 0 && !is_model {
            break;
        }
        let mut collector = LayoutCollector::new_with_budget(
            doc,
            xrefs,
            cancellation,
            &mut layers,
            &mut strings,
            rem_lines,
            rem_tris,
            rem_texts,
            hatch_work_remaining,
        );
        collector.sort_tables = if sort_tables.is_empty() { None } else { Some(&sort_tables) };
        let block_entities: Vec<&EntityType> = doc.entities_in_block(&block_name).collect();
        let mut fallback_entities: Vec<&EntityType> = if block_entities.is_empty() && is_model {
            doc.entities().collect()
        } else {
            block_entities
        };
        if let Some(block_rec) = doc.block_records.get(&block_name) {
            if let Some(order) = sort_tables.get(&block_rec.handle) {
                fallback_entities.sort_by_key(|e| {
                    let h = e.common().handle;
                    order.get(&h).copied().unwrap_or(h.value())
                });
            }
        }

        let mut viewports: Vec<&Viewport> = Vec::new();
        for entity in &fallback_entities {
            cancellation.checkpoint();
            if !is_model {
                if let EntityType::Viewport(vp) = entity {
                    if vp.id > 1
                        && !vp.status.is_off
                        && vp.view_height > 1e-9
                        && vp.height > 1e-9
                        && vp.width > 1e-9
                    {
                        if viewports.len() < MAX_VIEWPORTS_PER_LAYOUT {
                            viewports.push(vp);
                        } else {
                            unsupported_entity_count = unsupported_entity_count.saturating_add(1);
                        }
                    }
                    continue;
                }
            }
            collector.collect_entity(entity, &Transform::identity(), "", Color::ByBlock, 0);
        }

        if is_model
            && has_paper_layouts
            && !collector.at_budget()
            && collector.entities.len() < MAX_ENTITIES_PER_LAYOUT
            && collector.segments.len().saturating_add(collector.triangles.len()) <= 200_000
        {
            model_raw = Some(ModelSpaceRaw {
                segments: collector.segments.clone(),
                triangles: collector.triangles.clone(),
                texts: collector.texts.clone(),
            });
        }

        if !is_model && !viewports.is_empty() {
            // Replaying a model is also bounded across paper layouts. Keep ordinary
            // paper entities independent of the previous layouts' replay costs.
            let before_replay = collector.visited_ops;
            collector.max_ops = MAX_COLLECTOR_OPS.min(before_replay.saturating_add(viewport_work_remaining));
            let model_entities: Vec<&EntityType> = if model_raw.is_none() {
                doc.model_space_entities().collect()
            } else {
                Vec::new()
            };
            for vp in viewports {
                if collector.at_budget() {
                    break;
                }
                collector.visited_ops = collector.visited_ops.saturating_add(1);
                let scale = vp.height / vp.view_height;
                if !scale.is_finite() || scale <= 0.0 || scale > 1e6 {
                    continue;
                }
                let model_center = Vector3::new(
                    vp.view_target.x + vp.view_center.x,
                    vp.view_target.y + vp.view_center.y,
                    0.0,
                );
                let tf = Transform::from_translation(vp.center)
                    .compose(&Transform::from_scale(scale))
                    .compose(&Transform::from_rotation(Vector3::UNIT_Z, -vp.twist_angle))
                    .compose(&Transform::from_translation(model_center * -1.0));
                let base_rect = [
                    vp.center.x - vp.width * 0.5,
                    vp.center.y - vp.height * 0.5,
                    vp.center.x + vp.width * 0.5,
                    vp.center.y + vp.height * 0.5,
                ];
                let vp_clip_poly = resolve_viewport_clip_polygon(doc, vp);
                let pushed_vp_poly = if let Some(poly) = vp_clip_poly {
                    if let Some(poly_rect) = polygon_aabb(&poly) {
                        collector.clip_rect = Some(intersect_opt_rect(Some(base_rect), poly_rect));
                    } else {
                        collector.clip_rect = Some(base_rect);
                    }
                    collector.clip_polys.push(poly);
                    true
                } else {
                    collector.clip_rect = Some(base_rect);
                    false
                };
                collector.frozen_layers.clear();
                for frozen_handle in &vp.frozen_layers {
                    if collector.at_budget() { break; }
                    collector.visited_ops = collector.visited_ops.saturating_add(1);
                    if let Some(&idx) = collector.layers.handle_to_index.get(frozen_handle) {
                        collector.frozen_layers.insert(idx);
                    }
                }
                if let Some(raw) = &model_raw {
                    collector.replay_model_viewport(raw, &tf, scale, (-vp.twist_angle) as f32);
                } else {
                    for entity in &model_entities {
                        if collector.at_budget() {
                            break;
                        }
                        collector.collect_entity(entity, &tf, "", Color::ByBlock, 0);
                    }
                }
                if pushed_vp_poly {
                    collector.clip_polys.pop();
                }
                collector.clip_rect = None;
                collector.frozen_layers.clear();
            }
            viewport_work_remaining = viewport_work_remaining.saturating_sub(collector.visited_ops - before_replay);
        }

        if collector.at_budget() || collector.entities.len() >= MAX_ENTITIES_PER_LAYOUT
            || collector.block_inserts.len() >= MAX_BLOCK_INSERTS_PER_LAYOUT
            || collector.texts.len() >= rem_texts {
            unsupported_entity_count = unsupported_entity_count.saturating_add(1);
        }
        hatch_work_remaining = collector.hatch_work_remaining;
        proxy_count = proxy_count.saturating_add(collector.proxy_count);
        unsupported_entity_count =
            unsupported_entity_count.saturating_add(collector.unsupported_entity_count);

        if collector.segments.is_empty()
            && collector.triangles.is_empty()
            && collector.texts.is_empty()
            && !is_model
        {
            continue;
        }

        let (Ok(c_off), Ok(l_off), Ok(t_off), Ok(tx_off), Ok(e_off), Ok(bi_off)) = (
            u32::try_from(chunks_out.len()),
            u32::try_from(lines_out.len()),
            u32::try_from(tris_out.len()),
            u32::try_from(texts_out.len()),
            u32::try_from(entities_out.len()),
            u32::try_from(block_inserts_out.len()),
        ) else {
            break;
        };

        let built = finalize_layout(
            &display_name,
            is_model,
            cancellation,
            collector.segments,
            collector.triangles,
            collector.texts,
            collector.entities,
            collector.block_inserts,
            &mut strings,
            c_off,
            l_off,
            t_off,
            tx_off,
            e_off,
            bi_off,
        );
        layouts_out.push(built.slice);
        chunks_out.extend(built.chunks);
        lines_out.extend(built.lines);
        line_entities_out.extend(built.line_entity_indices);
        tris_out.extend(built.triangles);
        texts_out.extend(built.texts);
        entities_out.extend(built.entities);
        block_inserts_out.extend(built.block_inserts);
    }

    let missing_xref_count = xrefs.missing_count;
    let resolved_xref_count = xrefs.resolved_count;

    TessellatedDocument {
        string_table: strings.bytes,
        layers: layers.entries,
        layouts: layouts_out,
        chunks: chunks_out,
        lines: lines_out,
        line_entity_indices: line_entities_out,
        triangles: tris_out,
        texts: texts_out,
        entities: entities_out,
        block_inserts: block_inserts_out,
        missing_xref_count,
        resolved_xref_count,
        proxy_count,
        unsupported_entity_count,
        insunits: doc.header.insertion_units,
    }
}

