use super::*;

pub(super) fn transform_xy(tf: &Transform, p: [f64; 2]) -> [f64; 2] {
    let v = tf.apply(Vector3::new(p[0], p[1], 0.0));
    [v.x, v.y]
}

pub(super) fn uniform_rigid_scale(tf: &Transform) -> Option<(f64, f64)> {
    let o = tf.apply(Vector3::ZERO);
    let ax = tf.apply(Vector3::new(1.0, 0.0, 0.0)) - o;
    let ay = tf.apply(Vector3::new(0.0, 1.0, 0.0)) - o;
    let sx = ax.x.hypot(ax.y);
    let sy = ay.x.hypot(ay.y);
    if !sx.is_finite() || !sy.is_finite() || !(0.1..=10.0).contains(&sx) {
        return None;
    }
    if (sx - sy).abs() > 1e-4 * sx.max(1.0) {
        return None;
    }
    let dot = ax.x * ay.x + ax.y * ay.y;
    let cross = ax.x * ay.y - ax.y * ay.x;
    if dot.abs() > 1e-4 * sx * sy || cross <= 0.0 {
        return None;
    }
    if ax.z.abs() > 1e-4 * sx || ay.z.abs() > 1e-4 * sy {
        return None;
    }
    Some((sx, ax.y.atan2(ax.x)))
}

pub(super) fn block_color_key(color: Color) -> u64 {
    match color {
        Color::ByLayer => 1,
        Color::ByBlock => 2,
        Color::None => 3,
        Color::Index(idx) => 0x10_0000_0000 | (idx as u64),
        Color::Rgb { r, g, b } => 0x20_0000_0000 | ((r as u64) << 16) | ((g as u64) << 8) | b as u64,
    }
}

pub(super) fn build_sort_tables(doc: &CadDocument) -> HashMap<Handle, HashMap<Handle, u64>> {
    let mut dict_owners: HashMap<Handle, Handle> = HashMap::new();
    let mut raw_tables: Vec<&acadrust::objects::SortEntitiesTable> = Vec::new();
    for obj in doc.objects.values() {
        match obj {
            ObjectType::Dictionary(dict) => {
                if !dict.handle.is_null() && !dict.owner.is_null() {
                    dict_owners.insert(dict.handle, dict.owner);
                }
            }
            ObjectType::SortEntitiesTable(table) if !table.is_empty() => {
                raw_tables.push(table);
            }
            _ => {}
        }
    }
    let mut result: HashMap<Handle, HashMap<Handle, u64>> = HashMap::new();
    for table in raw_tables {
        let owner_block = if !table.block_owner_handle.is_null() {
            table.block_owner_handle
        } else if let Some(&ext_dict_owner) = dict_owners.get(&table.owner_handle) {
            ext_dict_owner
        } else {
            Handle::NULL
        };
        if owner_block.is_null() {
            continue;
        }
        let map = result.entry(owner_block).or_default();
        for entry in table.entries() {
            if !entry.entity_handle.is_null() {
                map.insert(entry.entity_handle, entry.sort_handle.value());
            }
        }
    }
    result
}

pub(super) fn dict_lookup_ci(dict: &acadrust::objects::Dictionary, target_key: &str) -> Option<Handle> {
    dict.entries
        .iter()
        .find(|(k, _)| k.eq_ignore_ascii_case(target_key))
        .map(|(_, h)| *h)
}

pub(super) fn resolve_insert_xclip(
    doc: &CadDocument,
    insert: &Insert,
    instance_tf: &Transform,
) -> Option<([f64; 4], Option<Vec<[f64; 2]>>)> {
    let xdict_h = insert.common.xdictionary_handle?;
    let ObjectType::Dictionary(xdict) = doc.objects.get(&xdict_h)? else {
        return None;
    };
    let filter_dict_h = dict_lookup_ci(xdict, "ACAD_FILTER")?;
    let ObjectType::Dictionary(filter_dict) = doc.objects.get(&filter_dict_h)? else {
        return None;
    };
    let spatial_h = dict_lookup_ci(filter_dict, "SPATIAL")?;
    let ObjectType::SpatialFilter(sf) = doc.objects.get(&spatial_h)? else {
        return None;
    };
    if !sf.display_enabled || sf.boundary_points.len() < 2 {
        return None;
    }
    let local_poly: Vec<[f64; 2]> = if sf.boundary_points.len() == 2 {
        let a = sf.boundary_points[0];
        let b = sf.boundary_points[1];
        let (x0, x1) = (a.x.min(b.x), a.x.max(b.x));
        let (y0, y1) = (a.y.min(b.y), a.y.max(b.y));
        if (x1 - x0).abs() < 1e-9 || (y1 - y0).abs() < 1e-9 {
            return None;
        }
        vec![[x0, y0], [x1, y0], [x1, y1], [x0, y1]]
    } else if sf.boundary_points.len() <= 128 {
        sf.boundary_points.iter().map(|p| [p.x, p.y]).collect()
    } else {
        return None;
    };
    let mut world_poly = Vec::with_capacity(local_poly.len());
    for pt in local_poly {
        let p_ref = sf.clip_bound_transform.transform_point(Vector3::new(pt[0], pt[1], 0.0));
        let p_world = instance_tf.apply(p_ref);
        let xy = [p_world.x, p_world.y];
        if !valid_xy(xy) {
            return None;
        }
        world_poly.push(xy);
    }
    let aabb = polygon_aabb(&world_poly)?;
    Some((aabb, Some(world_poly)))
}

pub(super) fn resolve_viewport_clip_polygon(doc: &CadDocument, vp: &Viewport) -> Option<Vec<[f64; 2]>> {
    if vp.clip_boundary_handle.is_null() {
        return None;
    }
    let entity = doc.get_entity(vp.clip_boundary_handle)?;
    let poly: Vec<[f64; 2]> = match entity {
        EntityType::LwPolyline(pl) => {
            if pl.vertices.len() < 3 {
                return None;
            }
            let mut pts = Vec::with_capacity(pl.vertices.len());
            let count = pl.vertices.len();
            for i in 0..count {
                let v0 = &pl.vertices[i];
                let v1 = &pl.vertices[(i + 1) % count];
                if v0.bulge.abs() > 1e-6 && (i + 1 < count || pl.is_closed) {
                    let seg = sample_bulge_segment(v0.location.x, v0.location.y, v1.location.x, v1.location.y, v0.bulge);
                    for p in seg.into_iter().take(16) {
                        pts.push([p.x, p.y]);
                    }
                } else {
                    pts.push([v0.location.x, v0.location.y]);
                }
            }
            pts
        }
        EntityType::Polyline2D(pl) => {
            if pl.vertices.len() < 3 {
                return None;
            }
            pl.vertices.iter().map(|v| [v.location.x, v.location.y]).collect()
        }
        EntityType::Circle(c) => {
            if !c.radius.is_finite() || c.radius <= 1e-6 {
                return None;
            }
            let steps = adaptive_arc_steps(c.radius, std::f64::consts::TAU).clamp(16, 96);
            (0..steps)
                .map(|i| {
                    let a = (i as f64) * std::f64::consts::TAU / (steps as f64);
                    [c.center.x + c.radius * a.cos(), c.center.y + c.radius * a.sin()]
                })
                .collect()
        }
        _ => return None,
    };
    if poly.len() < 3 || poly.len() > 256 || !poly.iter().all(|p| valid_xy(*p)) {
        return None;
    }
    Some(poly)
}

pub(super) fn polygon_aabb(poly: &[[f64; 2]]) -> Option<[f64; 4]> {
    let mut min_x = f64::INFINITY;
    let mut min_y = f64::INFINITY;
    let mut max_x = f64::NEG_INFINITY;
    let mut max_y = f64::NEG_INFINITY;
    for p in poly {
        if !valid_xy(*p) {
            return None;
        }
        min_x = min_x.min(p[0]);
        min_y = min_y.min(p[1]);
        max_x = max_x.max(p[0]);
        max_y = max_y.max(p[1]);
    }
    if min_x.is_finite() && min_y.is_finite() && max_x.is_finite() && max_y.is_finite() {
        Some([min_x, min_y, max_x, max_y])
    } else {
        None
    }
}

pub(super) fn intersect_opt_rect(a: Option<[f64; 4]>, b: [f64; 4]) -> [f64; 4] {
    match a {
        Some(r) => [r[0].max(b[0]), r[1].max(b[1]), r[2].min(b[2]), r[3].min(b[3])],
        None => b,
    }
}

pub(super) fn point_in_polygon(p: [f64; 2], poly: &[[f64; 2]]) -> bool {
    if poly.len() < 3 {
        return false;
    }
    let mut inside = false;
    let mut j = poly.len() - 1;
    for i in 0..poly.len() {
        let a = poly[j];
        let b = poly[i];
        if ((a[1] > p[1]) != (b[1] > p[1]))
            && (p[0] < (b[0] - a[0]) * (p[1] - a[1]) / (b[1] - a[1]) + a[0])
        {
            inside = !inside;
        }
        j = i;
    }
    inside
}

pub(super) fn triangle_intersects_polygon(a: [f64; 2], b: [f64; 2], c: [f64; 2], poly: &[[f64; 2]]) -> bool {
    if point_in_polygon(a, poly) || point_in_polygon(b, poly) || point_in_polygon(c, poly) {
        return true;
    }
    let centroid = [(a[0] + b[0] + c[0]) / 3.0, (a[1] + b[1] + c[1]) / 3.0];
    if point_in_polygon(centroid, poly) {
        return true;
    }
    poly.iter().any(|&p| point_in_tri(p, a, b, c))
}

pub(super) fn clip_param_spans_to_polygon(
    p0: [f64; 2],
    p1: [f64; 2],
    spans: Vec<(f64, f64)>,
    poly: &[[f64; 2]],
) -> Vec<(f64, f64)> {
    if poly.len() < 3 || spans.is_empty() {
        return Vec::new();
    }
    let dx = p1[0] - p0[0];
    let dy = p1[1] - p0[1];
    let mut ts = Vec::with_capacity(poly.len() + 2);
    let mut all_kept = Vec::new();
    for (s0, s1) in spans {
        ts.clear();
        ts.push(s0);
        ts.push(s1);
        for i in 0..poly.len() {
            let a = poly[i];
            let b = poly[(i + 1) % poly.len()];
            let ex = b[0] - a[0];
            let ey = b[1] - a[1];
            let denom = dx * ey - dy * ex;
            if denom.abs() < 1e-12 {
                continue;
            }
            let rx = a[0] - p0[0];
            let ry = a[1] - p0[1];
            let t = (rx * ey - ry * ex) / denom;
            let u = (rx * dy - ry * dx) / denom;
            if t > s0 + 1e-9 && t < s1 - 1e-9 && u >= -1e-9 && u <= 1.0 + 1e-9 {
                ts.push(t);
            }
        }
        ts.sort_by(|x, y| x.total_cmp(y));
        for w in ts.windows(2) {
            let (t0, t1) = (w[0], w[1]);
            if t1 - t0 <= 1e-9 {
                continue;
            }
            let mid_t = (t0 + t1) * 0.5;
            let mid = [p0[0] + dx * mid_t, p0[1] + dy * mid_t];
            if point_in_polygon(mid, poly) {
                all_kept.push((t0, t1));
            }
        }
    }
    all_kept
}


pub(super) fn shoelace_area_from_segments(segments: &[RawSegment]) -> f64 {
    if segments.len() < 3 {
        return 0.0;
    }
    let mut sum = 0.0;
    for seg in segments {
        sum += seg.p0[0] * seg.p1[1] - seg.p1[0] * seg.p0[1];
    }
    (sum * 0.5).abs()
}

pub(super) fn polygon_signed_area(pts: &[[f64; 2]]) -> f64 {
    if pts.len() < 3 {
        return 0.0;
    }
    let mut sum = 0.0;
    for i in 0..pts.len() {
        let j = (i + 1) % pts.len();
        sum += pts[i][0] * pts[j][1] - pts[j][0] * pts[i][1];
    }
    sum * 0.5
}

pub(super) fn grid_cell(x: f64, y: f64, min_x: f64, min_y: f64, width: f64, height: f64) -> usize {
    let nx = ((x - min_x) / width).clamp(0.0, 0.999999);
    let ny = ((y - min_y) / height).clamp(0.0, 0.999999);
    let gx = (nx * SPATIAL_GRID_DIM as f64) as usize;
    let gy = (ny * SPATIAL_GRID_DIM as f64) as usize;
    gy.min(SPATIAL_GRID_DIM - 1) * SPATIAL_GRID_DIM + gx.min(SPATIAL_GRID_DIM - 1)
}

pub(super) fn valid_xy(p: [f64; 2]) -> bool {
    p[0].is_finite() && p[1].is_finite() && p[0].abs() < 1e15 && p[1].abs() < 1e15
}

pub(super) fn safe_arbitrary_axis(normal: Vector3) -> Matrix3 {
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

pub(super) fn adaptive_arc_steps(radius: f64, sweep_rad: f64) -> usize {
    let frac = (sweep_rad.abs() / TAU).clamp(0.05, 1.0);
    let base = if radius > 100.0 { 64.0 } else { 40.0 };
    ((base * frac).ceil() as usize).clamp(8, 96)
}

pub(super) fn effective_child_layer(common: &EntityCommon, parent_layer: &str) -> String {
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

pub(super) fn effective_child_color(common: &EntityCommon, layer_color: Color, parent_color: Color) -> Color {
    crate::color_resolve::effective_color(common.color, layer_color, parent_color)
}

pub(super) fn clip_segment(p0: [f64; 2], p1: [f64; 2], rect: [f64; 4]) -> Option<([f64; 2], [f64; 2])> {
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

pub(super) fn evaluate_bspline(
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
    let mut d = vec![Vector3::ZERO; p + 1];
    let mut w = vec![1.0f64; p + 1];
    for step in 0..=samples {
        let mut u = u_min + span_u * (step as f64 / samples as f64);
        if step == samples {
            u = u_max - 1e-12;
        }
        let span = find_knot_span(n - 1, p, u, &clamped_knots);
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

pub(super) fn find_knot_span(n_last: usize, p: usize, u: f64, knots: &[f64]) -> usize {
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

pub(super) fn boundary_path_points(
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
    pts.retain(|p| p[0].is_finite() && p[1].is_finite());
    pts.dedup_by(|a, b| (a[0] - b[0]).abs() < 1e-7 && (a[1] - b[1]).abs() < 1e-7);
    if pts.len() > 2
        && (pts[0][0] - pts.last().unwrap()[0]).abs() < 1e-7
        && (pts[0][1] - pts.last().unwrap()[1]).abs() < 1e-7
    {
        pts.pop();
    }
    pts
}

pub(super) fn sample_bulge_segment(x1: f64, y1: f64, x2: f64, y2: f64, bulge: f64) -> Vec<Vector2> {
    if !x1.is_finite() || !y1.is_finite() || !x2.is_finite() || !y2.is_finite() || !bulge.is_finite() {
        return Vec::new();
    }
    let dx = x2 - x1;
    let dy = y2 - y1;
    let d = dx.hypot(dy);
    if !d.is_finite() || d < 1e-10 {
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

pub(super) fn ear_clip_polygon(pts: &[[f64; 2]]) -> Vec<[f64; 2]> {
    if pts.len() < 3 {
        return Vec::new();
    }
    let area: f64 = (0..pts.len())
        .map(|i| {
            let j = (i + 1) % pts.len();
            pts[i][0] * pts[j][1] - pts[j][0] * pts[i][1]
        })
        .sum();
    if !area.is_finite() || area.abs() < 1e-12 {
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

pub(super) fn point_in_tri(p: [f64; 2], a: [f64; 2], b: [f64; 2], c: [f64; 2]) -> bool {
    let cross = |o: [f64; 2], u: [f64; 2], v: [f64; 2]| {
        (u[0] - o[0]) * (v[1] - o[1]) - (u[1] - o[1]) * (v[0] - o[0])
    };
    cross(a, b, p) >= 0.0 && cross(b, c, p) >= 0.0 && cross(c, a, p) >= 0.0
}

pub(super) fn resolve_linetype_pattern(entity_linetype: &str, layer_linetype: &str) -> u16 {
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

pub(super) fn resolve_lineweight_code(entity_lw: LineWeight, layer_lw: LineWeight) -> u16 {
    let effective = match entity_lw {
        LineWeight::ByLayer | LineWeight::ByBlock => layer_lw,
        other => other,
    };
    match effective {
        LineWeight::Value(v) if v > 0 => ((v as f64 / 5.0).round() as u16).clamp(1, 45),
        _ => 0,
    }
}

pub(super) fn wrap_cleaned_text(text: &str, max_chars: usize) -> String {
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


pub(super) fn hatch_net_area(rings: &[Vec<[f64; 2]>], style: HatchStyleType) -> (f64, Vec<usize>) {
    let mut net = 0.0;
    let mut depths = Vec::with_capacity(rings.len());
    for (i, ring) in rings.iter().enumerate() {
        let [x,y] = ring[0];
        let mut depth = 0;
        for (j, other) in rings.iter().enumerate() {
            if i == j { continue; }
            let mut inside = false;
            for (a,b) in other.iter().zip(other.iter().cycle().skip(1)) {
                if (a[1] > y) != (b[1] > y) && x-a[0] < (b[0]-a[0])*(y-a[1])/(b[1]-a[1]) {
                    inside = !inside;
                }
            }
            depth += usize::from(inside);
        }
        depths.push(depth);
        if (style == HatchStyleType::Outer && depth > 1) ||
           (style == HatchStyleType::Ignore && depth > 0) { continue; }
        let area = polygon_signed_area(ring).abs();
        net += if depth % 2 == 0 { area } else { -area };
    }
    (net.max(0.0), depths)
}

// Bound both the scratch space and repeated edge scans. Stream output so a
// caller hitting its triangle limit never materializes the remaining bands.
pub(super) fn hatch_bands(
    rings: &[Vec<[f64; 2]>],
    work: &mut usize,
    cancellation: &SkCadCancellation,
    mut emit: impl FnMut([[f64; 2]; 3]) -> bool,
) -> bool {
    cancellation.checkpoint();
    let n = rings.iter().fold(0usize, |sum, ring| sum.saturating_add(ring.len()));
    if n < 3 { return false; }
    let scan_cost = n.saturating_mul(n.ilog2() as usize + 1);
    if scan_cost > *work { return false; }
    *work -= scan_cost;
    let mut ys = Vec::with_capacity(n);
    for (i, p) in rings.iter().flatten().enumerate() {
        if i % 256 == 0 { cancellation.checkpoint(); }
        if !valid_xy(*p) { return false; }
        ys.push(p[1]);
    }
    ys.sort_unstable_by(f64::total_cmp);
    ys.dedup();
    let band_cost = scan_cost.saturating_mul(ys.len().saturating_sub(1));
    if band_cost > *work { return false; }
    *work -= band_cost;
    for pair in ys.windows(2) {
        cancellation.checkpoint();
        let (low, high) = (pair[0], pair[1]);
        let mut edges = Vec::new();
        for ring in rings {
            for (i, (a,b)) in ring.iter().zip(ring.iter().cycle().skip(1)).enumerate() {
                if i % 256 == 0 { cancellation.checkpoint(); }
                if a[1].min(b[1]) > low || a[1].max(b[1]) < high { continue; }
                let x = |y| a[0] + (b[0]-a[0])*(y-a[1])/(b[1]-a[1]);
                edges.push([[x(low),low],[x(high),high]]);
            }
        }
        edges.sort_by(|a,b| (a[0][0]+a[1][0]).total_cmp(&(b[0][0]+b[1][0])));
        for q in edges.chunks_exact(2) {
            if !emit([q[0][0],q[1][0],q[1][1]]) || !emit([q[1][1],q[0][1],q[0][0]]) {
                return false;
            }
        }
    }
    true
}

