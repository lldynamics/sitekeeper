use super::*;

fn scaled_text_height(height: f32, scale: f64) -> Option<f32> {
    let value = (height as f64 * scale) as f32;
    (value.is_finite() && value > 0.0).then_some(value)
}

fn dimension_label(template: &str, number: &str, budget: usize) -> Option<String> {
    let count = template.matches("<>").count();
    let bytes = (template.len() - 2 * count).checked_add(count.checked_mul(number.len())?)?;
    if bytes > budget {
        return None;
    }
    Some(template.replace("<>", number))
}

#[test]
fn transformed_height_and_dimension_expansion_respect_limits() {
    assert_eq!(scaled_text_height(1.5, 2.0), Some(3.0));
    assert_eq!(scaled_text_height(f32::MAX, 2.0), None);
    assert_eq!(scaled_text_height(f32::MIN_POSITIVE, 1e-80), None);
    assert_eq!(dimension_label("<>×<>", "123", 8).as_deref(), Some("123×123"));
    assert!(dimension_label("<>×<>", "123", 7).is_none());
    assert!(dimension_label(&"<>".repeat(100_000), &"9".repeat(300), 8_388_608).is_none());
}

impl<'a> LayoutCollector<'a> {
    pub(super) fn collect_text(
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

    pub(super) fn collect_mtext(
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
        let up_cross = normal_norm.cross(&dir_wcs);
        let up_dir = if up_cross.length_squared() > 1e-12 {
            up_cross.normalize()
        } else {
            basis * Vector3::UNIT_Y
        };
        let up_wcs = up_dir * mtext.height.abs();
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
            // wrap_cleaned_text uses half-width column units (ASCII=1, CJK=2), so divide by ~0.55*h.
            let approx = (mtext.rectangle_width / (scaled_height * 0.55)).floor();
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

    pub(super) fn collect_attribute(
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

    pub(super) fn collect_insert(
        &mut self,
        insert: &Insert,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
        depth: usize,
    ) {
        let next_layer = effective_child_layer(&insert.common, parent_layer);
        let (insert_layer_idx, _, _) = self.resolve_props(&insert.common, parent_layer, parent_color);
        let insert_layer_color = self
            .layers
            .colors
            .get(insert_layer_idx as usize)
            .copied()
            .unwrap_or(Color::Index(7));
        let next_color = effective_child_color(&insert.common, insert_layer_color, parent_color);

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

        let is_xref_block = block.flags.is_xref
            || block.flags.is_xref_overlay
            || !block.xref_path.is_empty();
        let insert_tf = insert.get_transform();
        if block.entity_handles.is_empty() {
            if is_xref_block {
                if let Some(xref_doc) = self.xrefs.docs.get(&block_key) {
                    let instance_tf = transform.compose(&insert_tf);
                    let xclip = resolve_insert_xclip(self.doc, insert, &instance_tf);
                    let prev_rect = self.clip_rect;
                    let pushed_poly = if let Some((xrect, xpoly)) = xclip {
                        self.clip_rect = Some(intersect_opt_rect(prev_rect, xrect));
                        if let Some(poly) = xpoly {
                            self.clip_polys.push(poly);
                            true
                        } else {
                            false
                        }
                    } else {
                        false
                    };
                    self.collect_resolved_xref(
                        &block.name,
                        xref_doc,
                        insert,
                        transform,
                        &next_layer,
                        next_color,
                        depth,
                    );
                    if pushed_poly {
                        self.clip_polys.pop();
                    }
                    self.clip_rect = prev_rect;
                }
            }
            return;
        }

        let base_offset = Transform::from_translation(block.base_point * -1.0);
        let cols = insert.column_count.max(1).min(200) as usize;
        let rows = insert.row_count.max(1).min(200) as usize;
        let has_xclip = insert.common.xdictionary_handle.is_some();
        let is_named_user_block = !insert.block_name.is_empty()
            && !insert.block_name.starts_with('*')
            && !block.flags.anonymous
            && !is_xref_block;
        let is_compact_symbol = is_named_user_block
            && block.entity_handles.len() <= 64
            && self.active_entity.is_none();
        let sorted_handles_opt: Option<Vec<Handle>> = self
            .sort_tables
            .and_then(|tables| tables.get(&block.handle))
            .map(|order| {
                let mut handles = block.entity_handles.clone();
                handles.sort_by_key(|h| order.get(h).copied().unwrap_or(h.value()));
                handles
            });
        let block_handles: &[Handle] = sorted_handles_opt
            .as_deref()
            .unwrap_or(&block.entity_handles);
        let can_use_block_cache = self.clip_rect.is_none()
            && self.clip_polys.is_empty()
            && !has_xclip
            && self.frozen_layers.is_empty()
            && self.layer_prefix.is_none()
            && self.active_entity.is_none()
            && (4..=256).contains(&block_handles.len())
            && !block_handles.iter().any(|h| {
                matches!(self.doc.get_entity(*h), Some(EntityType::Insert(_)))
            });

        self.active_blocks.push(block_key.clone());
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
                let instance_tf = transform.compose(&insert_tf).compose(&array_offset);
                let combined = instance_tf.compose(&base_offset);

                let seg_start = self.segments.len();
                let tri_start = self.triangles.len();
                let text_start = self.texts.len();
                let entity_scope = if is_compact_symbol {
                    self.begin_entity(
                        SkCadEntityKind::BlockInsert,
                        Some(insert.block_name.clone()),
                    )
                } else {
                    None
                };
                let prev_enclosing = if is_named_user_block && self.enclosing_block_name.is_none() {
                    self.enclosing_block_name.replace(insert.block_name.clone())
                } else {
                    None
                };
                let set_enclosing = is_named_user_block && prev_enclosing.is_none()
                    && self.enclosing_block_name.as_deref() == Some(insert.block_name.as_str());

                let prev_rect = self.clip_rect;
                let pushed_xclip_poly = if has_xclip {
                    if let Some((xrect, xpoly)) = resolve_insert_xclip(self.doc, insert, &instance_tf) {
                        self.clip_rect = Some(intersect_opt_rect(prev_rect, xrect));
                        if let Some(poly) = xpoly {
                            self.clip_polys.push(poly);
                            true
                        } else {
                            false
                        }
                    } else {
                        false
                    }
                } else {
                    false
                };

                // Local cache replay transforms a single aggregate only. Keep child
                // metadata in world space when a block exposes individual entities.
                let rigid = if can_use_block_cache && entity_scope.is_some() {
                    uniform_rigid_scale(&instance_tf)
                } else {
                    None
                };
                let cache_key = if rigid.is_some() {
                    Some((block_key.clone(), next_layer.to_uppercase(), block_color_key(next_color)))
                } else {
                    None
                };

                if let (Some((scale, rot)), Some(key)) = (rigid, cache_key.as_ref()) {
                    if let Some(cached) = self.block_cache.get(key) {
                        // Replay cached local geometry directly without re-tessellating children.
                        let entity_index = entity_scope.unwrap_or(u32::MAX);
                        let mut c_meta_min_x = f64::INFINITY;
                        let mut c_meta_min_y = f64::INFINITY;
                        let mut c_meta_max_x = f64::NEG_INFINITY;
                        let mut c_meta_max_y = f64::NEG_INFINITY;
                        let mut c_total_len = 0.0;
                        let mut has_bounds = false;
                        for s in &cached.segments {
                            if self.segments.len() >= self.max_lines {
                                break;
                            }
                            let p0 = transform_xy(&instance_tf, s.p0);
                            let p1 = transform_xy(&instance_tf, s.p1);
                            if !valid_xy(p0) || !valid_xy(p1) {
                                continue;
                            }
                            let seg_len = (p1[0] - p0[0]).hypot(p1[1] - p0[1]);
                            if entity_scope.is_some() {
                                c_meta_min_x = c_meta_min_x.min(p0[0]).min(p1[0]);
                                c_meta_min_y = c_meta_min_y.min(p0[1]).min(p1[1]);
                                c_meta_max_x = c_meta_max_x.max(p0[0]).max(p1[0]);
                                c_meta_max_y = c_meta_max_y.max(p0[1]).max(p1[1]);
                                c_total_len += seg_len;
                                has_bounds = true;
                            }
                            self.segments.push(RawSegment {
                                p0,
                                p1,
                                color_dark: s.color_dark,
                                color_light: s.color_light,
                                layer_index: s.layer_index,
                                flags: s.flags,
                                entity_index,
                                dash_offset: s.dash_offset * scale,
                                dash_period: if s.dash_period > 0.0 {
                                    (s.dash_period as f64 * scale) as f32
                                } else {
                                    0.0
                                },
                            });
                        }
                        for v in cached.triangles.chunks_exact(3) {
                            if self.triangles.len() + 3 > self.max_tris.saturating_mul(3) {
                                break;
                            }
                            let a = transform_xy(&instance_tf, v[0].p);
                            let b = transform_xy(&instance_tf, v[1].p);
                            let c = transform_xy(&instance_tf, v[2].p);
                            if !valid_xy(a) || !valid_xy(b) || !valid_xy(c) {
                                continue;
                            }
                            self.triangles.push(RawTriVertex { p: a, ..v[0] });
                            self.triangles.push(RawTriVertex { p: b, ..v[1] });
                            self.triangles.push(RawTriVertex { p: c, ..v[2] });
                        }
                        for t in &cached.texts {
                            if self.texts.len() >= self.max_texts || t.text.len() > self.text_bytes_left {
                                continue;
                            }
                            let pos = transform_xy(&instance_tf, t.pos);
                            if !valid_xy(pos) {
                                continue;
                            }
                            let Some(height) = scaled_text_height(t.height, scale) else { continue };
                            self.text_bytes_left -= t.text.len();
                            self.texts.push(RawText {
                                pos,
                                height,
                                rotation_rad: t.rotation_rad + rot as f32,
                                width_factor: t.width_factor,
                                text: t.text.clone(),
                                color_dark: t.color_dark,
                                color_light: t.color_light,
                                layer_index: t.layer_index,
                                h_align: t.h_align,
                                v_align: t.v_align,
                            });
                        }
                        if let Some(eid) = entity_scope {
                            if let Some(meta) = self.entities.get_mut(eid as usize) {
                                meta.layer_index = insert_layer_idx;
                                meta.is_closed = cached.is_closed;
                                meta.area = cached.area * scale * scale;
                                meta.radius = cached.radius * scale;
                                meta.override_length = cached.override_length.map(|length| length * scale).filter(|v| v.is_finite());
                                if has_bounds {
                                    meta.min_x = c_meta_min_x;
                                    meta.min_y = c_meta_min_y;
                                    meta.max_x = c_meta_max_x;
                                    meta.max_y = c_meta_max_y;
                                    meta.total_length = c_total_len;
                                    meta.has_bounds = true;
                                }
                            }
                        }
                    } else {
                        let entities_before = self.entities.len();
                        for handle in block_handles {
                            if self.at_budget() {
                                break;
                            }
                            if let Some(child) = self.doc.get_entity(*handle) {
                                self.collect_block_child(child, &base_offset, &next_layer, next_color, depth + 1);
                            }
                        }
                        let seg_count = self.segments.len() - seg_start;
                        let tri_count = self.triangles.len() - tri_start;
                        let text_count = self.texts.len() - text_start;
                        if !self.at_budget()
                            && self.block_cache.len() < 512
                            && seg_count <= 2048
                            && tri_count <= 4096
                            && text_count <= 64
                            && self.entities.len() == entities_before
                        {
                            let (is_closed, area, radius) = entity_scope
                                .and_then(|eid| self.entities.get(eid as usize))
                                .map(|m| (m.is_closed, m.area, m.radius))
                                .unwrap_or((false, 0.0, 0.0));
                            self.block_cache.insert(
                                key.clone(),
                                CachedBlockGeometry {
                                    segments: self.segments[seg_start..].to_vec(),
                                    triangles: self.triangles[tri_start..].to_vec(),
                                    texts: self.texts[text_start..].to_vec(),
                                    is_closed,
                                    area,
                                    radius,
                                    override_length: entity_scope.and_then(|id| self.entities.get(id as usize))
                                        .and_then(|m| m.override_length),
                                },
                            );
                        }
                        // Transform the newly emitted local geometry into world space in place.
                        let mut c_meta_min_x = f64::INFINITY;
                        let mut c_meta_min_y = f64::INFINITY;
                        let mut c_meta_max_x = f64::NEG_INFINITY;
                        let mut c_meta_max_y = f64::NEG_INFINITY;
                        let mut c_total_len = 0.0;
                        let mut has_bounds = false;
                        let mut keep = seg_start;
                        for i in seg_start..self.segments.len() {
                            let s = &mut self.segments[i];
                            s.p0 = transform_xy(&instance_tf, s.p0);
                            s.p1 = transform_xy(&instance_tf, s.p1);
                            s.dash_offset *= scale;
                            if s.dash_period > 0.0 {
                                s.dash_period = (s.dash_period as f64 * scale) as f32;
                            }
                            if valid_xy(s.p0) && valid_xy(s.p1) {
                                c_meta_min_x = c_meta_min_x.min(s.p0[0]).min(s.p1[0]);
                                c_meta_min_y = c_meta_min_y.min(s.p0[1]).min(s.p1[1]);
                                c_meta_max_x = c_meta_max_x.max(s.p0[0]).max(s.p1[0]);
                                c_meta_max_y = c_meta_max_y.max(s.p0[1]).max(s.p1[1]);
                                c_total_len += (s.p1[0] - s.p0[0]).hypot(s.p1[1] - s.p0[1]);
                                has_bounds = true;
                                self.segments.swap(keep, i);
                                keep += 1;
                            }
                        }
                        self.segments.truncate(keep);
                        let mut keep = tri_start;
                        for i in (tri_start..self.triangles.len()).step_by(3) {
                            let tri = &mut self.triangles[i..i + 3];
                            for v in tri.iter_mut() { v.p = transform_xy(&instance_tf, v.p); }
                            if tri.iter().all(|v| valid_xy(v.p)) {
                                for offset in 0..3 { self.triangles.swap(keep + offset, i + offset); }
                                keep += 3;
                            }
                        }
                        self.triangles.truncate(keep);
                        let mut keep = text_start;
                        for i in text_start..self.texts.len() {
                            let t = &mut self.texts[i];
                            t.pos = transform_xy(&instance_tf, t.pos);
                            if !valid_xy(t.pos) { continue; }
                            t.height = (t.height as f64 * scale) as f32;
                            t.rotation_rad += rot as f32;
                            self.texts.swap(keep, i);
                            keep += 1;
                        }
                        self.texts.truncate(keep);
                        if let Some(eid) = entity_scope {
                            if let Some(meta) = self.entities.get_mut(eid as usize) {
                                meta.layer_index = insert_layer_idx;
                                meta.area *= scale * scale;
                                meta.radius *= scale;
                                meta.override_length = meta.override_length
                                    .map(|length| length * scale).filter(|v| v.is_finite());
                                if has_bounds {
                                    meta.min_x = c_meta_min_x;
                                    meta.min_y = c_meta_min_y;
                                    meta.max_x = c_meta_max_x;
                                    meta.max_y = c_meta_max_y;
                                    meta.total_length = c_total_len;
                                    meta.has_bounds = true;
                                }
                            }
                        }
                    }
                } else {
                    for handle in block_handles {
                        if self.at_budget() {
                            break;
                        }
                        if let Some(child) = self.doc.get_entity(*handle) {
                            self.collect_block_child(child, &combined, &next_layer, next_color, depth + 1);
                        }
                    }
                }

                if pushed_xclip_poly {
                    self.clip_polys.pop();
                }
                self.clip_rect = prev_rect;

                if set_enclosing {
                    self.enclosing_block_name = prev_enclosing;
                }
                if let Some(eid) = entity_scope {
                    if let Some(meta) = self.entities.get_mut(eid as usize) {
                        meta.layer_index = insert_layer_idx;
                    }
                    self.finish_entity(entity_scope);
                }

                if is_named_user_block
                    && depth <= 1
                    && self.block_inserts.len() < MAX_BLOCK_INSERTS_PER_LAYOUT
                {
                    let origin_w = instance_tf.apply(Vector3::ZERO);
                    let pos = [origin_w.x, origin_w.y];
                    if valid_xy(pos) {
                        let (mut bmin_x, mut bmin_y, mut bmax_x, mut bmax_y) =
                            (pos[0], pos[1], pos[0], pos[1]);
                        for s in &self.segments[seg_start..] {
                            bmin_x = bmin_x.min(s.p0[0]).min(s.p1[0]);
                            bmin_y = bmin_y.min(s.p0[1]).min(s.p1[1]);
                            bmax_x = bmax_x.max(s.p0[0]).max(s.p1[0]);
                            bmax_y = bmax_y.max(s.p0[1]).max(s.p1[1]);
                        }
                        self.block_inserts.push(RawBlockInsert {
                            name: insert.block_name.clone(),
                            pos,
                            min_x: bmin_x,
                            min_y: bmin_y,
                            max_x: bmax_x,
                            max_y: bmax_y,
                            layer_index: insert_layer_idx,
                        });
                    }
                }
                if self.at_budget() {
                    break 'outer;
                }
            }
        }
        self.active_blocks.pop();
    }

    // A circle's analytical length belongs to that child, not to the whole insert
    // or dimension. Isolate both accumulators so nested blocks compose as well.
    fn collect_block_child(
        &mut self,
        child: &EntityType,
        transform: &Transform,
        layer: &str,
        color: Color,
        depth: usize,
    ) {
        let previous = self.active_entity.map(|id| {
            let meta = &mut self.entities[id as usize];
            let length = std::mem::take(&mut meta.total_length);
            (id as usize, length, meta.override_length.take().unwrap_or(length))
        });
        self.collect_entity(child, transform, layer, color, depth);
        if let Some((id, segments, measured)) = previous {
            let meta = &mut self.entities[id];
            meta.override_length = Some(measured + meta.override_length.unwrap_or(meta.total_length));
            meta.total_length += segments;
        }
    }

    #[allow(clippy::too_many_arguments)]
    pub(super) fn collect_resolved_xref(
        &mut self,
        xref_block_name: &str,
        xref_doc: &'a CadDocument,
        insert: &Insert,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
        depth: usize,
    ) {
        if self.layer_prefix.is_some() || depth >= MAX_INSERT_DEPTH {
            return;
        }
        self.layers
            .register_xref_layers(xref_block_name, xref_doc, self.strings);
        let insert_tf = insert.get_transform();
        let combined = transform.compose(&insert_tf);
        let empty_xrefs = ResolvedXrefs::default();
        let rem_lines = self.max_lines.saturating_sub(self.segments.len());
        let rem_tris = self
            .max_tris
            .saturating_sub(self.triangles.len() / 3);
        let rem_texts = self.max_texts.saturating_sub(self.texts.len());
        if rem_lines == 0 && rem_tris == 0 && rem_texts == 0 {
            return;
        }
        let mut sub = LayoutCollector::new_with_budget(
            xref_doc,
            &empty_xrefs,
            self.cancellation,
            self.layers,
            self.strings,
            rem_lines,
            rem_tris,
            rem_texts,
            self.hatch_work_remaining,
        );
        sub.text_bytes_left = self.text_bytes_left;
        sub.max_ops = self.max_ops.saturating_sub(self.visited_ops);
        sub.layer_prefix = Some(xref_block_name.to_string());
        sub.clip_rect = self.clip_rect;
        sub.clip_polys = self.clip_polys.clone();
        sub.frozen_layers = self.frozen_layers.clone();
        for entity in xref_doc.model_space_entities() {
            if sub.at_budget() {
                break;
            }
            sub.collect_entity(entity, &combined, parent_layer, parent_color, depth + 1);
        }
        self.text_bytes_left = sub.text_bytes_left;
        self.hatch_work_remaining = sub.hatch_work_remaining;
        self.visited_ops = self.visited_ops.saturating_add(sub.visited_ops);
        self.proxy_count = self.proxy_count.saturating_add(sub.proxy_count);
        self.unsupported_entity_count = self
            .unsupported_entity_count
            .saturating_add(sub.unsupported_entity_count);

        let entity_base = self.entities.len() as u32;
        let entity_space = MAX_ENTITIES_PER_LAYOUT.saturating_sub(self.entities.len());
        let added_entities = sub.entities.len().min(entity_space);
        self.entities.extend(sub.entities.into_iter().take(added_entities));
        for mut seg in sub.segments {
            if seg.entity_index != u32::MAX && (seg.entity_index as usize) < added_entities {
                seg.entity_index = entity_base.saturating_add(seg.entity_index);
            } else {
                seg.entity_index = u32::MAX;
            }
            self.segments.push(seg);
        }
        self.triangles.extend(sub.triangles);
        self.texts.extend(sub.texts);
        let bi_space = MAX_BLOCK_INSERTS_PER_LAYOUT.saturating_sub(self.block_inserts.len());
        self.block_inserts
            .extend(sub.block_inserts.into_iter().take(bi_space));
    }

    #[allow(clippy::too_many_arguments)]
    pub(super) fn push_arrowhead(
        &mut self,
        tip: [f64; 2],
        dir_from_tip: [f64; 2],
        size: f64,
        dark: u32,
        light: u32,
        layer_idx: u16,
    ) {
        if !valid_xy(tip) || !size.is_finite() || size <= 1e-6 {
            return;
        }
        let len = dir_from_tip[0].hypot(dir_from_tip[1]);
        if !len.is_finite() || len <= 1e-9 {
            return;
        }
        let ux = dir_from_tip[0] / len;
        let uy = dir_from_tip[1] / len;
        let nx = -uy;
        let ny = ux;
        let half_w = size * 0.28;
        let base_x = tip[0] + ux * size;
        let base_y = tip[1] + uy * size;
        self.push_triangle(
            tip,
            [base_x + nx * half_w, base_y + ny * half_w],
            [base_x - nx * half_w, base_y - ny * half_w],
            dark,
            light,
            layer_idx,
        );
    }

    pub(super) fn resolve_dim_metrics(&self, style_name: &str) -> (f64, f64, f64, f64) {
        self.doc
            .dim_styles
            .get(style_name)
            .or_else(|| self.doc.dim_styles.iter().next())
            .map(|ds| {
                let scale = if ds.dimscale.is_finite() && ds.dimscale > 0.0 {
                    ds.dimscale
                } else {
                    1.0
                };
                let txt = (if ds.dimtxt.is_finite() && ds.dimtxt > 0.0 {
                    ds.dimtxt
                } else {
                    2.5
                } * scale)
                    .max(2.5);
                let asz = (if ds.dimasz.is_finite() && ds.dimasz > 0.0 {
                    ds.dimasz
                } else {
                    0.18
                } * scale)
                    .max(txt * 0.65);
                let exe = if ds.dimexe.is_finite() && ds.dimexe > 0.0 {
                    ds.dimexe * scale
                } else {
                    0.0
                };
                let exo = if ds.dimexo.is_finite() && ds.dimexo > 0.0 {
                    ds.dimexo * scale
                } else {
                    0.0
                };
                (txt, asz, exe, exo)
            })
            .unwrap_or((2.5, 2.0, 0.0, 0.0))
    }

    pub(super) fn collect_dimension(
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
                    let (dim_layer_idx, _, _) =
                        self.resolve_props(&base.common, parent_layer, parent_color);
                    let dim_layer_color = self
                        .layers
                        .colors
                        .get(dim_layer_idx as usize)
                        .copied()
                        .unwrap_or(Color::Index(7));
                    let next_color =
                        effective_child_color(&base.common, dim_layer_color, parent_color);
                    self.active_blocks.push(block_key);
                    for handle in &block.entity_handles {
                        if self.at_budget() {
                            break;
                        }
                        if let Some(child) = self.doc.get_entity(*handle) {
                            self.collect_block_child(child, transform, &next_layer, next_color, depth + 1);
                        }
                    }
                    self.active_blocks.pop();
                    return;
                }
            }
        }
        // Fallback when dimension block was not cached in DXF/DWG
        let (layer_idx, dark, light) = self.resolve_props(&base.common, parent_layer, parent_color);
        let (txt_h, arrow_sz, exe, exo) = self.resolve_dim_metrics(&base.style_name);
        let measured = if base.actual_measurement.is_finite() && base.actual_measurement > 0.0 {
            base.actual_measurement
        } else {
            match dim {
                Dimension::Linear(d) => {
                    let u = [d.rotation.cos(), d.rotation.sin()];
                    ((d.second_point.x - d.first_point.x) * u[0]
                        + (d.second_point.y - d.first_point.y) * u[1])
                        .abs()
                }
                Dimension::Aligned(d) => {
                    (d.second_point.x - d.first_point.x).hypot(d.second_point.y - d.first_point.y)
                }
                Dimension::Radius(d) => {
                    (d.definition_point.x - d.angle_vertex.x)
                        .hypot(d.definition_point.y - d.angle_vertex.y)
                }
                Dimension::Diameter(d) => {
                    (d.definition_point.x - d.angle_vertex.x)
                        .hypot(d.definition_point.y - d.angle_vertex.y)
                }
                _ => base.actual_measurement.max(0.0),
            }
        };
        let formatted_num = if (measured - measured.round()).abs() < 1e-3 {
            format!("{:.0}", measured)
        } else {
            format!("{:.1}", measured)
        };
        let raw_override = base
            .user_text
            .as_deref()
            .filter(|s| !s.trim().is_empty())
            .or_else(|| if !base.text.trim().is_empty() { Some(base.text.as_str()) } else { None });
        let label = match raw_override {
            Some(tpl) => dimension_label(tpl, &formatted_num, self.text_bytes_left).unwrap_or_default(),
            None => match dim {
                Dimension::Radius(_) => format!("R{formatted_num}"),
                Dimension::Diameter(_) => format!("Ø{formatted_num}"),
                _ => formatted_num,
            },
        };

        let mut text_pos = transform.apply(base.text_middle_point);
        let mut text_rot = base.text_rotation;
        let emit_linear_or_aligned = |this: &mut Self,
                                      p_first: Vector3,
                                      p_second: Vector3,
                                      p_dim: Vector3,
                                      ux: f64,
                                      uy: f64|
         -> Option<(Vector3, f64)> {
            let nx = -uy;
            let ny = ux;
            let f_w = transform.apply(p_first);
            let s_w = transform.apply(p_second);
            let d_w = transform.apply(p_dim);
            let dir_w = transform.apply(Vector3::new(ux, uy, 0.0)) - transform.apply(Vector3::ZERO);
            let d_len = dir_w.x.hypot(dir_w.y);
            if d_len <= 1e-9 {
                return None;
            }
            let wu = [dir_w.x / d_len, dir_w.y / d_len];
            let wn = [-wu[1], wu[0]];
            let _ = (nx, ny);
            let line_v = (d_w.x - f_w.x) * wn[0] + (d_w.y - f_w.y) * wn[1];
            let df = (s_w.x - f_w.x) * wn[0] + (s_w.y - f_w.y) * wn[1];
            let foot1 = [
                f_w.x + wn[0] * line_v,
                f_w.y + wn[1] * line_v,
            ];
            let foot2 = [
                s_w.x + wn[0] * (line_v - df),
                s_w.y + wn[1] * (line_v - df),
            ];
            // Extension lines with EXO gap and EXE overshoot
            let ext1_sign = if line_v >= 0.0 { 1.0 } else { -1.0 };
            let ext2_sign = if (line_v - df) >= 0.0 { 1.0 } else { -1.0 };
            this.push_segment(
                [f_w.x + wn[0] * exo * ext1_sign, f_w.y + wn[1] * exo * ext1_sign],
                [foot1[0] + wn[0] * exe * ext1_sign, foot1[1] + wn[1] * exe * ext1_sign],
                dark,
                light,
                layer_idx,
            );
            this.push_segment(
                [s_w.x + wn[0] * exo * ext2_sign, s_w.y + wn[1] * exo * ext2_sign],
                [foot2[0] + wn[0] * exe * ext2_sign, foot2[1] + wn[1] * exe * ext2_sign],
                dark,
                light,
                layer_idx,
            );
            // Dimension line + arrowheads
            this.push_segment(foot1, foot2, dark, light, layer_idx);
            let span_vec = [foot2[0] - foot1[0], foot2[1] - foot1[1]];
            if span_vec[0].hypot(span_vec[1]) > arrow_sz * 1.5 {
                this.push_arrowhead(foot1, span_vec, arrow_sz, dark, light, layer_idx);
                this.push_arrowhead(foot2, [-span_vec[0], -span_vec[1]], arrow_sz, dark, light, layer_idx);
            }
            Some((
                Vector3::new(
                    (foot1[0] + foot2[0]) * 0.5 + wn[0] * (txt_h * 0.35),
                    (foot1[1] + foot2[1]) * 0.5 + wn[1] * (txt_h * 0.35),
                    0.0,
                ),
                wu[1].atan2(wu[0]),
            ))
        };

        match dim {
            Dimension::Linear(d) => {
                if let Some((mid, rot)) = emit_linear_or_aligned(
                    self,
                    d.first_point,
                    d.second_point,
                    d.definition_point,
                    d.rotation.cos(),
                    d.rotation.sin(),
                ) {
                    if !valid_xy([text_pos.x, text_pos.y])
                        || (text_pos.x == 0.0 && text_pos.y == 0.0)
                    {
                        text_pos = mid;
                        text_rot = rot;
                    }
                }
            }
            Dimension::Aligned(d) => {
                let dx = d.second_point.x - d.first_point.x;
                let dy = d.second_point.y - d.first_point.y;
                let len = dx.hypot(dy);
                if len > 1e-9 {
                    if let Some((mid, rot)) = emit_linear_or_aligned(
                        self,
                        d.first_point,
                        d.second_point,
                        d.definition_point,
                        dx / len,
                        dy / len,
                    ) {
                        if !valid_xy([text_pos.x, text_pos.y])
                            || (text_pos.x == 0.0 && text_pos.y == 0.0)
                        {
                            text_pos = mid;
                            text_rot = rot;
                        }
                    }
                }
            }
            Dimension::Radius(d) => {
                let c = transform.apply(d.angle_vertex);
                let p = transform.apply(d.definition_point);
                self.push_segment([c.x, c.y], [p.x, p.y], dark, light, layer_idx);
                self.push_arrowhead([p.x, p.y], [c.x - p.x, c.y - p.y], arrow_sz, dark, light, layer_idx);
                if text_pos.x == 0.0 && text_pos.y == 0.0 {
                    text_pos = Vector3::new((c.x + p.x) * 0.5, (c.y + p.y) * 0.5, 0.0);
                }
            }
            Dimension::Diameter(d) => {
                let a = transform.apply(d.angle_vertex);
                let b = transform.apply(d.definition_point);
                self.push_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
                self.push_arrowhead([a.x, a.y], [b.x - a.x, b.y - a.y], arrow_sz, dark, light, layer_idx);
                self.push_arrowhead([b.x, b.y], [a.x - b.x, a.y - b.y], arrow_sz, dark, light, layer_idx);
                if text_pos.x == 0.0 && text_pos.y == 0.0 {
                    text_pos = Vector3::new((a.x + b.x) * 0.5, (a.y + b.y) * 0.5, 0.0);
                }
            }
            _ => {
                let p0 = transform.apply(base.definition_point);
                let p1 = transform.apply(base.text_middle_point);
                self.push_segment([p0.x, p0.y], [p1.x, p1.y], dark, light, layer_idx);
                self.push_arrowhead([p0.x, p0.y], [p1.x - p0.x, p1.y - p0.y], arrow_sz, dark, light, layer_idx);
            }
        }
        self.push_text(
            [text_pos.x, text_pos.y],
            txt_h,
            text_rot,
            1.0,
            &label,
            dark,
            light,
            layer_idx,
            1,
            1,
        );
    }

    pub(super) fn collect_leader(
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
        let (_, style_asz, _, _) = self.resolve_dim_metrics(&leader.dimension_style);
        if leader.arrow_enabled {
            let tip = transform.apply(leader.vertices[0]);
            let next = transform.apply(leader.vertices[1]);
            let arrow_sz = if leader.arrow_size.is_finite() && leader.arrow_size > 0.0 {
                leader.arrow_size
            } else if style_asz > 0.0 {
                style_asz
            } else if leader.text_height.is_finite() && leader.text_height > 0.0 {
                leader.text_height * 0.8
            } else {
                2.0
            };
            self.push_arrowhead(
                [tip.x, tip.y],
                [next.x - tip.x, next.y - tip.y],
                arrow_sz,
                dark,
                light,
                layer_idx,
            );
        }
        if leader.hookline_enabled {
            let last_pt = *leader.vertices.last().unwrap();
            let dir_raw = if leader.horizontal_direction.length_squared() > 1e-12 {
                leader.horizontal_direction.normalize()
            } else {
                Vector3::UNIT_X
            };
            let hook_len = if leader.text_height.is_finite() && leader.text_height > 0.0 {
                leader.text_height * 1.2
            } else {
                style_asz.max(2.0)
            };
            let sign = if matches!(leader.hookline_direction, acadrust::entities::HooklineDirection::Opposite) {
                -1.0
            } else {
                1.0
            };
            let a = transform.apply(last_pt);
            let b = transform.apply(last_pt + dir_raw * (hook_len * sign));
            self.push_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
        }
    }

    pub(super) fn collect_multileader(
        &mut self,
        mleader: &MultiLeader,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
    ) {
        let (layer_idx, dark, light) =
            self.resolve_props(&mleader.common, parent_layer, parent_color);
        let text_h = if mleader.context.text_height.is_finite() && mleader.context.text_height > 0.0 {
            mleader.context.text_height
        } else {
            2.5
        };
        let arrow_sz = if mleader.context.arrowhead_size.is_finite() && mleader.context.arrowhead_size > 0.0 {
            mleader.context.arrowhead_size
        } else if mleader.arrowhead_size.is_finite() && mleader.arrowhead_size > 0.0 {
            mleader.arrowhead_size
        } else {
            text_h * 0.7
        };
        for root in &mleader.context.leader_roots {
            let conn = transform.apply(root.connection_point);
            let conn_valid = valid_xy([conn.x, conn.y]);
            for line in &root.lines {
                for pair in line.points.windows(2) {
                    let a = transform.apply(pair[0]);
                    let b = transform.apply(pair[1]);
                    self.push_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
                }
                if line.points.len() >= 2 {
                    let tip = transform.apply(line.points[0]);
                    let next = transform.apply(line.points[1]);
                    self.push_arrowhead(
                        [tip.x, tip.y],
                        [next.x - tip.x, next.y - tip.y],
                        arrow_sz,
                        dark,
                        light,
                        layer_idx,
                    );
                }
                if mleader.enable_landing && conn_valid {
                    if let Some(&last_raw) = line.points.last() {
                        let last = transform.apply(last_raw);
                        if (conn.x - last.x).hypot(conn.y - last.y) > 1e-6 {
                            self.push_segment([last.x, last.y], [conn.x, conn.y], dark, light, layer_idx);
                        }
                    }
                }
            }
            if mleader.enable_dogleg && conn_valid && root.landing_distance.is_finite() && root.landing_distance > 1e-6 {
                let d_vec = if root.direction.length_squared() > 1e-12 {
                    root.direction.normalize()
                } else {
                    Vector3::UNIT_X
                };
                let dog_end = transform.apply(root.connection_point + d_vec * root.landing_distance);
                self.push_segment([conn.x, conn.y], [dog_end.x, dog_end.y], dark, light, layer_idx);
            }
        }
        if mleader.context.has_text_contents && !mleader.context.text_string.trim().is_empty() {
            let pos = transform.apply(mleader.context.text_location);
            self.push_text(
                [pos.x, pos.y],
                text_h,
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

    pub(super) fn collect_mline(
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
                let va_miter = if va.miter.length_squared() > 1e-12 {
                    va.miter.normalize()
                } else {
                    Vector3::UNIT_Y
                };
                let vb_miter = if vb.miter.length_squared() > 1e-12 {
                    vb.miter.normalize()
                } else {
                    Vector3::UNIT_Y
                };
                let a = transform.apply(va.position + va_miter * offset);
                let b = transform.apply(vb.position + vb_miter * offset);
                self.push_segment([a.x, a.y], [b.x, b.y], dark, light, layer_idx);
            }
        }
    }

    pub(super) fn collect_table(
        &mut self,
        table: &Table,
        transform: &Transform,
        parent_layer: &str,
        parent_color: Color,
        depth: usize,
    ) {
        let next_layer = effective_child_layer(&table.common, parent_layer);
        let (table_layer_idx, _, _) =
            self.resolve_props(&table.common, parent_layer, parent_color);
        let table_layer_color = self
            .layers
            .colors
            .get(table_layer_idx as usize)
            .copied()
            .unwrap_or(Color::Index(7));
        let next_color = effective_child_color(&table.common, table_layer_color, parent_color);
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
        let cross = normal.cross(&horiz);
        let vert = if cross.length_squared() > 1e-12 {
            cross.normalize()
        } else {
            Vector3::UNIT_Y
        };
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
            self.cancellation.checkpoint();
            if self.at_budget() {
                return;
            }
            let Some(&y_top) = ys.get(r) else { continue };
            let Some(&y_bot) = ys.get(r + 1) else { continue };
            let row_h = (y_top - y_bot).abs();
            let v_mid = (y_top + y_bot) * 0.5;
            for (c, cell) in row.cells.iter().enumerate() {
                self.visited_ops = self.visited_ops.saturating_add(1);
                self.cancellation.checkpoint();
                if self.at_budget() {
                    return;
                }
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
                let max_chars = if cell_w > text_h * 0.5 {
                    Some(((cell_w / (text_h * 0.55)).floor() as usize).max(4))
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

}

impl<'a> ProxySink for LayoutCollector<'a> {
    fn at_budget(&self) -> bool {
        LayoutCollector::at_budget(self)
    }

    fn allow_fill(&mut self, points: &[[f64; 2]]) -> bool {
        if let Some([x0, y0, x1, y1]) = self.clip_rect {
            if points.iter().all(|p| p[0] < x0) || points.iter().all(|p| p[0] > x1)
                || points.iter().all(|p| p[1] < y0) || points.iter().all(|p| p[1] > y1) {
                return false;
            }
        }
        self.visited_ops = self.visited_ops.saturating_add(points.len().pow(2));
        !self.at_budget()
    }

    fn checkpoint(&mut self) {
        self.visited_ops = self.visited_ops.saturating_add(1);
        self.cancellation.checkpoint();
    }

    fn push_proxy_segment(
        &mut self,
        p0: [f64; 2],
        p1: [f64; 2],
        dark: u32,
        light: u32,
        layer_idx: u16,
    ) {
        self.push_segment(p0, p1, dark, light, layer_idx);
    }

    fn push_proxy_triangle(
        &mut self,
        a: [f64; 2],
        b: [f64; 2],
        c: [f64; 2],
        dark: u32,
        light: u32,
        layer_idx: u16,
    ) {
        self.push_triangle(a, b, c, dark, light, layer_idx);
    }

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
    ) {
        self.push_text(pos, height, rotation_rad, width_factor, text, dark, light, layer_idx, 0, 0);
    }
}


impl<'a> LayoutCollector<'a> {
    pub(super) fn replay_model_viewport(&mut self, raw: &ModelSpaceRaw, tf: &Transform, scale: f64, rot_rad: f32) {
        let Some(rect) = self.clip_rect else { return };
        let cost = self.clip_polys.iter().fold(1usize, |cost, poly| cost.saturating_add(poly.len()));
        for s in &raw.segments {
            if self.at_budget() { return; }
            self.visited_ops = self.visited_ops.saturating_add(cost);
            if self.frozen_layers.contains(&s.layer_index) {
                continue;
            }
            let p0 = transform_xy(tf, s.p0);
            let p1 = transform_xy(tf, s.p1);
            if !valid_xy(p0) || !valid_xy(p1) {
                continue;
            }
            let Some((a, b)) = clip_segment(p0, p1, rect) else {
                continue;
            };
            let full_len = (p1[0] - p0[0]).hypot(p1[1] - p0[1]);
            if !self.clip_polys.is_empty() && full_len > 1e-12 {
                let t0_base = (a[0] - p0[0]).hypot(a[1] - p0[1]) / full_len;
                let t1_base = (b[0] - p0[0]).hypot(b[1] - p0[1]) / full_len;
                let mut spans = vec![(t0_base.clamp(0.0, 1.0), t1_base.clamp(0.0, 1.0))];
                for poly in &self.clip_polys {
                    spans = clip_param_spans_to_polygon(p0, p1, spans, poly);
                    if spans.is_empty() {
                        break;
                    }
                }
                let dash_period = if s.dash_period > 0.0 {
                    (s.dash_period as f64 * scale) as f32
                } else {
                    0.0
                };
                for (t0, t1) in spans {
                    if self.segments.len() >= self.max_lines {
                        break;
                    }
                    let pa = [p0[0] + (p1[0] - p0[0]) * t0, p0[1] + (p1[1] - p0[1]) * t0];
                    let pb = [p0[0] + (p1[0] - p0[0]) * t1, p0[1] + (p1[1] - p0[1]) * t1];
                    self.segments.push(RawSegment {
                        p0: pa,
                        p1: pb,
                        color_dark: s.color_dark,
                        color_light: s.color_light,
                        layer_index: s.layer_index,
                        flags: s.flags,
                        entity_index: u32::MAX,
                        dash_offset: s.dash_offset * scale + t0 * full_len,
                        dash_period,
                    });
                }
                continue;
            }
            let dash_offset = s.dash_offset * scale + (a[0] - p0[0]).hypot(a[1] - p0[1]);
            let dash_period = if s.dash_period > 0.0 {
                (s.dash_period as f64 * scale) as f32
            } else {
                0.0
            };
            self.segments.push(RawSegment {
                p0: a,
                p1: b,
                color_dark: s.color_dark,
                color_light: s.color_light,
                layer_index: s.layer_index,
                flags: s.flags,
                entity_index: u32::MAX,
                dash_offset,
                dash_period,
            });
        }
        for tri in raw.triangles.chunks_exact(3) {
            if self.at_budget() { return; }
            self.visited_ops = self.visited_ops.saturating_add(cost);
            if self.frozen_layers.contains(&tri[0].layer_index) {
                continue;
            }
            let a = transform_xy(tf, tri[0].p);
            let b = transform_xy(tf, tri[1].p);
            let c = transform_xy(tf, tri[2].p);
            if !valid_xy(a) || !valid_xy(b) || !valid_xy(c) {
                continue;
            }
            let min_x = a[0].min(b[0]).min(c[0]);
            let max_x = a[0].max(b[0]).max(c[0]);
            let min_y = a[1].min(b[1]).min(c[1]);
            let max_y = a[1].max(b[1]).max(c[1]);
            if max_x < rect[0] || min_x > rect[2] || max_y < rect[1] || min_y > rect[3] {
                continue;
            }
            if !self.clip_polys.is_empty()
                && !self.clip_polys.iter().all(|poly| triangle_intersects_polygon(a, b, c, poly))
            {
                continue;
            }
            self.triangles.push(RawTriVertex { p: a, ..tri[0] });
            self.triangles.push(RawTriVertex { p: b, ..tri[1] });
            self.triangles.push(RawTriVertex { p: c, ..tri[2] });
        }
        for t in &raw.texts {
            if self.at_budget() { return; }
            self.visited_ops = self.visited_ops.saturating_add(cost);
            if self.texts.len() >= self.max_texts {
                break;
            }
            if self.frozen_layers.contains(&t.layer_index) || t.text.len() > self.text_bytes_left {
                continue;
            }
            let pos = transform_xy(tf, t.pos);
            if !valid_xy(pos) || pos[0] < rect[0] || pos[0] > rect[2] || pos[1] < rect[1] || pos[1] > rect[3] {
                continue;
            }
            if !self.clip_polys.is_empty()
                && !self.clip_polys.iter().all(|poly| point_in_polygon(pos, poly))
            {
                continue;
            }
            let Some(height) = scaled_text_height(t.height, scale) else { continue };
            self.text_bytes_left -= t.text.len();
            self.texts.push(RawText {
                pos,
                height,
                rotation_rad: t.rotation_rad + rot_rad,
                width_factor: t.width_factor,
                text: t.text.clone(),
                color_dark: t.color_dark,
                color_light: t.color_light,
                layer_index: t.layer_index,
                h_align: t.h_align,
                v_align: t.v_align,
            });
        }
    }
}
