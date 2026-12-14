use std::collections::{HashMap, HashSet};
use std::f64::consts::TAU;

use acadrust::entities::hatch::{BoundaryEdge, BoundaryPath};
use acadrust::entities::{
    Arc, AttributeEntity, Circle, Dimension, Ellipse, EntityCommon, EntityType, Face3D, Hatch,
    Insert, Leader, Line, LwPolyline, MLine, MText, Mesh, MultiLeader, Point, Polyline,
    Polyline2D, Polyline3D, ProxyGraphicRecord, Ray, Solid, Spline, Table, Text,
    TextHorizontalAlignment, TextVerticalAlignment, Viewport, Wipeout, XLine,
};
use acadrust::objects::ObjectType;
use acadrust::types::{Color, Handle, LineWeight, Matrix3, Transform, Vector2, Vector3};
use acadrust::CadDocument;

use crate::cancellation::SkCadCancellation;
use crate::color_resolve::resolve_color_pair;
use crate::ffi_types::{
    SkCadLayerEntry, SkCadLayoutSlice, SkCadLineInstance, SkCadTextEntry, SkCadTileChunk,
    SkCadTriangleVertex,
};
use crate::text_clean::clean_cad_text;

const MAX_INSERT_DEPTH: usize = 10;
const MAX_TOTAL_LINES: usize = 1_500_000;
const MAX_TOTAL_TRIANGLES: usize = 750_000;
const MAX_TEXTS_PER_LAYOUT: usize = 12_000;
const MAX_DOC_TEXTS: usize = 48_000;
const MAX_COLLECTOR_OPS: usize = 2_000_000;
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
        if self.dedup.len() < 65_536 {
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
    pub triangles: Vec<SkCadTriangleVertex>,
    pub texts: Vec<SkCadTextEntry>,
    pub missing_xref_count: u32,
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
}

#[derive(Clone, Copy)]
struct RawTriVertex {
    p: [f64; 2],
    color_dark: u32,
    color_light: u32,
    layer_index: u16,
}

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
    cancellation: &'a SkCadCancellation,
    layers: &'a mut LayerCatalog,
    strings: &'a mut StringPool,
    linetypes_by_handle: HashMap<Handle, String>,
    segments: Vec<RawSegment>,
    triangles: Vec<RawTriVertex>,
    texts: Vec<RawText>,
    clip_rect: Option<[f64; 4]>,
    frozen_layers: HashSet<u16>,
    active_flags: u16,
    unsupported_entity_count: u32,
    visited_ops: usize,
    hatch_work_remaining: usize,
    active_blocks: Vec<String>,
    max_lines: usize,
    max_tris: usize,
    max_texts: usize,
}

impl<'a> LayoutCollector<'a> {
    #[allow(clippy::too_many_arguments)]
    fn new_with_budget(
        doc: &'a CadDocument,
        cancellation: &'a SkCadCancellation,
        layers: &'a mut LayerCatalog,
        strings: &'a mut StringPool,
        max_lines: usize,
        max_tris: usize,
        max_texts: usize,
        hatch_work_remaining: usize,
    ) -> Self {
        let linetypes_by_handle = doc
            .line_types
            .iter()
            .filter(|lt| !lt.handle.is_null())
            .map(|lt| (lt.handle, lt.name.clone()))
            .collect();
        Self {
            doc,
            cancellation,
            layers,
            strings,
            linetypes_by_handle,
            segments: Vec::new(),
            triangles: Vec::new(),
            texts: Vec::new(),
            clip_rect: None,
            frozen_layers: HashSet::new(),
            active_flags: 0,
            unsupported_entity_count: 0,
            visited_ops: 0,
            hatch_work_remaining,
            active_blocks: Vec::new(),
            max_lines,
            max_tris,
            max_texts,
        }
    }

    fn at_budget(&self) -> bool {
        self.cancellation.checkpoint();
        self.visited_ops >= MAX_COLLECTOR_OPS
            || self.segments.len() >= self.max_lines
            || self.triangles.len() >= self.max_tris.saturating_mul(3)
    }

    fn resolve_props(
        &mut self,
        common: &EntityCommon,
        parent_layer: &str,
        parent_color: Color,
    ) -> (u16, u32, u32) {
        let layer_name = if common.layer.is_empty() || common.layer == "0" {
            if parent_layer.is_empty() {
                "0"
            } else {
                parent_layer
            }
        } else {
            common.layer.as_str()
        };
        let (layer_idx, layer_color, layer_lt, layer_lw) =
            self.layers.resolve_layer(layer_name, self.strings);
        let (dark, light) = resolve_color_pair(common.color, layer_color, parent_color);
        let entity_lt = common
            .linetype_handle
            .and_then(|h| self.linetypes_by_handle.get(&h))
            .map(String::as_str)
            .unwrap_or(common.linetype.as_str());
        let lt_pattern = resolve_linetype_pattern(entity_lt, layer_lt);
        let lw_code = resolve_lineweight_code(common.line_weight, layer_lw);
        self.active_flags = (lt_pattern & 0x0F) | ((lw_code & 0x3F) << 4);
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
        let (a, b) = if let Some(rect) = self.clip_rect {
            match clip_segment(p0, p1, rect) {
                Some(pair) => pair,
                None => return,
            }
        } else {
            (p0, p1)
        };
        self.segments.push(RawSegment {
            p0: a,
            p1: b,
            color_dark,
            color_light,
            layer_index,
            flags: self.active_flags,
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
        for p in [a, b, c] {
            self.triangles.push(RawTriVertex {
                p,
                color_dark,
                color_light,
                layer_index,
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
        if self.texts.len() >= self.max_texts || self.frozen_layers.contains(&layer_index) {
            return;
        }
        if !valid_xy(pos) || !height.is_finite() || height <= 0.0 {
            return;
        }
        if let Some(rect) = self.clip_rect {
            if pos[0] < rect[0] || pos[0] > rect[2] || pos[1] < rect[1] || pos[1] > rect[3] {
                return;
            }
        }
        let cleaned = clean_cad_text(raw_text);
        if cleaned.trim().is_empty() {
            return;
        }
        let final_text = match max_chars_per_line {
            Some(max_chars) if max_chars >= 4 => wrap_cleaned_text(&cleaned, max_chars),
            _ => cleaned,
        };
        let rot = if rotation_rad.is_finite() {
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
            height: height as f32,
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
                self.collect_line(line, transform, parent_layer, parent_color);
            }
            EntityType::Arc(arc) => {
                self.collect_arc(arc, transform, parent_layer, parent_color);
            }
            EntityType::Circle(circle) => {
                self.collect_circle(circle, transform, parent_layer, parent_color);
            }
            EntityType::Ellipse(ellipse) => {
                self.collect_ellipse(ellipse, transform, parent_layer, parent_color);
            }
            EntityType::Spline(spline) => {
                self.collect_spline(spline, transform, parent_layer, parent_color);
            }
            EntityType::Helix(helix) => {
                self.collect_spline(&helix.spline, transform, parent_layer, parent_color);
            }
            EntityType::Solid(solid) => {
                self.collect_solid(solid, transform, parent_layer, parent_color);
            }
            EntityType::Face3D(face) => {
                self.collect_face3d(face, transform, parent_layer, parent_color);
            }
            EntityType::Point(point) => {
                self.collect_point(point, transform, parent_layer, parent_color);
            }
            EntityType::Ray(ray) => {
                self.collect_ray(ray, transform, parent_layer, parent_color);
            }
            EntityType::XLine(xline) => {
                self.collect_xline(xline, transform, parent_layer, parent_color);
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
                self.collect_lwpolyline(pl, transform, parent_layer, parent_color);
            }
            EntityType::Polyline2D(pl) => {
                self.collect_polyline2d(pl, transform, parent_layer, parent_color);
            }
            EntityType::Polyline(pl) => {
                self.collect_polyline(pl, transform, parent_layer, parent_color);
            }
            EntityType::Polyline3D(pl) => {
                self.collect_polyline3d(pl, transform, parent_layer, parent_color);
            }
            EntityType::Insert(insert) => {
                self.collect_insert(insert, transform, parent_layer, parent_color, depth);
            }
            EntityType::Hatch(hatch) => {
                self.collect_hatch(hatch, transform, parent_layer, parent_color);
            }
            EntityType::Dimension(dim) => {
                self.collect_dimension(dim, transform, parent_layer, parent_color, depth);
            }
            EntityType::Leader(leader) => {
                self.collect_leader(leader, transform, parent_layer, parent_color);
            }
            EntityType::MultiLeader(mleader) => {
                self.collect_multileader(mleader, transform, parent_layer, parent_color);
            }
            EntityType::MLine(mline) => {
                self.collect_mline(mline, transform, parent_layer, parent_color);
            }
            EntityType::Table(table) => {
                self.collect_table(table, transform, parent_layer, parent_color, depth);
            }
            EntityType::Wipeout(wipeout) => {
                self.collect_wipeout(wipeout, transform, parent_layer, parent_color);
            }
            EntityType::Mesh(mesh) => {
                self.collect_mesh(mesh, transform, parent_layer, parent_color);
            }
            _ => {
                let seg_before = self.segments.len();
                let tri_before = self.triangles.len();
                let txt_before = self.texts.len();
                self.collect_proxy_graphics(entity.common(), transform, parent_layer, parent_color);
                if self.segments.len() == seg_before
                    && self.triangles.len() == tri_before
                    && self.texts.len() == txt_before
                {
                    self.unsupported_entity_count = self.unsupported_entity_count.saturating_add(1);
                }
            }
        }
    }

    fn collect_line(
        &mut self,
        line: &Line,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) = self.resolve_props(&line.common, parent_layer, parent_color);
        let p0 = transform.apply(line.start);
        let p1 = transform.apply(line.end);
        self.push_segment([p0.x, p0.y], [p1.x, p1.y], dark, light, layer_idx);
    }

    fn collect_arc(
        &mut self,
        arc: &Arc,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        if !arc.radius.is_finite() || arc.radius <= 0.0 {
            return;
        }
        let (layer_idx, dark, light) = self.resolve_props(&arc.common, parent_layer, parent_color);
        let sweep = arc.sweep_angle();
        let steps = adaptive_arc_steps(arc.radius, sweep);
        let mut prev = transform.apply(arc.point_at_angle_wcs(arc.start_angle));
        for i in 1..=steps {
            let t = i as f64 / steps as f64;
            let angle = arc.start_angle + sweep * t;
            let next = transform.apply(arc.point_at_angle_wcs(angle));
            self.push_segment([prev.x, prev.y], [next.x, next.y], dark, light, layer_idx);
            prev = next;
        }
    }

    fn collect_circle(
        &mut self,
        circle: &Circle,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        if !circle.radius.is_finite() || circle.radius <= 0.0 {
            return;
        }
        let (layer_idx, dark, light) =
            self.resolve_props(&circle.common, parent_layer, parent_color);
        let basis = safe_arbitrary_axis(circle.normal);
        let steps = adaptive_arc_steps(circle.radius, TAU);
        let first_local = circle.center + Vector3::new(circle.radius, 0.0, 0.0);
        let mut prev = transform.apply(basis * first_local);
        for i in 1..=steps {
            let angle = TAU * (i as f64 / steps as f64);
            let local = circle.center
                + Vector3::new(circle.radius * angle.cos(), circle.radius * angle.sin(), 0.0);
            let next = transform.apply(basis * local);
            self.push_segment([prev.x, prev.y], [next.x, next.y], dark, light, layer_idx);
            prev = next;
        }
    }

    fn collect_ellipse(
        &mut self,
        ellipse: &Ellipse,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let major_len = ellipse.major_axis.length();
        if !major_len.is_finite() || major_len <= 1e-10 {
            return;
        }
        let (layer_idx, dark, light) =
            self.resolve_props(&ellipse.common, parent_layer, parent_color);
        let major_dir = ellipse.major_axis.normalize();
        let normal = if ellipse.normal.length_squared() > 1e-12 {
            ellipse.normal.normalize()
        } else {
            Vector3::UNIT_Z
        };
        let minor_dir = normal.cross(&major_dir).normalize();
        let minor_axis = minor_dir * (major_len * ellipse.minor_axis_ratio);

        let mut sweep = ellipse.end_parameter - ellipse.start_parameter;
        if sweep.abs() <= 1e-9 {
            sweep = TAU;
        }
        let steps = adaptive_arc_steps(major_len, sweep.abs().min(TAU));
        let eval = |param: f64| -> Vector3 {
            transform.apply(
                ellipse.center + ellipse.major_axis * param.cos() + minor_axis * param.sin(),
            )
        };
        let mut prev = eval(ellipse.start_parameter);
        for i in 1..=steps {
            let param = ellipse.start_parameter + sweep * (i as f64 / steps as f64);
            let next = eval(param);
            self.push_segment([prev.x, prev.y], [next.x, next.y], dark, light, layer_idx);
            prev = next;
        }
    }

    fn collect_lwpolyline(
        &mut self,
        pl: &LwPolyline,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let n = pl.vertices.len();
        if n < 2 {
            return;
        }
        let (layer_idx, dark, light) = self.resolve_props(&pl.common, parent_layer, parent_color);
        let basis = safe_arbitrary_axis(pl.normal);
        let seg_count = if pl.is_closed { n } else { n - 1 };
        for i in 0..seg_count {
            let v1 = &pl.vertices[i];
            let v2 = &pl.vertices[(i + 1) % n];
            self.emit_ocs_bulge_segment(
                v1.location.x,
                v1.location.y,
                v2.location.x,
                v2.location.y,
                pl.elevation,
                v1.bulge,
                basis,
                transform,
                dark,
                light,
                layer_idx,
            );
        }
    }

    fn collect_polyline2d(
        &mut self,
        pl: &Polyline2D,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let n = pl.vertices.len();
        if n < 2 {
            return;
        }
        let (layer_idx, dark, light) = self.resolve_props(&pl.common, parent_layer, parent_color);
        let basis = safe_arbitrary_axis(pl.normal);
        let seg_count = if pl.flags.is_closed() { n } else { n - 1 };
        for i in 0..seg_count {
            let v1 = &pl.vertices[i];
            let v2 = &pl.vertices[(i + 1) % n];
            let z = if pl.elevation != 0.0 {
                pl.elevation
            } else {
                v1.location.z
            };
            self.emit_ocs_bulge_segment(
                v1.location.x,
                v1.location.y,
                v2.location.x,
                v2.location.y,
                z,
                v1.bulge,
                basis,
                transform,
                dark,
                light,
                layer_idx,
            );
        }
    }

    fn collect_polyline(
        &mut self,
        pl: &Polyline,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let n = pl.vertices.len();
        if n < 2 {
            return;
        }
        let (layer_idx, dark, light) = self.resolve_props(&pl.common, parent_layer, parent_color);
        let seg_count = if pl.flags.is_closed() { n } else { n - 1 };
        for i in 0..seg_count {
            let a = transform.apply(pl.vertices[i].location);
            let b = transform.apply(pl.vertices[(i + 1) % n].location);
            self.push_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
        }
    }

    fn collect_polyline3d(
        &mut self,
        pl: &Polyline3D,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let n = pl.vertices.len();
        if n < 2 {
            return;
        }
        let (layer_idx, dark, light) = self.resolve_props(&pl.common, parent_layer, parent_color);
        let seg_count = if pl.flags.closed { n } else { n - 1 };
        for i in 0..seg_count {
            let a = transform.apply(pl.vertices[i].position);
            let b = transform.apply(pl.vertices[(i + 1) % n].position);
            self.push_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn emit_ocs_bulge_segment(
        &mut self,
        x1: f64,
        y1: f64,
        x2: f64,
        y2: f64,
        elev: f64,
        bulge: f64,
        basis: Matrix3,
        transform: &Transform,
        dark: u32,
        light: u32,
        layer_idx: u16,
    ) {
        if bulge.abs() < 1e-8 {
            let p0 = transform.apply(basis * Vector3::new(x1, y1, elev));
            let p1 = transform.apply(basis * Vector3::new(x2, y2, elev));
            self.push_segment([p0.x, p0.y], [p1.x, p1.y], dark, light, layer_idx);
            return;
        }
        let pts = sample_bulge_segment(x1, y1, x2, y2, bulge);
        if pts.len() < 2 {
            return;
        }
        let mut prev = transform.apply(basis * Vector3::new(pts[0].x, pts[0].y, elev));
        for pt in &pts[1..] {
            let next = transform.apply(basis * Vector3::new(pt.x, pt.y, elev));
            self.push_segment([prev.x, prev.y], [next.x, next.y], dark, light, layer_idx);
            prev = next;
        }
    }

    fn collect_spline(
        &mut self,
        spline: &Spline,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) =
            self.resolve_props(&spline.common, parent_layer, parent_color);
        let mut pts = if spline.control_points.len() >= 2 {
            evaluate_bspline(
                spline.degree.max(1) as usize,
                &spline.control_points,
                &spline.knots,
                &spline.weights,
                spline.flags.closed,
            )
        } else {
            spline.fit_points.clone()
        };
        if pts.len() < 2 {
            return;
        }
        if spline.flags.closed && pts.first() != pts.last() {
            if let Some(first) = pts.first().copied() {
                pts.push(first);
            }
        }
        for pair in pts.windows(2) {
            let p0 = transform.apply(pair[0]);
            let p1 = transform.apply(pair[1]);
            self.push_segment([p0.x, p0.y], [p1.x, p1.y], dark, light, layer_idx);
        }
    }

    fn collect_solid(
        &mut self,
        solid: &Solid,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) =
            self.resolve_props(&solid.common, parent_layer, parent_color);
        let basis = safe_arbitrary_axis(solid.normal);
        let p0 = transform.apply(basis * solid.first_corner);
        let p1 = transform.apply(basis * solid.second_corner);
        let p2 = transform.apply(basis * solid.third_corner);
        let p3 = transform.apply(basis * solid.fourth_corner);
        let a = [p0.x, p0.y];
        let b = [p1.x, p1.y];
        let c = [p2.x, p2.y];
        let d = [p3.x, p3.y];
        self.push_triangle(a, b, c, dark, light, layer_idx);
        if !solid.is_triangle() {
            self.push_triangle(b, d, c, dark, light, layer_idx);
        }
    }

    fn collect_face3d(
        &mut self,
        face: &Face3D,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) = self.resolve_props(&face.common, parent_layer, parent_color);
        let pts = [
            transform.apply(face.first_corner),
            transform.apply(face.second_corner),
            transform.apply(face.third_corner),
            transform.apply(face.fourth_corner),
        ];
        let hidden = [
            face.invisible_edges.is_first_invisible(),
            face.invisible_edges.is_second_invisible(),
            face.invisible_edges.is_third_invisible(),
            face.invisible_edges.is_fourth_invisible(),
        ];
        for i in 0..4 {
            if !hidden[i] {
                let next = (i + 1) % 4;
                self.push_segment(
                    [pts[i].x, pts[i].y],
                    [pts[next].x, pts[next].y],
                    dark,
                    light,
                    layer_idx,
                );
            }
        }
    }

    fn collect_point(
        &mut self,
        point: &Point,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) =
            self.resolve_props(&point.common, parent_layer, parent_color);
        let p = transform.apply(point.location);
        let d = 0.05;
        self.push_segment([p.x - d, p.y], [p.x + d, p.y], dark, light, layer_idx);
        self.push_segment([p.x, p.y - d], [p.x, p.y + d], dark, light, layer_idx);
    }

    fn collect_ray(
        &mut self,
        ray: &Ray,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) = self.resolve_props(&ray.common, parent_layer, parent_color);
        let dir = ray.direction.normalize();
        if dir.length_squared() < 1e-12 {
            return;
        }
        let p0 = transform.apply(ray.base_point);
        let p1 = transform.apply(ray.base_point + dir * 1000.0);
        self.push_segment([p0.x, p0.y], [p1.x, p1.y], dark, light, layer_idx);
    }

    fn collect_xline(
        &mut self,
        xline: &XLine,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) =
            self.resolve_props(&xline.common, parent_layer, parent_color);
        let dir = xline.direction.normalize();
        if dir.length_squared() < 1e-12 {
            return;
        }
        let p0 = transform.apply(xline.base_point - dir * 1000.0);
        let p1 = transform.apply(xline.base_point + dir * 1000.0);
        self.push_segment([p0.x, p0.y], [p1.x, p1.y], dark, light, layer_idx);
    }

    fn collect_text(
        &mut self,
        text: &Text,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) = self.resolve_props(&text.common, parent_layer, parent_color);
        let anchor = if matches!(
            text.horizontal_alignment,
            TextHorizontalAlignment::Left
                | TextHorizontalAlignment::Aligned
                | TextHorizontalAlignment::Fit
        ) && matches!(text.vertical_alignment, TextVerticalAlignment::Baseline)
        {
            text.insertion_point
        } else {
            text.alignment_point.unwrap_or(text.insertion_point)
        };
        let pos = transform.apply(anchor);
        let basis = safe_arbitrary_axis(text.normal);
        let dir_local = Vector3::new(text.rotation.cos(), text.rotation.sin(), 0.0);
        let dir_wcs = basis * dir_local;
        let dir_xformed = transform.apply(anchor + dir_wcs) - pos;
        let rot = dir_xformed.y.atan2(dir_xformed.x);
        let up_local =
            Vector3::new(-text.rotation.sin(), text.rotation.cos(), 0.0) * text.height.abs();
        let up_wcs = basis * up_local;
        let scaled_height = (transform.apply(anchor + up_wcs) - pos).length();

        let h_align = match text.horizontal_alignment {
            TextHorizontalAlignment::Center | TextHorizontalAlignment::Middle => 1,
            TextHorizontalAlignment::Right => 2,
            _ => 0,
        };
        let v_align = match text.vertical_alignment {
            TextVerticalAlignment::Middle => 1,
            TextVerticalAlignment::Top => 2,
            _ => 0,
        };
        self.push_text(
            [pos.x, pos.y],
            scaled_height,
            rot,
            text.width_factor,
            &text.value,
            dark,
            light,
            layer_idx,
            h_align,
            v_align,
        );
    }

    fn collect_mtext(
        &mut self,
        mtext: &MText,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) =
            self.resolve_props(&mtext.common, parent_layer, parent_color);
        let pos = transform.apply(mtext.insertion_point);
        let basis = safe_arbitrary_axis(mtext.normal);
        let dir_wcs = if mtext.rotation.abs() > 1e-9 {
            basis * Vector3::new(mtext.rotation.cos(), mtext.rotation.sin(), 0.0)
        } else if let Some(dir) = mtext.dwg_x_direction {
            if dir.length_squared() > 1e-12 {
                dir.normalize()
            } else {
                basis * Vector3::UNIT_X
            }
        } else {
            basis * Vector3::UNIT_X
        };
        let rot_vec = transform.apply(mtext.insertion_point + dir_wcs) - pos;
        let rot = rot_vec.y.atan2(rot_vec.x);
        let normal_norm = if mtext.normal.length_squared() > 1e-12 {
            mtext.normal.normalize()
        } else {
            Vector3::UNIT_Z
        };
        let up_wcs = normal_norm.cross(&dir_wcs).normalize() * mtext.height.abs();
        let scaled_height = (transform.apply(mtext.insertion_point + up_wcs) - pos).length();

        let (h_align, v_align) = match mtext.attachment_point {
            acadrust::entities::AttachmentPoint::TopLeft => (0, 2),
            acadrust::entities::AttachmentPoint::TopCenter => (1, 2),
            acadrust::entities::AttachmentPoint::TopRight => (2, 2),
            acadrust::entities::AttachmentPoint::MiddleLeft => (0, 1),
            acadrust::entities::AttachmentPoint::MiddleCenter => (1, 1),
            acadrust::entities::AttachmentPoint::MiddleRight => (2, 1),
            acadrust::entities::AttachmentPoint::BottomLeft => (0, 0),
            acadrust::entities::AttachmentPoint::BottomCenter => (1, 0),
            acadrust::entities::AttachmentPoint::BottomRight => (2, 0),
        };
        let max_chars = if mtext.rectangle_width.is_finite() && mtext.rectangle_width > scaled_height * 0.5 && scaled_height > 1e-6 {
            let approx = (mtext.rectangle_width / (scaled_height * 0.72)).floor();
            if approx >= 4.0 {
                Some(approx as usize)
            } else {
                None
            }
        } else {
            None
        };
        self.push_text_wrapped(
            [pos.x, pos.y],
            scaled_height,
            rot,
            1.0,
            &mtext.value,
            dark,
            light,
            layer_idx,
            h_align,
            v_align,
            max_chars,
        );
    }

    fn collect_attribute(
        &mut self,
        attr: &AttributeEntity,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        if attr.flags.invisible {
            return;
        }
        if let Some(embedded) = &attr.embedded_mtext {
            self.collect_mtext(embedded, transform, parent_layer, parent_color);
            return;
        }
        let (layer_idx, dark, light) = self.resolve_props(&attr.common, parent_layer, parent_color);
        let pos = transform.apply(attr.insertion_point);
        let basis = safe_arbitrary_axis(attr.normal);
        let dir_wcs = basis * Vector3::new(attr.rotation.cos(), attr.rotation.sin(), 0.0);
        let rot_vec = transform.apply(attr.insertion_point + dir_wcs) - pos;
        let up_wcs =
            basis * Vector3::new(-attr.rotation.sin(), attr.rotation.cos(), 0.0) * attr.height.abs();
        let scaled_height = (transform.apply(attr.insertion_point + up_wcs) - pos).length();
        self.push_text(
            [pos.x, pos.y],
            scaled_height,
            rot_vec.y.atan2(rot_vec.x),
            attr.width_factor,
            &attr.value,
            dark,
            light,
            layer_idx,
            0,
            0,
        );
    }

    fn collect_insert(
        &mut self,
        insert: &Insert,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
        depth: usize,
    ) {
        let next_layer = effective_child_layer(&insert.common, parent_layer);
        let next_color = effective_child_color(&insert.common, parent_color);

        for attr in &insert.attributes {
            if !attr.common.invisible {
                self.collect_attribute(attr, transform, &next_layer, next_color);
            }
        }

        if depth >= MAX_INSERT_DEPTH {
            return;
        }
        let block_key = insert.block_name.to_uppercase();
        if self.active_blocks.contains(&block_key) {
            return;
        }
        let Some(block) = self.doc.block_records.get(&insert.block_name) else {
            return;
        };
        if block.entity_handles.is_empty() {
            return;
        }

        let base_offset = Transform::from_translation(block.base_point * -1.0);
        let insert_tf = insert.get_transform();
        let cols = insert.column_count.max(1).min(200) as usize;
        let rows = insert.row_count.max(1).min(200) as usize;

        self.active_blocks.push(block_key);
        'outer: for row in 0..rows {
            for col in 0..cols {
                self.visited_ops = self.visited_ops.saturating_add(1);
                if self.at_budget() {
                    break 'outer;
                }
                let array_offset = Transform::from_translation(Vector3::new(
                    col as f64 * insert.column_spacing,
                    row as f64 * insert.row_spacing,
                    0.0,
                ));
                let combined = transform
                    .compose(&insert_tf)
                    .compose(&array_offset)
                    .compose(&base_offset);
                for handle in &block.entity_handles {
                    if self.at_budget() {
                        break 'outer;
                    }
                    if let Some(child) = self.doc.get_entity(*handle) {
                        self.collect_entity(child, &combined, &next_layer, next_color, depth + 1);
                    }
                }
            }
        }
        self.active_blocks.pop();
    }

    fn collect_dimension(
        &mut self,
        dim: &Dimension,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
        depth: usize,
    ) {
        let base = dim.base();
        let block_key = base.block_name.to_uppercase();
        if !block_key.is_empty() && !self.active_blocks.contains(&block_key) {
            if let Some(block) = self.doc.block_records.get(&base.block_name) {
                if !block.entity_handles.is_empty() && depth < MAX_INSERT_DEPTH {
                    let next_layer = effective_child_layer(&base.common, parent_layer);
                    let next_color = effective_child_color(&base.common, parent_color);
                    self.active_blocks.push(block_key);
                    for handle in &block.entity_handles {
                        if self.at_budget() {
                            break;
                        }
                        if let Some(child) = self.doc.get_entity(*handle) {
                            self.collect_entity(child, transform, &next_layer, next_color, depth + 1);
                        }
                    }
                    self.active_blocks.pop();
                    return;
                }
            }
        }
        // Fallback when dimension block was not cached in DXF/DWG
        let (layer_idx, dark, light) = self.resolve_props(&base.common, parent_layer, parent_color);
        let p0 = transform.apply(base.definition_point);
        let p1 = transform.apply(base.text_middle_point);
        self.push_segment([p0.x, p0.y], [p1.x, p1.y], dark, light, layer_idx);
        let label = base
            .user_text
            .as_deref()
            .filter(|s| !s.trim().is_empty() && *s != "<>")
            .or_else(|| {
                if !base.text.trim().is_empty() && base.text != "<>" {
                    Some(base.text.as_str())
                } else {
                    None
                }
            })
            .map(|s| s.to_string())
            .unwrap_or_else(|| format!("{:.1}", base.actual_measurement));
        self.push_text(
            [p1.x, p1.y],
            2.5,
            base.text_rotation,
            1.0,
            &label,
            dark,
            light,
            layer_idx,
            1,
            1,
        );
    }

    fn collect_leader(
        &mut self,
        leader: &Leader,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        if leader.vertices.len() < 2 {
            return;
        }
        let (layer_idx, dark, light) =
            self.resolve_props(&leader.common, parent_layer, parent_color);
        for pair in leader.vertices.windows(2) {
            let a = transform.apply(pair[0]);
            let b = transform.apply(pair[1]);
            self.push_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
        }
    }

    fn collect_multileader(
        &mut self,
        mleader: &MultiLeader,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) =
            self.resolve_props(&mleader.common, parent_layer, parent_color);
        for root in &mleader.context.leader_roots {
            for line in &root.lines {
                for pair in line.points.windows(2) {
                    let a = transform.apply(pair[0]);
                    let b = transform.apply(pair[1]);
                    self.push_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
                }
            }
        }
        if mleader.context.has_text_contents && !mleader.context.text_string.trim().is_empty() {
            let pos = transform.apply(mleader.context.text_location);
            let h = if mleader.context.text_height > 0.0 {
                mleader.context.text_height
            } else {
                2.5
            };
            self.push_text(
                [pos.x, pos.y],
                h,
                mleader.context.text_rotation,
                1.0,
                &mleader.context.text_string,
                dark,
                light,
                layer_idx,
                0,
                1,
            );
        }
    }

    fn collect_mline(
        &mut self,
        mline: &MLine,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let n = mline.vertices.len();
        if n < 2 {
            return;
        }
        let (layer_idx, dark, light) =
            self.resolve_props(&mline.common, parent_layer, parent_color);
        let offset_scale = if mline.scale_factor.is_finite() {
            mline.scale_factor * 0.5
        } else {
            0.0
        };
        let offsets = if offset_scale.abs() > 1e-6 {
            vec![-offset_scale, offset_scale]
        } else {
            vec![0.0]
        };
        let seg_count = if mline.flags.contains(acadrust::entities::MLineFlags::CLOSED) {
            n
        } else {
            n - 1
        };
        for offset in offsets {
            for i in 0..seg_count {
                let va = &mline.vertices[i];
                let vb = &mline.vertices[(i + 1) % n];
                let a = transform.apply(va.position + va.miter.normalize() * offset);
                let b = transform.apply(vb.position + vb.miter.normalize() * offset);
                self.push_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
            }
        }
    }

    fn collect_table(
        &mut self,
        table: &Table,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
        depth: usize,
    ) {
        let next_layer = effective_child_layer(&table.common, parent_layer);
        let next_color = effective_child_color(&table.common, parent_color);
        let block_key = table.block_name.to_uppercase();
        if !block_key.is_empty()
            && !self.active_blocks.contains(&block_key)
            && depth < MAX_INSERT_DEPTH
        {
            if let Some(block) = self.doc.block_records.get(&table.block_name) {
                if !block.entity_handles.is_empty() {
                    let table_tf = transform.compose(&Transform::from_translation(table.insertion_point));
                    self.active_blocks.push(block_key);
                    for handle in &block.entity_handles {
                        if self.at_budget() {
                            break;
                        }
                        if let Some(child) = self.doc.get_entity(*handle) {
                            self.collect_entity(child, &table_tf, &next_layer, next_color, depth + 1);
                        }
                    }
                    self.active_blocks.pop();
                    return;
                }
            }
        }

        if table.rows.is_empty() || table.columns.is_empty() {
            return;
        }
        let (layer_idx, dark, light) =
            self.resolve_props(&table.common, parent_layer, parent_color);
        let normal = if table.normal.length_squared() > 1e-12 {
            table.normal.normalize()
        } else {
            Vector3::UNIT_Z
        };
        let horiz = if table.horizontal_direction.length_squared() > 1e-12 {
            table.horizontal_direction.normalize()
        } else {
            Vector3::UNIT_X
        };
        let vert = normal.cross(&horiz).normalize();
        let mut xs = Vec::with_capacity(table.columns.len() + 1);
        xs.push(0.0);
        for col in &table.columns {
            xs.push(xs.last().unwrap() + col.width.max(0.0));
        }
        let mut ys = Vec::with_capacity(table.rows.len() + 1);
        ys.push(0.0);
        for row in &table.rows {
            ys.push(ys.last().unwrap() - row.height.max(0.0));
        }
        let total_w = *xs.last().unwrap();
        let total_h = *ys.last().unwrap();
        let to_xy = |u: f64, v: f64| -> [f64; 2] {
            let p = transform.apply(table.insertion_point + horiz * u + vert * v);
            [p.x, p.y]
        };
        for &u in &xs {
            self.push_segment(to_xy(u, 0.0), to_xy(u, total_h), dark, light, layer_idx);
        }
        for &v in &ys {
            self.push_segment(to_xy(0.0, v), to_xy(total_w, v), dark, light, layer_idx);
        }

        let dir_xformed = transform.apply(table.insertion_point + horiz) - transform.apply(table.insertion_point);
        let base_rot = dir_xformed.y.atan2(dir_xformed.x);
        for (r, row) in table.rows.iter().enumerate() {
            let Some(&y_top) = ys.get(r) else { continue };
            let Some(&y_bot) = ys.get(r + 1) else { continue };
            let row_h = (y_top - y_bot).abs();
            let v_mid = (y_top + y_bot) * 0.5;
            for (c, cell) in row.cells.iter().enumerate() {
                let Some(&x_left) = xs.get(c) else { continue };
                let Some(&x_right) = xs.get(c + 1) else { continue };
                let cell_w = (x_right - x_left).abs();
                let mut cell_parts: Vec<String> = Vec::new();
                for content in &cell.contents {
                    let s = if !content.value.formatted_value.trim().is_empty() {
                        content.value.formatted_value.trim().to_string()
                    } else if !content.value.text.trim().is_empty() {
                        content.value.text.trim().to_string()
                    } else {
                        String::new()
                    };
                    if !s.is_empty() {
                        cell_parts.push(s);
                    }
                }
                if cell_parts.is_empty() {
                    continue;
                }
                let joined = cell_parts.join(" ");
                let text_h = cell
                    .contents
                    .first()
                    .map(|ct| ct.text_height)
                    .filter(|h| h.is_finite() && *h > 0.0)
                    .unwrap_or((row_h * 0.45).max(1.0))
                    .min((row_h * 0.7).max(0.5));
                let pos = to_xy((x_left + x_right) * 0.5, v_mid);
                let max_chars = if cell_w > text_h * 0.6 {
                    Some(((cell_w / (text_h * 0.72)).floor() as usize).max(4))
                } else {
                    None
                };
                self.push_text_wrapped(
                    pos,
                    text_h,
                    base_rot,
                    1.0,
                    &joined,
                    dark,
                    light,
                    layer_idx,
                    1,
                    1,
                    max_chars,
                );
            }
        }
    }

    fn collect_wipeout(
        &mut self,
        wipeout: &Wipeout,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        if !wipeout.is_frame_visible() {
            return;
        }
        let (layer_idx, dark, light) =
            self.resolve_props(&wipeout.common, parent_layer, parent_color);
        let pts = if wipeout.is_rectangular() {
            wipeout.corners().to_vec()
        } else {
            wipeout.world_boundary_vertices()
        };
        if pts.len() < 2 {
            return;
        }
        for i in 0..pts.len() {
            let a = transform.apply(pts[i]);
            let b = transform.apply(pts[(i + 1) % pts.len()]);
            self.push_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
        }
    }

    fn collect_mesh(
        &mut self,
        mesh: &Mesh,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) = self.resolve_props(&mesh.common, parent_layer, parent_color);
        for face in &mesh.faces {
            let n = face.vertices.len();
            if n < 2 {
                continue;
            }
            for i in 0..n {
                let Some(&idx_a) = face.vertices.get(i) else { continue };
                let Some(&idx_b) = face.vertices.get((i + 1) % n) else { continue };
                let (Some(&va), Some(&vb)) = (
                    mesh.vertices.get(idx_a as usize),
                    mesh.vertices.get(idx_b as usize),
                ) else {
                    continue;
                };
                let a = transform.apply(va);
                let b = transform.apply(vb);
                self.push_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
            }
        }
    }

    fn collect_hatch(
        &mut self,
        hatch: &Hatch,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) =
            self.resolve_props(&hatch.common, parent_layer, parent_color);
        let basis = safe_arbitrary_axis(hatch.normal);
        let elev = hatch.elevation;

        let mut remaining = self.hatch_work_remaining;
        for path in &hatch.paths {
            self.cancellation.checkpoint();
            let Some(after_path) = remaining.checked_sub(1) else {
                self.hatch_work_remaining = 0;
                self.unsupported_entity_count = self.unsupported_entity_count.saturating_add(1);
                return;
            };
            remaining = after_path;
            for edge in &path.edges {
                self.cancellation.checkpoint();
                let cost = match edge {
                    BoundaryEdge::Line(_) => 2,
                    BoundaryEdge::CircularArc(_) | BoundaryEdge::EllipticArc(_) => 97,
                    BoundaryEdge::Spline(edge) => edge.control_points.len().saturating_add(24_000),
                    BoundaryEdge::Polyline(edge) => edge.vertices.len().saturating_mul(33).max(1),
                };
                let Some(after_edge) = remaining.checked_sub(cost) else {
                    self.hatch_work_remaining = 0;
                    self.unsupported_entity_count = self.unsupported_entity_count.saturating_add(1);
                    return;
                };
                remaining = after_edge;
            }
        }
        self.hatch_work_remaining = remaining;
        let mut incomplete = false;
        let mut loop_polygons: Vec<Vec<[f64; 2]>> = Vec::new();
        let needs_pattern = !hatch.is_solid && !hatch.pattern.lines.is_empty();
        for path in &hatch.paths {
            if self.at_budget() {
                incomplete = true;
                break;
            }
            let pts = boundary_path_points(path, basis, elev, transform);
            for pair in pts.windows(2) {
                self.push_segment(pair[0], pair[1], dark, light, layer_idx);
            }
            if pts.len() >= 3 {
                self.push_segment(*pts.last().unwrap(), pts[0], dark, light, layer_idx);
                if hatch.is_solid {
                    let fill_cost = pts.len().saturating_pow(3);
                    if pts.len() <= MAX_SOLID_EARCLIP_VERTS && fill_cost <= self.hatch_work_remaining {
                        self.hatch_work_remaining -= fill_cost;
                        let tris = ear_clip_polygon(&pts);
                        for tri in tris.chunks_exact(3) {
                            if self.at_budget() { incomplete = true; break; }
                            self.push_triangle(tri[0], tri[1], tri[2], dark, light, layer_idx);
                        }
                    } else {
                        incomplete = true;
                    }
                }
                if needs_pattern {
                    loop_polygons.push(pts);
                }
            }
        }

        if needs_pattern && !loop_polygons.is_empty() {
            incomplete |= !self.emit_hatch_pattern_lines(hatch, &loop_polygons, dark, light, layer_idx);
        }
        if incomplete {
            self.unsupported_entity_count = self.unsupported_entity_count.saturating_add(1);
        }
    }

    fn emit_hatch_pattern_lines(
        &mut self,
        hatch: &Hatch,
        polygons: &[Vec<[f64; 2]>],
        dark: u32,
        light: u32,
        layer_idx: u16,
    ) -> bool {
        let mut min_x = f64::INFINITY;
        let mut min_y = f64::INFINITY;
        let mut max_x = f64::NEG_INFINITY;
        let mut max_y = f64::NEG_INFINITY;
        for poly in polygons {
            for p in poly {
                min_x = min_x.min(p[0]);
                min_y = min_y.min(p[1]);
                max_x = max_x.max(p[0]);
                max_y = max_y.max(p[1]);
            }
        }
        if !min_x.is_finite() || !max_x.is_finite() {
            return false;
        }
        let diag = (max_x - min_x).hypot(max_y - min_y);
        if diag <= 1e-9 {
            return false;
        }

        let points = polygons.iter().map(Vec::len).sum::<usize>();
        // Charge the edge walk and the bounded intersection sort for each pattern line.
        let row_cost = points.saturating_mul(points.ilog2() as usize + 2);
        let mut complete = true;
        for pat_line in &hatch.pattern.lines {
            self.cancellation.checkpoint();
            if self.hatch_work_remaining == 0 { return false; }
            self.hatch_work_remaining -= 1;
            if !pat_line.angle.is_finite() {
                complete = false;
                continue;
            }
            let dir = [pat_line.angle.cos(), pat_line.angle.sin()];
            let normal = [-dir[1], dir[0]];
            let step = (pat_line.offset.x * normal[0] + pat_line.offset.y * normal[1]).abs();
            if !step.is_finite() || step <= diag * 1e-4 || step <= 1e-6 {
                complete = false;
                continue;
            }
            let max_lines = 160usize;
            let count_estimate = (diag / step).ceil() as usize;
            if count_estimate > max_lines {
                complete = false;
                continue;
            }
            let p_min = min_x * normal[0] + min_y * normal[1];
            let p_max = max_x * normal[0] + max_y * normal[1];
            let proj_vals = [
                min_x * normal[0] + min_y * normal[1],
                max_x * normal[0] + min_y * normal[1],
                min_x * normal[0] + max_y * normal[1],
                max_x * normal[0] + max_y * normal[1],
            ];
            let low = proj_vals.iter().copied().fold(p_min, f64::min);
            let high = proj_vals.iter().copied().fold(p_max, f64::max);
            let origin_proj =
                pat_line.base_point.x * normal[0] + pat_line.base_point.y * normal[1];
            let start_k = ((low - origin_proj) / step).floor() as i64;
            let end_k = ((high - origin_proj) / step).ceil() as i64;

            let rows = end_k.saturating_sub(start_k).saturating_add(1);
            if !origin_proj.is_finite() || !(1..=162).contains(&rows) {
                complete = false;
                continue;
            }
            let work = row_cost.saturating_mul(rows as usize);
            if self.at_budget() { return false; }
            if work > self.hatch_work_remaining {
                complete = false;
                continue;
            }
            self.hatch_work_remaining -= work;
            for k in start_k..=end_k {
                self.cancellation.checkpoint();
                let d = origin_proj + (k as f64) * step;
                let mut ts: Vec<f64> = Vec::new();
                for poly in polygons {
                    for i in 0..poly.len() {
                        let a = poly[i];
                        let b = poly[(i + 1) % poly.len()];
                        let da = a[0] * normal[0] + a[1] * normal[1] - d;
                        let db = b[0] * normal[0] + b[1] * normal[1] - d;
                        if (da <= 0.0 && db > 0.0) || (db <= 0.0 && da > 0.0) {
                            let frac = da / (da - db);
                            let ix = a[0] + (b[0] - a[0]) * frac;
                            let iy = a[1] + (b[1] - a[1]) * frac;
                            ts.push(ix * dir[0] + iy * dir[1]);
                        }
                    }
                }
                ts.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
                for pair in ts.chunks_exact(2) {
                    if self.at_budget() { return false; }
                    let p0 = [normal[0] * d + dir[0] * pair[0], normal[1] * d + dir[1] * pair[0]];
                    let p1 = [normal[0] * d + dir[0] * pair[1], normal[1] * d + dir[1] * pair[1]];
                    self.push_segment(p0, p1, dark, light, layer_idx);
                }
            }
        }
        complete
    }

    fn collect_proxy_graphics(
        &mut self,
        common: &EntityCommon,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let Some(proxy) = common.proxy_graphics() else {
            return;
        };
        let (layer_idx, dark, light) = self.resolve_props(common, parent_layer, parent_color);
        for rec in &proxy.records {
            match rec {
                ProxyGraphicRecord::UnicodeText(ut) => {
                    let pos = transform.apply(ut.position);
                    let rot_vec = transform.apply(ut.position + ut.direction) - pos;
                    self.push_text(
                        [pos.x, pos.y],
                        ut.height,
                        rot_vec.y.atan2(rot_vec.x),
                        ut.width_factor,
                        &ut.text,
                        dark,
                        light,
                        layer_idx,
                        0,
                        0,
                    );
                }
                ProxyGraphicRecord::Unknown { record_type, data } => {
                    if *record_type == 6 || *record_type == 7 || *record_type == 32 {
                        let pts = decode_proxy_polyline(data);
                        for pair in pts.windows(2) {
                            let a = transform.apply(pair[0]);
                            let b = transform.apply(pair[1]);
                            self.push_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
                        }
                        if *record_type == 7 && pts.len() >= 3 {
                            let a = transform.apply(*pts.last().unwrap());
                            let b = transform.apply(pts[0]);
                            self.push_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
                        }
                    }
                }
                ProxyGraphicRecord::FillOff => {}
            }
        }
    }
}

fn decode_proxy_polyline(data: &[u8]) -> Vec<Vector3> {
    if data.len() < 4 {
        return Vec::new();
    }
    let count = u32::from_le_bytes([data[0], data[1], data[2], data[3]]) as usize;
    let max_count = ((data.len() - 4) / 24).min(4096);
    let actual = count.min(max_count);
    let mut pts = Vec::with_capacity(actual);
    for i in 0..actual {
        let off = 4 + i * 24;
        if let (Some(x), Some(y), Some(z)) = (
            read_f64_le(data, off),
            read_f64_le(data, off + 8),
            read_f64_le(data, off + 16),
        ) {
            pts.push(Vector3::new(x, y, z));
        }
    }
    pts
}

fn read_f64_le(data: &[u8], offset: usize) -> Option<f64> {
    let bytes: [u8; 8] = data.get(offset..offset + 8)?.try_into().ok()?;
    Some(f64::from_le_bytes(bytes))
}

pub fn tessellate_document(doc: &CadDocument, cancellation: &SkCadCancellation) -> TessellatedDocument {
    cancellation.checkpoint();
    let mut strings = StringPool::new();
    let mut layers = LayerCatalog::from_document(doc, &mut strings);

    let mut layout_defs: Vec<(i16, bool, String, String)> = Vec::new();
    let mut seen_blocks: HashSet<String> = HashSet::new();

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
    let mut tris_out = Vec::new();
    let mut texts_out = Vec::new();
    let mut unsupported_entity_count = 0u32;

    let mut hatch_work_remaining = MAX_HATCH_WORK_PER_DOCUMENT;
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
            cancellation,
            &mut layers,
            &mut strings,
            rem_lines,
            rem_tris,
            rem_texts,
            hatch_work_remaining,
        );
        let block_entities: Vec<&EntityType> = doc.entities_in_block(&block_name).collect();
        let fallback_entities: Vec<&EntityType> = if block_entities.is_empty() && is_model {
            doc.entities().collect()
        } else {
            block_entities
        };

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
                        viewports.push(vp);
                    }
                    continue;
                }
            }
            collector.collect_entity(entity, &Transform::identity(), "", Color::ByBlock, 0);
        }

        if !is_model && !viewports.is_empty() {
            let model_entities: Vec<&EntityType> = doc.model_space_entities().collect();
            for vp in viewports {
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
                collector.clip_rect = Some([
                    vp.center.x - vp.width * 0.5,
                    vp.center.y - vp.height * 0.5,
                    vp.center.x + vp.width * 0.5,
                    vp.center.y + vp.height * 0.5,
                ]);
                collector.frozen_layers.clear();
                for frozen_handle in &vp.frozen_layers {
                    if let Some(&idx) = collector.layers.handle_to_index.get(frozen_handle) {
                        collector.frozen_layers.insert(idx);
                    }
                }
                for entity in &model_entities {
                    collector.collect_entity(entity, &tf, "", Color::ByBlock, 0);
                }
                collector.clip_rect = None;
                collector.frozen_layers.clear();
            }
        }

        hatch_work_remaining = collector.hatch_work_remaining;
        unsupported_entity_count =
            unsupported_entity_count.saturating_add(collector.unsupported_entity_count);

        if collector.segments.is_empty()
            && collector.triangles.is_empty()
            && collector.texts.is_empty()
            && !is_model
        {
            continue;
        }

        let (Ok(c_off), Ok(l_off), Ok(t_off), Ok(tx_off)) = (
            u32::try_from(chunks_out.len()),
            u32::try_from(lines_out.len()),
            u32::try_from(tris_out.len()),
            u32::try_from(texts_out.len()),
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
            &mut strings,
            c_off,
            l_off,
            t_off,
            tx_off,
        );
        layouts_out.push(built.slice);
        chunks_out.extend(built.chunks);
        lines_out.extend(built.lines);
        tris_out.extend(built.triangles);
        texts_out.extend(built.texts);
    }

    let missing_xref_count = doc
        .block_records
        .iter()
        .filter(|b| {
            (b.flags.is_xref || b.flags.is_xref_overlay || !b.xref_path.is_empty())
                && b.entity_handles.is_empty()
        })
        .count() as u32;

    TessellatedDocument {
        string_table: strings.bytes,
        layers: layers.entries,
        layouts: layouts_out,
        chunks: chunks_out,
        lines: lines_out,
        triangles: tris_out,
        texts: texts_out,
        missing_xref_count,
        unsupported_entity_count,
        insunits: doc.header.insertion_units,
    }
}

struct BuiltLayout {
    slice: SkCadLayoutSlice,
    chunks: Vec<SkCadTileChunk>,
    lines: Vec<SkCadLineInstance>,
    triangles: Vec<SkCadTriangleVertex>,
    texts: Vec<SkCadTextEntry>,
}

#[allow(clippy::too_many_arguments)]
fn finalize_layout(
    name: &str,
    is_model_space: bool,
    cancellation: &SkCadCancellation,
    segments: Vec<RawSegment>,
    raw_triangles: Vec<RawTriVertex>,
    raw_texts: Vec<RawText>,
    strings: &mut StringPool,
    chunk_offset: u32,
    line_offset: u32,
    tri_offset: u32,
    text_offset: u32,
) -> BuiltLayout {
    let mut min_x = f64::INFINITY;
    let mut min_y = f64::INFINITY;
    let mut max_x = f64::NEG_INFINITY;
    let mut max_y = f64::NEG_INFINITY;
    let mut sample_xs: Vec<f64> = Vec::new();
    let mut sample_ys: Vec<f64> = Vec::new();
    let total_points = segments.len().saturating_mul(2) + raw_triangles.len() + raw_texts.len();
    let sample_stride = (total_points / 8192).max(1);
    let mut point_idx = 0usize;

    let mut include = |p: [f64; 2]| {
        cancellation.checkpoint();
        if valid_xy(p) {
            min_x = min_x.min(p[0]);
            min_y = min_y.min(p[1]);
            max_x = max_x.max(p[0]);
            max_y = max_y.max(p[1]);
            if point_idx % sample_stride == 0 {
                sample_xs.push(p[0]);
                sample_ys.push(p[1]);
            }
            point_idx = point_idx.saturating_add(1);
        }
    };
    for s in &segments {
        include(s.p0);
        include(s.p1);
    }
    for v in &raw_triangles {
        include(v.p);
    }
    for t in &raw_texts {
        include(t.pos);
    }

    if !min_x.is_finite() || !min_y.is_finite() || !max_x.is_finite() || !max_y.is_finite() {
        min_x = -50.0;
        min_y = -50.0;
        max_x = 50.0;
        max_y = 50.0;
    }

    let (origin_x, origin_y) = if !sample_xs.is_empty() && !sample_ys.is_empty() {
        let mx = sample_xs.len() / 2;
        let my = sample_ys.len() / 2;
        let (_, med_x, _) = sample_xs.select_nth_unstable_by(mx, |a, b| a.total_cmp(b));
        let (_, med_y, _) = sample_ys.select_nth_unstable_by(my, |a, b| a.total_cmp(b));
        (*med_x, *med_y)
    } else {
        ((min_x + max_x) * 0.5, (min_y + max_y) * 0.5)
    };
    let local_min_x = (min_x - origin_x) as f32;
    let local_min_y = (min_y - origin_y) as f32;
    let local_max_x = (max_x - origin_x) as f32;
    let local_max_y = (max_y - origin_y) as f32;
    let span = ((max_x - min_x).hypot(max_y - min_y)).max(1.0) as f32;

    let mut grid_lines: Vec<Vec<SkCadLineInstance>> =
        vec![Vec::new(); SPATIAL_GRID_DIM * SPATIAL_GRID_DIM];
    let mut grid_tris: Vec<Vec<SkCadTriangleVertex>> =
        vec![Vec::new(); SPATIAL_GRID_DIM * SPATIAL_GRID_DIM];

    let width = (max_x - min_x).max(1e-6);
    let height = (max_y - min_y).max(1e-6);

    for seg in segments {
        cancellation.checkpoint();
        let p0x = (seg.p0[0] - origin_x) as f32;
        let p0y = (seg.p0[1] - origin_y) as f32;
        let p1x = (seg.p1[0] - origin_x) as f32;
        let p1y = (seg.p1[1] - origin_y) as f32;
        let len = (p1x - p0x).hypot(p1y - p0y);
        let mid_x = (seg.p0[0] + seg.p1[0]) * 0.5;
        let mid_y = (seg.p0[1] + seg.p1[1]) * 0.5;
        let cell = grid_cell(mid_x, mid_y, min_x, min_y, width, height);
        grid_lines[cell].push(SkCadLineInstance {
            p0x,
            p0y,
            p1x,
            p1y,
            color_dark_rgba: seg.color_dark,
            color_light_rgba: seg.color_light,
            length_world: len,
            layer_index: seg.layer_index,
            flags: seg.flags,
        });
    }

    for tri in raw_triangles.chunks_exact(3) {
        cancellation.checkpoint();
        let cx = (tri[0].p[0] + tri[1].p[0] + tri[2].p[0]) / 3.0;
        let cy = (tri[0].p[1] + tri[1].p[1] + tri[2].p[1]) / 3.0;
        let cell = grid_cell(cx, cy, min_x, min_y, width, height);
        for v in tri {
            grid_tris[cell].push(SkCadTriangleVertex {
                x: (v.p[0] - origin_x) as f32,
                y: (v.p[1] - origin_y) as f32,
                color_dark_rgba: v.color_dark,
                color_light_rgba: v.color_light,
                layer_index: v.layer_index,
                flags: 0,
            });
        }
    }

    let mut chunks = Vec::new();
    let mut lines = Vec::new();
    let mut triangles = Vec::new();

    for cell in 0..(SPATIAL_GRID_DIM * SPATIAL_GRID_DIM) {
        cancellation.checkpoint();
        let mut cell_lines = std::mem::take(&mut grid_lines[cell]);
        let cell_tris = std::mem::take(&mut grid_tris[cell]);
        if cell_lines.is_empty() && cell_tris.is_empty() {
            continue;
        }
        cell_lines.sort_by(|a, b| {
            b.length_world
                .partial_cmp(&a.length_world)
                .unwrap_or(std::cmp::Ordering::Equal)
        });

        let mut c_min_x = f32::INFINITY;
        let mut c_min_y = f32::INFINITY;
        let mut c_max_x = f32::NEG_INFINITY;
        let mut c_max_y = f32::NEG_INFINITY;

        for l in &cell_lines {
            c_min_x = c_min_x.min(l.p0x).min(l.p1x);
            c_min_y = c_min_y.min(l.p0y).min(l.p1y);
            c_max_x = c_max_x.max(l.p0x).max(l.p1x);
            c_max_y = c_max_y.max(l.p0y).max(l.p1y);
        }
        for v in &cell_tris {
            c_min_x = c_min_x.min(v.x);
            c_min_y = c_min_y.min(v.y);
            c_max_x = c_max_x.max(v.x);
            c_max_y = c_max_y.max(v.y);
        }

        let lod0 = cell_lines.len() as u32;
        let lod1_threshold = span * 0.0008;
        let lod2_threshold = span * 0.003;
        let lod1 = cell_lines
            .iter()
            .take_while(|l| l.length_world >= lod1_threshold)
            .count()
            .max(((cell_lines.len() as f32) * 0.35).ceil() as usize)
            .min(cell_lines.len()) as u32;
        let lod2 = cell_lines
            .iter()
            .take_while(|l| l.length_world >= lod2_threshold)
            .count()
            .max(((cell_lines.len() as f32) * 0.12).ceil() as usize)
            .min(cell_lines.len()) as u32;

        let local_line_off = lines.len() as u32;
        let local_tri_off = triangles.len() as u32;
        let tri_count = cell_tris.len() as u32;
        lines.extend(cell_lines);
        triangles.extend(cell_tris);

        chunks.push(SkCadTileChunk {
            min_x: c_min_x,
            min_y: c_min_y,
            max_x: c_max_x,
            max_y: c_max_y,
            line_offset: local_line_off,
            line_count_lod0: lod0,
            line_count_lod1: lod1,
            line_count_lod2: lod2,
            tri_offset: local_tri_off,
            tri_count,
        });
    }

    let mut texts = Vec::with_capacity(raw_texts.len());
    for t in raw_texts {
        cancellation.checkpoint();
        let (off, len) = strings.intern(&t.text);
        texts.push(SkCadTextEntry {
            pos_x: (t.pos[0] - origin_x) as f32,
            pos_y: (t.pos[1] - origin_y) as f32,
            height: t.height,
            rotation_rad: t.rotation_rad,
            width_factor: t.width_factor,
            text_utf8_offset: off,
            text_utf8_len: len,
            color_dark_rgba: t.color_dark,
            color_light_rgba: t.color_light,
            layer_index: t.layer_index,
            h_align: t.h_align,
            v_align: t.v_align,
        });
    }

    let (name_off, name_len) = strings.intern(name);
    let slice = SkCadLayoutSlice {
        origin_x,
        origin_y,
        min_x: local_min_x,
        min_y: local_min_y,
        max_x: local_max_x,
        max_y: local_max_y,
        name_utf8_offset: name_off,
        name_utf8_len: name_len,
        chunk_offset,
        chunk_count: chunks.len() as u32,
        line_offset,
        line_count: lines.len() as u32,
        tri_offset,
        tri_count: triangles.len() as u32,
        text_offset,
        text_count: texts.len() as u32,
        is_model_space: u8::from(is_model_space),
        pad: [0; 7],
    };

    BuiltLayout {
        slice,
        chunks,
        lines,
        triangles,
        texts,
    }
}

fn grid_cell(x: f64, y: f64, min_x: f64, min_y: f64, width: f64, height: f64) -> usize {
    let nx = ((x - min_x) / width).clamp(0.0, 0.999999);
    let ny = ((y - min_y) / height).clamp(0.0, 0.999999);
    let gx = (nx * SPATIAL_GRID_DIM as f64) as usize;
    let gy = (ny * SPATIAL_GRID_DIM as f64) as usize;
    gy.min(SPATIAL_GRID_DIM - 1) * SPATIAL_GRID_DIM + gx.min(SPATIAL_GRID_DIM - 1)
}

fn valid_xy(p: [f64; 2]) -> bool {
    p[0].is_finite() && p[1].is_finite() && p[0].abs() < 1e15 && p[1].abs() < 1e15
}

fn safe_arbitrary_axis(normal: Vector3) -> Matrix3 {
    if normal.x.is_finite()
        && normal.y.is_finite()
        && normal.z.is_finite()
        && normal.length_squared() > 1e-12
    {
        Matrix3::arbitrary_axis(normal)
    } else {
        Matrix3::arbitrary_axis(Vector3::UNIT_Z)
    }
}

fn adaptive_arc_steps(radius: f64, sweep_rad: f64) -> usize {
    let frac = (sweep_rad.abs() / TAU).clamp(0.05, 1.0);
    let base = if radius > 100.0 { 64.0 } else { 40.0 };
    ((base * frac).ceil() as usize).clamp(8, 96)
}

fn effective_child_layer(common: &EntityCommon, parent_layer: &str) -> String {
    if common.layer.is_empty() || common.layer == "0" {
        if parent_layer.is_empty() {
            "0".to_string()
        } else {
            parent_layer.to_string()
        }
    } else {
        common.layer.clone()
    }
}

fn effective_child_color(common: &EntityCommon, parent_color: Color) -> Color {
    if common.color == Color::ByBlock {
        parent_color
    } else {
        common.color
    }
}

fn clip_segment(p0: [f64; 2], p1: [f64; 2], rect: [f64; 4]) -> Option<([f64; 2], [f64; 2])> {
    let dx = p1[0] - p0[0];
    let dy = p1[1] - p0[1];
    let mut t0 = 0.0f64;
    let mut t1 = 1.0f64;
    let checks = [
        (-dx, p0[0] - rect[0]),
        (dx, rect[2] - p0[0]),
        (-dy, p0[1] - rect[1]),
        (dy, rect[3] - p0[1]),
    ];
    for (p, q) in checks {
        if p.abs() < 1e-12 {
            if q < 0.0 {
                return None;
            }
        } else {
            let r = q / p;
            if p < 0.0 {
                if r > t1 {
                    return None;
                }
                if r > t0 {
                    t0 = r;
                }
            } else {
                if r < t0 {
                    return None;
                }
                if r < t1 {
                    t1 = r;
                }
            }
        }
    }
    Some((
        [p0[0] + t0 * dx, p0[1] + t0 * dy],
        [p0[0] + t1 * dx, p0[1] + t1 * dy],
    ))
}

fn evaluate_bspline(
    degree: usize,
    control_points: &[Vector3],
    knots: &[f64],
    weights: &[f64],
    closed: bool,
) -> Vec<Vector3> {
    if control_points.len() < 2 {
        return control_points.to_vec();
    }
    let reduced_ctrl: Vec<Vector3>;
    let ctrl: &[Vector3] = if control_points.len() > 4096 {
        let step = (control_points.len() / 4096).max(1);
        reduced_ctrl = control_points
            .iter()
            .step_by(step)
            .copied()
            .take(4096)
            .collect();
        &reduced_ctrl
    } else {
        control_points
    };
    let n = ctrl.len();
    if n < 2 {
        return ctrl.to_vec();
    }
    let p = degree.clamp(1, 11).min(n - 1);
    let clamped_knots: Vec<f64> = if ctrl.len() == control_points.len()
        && knots.len() == n + p + 1
        && knots.iter().all(|k| k.is_finite())
        && knots.windows(2).all(|w| w[1] >= w[0])
    {
        knots.to_vec()
    } else {
        let mut k = Vec::with_capacity(n + p + 1);
        for i in 0..=n + p {
            if i <= p {
                k.push(0.0);
            } else if i >= n {
                k.push((n - p) as f64);
            } else {
                k.push((i - p) as f64);
            }
        }
        k
    };
    let u_min = clamped_knots[p];
    let u_max = clamped_knots[n];
    let span_u = u_max - u_min;
    if !span_u.is_finite() || span_u.abs() < 1e-12 {
        return ctrl.to_vec();
    }
    let samples = (n * 8).clamp(24, 160);
    let has_weights = ctrl.len() == control_points.len()
        && weights.len() == n
        && weights.iter().all(|w| w.is_finite() && *w > 1e-9);
    let mut out = Vec::with_capacity(samples + 1);
    for step in 0..=samples {
        let mut u = u_min + span_u * (step as f64 / samples as f64);
        if step == samples {
            u = u_max - 1e-12;
        }
        let span = find_knot_span(n - 1, p, u, &clamped_knots);
        let mut d = vec![Vector3::ZERO; p + 1];
        let mut w = vec![1.0f64; p + 1];
        for j in 0..=p {
            let idx = (span + j - p).min(n - 1);
            let wt = if has_weights { weights[idx] } else { 1.0 };
            d[j] = ctrl[idx] * wt;
            w[j] = wt;
        }
        for r in 1..=p {
            for j in (r..=p).rev() {
                let left = clamped_knots[span + j - p];
                let right = clamped_knots[span + 1 + j - r];
                let denom = right - left;
                let alpha = if denom.abs() > 1e-12 {
                    (u - left) / denom
                } else {
                    0.0
                };
                d[j] = d[j - 1] * (1.0 - alpha) + d[j] * alpha;
                w[j] = w[j - 1] * (1.0 - alpha) + w[j] * alpha;
            }
        }
        let pt = if w[p].abs() > 1e-12 {
            d[p] * (1.0 / w[p])
        } else {
            d[p]
        };
        out.push(pt);
    }
    if closed && out.len() > 2 && out.first() != out.last() {
        out.push(out[0]);
    }
    out
}

fn find_knot_span(n_last: usize, p: usize, u: f64, knots: &[f64]) -> usize {
    if u >= knots[n_last + 1] {
        return n_last;
    }
    if u <= knots[p] {
        return p;
    }
    let mut low = p;
    let mut high = n_last + 1;
    let mut mid = (low + high) / 2;
    while u < knots[mid] || u >= knots[mid + 1] {
        if u < knots[mid] {
            high = mid;
        } else {
            low = mid;
        }
        mid = (low + high) / 2;
        if low + 1 >= high {
            break;
        }
    }
    mid
}

fn boundary_path_points(
    path: &BoundaryPath,
    basis: Matrix3,
    elev: f64,
    transform: &Transform,
) -> Vec<[f64; 2]> {
    let mut pts: Vec<[f64; 2]> = Vec::new();
    let to_xy = |v: Vector2| -> [f64; 2] {
        let p = transform.apply(basis * Vector3::new(v.x, v.y, elev));
        [p.x, p.y]
    };
    for edge in &path.edges {
        match edge {
            BoundaryEdge::Line(e) => {
                pts.push(to_xy(e.start));
                pts.push(to_xy(e.end));
            }
            BoundaryEdge::CircularArc(e) => {
                let sweep = if e.counter_clockwise {
                    let s = (e.end_angle - e.start_angle).rem_euclid(TAU);
                    if s < 1e-9 { TAU } else { s }
                } else {
                    let s = (e.start_angle - e.end_angle).rem_euclid(TAU);
                    -(if s < 1e-9 { TAU } else { s })
                };
                let steps = adaptive_arc_steps(e.radius.abs(), sweep);
                for i in 0..=steps {
                    let a = e.start_angle + sweep * (i as f64 / steps as f64);
                    pts.push(to_xy(Vector2::new(
                        e.center.x + e.radius * a.cos(),
                        e.center.y + e.radius * a.sin(),
                    )));
                }
            }
            BoundaryEdge::EllipticArc(e) => {
                let maj = e.major_axis_endpoint.length().max(1e-6);
                let min_dir =
                    Vector2::new(-e.major_axis_endpoint.y / maj, e.major_axis_endpoint.x / maj);
                let min_ax = min_dir * (maj * e.minor_axis_ratio);
                let sweep = if e.counter_clockwise {
                    let s = (e.end_angle - e.start_angle).rem_euclid(TAU);
                    if s < 1e-9 { TAU } else { s }
                } else {
                    let s = (e.start_angle - e.end_angle).rem_euclid(TAU);
                    -(if s < 1e-9 { TAU } else { s })
                };
                let steps = adaptive_arc_steps(maj, sweep);
                for i in 0..=steps {
                    let a = e.start_angle + sweep * (i as f64 / steps as f64);
                    let v = e.center + e.major_axis_endpoint * a.cos() + min_ax * a.sin();
                    pts.push(to_xy(v));
                }
            }
            BoundaryEdge::Spline(e) => {
                let ctrl: Vec<Vector3> = e
                    .control_points
                    .iter()
                    .map(|p| Vector3::new(p.x, p.y, elev))
                    .collect();
                let weights: Vec<f64> = if e.rational {
                    e.control_points.iter().map(|p| p.z).collect()
                } else {
                    Vec::new()
                };
                let spline_pts = evaluate_bspline(
                    e.degree.max(1) as usize,
                    &ctrl,
                    &e.knots,
                    &weights,
                    e.periodic,
                );
                for p in spline_pts {
                    let wp = transform.apply(basis * p);
                    pts.push([wp.x, wp.y]);
                }
            }
            BoundaryEdge::Polyline(e) => {
                let n = e.vertices.len();
                let count = if e.is_closed { n } else { n.saturating_sub(1) };
                for i in 0..count {
                    let a = e.vertices[i];
                    let b = e.vertices[(i + 1) % n];
                    if a.z.abs() < 1e-8 {
                        pts.push(to_xy(Vector2::new(a.x, a.y)));
                        pts.push(to_xy(Vector2::new(b.x, b.y)));
                    } else {
                        let bulge_pts = sample_bulge_segment(a.x, a.y, b.x, b.y, a.z);
                        for bp in bulge_pts {
                            pts.push(to_xy(bp));
                        }
                    }
                }
            }
        }
    }
    pts.dedup_by(|a, b| (a[0] - b[0]).abs() < 1e-7 && (a[1] - b[1]).abs() < 1e-7);
    if pts.len() > 2
        && (pts[0][0] - pts.last().unwrap()[0]).abs() < 1e-7
        && (pts[0][1] - pts.last().unwrap()[1]).abs() < 1e-7
    {
        pts.pop();
    }
    pts
}

fn sample_bulge_segment(x1: f64, y1: f64, x2: f64, y2: f64, bulge: f64) -> Vec<Vector2> {
    let dx = x2 - x1;
    let dy = y2 - y1;
    let d = dx.hypot(dy);
    if d < 1e-10 {
        return vec![Vector2::new(x1, y1)];
    }
    let b_sq = bulge * bulge;
    let radius = (d * (1.0 + b_sq) / (4.0 * bulge.abs())).abs();
    let perp = d * (1.0 - b_sq) / (4.0 * bulge);
    let cx = (x1 + x2) * 0.5 + (-dy / d) * perp;
    let cy = (y1 + y2) * 0.5 + (dx / d) * perp;
    let a1 = (y1 - cy).atan2(x1 - cx);
    let sweep = 4.0 * bulge.atan();
    let steps = adaptive_arc_steps(radius, sweep).clamp(4, 32);
    (0..=steps)
        .map(|i| {
            let a = a1 + sweep * (i as f64 / steps as f64);
            Vector2::new(cx + radius * a.cos(), cy + radius * a.sin())
        })
        .collect()
}

fn ear_clip_polygon(pts: &[[f64; 2]]) -> Vec<[f64; 2]> {
    if pts.len() < 3 {
        return Vec::new();
    }
    let area: f64 = (0..pts.len())
        .map(|i| {
            let j = (i + 1) % pts.len();
            pts[i][0] * pts[j][1] - pts[j][0] * pts[i][1]
        })
        .sum();
    if area.abs() < 1e-12 {
        return Vec::new();
    }
    let mut idx: Vec<usize> = if area > 0.0 {
        (0..pts.len()).collect()
    } else {
        (0..pts.len()).rev().collect()
    };
    let mut tris = Vec::with_capacity((pts.len() - 2) * 3);
    let mut guard = pts.len() * pts.len();
    let mut i = 0usize;
    while idx.len() > 2 && guard > 0 {
        guard -= 1;
        let len = idx.len();
        let a = idx[(i + len - 1) % len];
        let b = idx[i % len];
        let c = idx[(i + 1) % len];
        let pa = pts[a];
        let pb = pts[b];
        let pc = pts[c];
        let cross = (pb[0] - pa[0]) * (pc[1] - pa[1]) - (pb[1] - pa[1]) * (pc[0] - pa[0]);
        if cross > 1e-12
            && !idx
                .iter()
                .any(|&v| v != a && v != b && v != c && point_in_tri(pts[v], pa, pb, pc))
        {
            tris.push(pa);
            tris.push(pb);
            tris.push(pc);
            idx.remove(i % len);
            if i >= idx.len() {
                i = 0;
            }
        } else {
            i = (i + 1) % len;
        }
    }
    tris
}

fn point_in_tri(p: [f64; 2], a: [f64; 2], b: [f64; 2], c: [f64; 2]) -> bool {
    let cross = |o: [f64; 2], u: [f64; 2], v: [f64; 2]| {
        (u[0] - o[0]) * (v[1] - o[1]) - (u[1] - o[1]) * (v[0] - o[0])
    };
    cross(a, b, p) >= 0.0 && cross(b, c, p) >= 0.0 && cross(c, a, p) >= 0.0
}

fn resolve_linetype_pattern(entity_linetype: &str, layer_linetype: &str) -> u16 {
    let trimmed = entity_linetype.trim();
    let effective = if trimmed.is_empty()
        || trimmed.eq_ignore_ascii_case("BYLAYER")
        || trimmed.eq_ignore_ascii_case("BYBLOCK")
    {
        layer_linetype.trim()
    } else {
        trimmed
    };
    if effective.is_empty()
        || effective.eq_ignore_ascii_case("CONTINUOUS")
        || effective.eq_ignore_ascii_case("BYLAYER")
        || effective.eq_ignore_ascii_case("BYBLOCK")
    {
        return 0;
    }
    let upper = effective.to_uppercase();
    if upper.contains("DASHDOT")
        || upper.contains("PHANTOM")
        || upper.contains("ACAD_ISO04")
        || upper.contains("ACAD_ISO05")
        || effective.contains("点划")
    {
        3
    } else if upper.contains("CENTER")
        || upper.contains("AXIS")
        || effective.contains("中心")
        || effective.contains("轴")
    {
        2
    } else if upper.contains("DOT") || upper.contains("ACAD_ISO07") || effective.contains("点线") {
        4
    } else if upper.contains("HIDDEN")
        || upper.contains("ACAD_ISO02")
        || effective.contains("虚线")
    {
        5
    } else if upper.contains("DASH") || upper.contains("ACAD_ISO") {
        1
    } else {
        0
    }
}

fn resolve_lineweight_code(entity_lw: LineWeight, layer_lw: LineWeight) -> u16 {
    let effective = match entity_lw {
        LineWeight::ByLayer | LineWeight::ByBlock => layer_lw,
        other => other,
    };
    match effective {
        LineWeight::Value(v) if v > 0 => ((v as f64 / 5.0).round() as u16).clamp(1, 45),
        _ => 0,
    }
}

fn wrap_cleaned_text(text: &str, max_chars: usize) -> String {
    let mut wrapped_lines = Vec::new();
    for raw_line in text.split('\n') {
        if raw_line.chars().count() <= max_chars {
            wrapped_lines.push(raw_line.to_string());
            continue;
        }
        let mut current = String::new();
        let mut col = 0usize;
        for ch in raw_line.chars() {
            let weight = if ch.is_ascii() { 1 } else { 2 };
            if col + weight > max_chars && !current.is_empty() {
                wrapped_lines.push(std::mem::take(&mut current));
                col = 0;
            }
            current.push(ch);
            col += weight;
        }
        if !current.is_empty() {
            wrapped_lines.push(current);
        }
    }
    wrapped_lines.join("\n")
}

#[cfg(test)]
mod tests {
    use super::*;
    use acadrust::tables::BlockRecord;

    #[test]
    fn hatch_outline_survives_with_a_warning_when_fill_budget_runs_out() {
        use acadrust::entities::hatch::PolylineEdge;
        let doc = CadDocument::new();
        let mut strings = StringPool::new();
        let mut layers = LayerCatalog::from_document(&doc, &mut strings);
        let mut hatch = Hatch::solid();
        let mut path = BoundaryPath::new();
        path.add_edge(BoundaryEdge::Polyline(PolylineEdge::new(
            vec![
                Vector2::new(0.0, 0.0), Vector2::new(2.0, 0.0),
                Vector2::new(2.0, 2.0), Vector2::new(0.0, 2.0),
            ],
            true,
        )));
        hatch.paths.push(path);
        let cancellation = SkCadCancellation::default();
        let mut collector = LayoutCollector::new_with_budget(&doc, &cancellation, &mut layers, &mut strings, 100, 100, 100, 150);
        collector.collect_hatch(&hatch, &Transform::identity(), "", Color::ByBlock);
        assert!(!collector.segments.is_empty());
        assert!(collector.triangles.is_empty());
        assert_eq!(collector.unsupported_entity_count, 1);
    }

    #[test]
    fn hatch_draws_later_line_families_and_reports_skipped_dense_families() {
        use acadrust::entities::hatch::HatchPatternLine;
        let doc = CadDocument::new();
        let mut strings = StringPool::new();
        let mut layers = LayerCatalog::from_document(&doc, &mut strings);
        let cancellation = SkCadCancellation::default();
        let mut collector = LayoutCollector::new_with_budget(&doc, &cancellation, &mut layers, &mut strings, 100, 100, 100, 10_000);
        let mut hatch = Hatch::solid();
        hatch.is_solid = false;
        for step in [0.00001, 0.01, 1.0] {
            hatch.pattern.add_line(HatchPatternLine {
                angle: 0.0,
                base_point: Vector2::new(0.0, 0.25),
                offset: Vector2::new(0.0, step),
                dash_lengths: Vec::new(),
            });
        }
        let loop_polygon = vec![[0.0, 0.0], [2.0, 0.0], [2.0, 2.0], [0.0, 2.0]];
        assert!(!collector.emit_hatch_pattern_lines(&hatch, &[loop_polygon], 0, 0, 0));
        assert_eq!(collector.segments.len(), 2);
    }

    #[test]
    fn cyclic_and_text_only_inserts_terminate_within_budget() {
        let mut doc = CadDocument::new();
        let mut block_a = BlockRecord::new("BLOCK_A");
        let mut block_b = BlockRecord::new("BLOCK_B");

        let mut ins_b = Insert::new("BLOCK_B", Vector3::ZERO);
        ins_b.row_count = 200;
        ins_b.column_count = 200;
        let h_b = doc.add_entity(EntityType::Insert(ins_b)).unwrap();
        block_a.entity_handles.push(h_b);

        let mut ins_a = Insert::new("BLOCK_A", Vector3::ZERO);
        ins_a.row_count = 200;
        ins_a.column_count = 200;
        let h_a = doc.add_entity(EntityType::Insert(ins_a)).unwrap();
        block_b.entity_handles.push(h_a);

        doc.block_records.add(block_a).unwrap();
        doc.block_records.add(block_b).unwrap();

        let mut root_ins = Insert::new("BLOCK_A", Vector3::ZERO);
        root_ins.row_count = 10;
        root_ins.column_count = 10;
        let _ = doc.add_entity(EntityType::Insert(root_ins)).unwrap();

        let result = tessellate_document(&doc, &SkCadCancellation::default());
        assert!(result.lines.len() <= MAX_TOTAL_LINES);
    }

    #[test]
    fn high_degree_spline_and_extreme_knots_do_not_hang_or_nan() {
        let ctrl: Vec<Vector3> = (0..500)
            .map(|i| Vector3::new(i as f64, (i as f64).sin(), 0.0))
            .collect();
        let mut knots = vec![-1e308; 500];
        knots.extend(vec![1e308; 500]);
        let pts = evaluate_bspline(999, &ctrl, &knots, &[], false);
        assert!(!pts.is_empty());
        assert!(pts.iter().all(|p| p.x.is_finite() && p.y.is_finite()));
    }
}
