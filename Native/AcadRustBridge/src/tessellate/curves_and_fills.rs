use super::*;

impl<'a> LayoutCollector<'a> {
    pub(super) fn collect_line(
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

    pub(super) fn collect_arc(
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
        let delta = arc.end_angle - arc.start_angle;
        if !delta.is_finite() || delta == 0.0 {
            return;
        }
        let start = arc.start_angle.rem_euclid(TAU);
        let remainder = delta.rem_euclid(TAU);
        let sweep = if remainder == 0.0 { TAU } else { remainder };
        let steps = adaptive_arc_steps(arc.radius, sweep);
        let basis = safe_arbitrary_axis(arc.normal);
        let c_w = transform.apply(basis * arc.center);
        let point = |angle: f64| {
            let local = arc.center + Vector3::new(arc.radius * angle.cos(), arc.radius * angle.sin(), 0.0);
            transform.apply(basis * local)
        };
        let p_start = point(start);
        let scaled_r = (p_start.x - c_w.x).hypot(p_start.y - c_w.y);
        self.update_active_entity_geometry(
            layer_idx,
            false,
            0.0,
            scaled_r,
            Some(scaled_r * sweep.abs()),
        );
        let mut prev = p_start;
        for i in 1..=steps {
            let t = i as f64 / steps as f64;
            let next = point(start + sweep * t);
            self.push_segment([prev.x, prev.y], [next.x, next.y], dark, light, layer_idx);
            prev = next;
        }
    }

    pub(super) fn collect_circle(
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
        let c_w = transform.apply(basis * circle.center);
        let first_local = circle.center + Vector3::new(circle.radius, 0.0, 0.0);
        let first_w = transform.apply(basis * first_local);
        let scaled_r = (first_w.x - c_w.x).hypot(first_w.y - c_w.y);
        self.update_active_entity_geometry(
            layer_idx,
            true,
            std::f64::consts::PI * scaled_r * scaled_r,
            scaled_r,
            Some(TAU * scaled_r),
        );
        let mut prev = first_w;
        for i in 1..=steps {
            let angle = TAU * (i as f64 / steps as f64);
            let local = circle.center
                + Vector3::new(circle.radius * angle.cos(), circle.radius * angle.sin(), 0.0);
            let next = transform.apply(basis * local);
            self.push_segment([prev.x, prev.y], [next.x, next.y], dark, light, layer_idx);
            prev = next;
        }
    }

    pub(super) fn collect_ellipse(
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
        let cross = normal.cross(&major_dir);
        if cross.length_squared() <= 1e-12 {
            return;
        }
        let minor_dir = cross.normalize();
        if !ellipse.minor_axis_ratio.is_finite() || ellipse.minor_axis_ratio <= 0.0 {
            return;
        }
        let minor_axis = minor_dir * (major_len * ellipse.minor_axis_ratio);

        let delta = ellipse.end_parameter - ellipse.start_parameter;
        if !delta.is_finite() {
            self.unsupported_entity_count = self.unsupported_entity_count.saturating_add(1);
            return;
        }
        // Reduce once: adding TAU repeatedly can stop changing a large negative value.
        let start = ellipse.start_parameter.rem_euclid(TAU);
        let remainder = delta.rem_euclid(TAU);
        let sweep = if delta.abs() <= 1e-9 || remainder == 0.0 { TAU } else { remainder };
        let steps = adaptive_arc_steps(major_len, sweep.abs().min(TAU));
        let eval = |param: f64| -> Vector3 {
            transform.apply(
                ellipse.center + ellipse.major_axis * param.cos() + minor_axis * param.sin(),
            )
        };
        let closed = (sweep.abs() - TAU).abs() <= 1e-9;
        // Project the transformed axes onto the drawing plane, including mirrored inserts.
        let area = if closed {
            let center = transform.apply(ellipse.center);
            let u = transform.apply(ellipse.center + ellipse.major_axis) - center;
            let v = transform.apply(ellipse.center + minor_axis) - center;
            std::f64::consts::PI * (u.x * v.y - u.y * v.x).abs()
        } else {
            0.0
        };
        self.update_active_entity_geometry(layer_idx, closed, area, 0.0, None);
        let mut prev = eval(start);
        for i in 1..=steps {
            let param = start + sweep * (i as f64 / steps as f64);
            let next = eval(param);
            self.push_segment([prev.x, prev.y], [next.x, next.y], dark, light, layer_idx);
            prev = next;
        }
    }

    fn finish_polyline(&mut self, layer_idx: u16, closed: bool, seg_start: usize) {
        // The renderer may have removed whole edges or emitted disconnected
        // spans. Such output is not a reliable boundary for a measurement.
        let complete = closed && self.clip_rect.is_none() && self.clip_polys.is_empty()
            && self.segments.len() < self.max_lines;
        let area = if complete {
            shoelace_area_from_segments(&self.segments[seg_start..])
        } else {
            0.0
        };
        self.update_active_entity_geometry(layer_idx, complete, area, 0.0, None);
    }

    pub(super) fn collect_lwpolyline(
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
        let seg_start = self.segments.len();
        let has_const_w = pl.constant_width.is_finite() && pl.constant_width > 1e-6;
        for i in 0..seg_count {
            let v1 = &pl.vertices[i];
            let v2 = &pl.vertices[(i + 1) % n];
            let w0 = if has_const_w { pl.constant_width } else { v1.start_width };
            let w1 = if has_const_w { pl.constant_width } else { v1.end_width };
            self.emit_ocs_bulge_segment_wide(
                v1.location.x,
                v1.location.y,
                v2.location.x,
                v2.location.y,
                pl.elevation,
                v1.bulge,
                w0,
                w1,
                basis,
                transform,
                dark,
                light,
                layer_idx,
            );
        }
        self.finish_polyline(layer_idx, pl.is_closed, seg_start);
    }

    pub(super) fn collect_polyline2d(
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
        let is_closed = pl.flags.is_closed();
        let seg_count = if is_closed { n } else { n - 1 };
        let seg_start = self.segments.len();
        for i in 0..seg_count {
            let v1 = &pl.vertices[i];
            let v2 = &pl.vertices[(i + 1) % n];
            let z = if pl.elevation != 0.0 {
                pl.elevation
            } else {
                v1.location.z
            };
            self.emit_ocs_bulge_segment_wide(
                v1.location.x,
                v1.location.y,
                v2.location.x,
                v2.location.y,
                z,
                v1.bulge,
                v1.start_width,
                v1.end_width,
                basis,
                transform,
                dark,
                light,
                layer_idx,
            );
        }
        self.finish_polyline(layer_idx, is_closed, seg_start);
    }

    pub(super) fn collect_polyline(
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
        let is_closed = pl.flags.is_closed();
        let seg_count = if is_closed { n } else { n - 1 };
        let seg_start = self.segments.len();
        for i in 0..seg_count {
            let a = transform.apply(pl.vertices[i].location);
            let b = transform.apply(pl.vertices[(i + 1) % n].location);
            self.push_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
        }
        self.finish_polyline(layer_idx, is_closed, seg_start);
    }

    pub(super) fn collect_polyline3d(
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
    pub(super) fn push_wide_quad(
        &mut self,
        p0: [f64; 2],
        p1: [f64; 2],
        w0: f64,
        w1: f64,
        dark: u32,
        light: u32,
        layer_idx: u16,
    ) {
        let dx = p1[0] - p0[0];
        let dy = p1[1] - p0[1];
        let len = dx.hypot(dy);
        if !len.is_finite() || len <= 1e-8 {
            return;
        }
        let hw0 = (w0.abs() * 0.5).min(1e6);
        let hw1 = (w1.abs() * 0.5).min(1e6);
        if hw0 <= 1e-6 && hw1 <= 1e-6 {
            return;
        }
        let px = -dy / len;
        let py = dx / len;
        let a = [p0[0] - px * hw0, p0[1] - py * hw0];
        let b = [p0[0] + px * hw0, p0[1] + py * hw0];
        let c = [p1[0] + px * hw1, p1[1] + py * hw1];
        let d = [p1[0] - px * hw1, p1[1] - py * hw1];
        self.push_triangle(a, b, c, dark, light, layer_idx);
        self.push_triangle(a, c, d, dark, light, layer_idx);
    }

    #[allow(clippy::too_many_arguments)]
    pub(super) fn emit_ocs_bulge_segment_wide(
        &mut self,
        x1: f64,
        y1: f64,
        x2: f64,
        y2: f64,
        elev: f64,
        bulge: f64,
        start_w: f64,
        end_w: f64,
        basis: Matrix3,
        transform: &Transform,
        dark: u32,
        light: u32,
        layer_idx: u16,
    ) {
        let has_width = (start_w.is_finite() && start_w > 1e-6) || (end_w.is_finite() && end_w > 1e-6);
        let w_scale = if has_width {
            let p_ref = transform.apply(basis * Vector3::new(x1, y1, elev));
            let p_off = transform.apply(basis * Vector3::new(x1 + 1.0, y1, elev));
            let s = (p_off.x - p_ref.x).hypot(p_off.y - p_ref.y);
            if s.is_finite() && s > 1e-9 && s < 1e6 { s } else { 1.0 }
        } else {
            0.0
        };
        if bulge.abs() < 1e-8 {
            let p0 = transform.apply(basis * Vector3::new(x1, y1, elev));
            let p1 = transform.apply(basis * Vector3::new(x2, y2, elev));
            if has_width {
                self.push_wide_quad([p0.x, p0.y], [p1.x, p1.y], start_w * w_scale, end_w * w_scale, dark, light, layer_idx);
            }
            self.push_segment([p0.x, p0.y], [p1.x, p1.y], dark, light, layer_idx);
            return;
        }
        let pts = sample_bulge_segment(x1, y1, x2, y2, bulge);
        if pts.len() < 2 {
            return;
        }
        let seg_count = (pts.len() - 1) as f64;
        let mut prev = transform.apply(basis * Vector3::new(pts[0].x, pts[0].y, elev));
        for (idx, pt) in pts[1..].iter().enumerate() {
            let next = transform.apply(basis * Vector3::new(pt.x, pt.y, elev));
            if has_width {
                let t0 = idx as f64 / seg_count;
                let t1 = (idx + 1) as f64 / seg_count;
                let cw0 = (start_w + (end_w - start_w) * t0) * w_scale;
                let cw1 = (start_w + (end_w - start_w) * t1) * w_scale;
                self.push_wide_quad([prev.x, prev.y], [next.x, next.y], cw0, cw1, dark, light, layer_idx);
            }
            self.push_segment([prev.x, prev.y], [next.x, next.y], dark, light, layer_idx);
            prev = next;
        }
    }

    pub(super) fn collect_spline(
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

    pub(super) fn collect_solid(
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

    pub(super) fn collect_face3d(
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

    pub(super) fn collect_point(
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

    pub(super) fn collect_ray(
        &mut self,
        ray: &Ray,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) = self.resolve_props(&ray.common, parent_layer, parent_color);
        if ray.direction.length_squared() < 1e-12 {
            return;
        }
        let dir = ray.direction.normalize();
        let p0 = transform.apply(ray.base_point);
        let p1 = transform.apply(ray.base_point + dir * 1000.0);
        self.push_segment([p0.x, p0.y], [p1.x, p1.y], dark, light, layer_idx);
    }

    pub(super) fn collect_xline(
        &mut self,
        xline: &XLine,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) =
            self.resolve_props(&xline.common, parent_layer, parent_color);
        if xline.direction.length_squared() < 1e-12 {
            return;
        }
        let dir = xline.direction.normalize();
        let p0 = transform.apply(xline.base_point - dir * 1000.0);
        let p1 = transform.apply(xline.base_point + dir * 1000.0);
        self.push_segment([p0.x, p0.y], [p1.x, p1.y], dark, light, layer_idx);
    }


    fn emit_fill_bands(
        &mut self, rings: &[Vec<[f64; 2]>], dark: u32, light: u32, layer: u16, flags: u16,
    ) -> bool {
        let mut work = self.hatch_work_remaining;
        let complete = hatch_bands(rings, &mut work, self.cancellation, |[a, b, c]| {
            if self.at_budget() { return false; }
            self.push_triangle_flagged(a, b, c, dark, light, layer, flags);
            true
        });
        self.hatch_work_remaining = work;
        complete
    }

    pub(super) fn collect_wipeout(
        &mut self,
        wipeout: &Wipeout,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) =
            self.resolve_props(&wipeout.common, parent_layer, parent_color);
        let count = if wipeout.is_rectangular() { 4 } else { wipeout.clip_boundary_vertices.len() };
        if count < 2 { return; }
        if self.at_budget() || count > self.hatch_work_remaining {
            self.unsupported_entity_count = self.unsupported_entity_count.saturating_add(1);
            return;
        }
        self.hatch_work_remaining -= count;
        let pts = if wipeout.is_rectangular() {
            wipeout.corners().to_vec()
        } else {
            wipeout.world_boundary_vertices()
        };
        let mut world_pts = Vec::with_capacity(pts.len());
        for p in pts {
            self.cancellation.checkpoint();
            let w = transform.apply(p);
            world_pts.push([w.x, w.y]);
        }
        // A partial mask would hide an arbitrary subset of the drawing.
        if world_pts.len() >= 3 {
            let initial = self.triangles.len();
            let cost = world_pts.len().saturating_pow(3);
            let complete = if world_pts.len() <= MAX_SOLID_EARCLIP_VERTS && cost <= self.hatch_work_remaining {
                self.hatch_work_remaining -= cost;
                ear_clip_polygon(&world_pts).chunks_exact(3).all(|tri| {
                    if self.at_budget() { return false; }
                    self.push_triangle_flagged(tri[0], tri[1], tri[2], dark, light, layer_idx, 1);
                    true
                })
            } else {
                self.emit_fill_bands(std::slice::from_ref(&world_pts), dark, light, layer_idx, 1)
            };
            if !complete {
                self.triangles.truncate(initial);
                self.unsupported_entity_count = self.unsupported_entity_count.saturating_add(1);
            }
        }
        if wipeout.is_frame_visible() {
            for i in 0..world_pts.len() {
                if self.at_budget() { break; }
                let a = world_pts[i];
                let b = world_pts[(i + 1) % world_pts.len()];
                self.push_segment(a, b, dark, light, layer_idx);
            }
        }
    }

    pub(super) fn collect_mesh(
        &mut self,
        mesh: &Mesh,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) = self.resolve_props(&mesh.common, parent_layer, parent_color);
        for face in &mesh.faces {
            self.cancellation.checkpoint();
            if self.at_budget() {
                break;
            }
            let n = face.vertices.len();
            if n < 2 {
                continue;
            }
            for i in 0..n {
                if self.at_budget() {
                    return;
                }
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

    pub(super) fn collect_hatch(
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
                loop_polygons.push(pts);
            }
        }
        // Compute parity by nesting, independent of winding and drawing order.
        let n: usize = loop_polygons.iter().map(Vec::len).sum();
        let work = n.saturating_mul(loop_polygons.len());
        if work > self.hatch_work_remaining {
            self.unsupported_entity_count = self.unsupported_entity_count.saturating_add(1);
            return;
        }
        self.hatch_work_remaining -= work;
        let (area, depths) = hatch_net_area(&loop_polygons, hatch.style);
        self.update_active_entity_geometry(layer_idx, true, area, 0.0, None);
        let mut index = 0;
        loop_polygons.retain(|_| {
            let depth = depths[index];
            index += 1;
            match hatch.style {
                HatchStyleType::Normal => true,
                HatchStyleType::Outer => depth <= 1,
                HatchStyleType::Ignore => depth == 0,
            }
        });
        if hatch.is_solid && !loop_polygons.is_empty() {
            let pts = &loop_polygons[0];
            let cost = pts.len().saturating_pow(3);
            if loop_polygons.len() == 1 && pts.len() <= MAX_SOLID_EARCLIP_VERTS && cost <= self.hatch_work_remaining {
                self.hatch_work_remaining -= cost;
                for tri in ear_clip_polygon(pts).chunks_exact(3) {
                    if self.at_budget() { incomplete = true; break; }
                    self.push_triangle(tri[0], tri[1], tri[2], dark, light, layer_idx);
                }
            } else {
                // Horizontal bands preserve holes and handle detailed single-loop fills.
                incomplete |= !self.emit_fill_bands(&loop_polygons, dark, light, layer_idx, 0);
            }
        }
        if needs_pattern && !loop_polygons.is_empty() {
            let boundary = self.active_entity.take();
            incomplete |= !self.emit_hatch_pattern_lines(hatch, &loop_polygons, dark, light, layer_idx);
            self.active_entity = boundary;
        }
        if incomplete {
            self.unsupported_entity_count = self.unsupported_entity_count.saturating_add(1);
        }
    }

    pub(super) fn emit_hatch_pattern_lines(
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
                if !p[0].is_finite() || !p[1].is_finite() {
                    continue;
                }
                min_x = min_x.min(p[0]);
                min_y = min_y.min(p[1]);
                max_x = max_x.max(p[0]);
                max_y = max_y.max(p[1]);
            }
        }
        if !min_x.is_finite() || !max_x.is_finite() || !min_y.is_finite() || !max_y.is_finite() {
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
            let dashes = &pat_line.dash_lengths;
            if dashes.len() > self.hatch_work_remaining { return false; }
            self.hatch_work_remaining -= dashes.len();
            let mut dash_period = 0.0;
            let mut has_ink = false;
            for (idx, &dl) in dashes.iter().enumerate() {
                if idx % 256 == 0 { self.cancellation.checkpoint(); }
                dash_period += dl.abs();
                has_ink |= dl >= 0.0;
            }
            let use_dashes = !dashes.is_empty();
            if use_dashes && (!dash_period.is_finite() || dash_period <= 1e-5) {
                complete = false;
                continue;
            }
            if use_dashes && !has_ink { continue; }
            let mut ts: Vec<f64> = Vec::new();
            for k in start_k..=end_k {
                self.cancellation.checkpoint();
                let d = origin_proj + (k as f64) * step;
                ts.clear();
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
                            let t = ix * dir[0] + iy * dir[1];
                            if t.is_finite() {
                                ts.push(t);
                            }
                        }
                    }
                }
                ts.sort_by(f64::total_cmp);
                let row_origin_t = (pat_line.base_point.x + pat_line.offset.x * (k as f64)) * dir[0]
                    + (pat_line.base_point.y + pat_line.offset.y * (k as f64)) * dir[1];
                for pair in ts.chunks_exact(2) {
                    if self.at_budget() { return false; }
                    let (span_start, span_end) = (pair[0], pair[1]);
                    if !use_dashes || span_end - span_start <= 1e-9 {
                        let p0 = [normal[0] * d + dir[0] * span_start, normal[1] * d + dir[1] * span_start];
                        let p1 = [normal[0] * d + dir[0] * span_end, normal[1] * d + dir[1] * span_end];
                        self.push_segment(p0, p1, dark, light, layer_idx);
                    } else {
                        let mut phase = (span_start - row_origin_t).rem_euclid(dash_period);
                        if !phase.is_finite() { return false; }
                        let mut t_cur = span_start;
                        let mut emitted = 0usize;
                        let mut pattern_idx = 0usize;
                        let mut acc = 0.0f64;
                        for (idx, dl) in dashes.iter().enumerate() {
                            if idx % 256 == 0 { self.cancellation.checkpoint(); }
                            if self.hatch_work_remaining == 0 { return false; }
                            self.hatch_work_remaining -= 1;
                            let len = dl.abs();
                            if acc + len > phase || (len == 0.0 && phase == acc) {
                                pattern_idx = idx;
                                phase -= acc;
                                break;
                            }
                            acc += len;
                        }
                        while t_cur < span_end - 1e-9 && emitted < 64 {
                            // Gaps and dots consume work even when no geometry is emitted.
                            if self.at_budget() || self.hatch_work_remaining == 0 { return false; }
                            self.hatch_work_remaining -= 1;
                            let dl = dashes[pattern_idx];
                            let seg_full = dl.abs();
                            let seg_rem = (seg_full - phase).max(0.0);
                            phase = 0.0;
                            pattern_idx = (pattern_idx + 1) % dashes.len();
                            if seg_full == 0.0 {
                                // Dot element
                                if dl >= 0.0 {
                                    let dot_end = (t_cur + dash_period * 0.02).min(span_end);
                                    let p0 = [normal[0] * d + dir[0] * t_cur, normal[1] * d + dir[1] * t_cur];
                                    let p1 = [normal[0] * d + dir[0] * dot_end, normal[1] * d + dir[1] * dot_end];
                                    self.push_segment(p0, p1, dark, light, layer_idx);
                                    emitted += 1;
                                }
                                continue;
                            }
                            let t_next = (t_cur + seg_rem).min(span_end);
                            if t_next <= t_cur {
                                complete = false;
                                break;
                            }
                            if dl > 0.0 && t_next > t_cur + 1e-9 {
                                let p0 = [normal[0] * d + dir[0] * t_cur, normal[1] * d + dir[1] * t_cur];
                                let p1 = [normal[0] * d + dir[0] * t_next, normal[1] * d + dir[1] * t_next];
                                self.push_segment(p0, p1, dark, light, layer_idx);
                                emitted += 1;
                            }
                            t_cur = t_next;
                        }
                    }
                }
            }
        }
        complete
    }

    pub(super) fn collect_proxy_graphics(
        &mut self,
        common: &EntityCommon,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let raw_layer = if common.layer.is_empty() || common.layer == "0" {
            if parent_layer.is_empty() { "0" } else { parent_layer }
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
        let (layer_idx, layer_color, _, _) = self.layers.resolve_layer(layer_name, self.strings);
        let (_, dark, light) = self.resolve_props(common, parent_layer, parent_color);
        if self.frozen_layers.contains(&layer_idx) { return; }
        emit_proxy_graphics(
            self,
            common,
            transform,
            layer_idx,
            dark,
            light,
            layer_color,
            parent_color,
            ear_clip_polygon,
        );
    }
}
