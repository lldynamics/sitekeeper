use super::*;

pub(super) struct BuiltLayout {
    pub(super) slice: SkCadLayoutSlice,
    pub(super) chunks: Vec<SkCadTileChunk>,
    pub(super) lines: Vec<SkCadLineInstance>,
    pub(super) line_entity_indices: Vec<u32>,
    pub(super) triangles: Vec<SkCadTriangleVertex>,
    pub(super) texts: Vec<SkCadTextEntry>,
    pub(super) entities: Vec<SkCadEntityMeta>,
    pub(super) block_inserts: Vec<SkCadBlockInsertEntry>,
}

#[allow(clippy::too_many_arguments)]
pub(super) fn finalize_layout(
    name: &str,
    is_model_space: bool,
    cancellation: &SkCadCancellation,
    segments: Vec<RawSegment>,
    raw_triangles: Vec<RawTriVertex>,
    mut raw_texts: Vec<RawText>,
    raw_entities: Vec<RawEntityMeta>,
    raw_block_inserts: Vec<RawBlockInsert>,
    strings: &mut StringPool,
    chunk_offset: u32,
    line_offset: u32,
    tri_offset: u32,
    text_offset: u32,
    entity_offset: u32,
    block_insert_offset: u32,
) -> BuiltLayout {
    let mut min_x = f64::INFINITY;
    let mut min_y = f64::INFINITY;
    let mut max_x = f64::NEG_INFINITY;
    let mut max_y = f64::NEG_INFINITY;
    let mut sample_xs: Vec<f64> = Vec::new();
    let mut sample_ys: Vec<f64> = Vec::new();
    // Block and viewport transforms can overflow even a previously valid text item.
    raw_texts.retain(|t| valid_xy(t.pos) && t.height.is_finite() && t.height > 0.0
        && t.rotation_rad.is_finite() && t.width_factor.is_finite() && t.width_factor > 0.0);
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

    let (origin_x, origin_y, grid_min_x, grid_min_y, grid_max_x, grid_max_y) =
        if !sample_xs.is_empty() && !sample_ys.is_empty() {
            sample_xs.sort_unstable_by(|a, b| a.total_cmp(b));
            sample_ys.sort_unstable_by(|a, b| a.total_cmp(b));
            let med_x = sample_xs[sample_xs.len() / 2];
            let med_y = sample_ys[sample_ys.len() / 2];
            if sample_xs.len() >= 64 && sample_ys.len() >= 64 {
                let lo_x = sample_xs[sample_xs.len() / 50];
                let hi_x = sample_xs[(sample_xs.len() - 1) * 49 / 50];
                let lo_y = sample_ys[sample_ys.len() / 50];
                let hi_y = sample_ys[(sample_ys.len() - 1) * 49 / 50];
                let g_min_x = if hi_x - lo_x > 1e-6 { lo_x } else { min_x };
                let g_max_x = if hi_x - lo_x > 1e-6 { hi_x } else { max_x };
                let g_min_y = if hi_y - lo_y > 1e-6 { lo_y } else { min_y };
                let g_max_y = if hi_y - lo_y > 1e-6 { hi_y } else { max_y };
                (med_x, med_y, g_min_x, g_min_y, g_max_x, g_max_y)
            } else {
                (med_x, med_y, min_x, min_y, max_x, max_y)
            }
        } else {
            ((min_x + max_x) * 0.5, (min_y + max_y) * 0.5, min_x, min_y, max_x, max_y)
        };
    let local_min_x = (min_x - origin_x) as f32;
    let local_min_y = (min_y - origin_y) as f32;
    let local_max_x = (max_x - origin_x) as f32;
    let local_max_y = (max_y - origin_y) as f32;

    let grid_count = SPATIAL_GRID_DIM * SPATIAL_GRID_DIM;
    let long_cell = grid_count;
    let mut grid_lines: Vec<Vec<(SkCadLineInstance, u32)>> = vec![Vec::new(); grid_count + 1];
    let mut grid_tris: Vec<Vec<SkCadTriangleVertex>> = vec![Vec::new(); grid_count + 1];

    let width = (grid_max_x - grid_min_x).max(1e-6);
    let height = (grid_max_y - grid_min_y).max(1e-6);
    let core_span = (width.hypot(height)).max(1.0) as f32;
    let long_line_threshold = (core_span * 0.35).max(1.0);

    for seg in segments {
        cancellation.checkpoint();
        let p0x = (seg.p0[0] - origin_x) as f32;
        let p0y = (seg.p0[1] - origin_y) as f32;
        let p1x = (seg.p1[0] - origin_x) as f32;
        let p1y = (seg.p1[1] - origin_y) as f32;
        let len = (p1x - p0x).hypot(p1y - p0y);
        let cell = if len > long_line_threshold {
            long_cell
        } else {
            let mid_x = (seg.p0[0] + seg.p1[0]) * 0.5;
            let mid_y = (seg.p0[1] + seg.p1[1]) * 0.5;
            grid_cell(mid_x, mid_y, grid_min_x, grid_min_y, width, height)
        };
        grid_lines[cell].push((
            SkCadLineInstance {
                p0x,
                p0y,
                p1x,
                p1y,
                color_dark_rgba: seg.color_dark,
                color_light_rgba: seg.color_light,
                length_world: len,
                layer_index: seg.layer_index,
                flags: seg.flags,
                dash_offset_world: seg.dash_offset as f32,
                dash_period_world: seg.dash_period,
            },
            seg.entity_index,
        ));
    }

    for tri in raw_triangles.chunks_exact(3) {
        cancellation.checkpoint();
        let cx = (tri[0].p[0] + tri[1].p[0] + tri[2].p[0]) / 3.0;
        let cy = (tri[0].p[1] + tri[1].p[1] + tri[2].p[1]) / 3.0;
        let cell = grid_cell(cx, cy, grid_min_x, grid_min_y, width, height);
        for v in tri {
            grid_tris[cell].push(SkCadTriangleVertex {
                x: (v.p[0] - origin_x) as f32,
                y: (v.p[1] - origin_y) as f32,
                color_dark_rgba: v.color_dark,
                color_light_rgba: v.color_light,
                layer_index: v.layer_index,
                flags: v.flags,
            });
        }
    }

    let total_lines_cap: usize = grid_lines.iter().map(Vec::len).sum();
    let total_tris_cap: usize = grid_tris.iter().map(Vec::len).sum();
    if total_lines_cap >= 10_000 {
        let mut sort_all = || {
            grid_lines.par_iter_mut().for_each(|cell_lines| {
                if cell_lines.len() > 1 {
                    cancellation.checkpoint();
                    cell_lines.sort_unstable_by(|a, b| b.0.length_world.total_cmp(&a.0.length_world));
                }
            });
        };
        if let Some(pool) = crate::rayon_pool() {
            pool.install(sort_all);
        } else {
            sort_all();
        }
    } else {
        for cell_lines in &mut grid_lines {
            if cell_lines.len() > 1 {
                cancellation.checkpoint();
                cell_lines.sort_unstable_by(|a, b| b.0.length_world.total_cmp(&a.0.length_world));
            }
        }
    }
    let mut chunks = Vec::with_capacity(grid_count + 1);
    let mut lines = Vec::with_capacity(total_lines_cap);
    let mut line_entity_indices = Vec::with_capacity(total_lines_cap);
    let mut triangles = Vec::with_capacity(total_tris_cap);

    for cell in 0..=grid_count {
        cancellation.checkpoint();
        let cell_lines = std::mem::take(&mut grid_lines[cell]);
        let cell_tris = std::mem::take(&mut grid_tris[cell]);
        if cell_lines.is_empty() && cell_tris.is_empty() {
            continue;
        }

        let mut c_min_x = f32::INFINITY;
        let mut c_min_y = f32::INFINITY;
        let mut c_max_x = f32::NEG_INFINITY;
        let mut c_max_y = f32::NEG_INFINITY;

        for (l, _) in &cell_lines {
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
        let lod1_threshold = core_span * 0.0008;
        let lod2_threshold = core_span * 0.003;
        let lod1 = cell_lines
            .iter()
            .take_while(|(l, _)| l.length_world >= lod1_threshold)
            .count()
            .max(((cell_lines.len() as f32) * 0.35).ceil() as usize)
            .min(cell_lines.len()) as u32;
        let lod2 = cell_lines
            .iter()
            .take_while(|(l, _)| l.length_world >= lod2_threshold)
            .count()
            .max(((cell_lines.len() as f32) * 0.12).ceil() as usize)
            .min(cell_lines.len()) as u32;

        let local_line_off = lines.len() as u32;
        let local_tri_off = triangles.len() as u32;
        let tri_count = cell_tris.len() as u32;
        for (l, eid) in cell_lines {
            lines.push(l);
            line_entity_indices.push(eid);
        }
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

    let mut entities = Vec::with_capacity(raw_entities.len());
    for e in raw_entities {
        cancellation.checkpoint();
        let (bn_off, bn_len) = match e.block_name.as_deref() {
            Some(bn) if !bn.is_empty() => strings.intern(bn),
            _ => (0, 0),
        };
        let total_len = e.override_length.unwrap_or(e.total_length);
        let (emin_x, emin_y, emax_x, emax_y) = if e.has_bounds {
            (
                (e.min_x - origin_x) as f32,
                (e.min_y - origin_y) as f32,
                (e.max_x - origin_x) as f32,
                (e.max_y - origin_y) as f32,
            )
        } else {
            (0.0, 0.0, 0.0, 0.0)
        };
        entities.push(SkCadEntityMeta {
            total_length: if total_len.is_finite() { total_len } else { 0.0 },
            area: if e.area.is_finite() { e.area } else { 0.0 },
            radius: if e.radius.is_finite() { e.radius } else { 0.0 },
            min_x: emin_x,
            min_y: emin_y,
            max_x: emax_x,
            max_y: emax_y,
            block_name_utf8_offset: bn_off,
            block_name_utf8_len: bn_len,
            layer_index: e.layer_index,
            kind: e.kind as u8,
            is_closed: u8::from(e.is_closed),
            pad: 0,
        });
    }

    let mut block_inserts = Vec::with_capacity(raw_block_inserts.len());
    for bi in raw_block_inserts {
        cancellation.checkpoint();
        let (off, len) = strings.intern(&bi.name);
        block_inserts.push(SkCadBlockInsertEntry {
            pos_x: (bi.pos[0] - origin_x) as f32,
            pos_y: (bi.pos[1] - origin_y) as f32,
            min_x: (bi.min_x - origin_x) as f32,
            min_y: (bi.min_y - origin_y) as f32,
            max_x: (bi.max_x - origin_x) as f32,
            max_y: (bi.max_y - origin_y) as f32,
            name_utf8_offset: off,
            name_utf8_len: len,
            layer_index: bi.layer_index,
            pad: 0,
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
        entity_offset,
        entity_count: entities.len() as u32,
        block_insert_offset,
        block_insert_count: block_inserts.len() as u32,
        is_model_space: u8::from(is_model_space),
        pad: [0; 7],
    };

    BuiltLayout {
        slice,
        chunks,
        lines,
        line_entity_indices,
        triangles,
        texts,
        entities,
        block_inserts,
    }
}

