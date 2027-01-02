use std::f64::consts::TAU;

use acadrust::entities::{EntityCommon, ProxyGraphicRecord};
use acadrust::types::{Color, Matrix4, Transform, Vector3};

use crate::color_resolve::resolve_color_pair;

const MAX_PROXY_RECORDS: usize = 32_768;
const MAX_PROXY_POINTS: usize = 4_096;
const MAX_PROXY_MESH_CELLS: usize = 4_096;
const MAX_PROXY_TRANSFORM_DEPTH: usize = 8;

pub trait ProxySink {
    fn at_budget(&self) -> bool;
    fn checkpoint(&mut self);
    fn allow_fill(&mut self, _points: &[[f64; 2]]) -> bool { true }
    fn push_proxy_segment(&mut self, p0: [f64; 2], p1: [f64; 2], dark: u32, light: u32, layer_idx: u16);
    fn push_proxy_triangle(
        &mut self,
        a: [f64; 2],
        b: [f64; 2],
        c: [f64; 2],
        dark: u32,
        light: u32,
        layer_idx: u16,
    );
    #[allow(clippy::too_many_arguments)]
    fn push_proxy_text(
        &mut self,
        pos: [f64; 2],
        height: f64,
        rotation_rad: f64,
        width_factor: f64,
        text: &str,
        dark: u32,
        light: u32,
        layer_idx: u16,
    );
}

// The decoder reserves its records vector before examining the first record.
fn valid_proxy_header(data: &[u8]) -> bool {
    let (Some(size), Some(count)) = (read_u32_le(data, 0), read_u32_le(data, 4)) else {
        return false;
    };
    let (size, count) = (size as usize, count as usize);
    (8..=data.len()).contains(&size) && count <= MAX_PROXY_RECORDS && count <= (size - 8) / 8
}

#[allow(clippy::too_many_arguments)]
pub fn emit_proxy_graphics<S: ProxySink>(
    sink: &mut S,
    common: &EntityCommon,
    base_transform: &Transform,
    layer_idx: u16,
    base_dark: u32,
    base_light: u32,
    layer_color: Color,
    parent_color: Color,
    ear_clip: fn(&[[f64; 2]]) -> Vec<[f64; 2]>,
) {
    if !common.graphic_data.as_deref().is_some_and(valid_proxy_header) || sink.at_budget() {
        return;
    }
    let Some(proxy) = common.proxy_graphics() else {
        return;
    };
    let mut active_dark = base_dark;
    let mut active_light = base_light;
    let mut fill_on = false;
    let mut xform_stack: Vec<Option<Transform>> = Vec::new();
    let mut current_tf = base_transform.clone();

    for rec in proxy.records.iter().take(MAX_PROXY_RECORDS) {
        sink.checkpoint();
        if sink.at_budget() {
            break;
        }
        match rec {
            ProxyGraphicRecord::FillOff => {
                fill_on = false;
            }
            ProxyGraphicRecord::UnicodeText(ut) => {
                emit_proxy_text_primitive(
                    sink,
                    &current_tf,
                    ut.position,
                    ut.direction,
                    ut.height,
                    ut.width_factor,
                    &ut.text,
                    active_dark,
                    active_light,
                    layer_idx,
                );
            }
            ProxyGraphicRecord::Unknown { record_type, data } => {
                match *record_type {
                    // 2: Circle defined by 3 points (3 * 24 bytes)
                    2 => {
                        if let Some((center, radius, normal)) = decode_circle_3pt(data) {
                            emit_circle_3d(
                                sink,
                                &current_tf,
                                center,
                                radius,
                                normal,
                                active_dark,
                                active_light,
                                layer_idx,
                            );
                        }
                    }
                    // 3: Circle defined by center(24B) + radius(8B) + normal(24B)
                    3 => {
                        if let Some((center, radius, normal)) = decode_circle_center_radius(data) {
                            emit_circle_3d(
                                sink,
                                &current_tf,
                                center,
                                radius,
                                normal,
                                active_dark,
                                active_light,
                                layer_idx,
                            );
                        }
                    }
                    // 4: CircularArc defined by 3 points (+ optional 4B arc_type)
                    4 => {
                        if let Some((p1, p2, p3, arc_type)) = decode_arc_3pt(data) {
                            emit_arc_3pt(
                                sink,
                                &current_tf,
                                p1,
                                p2,
                                p3,
                                arc_type,
                                active_dark,
                                active_light,
                                layer_idx,
                            );
                        }
                    }
                    // 5: CircularArc defined by center, radius, normal, start_vec, sweep (+ optional arc_type)
                    5 => {
                        if let Some((center, radius, normal, start_vec, sweep, arc_type)) =
                            decode_arc_center(data)
                        {
                            emit_arc_center(
                                sink,
                                &current_tf,
                                center,
                                radius,
                                normal,
                                start_vec,
                                sweep,
                                arc_type,
                                active_dark,
                                active_light,
                                layer_idx,
                            );
                        }
                    }
                    // 6 / 32: Polyline
                    6 | 32 => {
                        let pts = decode_proxy_polyline(data);
                        emit_polyline_3d(sink, &current_tf, &pts, false, active_dark, active_light, layer_idx);
                    }
                    // 7: Polygon (closed outline + optional fill)
                    7 => {
                        let pts = decode_proxy_polyline(data);
                        emit_polyline_3d(sink, &current_tf, &pts, true, active_dark, active_light, layer_idx);
                        if fill_on && pts.len() >= 3 && pts.len() <= 64 {
                            let projected: Vec<[f64; 2]> = pts
                                .iter()
                                .map(|p| {
                                    let w = current_tf.apply(*p);
                                    [w.x, w.y]
                                })
                                .collect();
                            if !sink.allow_fill(&projected) { continue; }
                            for tri in ear_clip(&projected).chunks_exact(3) {
                                if sink.at_budget() {
                                    break;
                                }
                                sink.push_proxy_triangle(
                                    tri[0],
                                    tri[1],
                                    tri[2],
                                    active_dark,
                                    active_light,
                                    layer_idx,
                                );
                            }
                        }
                    }
                    // 8: Mesh (rows, cols, rows*cols*24B)
                    8 => {
                        emit_proxy_mesh(sink, &current_tf, data, active_dark, active_light, layer_idx);
                    }
                    // 9: Shell (vertices + face list)
                    9 => {
                        emit_proxy_shell(sink, &current_tf, data, active_dark, active_light, layer_idx);
                    }
                    // 10: Legacy ANSI/UTF-8 text record
                    10 => {
                        if let Some((pos, dir, height, wf, text)) = decode_legacy_proxy_text(data) {
                            emit_proxy_text_primitive(
                                sink,
                                &current_tf,
                                pos,
                                dir,
                                height,
                                wf,
                                &text,
                                active_dark,
                                active_light,
                                layer_idx,
                            );
                        }
                    }
                    // 12 / 13: XLine / Ray (2 points)
                    12 | 13 => {
                        if let (Some(p0), Some(p1)) = (read_vec3(data, 0), read_vec3(data, 24)) {
                            let a = current_tf.apply(p0);
                            let b = current_tf.apply(p1);
                            sink.push_proxy_segment(
                                [a.x, a.y],
                                [b.x, b.y],
                                active_dark,
                                active_light,
                                layer_idx,
                            );
                        }
                    }
                    // 15: SubEntityTraits Color (ACI index)
                    15 => {
                        if let Some(aci) = read_u32_le(data, 0) {
                            if let Some(c) = aci_to_color(aci) {
                                (active_dark, active_light) =
                                    resolve_color_pair(c, layer_color, parent_color);
                            }
                        }
                    }
                    // 16: SubEntityTraits TrueColor (AcCmEntityColor packed u32)
                    16 => {
                        if let Some(raw_color) = read_u32_le(data, 0) {
                            if let Some(c) = decode_entity_color(raw_color) {
                                (active_dark, active_light) =
                                    resolve_color_pair(c, layer_color, parent_color);
                            }
                        }
                    }
                    // 20: FillOn / FillType
                    20 => {
                        fill_on = match read_u32_le(data, 0) {
                            Some(2) => false,
                            _ => true,
                        };
                    }
                    // 22: PushModelTransform (4x4 matrix, 128 bytes)
                    22 => {
                        if xform_stack.len() < MAX_PROXY_TRANSFORM_DEPTH {
                            if let Some(mat_tf) = decode_proxy_transform(data) {
                                xform_stack.push(Some(current_tf.clone()));
                                current_tf = current_tf.compose(&mat_tf);
                            } else {
                                // Keep push/pop balanced even when a matrix is rejected.
                                xform_stack.push(None);
                            }
                        } else {
                            xform_stack.push(None);
                        }
                    }
                    // 23: PopModelTransform
                    23 => {
                        if let Some(Some(prev)) = xform_stack.pop() {
                            current_tf = prev;
                        }
                    }
                    // 33: PolyPolyline (count of polylines, then each polyline's vertex count + vertices)
                    33 => {
                        emit_poly_polyline(sink, &current_tf, data, active_dark, active_light, layer_idx);
                    }
                    _ => {}
                }
            }
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn emit_proxy_text_primitive<S: ProxySink>(
    sink: &mut S,
    transform: &Transform,
    position: Vector3,
    direction: Vector3,
    height: f64,
    width_factor: f64,
    text: &str,
    dark: u32,
    light: u32,
    layer_idx: u16,
) {
    if !valid_vec3(position) || !height.is_finite() || height <= 0.0 {
        return;
    }
    let pos = transform.apply(position);
    let dir = if valid_vec3(direction) && direction.length_squared() > 1e-12 {
        direction
    } else {
        Vector3::UNIT_X
    };
    let rot_vec = transform.apply(position + dir) - pos;
    let up_dir = Vector3::new(-dir.y, dir.x, 0.0);
    let scaled_h = if up_dir.length_squared() > 1e-12 {
        let up_unit = up_dir.normalize() * height.abs();
        let h = (transform.apply(position + up_unit) - pos).length();
        if h.is_finite() && h > 0.0 { h } else { height }
    } else {
        height
    };
    sink.push_proxy_text(
        [pos.x, pos.y],
        scaled_h,
        rot_vec.y.atan2(rot_vec.x),
        width_factor,
        text,
        dark,
        light,
        layer_idx,
    );
}

#[allow(clippy::too_many_arguments)]
fn emit_polyline_3d<S: ProxySink>(
    sink: &mut S,
    transform: &Transform,
    pts: &[Vector3],
    closed: bool,
    dark: u32,
    light: u32,
    layer_idx: u16,
) {
    if pts.len() < 2 {
        return;
    }
    for pair in pts.windows(2) {
        if sink.at_budget() {
            return;
        }
        let a = transform.apply(pair[0]);
        let b = transform.apply(pair[1]);
        sink.push_proxy_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
    }
    if closed && pts.len() >= 3 && !sink.at_budget() {
        let a = transform.apply(*pts.last().unwrap());
        let b = transform.apply(pts[0]);
        sink.push_proxy_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
    }
}

#[allow(clippy::too_many_arguments)]
fn emit_circle_3d<S: ProxySink>(
    sink: &mut S,
    transform: &Transform,
    center: Vector3,
    radius: f64,
    normal: Vector3,
    dark: u32,
    light: u32,
    layer_idx: u16,
) {
    if !valid_vec3(center) || !radius.is_finite() || radius <= 1e-9 || radius > 1e11 {
        return;
    }
    let (u, v) = orthonormal_basis(normal);
    let steps = if radius > 100.0 { 48usize } else { 32usize };
    let mut prev = transform.apply(center + u * radius);
    for i in 1..=steps {
        if sink.at_budget() {
            break;
        }
        let angle = TAU * (i as f64 / steps as f64);
        let next = transform.apply(center + u * (radius * angle.cos()) + v * (radius * angle.sin()));
        sink.push_proxy_segment([prev.x, prev.y], [next.x, next.y], dark, light, layer_idx);
        prev = next;
    }
}

#[allow(clippy::too_many_arguments)]
fn emit_arc_center<S: ProxySink>(
    sink: &mut S,
    transform: &Transform,
    center: Vector3,
    radius: f64,
    normal: Vector3,
    start_vec: Vector3,
    sweep: f64,
    arc_type: u32,
    dark: u32,
    light: u32,
    layer_idx: u16,
) {
    if !valid_vec3(center)
        || !radius.is_finite()
        || radius <= 1e-9
        || radius > 1e11
        || !sweep.is_finite()
        || sweep.abs() < 1e-9
    {
        return;
    }
    let n = safe_unit(normal, Vector3::UNIT_Z);
    let proj = start_vec - n * start_vec.dot(&n);
    let u = if proj.length_squared() > 1e-12 {
        proj.normalize()
    } else {
        orthonormal_basis(n).0
    };
    let v = n.cross(&u).normalize();
    let clamped_sweep = sweep.clamp(-TAU, TAU);
    let steps = ((48.0 * (clamped_sweep.abs() / TAU)).ceil() as usize).clamp(6, 64);
    let first = transform.apply(center + u * radius);
    let mut prev = first;
    for i in 1..=steps {
        if sink.at_budget() {
            return;
        }
        let angle = clamped_sweep * (i as f64 / steps as f64);
        let next = transform.apply(center + u * (radius * angle.cos()) + v * (radius * angle.sin()));
        sink.push_proxy_segment([prev.x, prev.y], [next.x, next.y], dark, light, layer_idx);
        prev = next;
    }
    if arc_type == 1 {
        // Sector (pie)
        let c = transform.apply(center);
        sink.push_proxy_segment([c.x, c.y], [first.x, first.y], dark, light, layer_idx);
        sink.push_proxy_segment([c.x, c.y], [prev.x, prev.y], dark, light, layer_idx);
    } else if arc_type == 2 {
        // Chord
        sink.push_proxy_segment([first.x, first.y], [prev.x, prev.y], dark, light, layer_idx);
    }
}

#[allow(clippy::too_many_arguments)]
fn emit_arc_3pt<S: ProxySink>(
    sink: &mut S,
    transform: &Transform,
    p1: Vector3,
    p2: Vector3,
    p3: Vector3,
    arc_type: u32,
    dark: u32,
    light: u32,
    layer_idx: u16,
) {
    let Some((center, radius, normal)) = circumcircle_3pt(p1, p2, p3) else {
        let a = transform.apply(p1);
        let b = transform.apply(p3);
        sink.push_proxy_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
        return;
    };
    let v1 = (p1 - center).normalize();
    let v2 = (p2 - center).normalize();
    let v3 = (p3 - center).normalize();
    let n = safe_unit(normal, Vector3::UNIT_Z);
    let u = v1;
    let w = n.cross(&u).normalize();
    let mut a2 = v2.dot(&w).atan2(v2.dot(&u));
    let mut a3 = v3.dot(&w).atan2(v3.dot(&u));
    if a2 < 0.0 {
        a2 += TAU;
    }
    if a3 < 0.0 {
        a3 += TAU;
    }
    let sweep = if a2 <= a3 { a3 } else { a3 - TAU };
    emit_arc_center(sink, transform, center, radius, n, v1, sweep, arc_type, dark, light, layer_idx);
}

fn emit_proxy_mesh<S: ProxySink>(
    sink: &mut S,
    transform: &Transform,
    data: &[u8],
    dark: u32,
    light: u32,
    layer_idx: u16,
) {
    let (Some(rows), Some(cols)) = (read_u32_le(data, 0), read_u32_le(data, 4)) else {
        return;
    };
    let rows = rows as usize;
    let cols = cols as usize;
    let Some(total) = rows.checked_mul(cols) else { return };
    if rows < 2 || cols < 2 || total > MAX_PROXY_MESH_CELLS {
        return;
    }
    let Some(needed) = total.checked_mul(24).and_then(|n| n.checked_add(8)) else {
        return;
    };
    if data.len() < needed {
        return;
    }
    let mut pts = Vec::with_capacity(total);
    for i in 0..total {
        let Some(p) = read_vec3(data, 8 + i * 24) else { return };
        if !valid_vec3(p) {
            return;
        }
        pts.push(transform.apply(p));
    }
    for r in 0..rows {
        for c in 0..cols {
            if sink.at_budget() {
                return;
            }
            let a = pts[r * cols + c];
            if c + 1 < cols {
                let b = pts[r * cols + c + 1];
                sink.push_proxy_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
            }
            if r + 1 < rows {
                let b = pts[(r + 1) * cols + c];
                sink.push_proxy_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
            }
        }
    }
}

fn emit_proxy_shell<S: ProxySink>(
    sink: &mut S,
    transform: &Transform,
    data: &[u8],
    dark: u32,
    light: u32,
    layer_idx: u16,
) {
    let Some(vcount) = read_u32_le(data, 0).map(|v| v as usize) else { return };
    if vcount < 3 || vcount > MAX_PROXY_POINTS {
        return;
    }
    let Some(face_len_off) = vcount.checked_mul(24).and_then(|n| n.checked_add(4)) else {
        return;
    };
    let Some(flist_len) = read_u32_le(data, face_len_off).map(|v| v as usize) else {
        return;
    };
    if flist_len == 0 || flist_len > MAX_PROXY_POINTS * 4 {
        return;
    }
    let Some(end) = flist_len.checked_mul(4).and_then(|n| n.checked_add(face_len_off + 4)) else {
        return;
    };
    if data.len() < end {
        return;
    }
    let mut verts = Vec::with_capacity(vcount);
    for i in 0..vcount {
        let Some(p) = read_vec3(data, 4 + i * 24) else { return };
        if !valid_vec3(p) {
            return;
        }
        verts.push(transform.apply(p));
    }
    let mut cursor = 0usize;
    let face_base = face_len_off + 4;
    while cursor < flist_len {
        if sink.at_budget() {
            return;
        }
        let Some(raw_n) = read_i32_le(data, face_base + cursor * 4) else { break };
        cursor += 1;
        let face_verts = raw_n.unsigned_abs() as usize;
        if face_verts < 2 || cursor + face_verts > flist_len {
            break;
        }
        let mut indices = Vec::with_capacity(face_verts.min(256));
        for k in 0..face_verts {
            let Some(vi) = read_i32_le(data, face_base + (cursor + k) * 4) else {
                indices.clear();
                break;
            };
            if vi < 0 || (vi as usize) >= verts.len() {
                indices.clear();
                break;
            }
            indices.push(vi as usize);
        }
        cursor += face_verts;
        if indices.len() >= 2 {
            for i in 0..indices.len() {
                if sink.at_budget() {
                    return;
                }
                let a = verts[indices[i]];
                let b = verts[indices[(i + 1) % indices.len()]];
                sink.push_proxy_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
            }
        }
    }
}

fn emit_poly_polyline<S: ProxySink>(
    sink: &mut S,
    transform: &Transform,
    data: &[u8],
    dark: u32,
    light: u32,
    layer_idx: u16,
) {
    let Some(poly_count) = read_u32_le(data, 0).map(|v| v as usize) else { return };
    if poly_count == 0 || poly_count > 2048 {
        return;
    }
    let mut offset = 4usize;
    for _ in 0..poly_count {
        if sink.at_budget() || offset + 4 > data.len() {
            return;
        }
        let Some(pt_count) = read_u32_le(data, offset).map(|v| v as usize) else { return };
        offset += 4;
        if pt_count > MAX_PROXY_POINTS {
            return;
        }
        let Some(bytes) = pt_count.checked_mul(24) else { return };
        if offset.checked_add(bytes).is_none_or(|end| end > data.len()) {
            return;
        }
        let mut pts = Vec::with_capacity(pt_count);
        for i in 0..pt_count {
            let Some(p) = read_vec3(data, offset + i * 24) else { return };
            if !valid_vec3(p) {
                return;
            }
            pts.push(p);
        }
        offset += bytes;
        emit_polyline_3d(sink, transform, &pts, false, dark, light, layer_idx);
    }
}

fn decode_proxy_polyline(data: &[u8]) -> Vec<Vector3> {
    let Some(count) = read_u32_le(data, 0).map(|v| v as usize) else {
        return Vec::new();
    };
    let max_count = ((data.len().saturating_sub(4)) / 24).min(MAX_PROXY_POINTS);
    let actual = count.min(max_count);
    let mut pts = Vec::with_capacity(actual);
    for i in 0..actual {
        if let Some(p) = read_vec3(data, 4 + i * 24) {
            if valid_vec3(p) {
                pts.push(p);
            }
        }
    }
    pts
}

fn decode_circle_center_radius(data: &[u8]) -> Option<(Vector3, f64, Vector3)> {
    if data.len() < 56 {
        return None;
    }
    let center = read_vec3(data, 0)?;
    let radius = read_f64_le(data, 24)?;
    let normal = read_vec3(data, 32)?;
    Some((center, radius, normal))
}

fn decode_circle_3pt(data: &[u8]) -> Option<(Vector3, f64, Vector3)> {
    if data.len() < 72 {
        return None;
    }
    let p1 = read_vec3(data, 0)?;
    let p2 = read_vec3(data, 24)?;
    let p3 = read_vec3(data, 48)?;
    circumcircle_3pt(p1, p2, p3)
}

fn decode_arc_3pt(data: &[u8]) -> Option<(Vector3, Vector3, Vector3, u32)> {
    if data.len() < 72 {
        return None;
    }
    let p1 = read_vec3(data, 0)?;
    let p2 = read_vec3(data, 24)?;
    let p3 = read_vec3(data, 48)?;
    if !valid_vec3(p1) || !valid_vec3(p2) || !valid_vec3(p3) {
        return None;
    }
    let arc_type = read_u32_le(data, 72).unwrap_or(0);
    Some((p1, p2, p3, arc_type))
}

fn decode_arc_center(data: &[u8]) -> Option<(Vector3, f64, Vector3, Vector3, f64, u32)> {
    if data.len() < 88 {
        return None;
    }
    let center = read_vec3(data, 0)?;
    let radius = read_f64_le(data, 24)?;
    let normal = read_vec3(data, 32)?;
    let start_vec = read_vec3(data, 56)?;
    let sweep = read_f64_le(data, 80)?;
    let arc_type = read_u32_le(data, 88).unwrap_or(0);
    Some((center, radius, normal, start_vec, sweep, arc_type))
}

fn decode_legacy_proxy_text(data: &[u8]) -> Option<(Vector3, Vector3, f64, f64, String)> {
    if data.len() < 100 {
        return None;
    }
    let pos = read_vec3(data, 0)?;
    let _normal = read_vec3(data, 24)?;
    let dir = read_vec3(data, 48)?;
    let height = read_f64_le(data, 72)?;
    let width_factor = read_f64_le(data, 80)?;
    let _oblique = read_f64_le(data, 88)?;
    let len = read_u32_le(data, 96)? as usize;
    if len == 0 || len > 4096 || 100 + len > data.len() {
        return None;
    }
    let raw = &data[100..100 + len];
    let text = if let Some(body) = raw.strip_prefix(&[0xff, 0xfe]) {
        if body.len() % 2 != 0 { return None; }
        let units: Vec<_> = body.chunks_exact(2)
            .map(|pair| u16::from_le_bytes([pair[0], pair[1]]))
            .take_while(|unit| *unit != 0).collect();
        String::from_utf16(&units).ok()?
    } else {
        let trimmed = raw.split(|&b| b == 0).next().unwrap_or(raw);
        // Legacy Chinese CAD proxy records commonly use code page 936 / GB18030.
        match std::str::from_utf8(trimmed) {
            Ok(s) => s.to_string(),
            Err(_) => encoding_rs::GB18030
                .decode_without_bom_handling_and_without_replacement(trimmed)?
                .into_owned(),
        }
    };
    if text.trim().is_empty() {
        return None;
    }
    Some((pos, dir, height, width_factor, text))
}

fn decode_proxy_transform(data: &[u8]) -> Option<Transform> {
    if data.len() < 128 {
        return None;
    }
    let mut m = [0.0f64; 16];
    for (i, slot) in m.iter_mut().enumerate() {
        let v = read_f64_le(data, i * 8)?;
        if !v.is_finite() || v.abs() > 1e12 {
            return None;
        }
        *slot = v;
    }
    if m[15].abs() < 1e-9 {
        return None;
    }
    // Preserve full 4x4 row-major transform (non-uniform scale, mirror, shear, 3D rotation).
    let sx = (m[0] * m[0] + m[4] * m[4] + m[8] * m[8]).sqrt();
    let sy = (m[1] * m[1] + m[5] * m[5] + m[9] * m[9]).sqrt();
    let sz = (m[2] * m[2] + m[6] * m[6] + m[10] * m[10]).sqrt();
    if !sx.is_finite() || !sy.is_finite() || !sz.is_finite() {
        return None;
    }
    if sx.max(sy).max(sz) > 1e6 || sx.max(sy) <= 1e-9 {
        return None;
    }
    Some(Transform::from_matrix(Matrix4 {
        m: [
            [m[0], m[1], m[2], m[3]],
            [m[4], m[5], m[6], m[7]],
            [m[8], m[9], m[10], m[11]],
            [m[12], m[13], m[14], m[15]],
        ],
    }))
}

fn aci_to_color(aci: u32) -> Option<Color> {
    match aci {
        0 => Some(Color::ByBlock),
        1..=255 => Some(Color::Index(aci as u8)),
        256 => Some(Color::ByLayer),
        _ => None,
    }
}

fn decode_entity_color(raw: u32) -> Option<Color> {
    let method = (raw >> 24) & 0xFF;
    match method {
        0xC0 => Some(Color::ByLayer),
        0xC1 => Some(Color::ByBlock),
        0xC2 => {
            let r = ((raw >> 16) & 0xFF) as u8;
            let g = ((raw >> 8) & 0xFF) as u8;
            let b = (raw & 0xFF) as u8;
            Some(Color::Rgb { r, g, b })
        }
        0xC3 => aci_to_color(raw & 0xFF),
        _ => None,
    }
}

fn circumcircle_3pt(p1: Vector3, p2: Vector3, p3: Vector3) -> Option<(Vector3, f64, Vector3)> {
    if !valid_vec3(p1) || !valid_vec3(p2) || !valid_vec3(p3) {
        return None;
    }
    let a = p2 - p1;
    let b = p3 - p1;
    let cross = a.cross(&b);
    let denom = 2.0 * cross.length_squared();
    if !denom.is_finite() || denom <= 1e-12 {
        return None;
    }
    let offset = (b.cross(&cross) * a.length_squared() + cross.cross(&a) * b.length_squared()) * (1.0 / denom);
    let center = p1 + offset;
    let radius = offset.length();
    if !valid_vec3(center) || !radius.is_finite() || radius <= 1e-9 || radius > 1e11 {
        return None;
    }
    Some((center, radius, cross.normalize()))
}

fn safe_unit(v: Vector3, fallback: Vector3) -> Vector3 {
    if valid_vec3(v) && v.length_squared() > 1e-12 {
        v.normalize()
    } else {
        fallback
    }
}

fn orthonormal_basis(normal: Vector3) -> (Vector3, Vector3) {
    let n = safe_unit(normal, Vector3::UNIT_Z);
    let ref_vec = if n.z.abs() < 0.9 {
        Vector3::UNIT_Z
    } else {
        Vector3::UNIT_X
    };
    let u = ref_vec.cross(&n).normalize();
    let v = n.cross(&u).normalize();
    (u, v)
}

fn valid_vec3(v: Vector3) -> bool {
    v.x.is_finite()
        && v.y.is_finite()
        && v.z.is_finite()
        && v.x.abs() < 1e12
        && v.y.abs() < 1e12
        && v.z.abs() < 1e12
}

fn read_u32_le(data: &[u8], offset: usize) -> Option<u32> {
    let bytes: [u8; 4] = data.get(offset..offset + 4)?.try_into().ok()?;
    Some(u32::from_le_bytes(bytes))
}

fn read_i32_le(data: &[u8], offset: usize) -> Option<i32> {
    let bytes: [u8; 4] = data.get(offset..offset + 4)?.try_into().ok()?;
    Some(i32::from_le_bytes(bytes))
}

fn read_f64_le(data: &[u8], offset: usize) -> Option<f64> {
    let bytes: [u8; 8] = data.get(offset..offset + 8)?.try_into().ok()?;
    Some(f64::from_le_bytes(bytes))
}

fn read_vec3(data: &[u8], offset: usize) -> Option<Vector3> {
    Some(Vector3::new(
        read_f64_le(data, offset)?,
        read_f64_le(data, offset + 8)?,
        read_f64_le(data, offset + 16)?,
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    use acadrust::entities::ProxyGraphics;

    #[test]
    fn checks_proxy_count_against_both_the_frame_and_record_limit() {
        let mut frame = vec![0; 8 + (MAX_PROXY_RECORDS + 1) * 8];
        for (size, count, valid) in [(7u32, 0u32, false), (8, 1, false), (16, 1, true),
            (8 + 8 * MAX_PROXY_RECORDS as u32, MAX_PROXY_RECORDS as u32, true),
            (frame.len() as u32, MAX_PROXY_RECORDS as u32 + 1, false)] {
            frame[..4].copy_from_slice(&size.to_le_bytes());
            frame[4..8].copy_from_slice(&count.to_le_bytes());
            assert_eq!(valid_proxy_header(&frame), valid);
        }
        assert!(!valid_proxy_header(&frame[..7]));
    }

    #[derive(Default)]
    struct MockSink {
        segments: Vec<([f64; 2], [f64; 2], u32)>,
        triangles: Vec<[f64; 2]>,
        texts: Vec<String>,
    }

    impl ProxySink for MockSink {
        fn at_budget(&self) -> bool { false }
        fn checkpoint(&mut self) {}
        fn push_proxy_segment(&mut self, p0: [f64; 2], p1: [f64; 2], dark: u32, _light: u32, _layer: u16) {
            self.segments.push((p0, p1, dark));
        }
        fn push_proxy_triangle(&mut self, a: [f64; 2], b: [f64; 2], c: [f64; 2], _d: u32, _l: u32, _layer: u16) {
            self.triangles.extend([a, b, c]);
        }
        fn push_proxy_text(&mut self, _pos: [f64; 2], _h: f64, _r: f64, _wf: f64, text: &str, _d: u32, _l: u32, _layer: u16) {
            self.texts.push(text.to_string());
        }
    }

    fn push_vec3(buf: &mut Vec<u8>, v: Vector3) {
        buf.extend_from_slice(&v.x.to_le_bytes());
        buf.extend_from_slice(&v.y.to_le_bytes());
        buf.extend_from_slice(&v.z.to_le_bytes());
    }

    #[test]
    fn decodes_proxy_circle_arc_color_and_poly_polyline() {
        let mut circle_payload = Vec::new();
        push_vec3(&mut circle_payload, Vector3::new(100.0, 200.0, 0.0));
        circle_payload.extend_from_slice(&50.0f64.to_le_bytes());
        push_vec3(&mut circle_payload, Vector3::UNIT_Z);

        let mut arc_payload = Vec::new();
        push_vec3(&mut arc_payload, Vector3::new(0.0, 0.0, 0.0));
        arc_payload.extend_from_slice(&80.0f64.to_le_bytes());
        push_vec3(&mut arc_payload, Vector3::UNIT_Z);
        push_vec3(&mut arc_payload, Vector3::UNIT_X);
        arc_payload.extend_from_slice(&std::f64::consts::FRAC_PI_2.to_le_bytes());
        arc_payload.extend_from_slice(&0u32.to_le_bytes());

        let mut poly_payload = Vec::new();
        poly_payload.extend_from_slice(&2u32.to_le_bytes());
        for y in [0.0, 10.0] {
            poly_payload.extend_from_slice(&2u32.to_le_bytes());
            push_vec3(&mut poly_payload, Vector3::new(0.0, y, 0.0));
            push_vec3(&mut poly_payload, Vector3::new(20.0, y, 0.0));
        }

        let color_payload = 1u32.to_le_bytes().to_vec(); // ACI 1 = red

        let mut common = EntityCommon::new();
        let graphics = ProxyGraphics {
            records: vec![
                ProxyGraphicRecord::Unknown { record_type: 15, data: color_payload },
                ProxyGraphicRecord::Unknown { record_type: 3, data: circle_payload },
                ProxyGraphicRecord::Unknown { record_type: 5, data: arc_payload },
                ProxyGraphicRecord::Unknown { record_type: 33, data: poly_payload },
            ],
        };
        assert!(common.set_proxy_graphics(&graphics));

        let mut sink = MockSink::default();
        emit_proxy_graphics(
            &mut sink,
            &common,
            &Transform::identity(),
            0,
            0xFFFF_FFFF,
            0xFF00_0000,
            Color::Index(7),
            Color::ByBlock,
            |_| Vec::new(),
        );
        // 32 circle + 12 arc + 2 poly-polyline segments = 46
        assert!(sink.segments.len() >= 40, "expected >=40 proxy segments, got {}", sink.segments.len());
        let red_dark = resolve_color_pair(Color::Index(1), Color::Index(7), Color::ByBlock).0;
        assert!(sink.segments.iter().all(|s| s.2 == red_dark));
    }
}

#[test]
fn proxy_text_accepts_chinese_legacy_encodings_without_lossy_replacement() {
    let decode = |data: &[u8]| {
        let mut record = vec![0u8; 96];
        record.extend((data.len() as u32).to_le_bytes());
        record.extend(data);
        decode_legacy_proxy_text(&record).map(|v| v.4)
    };
    assert_eq!(decode(&[0xd6, 0xd0, 0xce, 0xc4, 0]).as_deref(), Some("中文"));
    assert_eq!(decode(&[0xff, 0xfe, 0x2d, 0x4e, 0x87, 0x65, 0, 0]).as_deref(), Some("中文"));
    assert_eq!(decode("钢筋".as_bytes()).as_deref(), Some("钢筋"));
    assert!(decode(&[0x81]).is_none());
}
