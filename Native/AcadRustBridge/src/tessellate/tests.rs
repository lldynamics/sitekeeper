use super::*;
use super::geometry::*;
use super::layout_build::*;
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
        let xrefs = ResolvedXrefs::default();
        let mut collector = LayoutCollector::new_with_budget(&doc, &xrefs, &cancellation, &mut layers, &mut strings, 100, 100, 100, 150);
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
        let xrefs = ResolvedXrefs::default();
        let mut collector = LayoutCollector::new_with_budget(&doc, &xrefs, &cancellation, &mut layers, &mut strings, 100, 100, 100, 10_000);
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

        let result = tessellate_document(&doc, &ResolvedXrefs::default(), &SkCadCancellation::default());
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

    #[test]
    fn hatch_pattern_with_nan_polygon_coordinates_does_not_panic() {
        use acadrust::entities::hatch::HatchPatternLine;
        let doc = CadDocument::new();
        let mut strings = StringPool::new();
        let mut layers = LayerCatalog::from_document(&doc, &mut strings);
        let cancellation = SkCadCancellation::default();
        let xrefs = ResolvedXrefs::default();
        let mut collector = LayoutCollector::new_with_budget(&doc, &xrefs, &cancellation, &mut layers, &mut strings, 100, 100, 100, 10_000);
        let mut hatch = Hatch::solid();
        hatch.is_solid = false;
        hatch.pattern.add_line(HatchPatternLine {
            angle: 0.0,
            base_point: Vector2::new(0.0, 0.25),
            offset: Vector2::new(0.0, 1.0),
            dash_lengths: Vec::new(),
        });
        let loop_polygon = vec![[0.0, 0.0], [f64::NAN, 1.0], [2.0, 2.0], [0.0, 2.0]];
        let _ = collector.emit_hatch_pattern_lines(&hatch, &[loop_polygon], 0, 0, 0);
    }

    #[test]
    fn spatial_grid_resists_far_outliers_and_isolates_long_lines() {
        let mut segments = Vec::new();
        for gx in 0..10 {
            for gy in 0..10 {
                let x = gx as f64 * 100.0;
                let y = gy as f64 * 100.0;
                segments.push(RawSegment {
                    p0: [x, y],
                    p1: [x + 10.0, y + 10.0],
                    color_dark: 0xFFFF_FFFF,
                    color_light: 0xFF00_0000,
                    layer_index: 0,
                    flags: 0,
                    entity_index: u32::MAX,
                    dash_offset: 0.0,
                    dash_period: 0.0,
                });
            }
        }
        segments.push(RawSegment {
            p0: [1.0e7, 1.0e7],
            p1: [1.0e7 + 5.0, 1.0e7 + 5.0],
            color_dark: 0xFFFF_FFFF,
            color_light: 0xFF00_0000,
            layer_index: 0,
            flags: 0,
            entity_index: u32::MAX,
            dash_offset: 0.0,
            dash_period: 0.0,
        });
        segments.push(RawSegment {
            p0: [-500.0, 500.0],
            p1: [1500.0, 500.0],
            color_dark: 0xFFFF_FFFF,
            color_light: 0xFF00_0000,
            layer_index: 0,
            flags: 0,
            entity_index: u32::MAX,
            dash_offset: 0.0,
            dash_period: 0.0,
        });

        let mut strings = StringPool::new();
        let built = finalize_layout(
            "Model",
            true,
            &SkCadCancellation::default(),
            segments,
            Vec::new(),
            Vec::new(),
            Vec::new(),
            Vec::new(),
            &mut strings,
            0,
            0,
            0,
            0,
            0,
            0,
        );
        assert!(built.chunks.len() > 16, "core plan should remain spread across spatial chunks, got {}", built.chunks.len());
        let local_chunks: Vec<_> = built
            .chunks
            .iter()
            .filter(|c| c.max_x - c.min_x < 500.0 && c.max_y - c.min_y < 500.0)
            .collect();
        assert!(local_chunks.len() > 16, "long line must not bloat local chunk bounds");
    }

#[test]
fn hatch_holes_and_nested_islands() {
    let square = |x,y| vec![[x,x],[y,x],[y,y],[x,y]];
    let mut rings = vec![square(1.,3.),square(0.,10.)];
    assert_eq!(hatch_net_area(&rings,HatchStyleType::Normal).0,96.);
    rings.push(square(1.5,2.5));
    assert_eq!(hatch_net_area(&rings,HatchStyleType::Normal).0,97.);
    assert_eq!(hatch_net_area(&rings,HatchStyleType::Outer).0,96.);
    assert_eq!(hatch_net_area(&rings,HatchStyleType::Ignore).0,100.);
    let mut area = 0.0;
    let mut work = MAX_HATCH_WORK_PER_DOCUMENT;
    assert!(hatch_bands(&rings, &mut work, &SkCadCancellation::default(), |tri| {
        area += polygon_signed_area(&tri).abs();
        true
    }));
    assert_eq!(area,97.);
}

#[test]
fn dashed_polyline_tracks_continuous_arc_length_and_constant_width_emits_triangles() {
    use acadrust::entities::LwVertex;
    use acadrust::tables::LineType;

    let mut doc = CadDocument::new();
    doc.header.linetype_scale = 2.0;
    let mut lt = LineType::new("DASHED");
    lt.pattern_length = 8.0;
    doc.line_types.add(lt).unwrap();

    let mut pl = LwPolyline::new();
    pl.common.linetype = "DASHED".to_string();
    pl.constant_width = 10.0;
    pl.vertices = vec![
        LwVertex::from_coords(0.0, 0.0),
        LwVertex::from_coords(100.0, 0.0),
        LwVertex::from_coords(100.0, 100.0),
    ];
    doc.add_entity(EntityType::LwPolyline(pl)).unwrap();

    let xrefs = ResolvedXrefs::default();
    let cancel = SkCadCancellation::default();
    let tess = tessellate_document(&doc, &xrefs, &cancel);
    assert_eq!(tess.lines.len(), 2);
    assert_eq!(tess.triangles.len(), 12, "two wide segments should emit 4 triangles (12 vertices)");
    let mut offsets: Vec<f32> = tess.lines.iter().map(|l| l.dash_offset_world).collect();
    offsets.sort_by(f32::total_cmp);
    assert!((offsets[0] - 0.0).abs() < 1e-3);
    assert!((offsets[1] - 100.0).abs() < 1e-3);
    for l in &tess.lines {
        assert!((l.dash_period_world - 16.0).abs() < 1e-3, "expected 8.0 * LTSCALE(2.0) = 16.0");
    }
}

#[test]
fn solid_hatch_over_96_verts_and_dashed_pattern_hatch_emit_geometry() {
    use acadrust::entities::hatch::{HatchPattern, HatchPatternLine, PolylineEdge};

    // 1) Solid single-loop circle-like hatch with 120 vertices (> MAX_SOLID_EARCLIP_VERTS=96).
    let mut doc = CadDocument::new();
    let mut solid = Hatch::solid();
    let mut path = BoundaryPath::new();
    let ring: Vec<Vector2> = (0..120)
        .map(|i| {
            let a = TAU * (i as f64 / 120.0);
            Vector2::new(a.cos() * 50.0, a.sin() * 50.0)
        })
        .collect();
    path.add_edge(BoundaryEdge::Polyline(PolylineEdge::new(ring, true)));
    solid.paths.push(path);
    doc.add_entity(EntityType::Hatch(Box::new(solid))).unwrap();

    // 2) Dashed pattern hatch should split each scanline into multiple dashes.
    let mut dashed = Hatch::new();
    dashed.is_solid = false;
    let mut dpath = BoundaryPath::new();
    dpath.add_edge(BoundaryEdge::Polyline(PolylineEdge::new(
        vec![
            Vector2::new(200.0, 0.0),
            Vector2::new(300.0, 0.0),
            Vector2::new(300.0, 20.0),
            Vector2::new(200.0, 20.0),
        ],
        true,
    )));
    dashed.paths.push(dpath);
    dashed.pattern = HatchPattern {
        name: "DASH_TEST".to_string(),
        description: String::new(),
        lines: vec![HatchPatternLine {
            angle: 0.0,
            base_point: Vector2::new(0.0, 5.0),
            offset: Vector2::new(0.0, 10.0),
            dash_lengths: vec![10.0, -10.0],
        }],
    };
    doc.add_entity(EntityType::Hatch(Box::new(dashed))).unwrap();

    let tess = tessellate_document(&doc, &ResolvedXrefs::default(), &SkCadCancellation::default());
    assert!(!tess.triangles.is_empty(), ">96-vert solid hatch should fall back to band triangulation");
    let dash_segs = tess.lines.iter().filter(|l| l.p0x > 195.0 && (l.p0y - l.p1y).abs() < 0.01 && (l.p1x - l.p0x).abs() < 20.0).count();
    assert!(dash_segs >= 4, "dashed hatch should split scanlines into dash segments, got {dash_segs}");
}

#[test]
fn wipeout_emits_mask_triangles_even_when_frame_hidden() {
    use acadrust::entities::WipeoutDisplayFlags;
    let mut doc = CadDocument::new();
    let mut wipeout = Wipeout::new();
    wipeout.insertion_point = Vector3::new(0.0, 0.0, 0.0);
    wipeout.u_vector = Vector3::new(100.0, 0.0, 0.0);
    wipeout.v_vector = Vector3::new(0.0, 50.0, 0.0);
    wipeout.size = Vector2::new(1.0, 1.0);
    wipeout.flags = WipeoutDisplayFlags::NONE; // hide frame
    doc.add_entity(EntityType::Wipeout(wipeout)).unwrap();

    let tess = tessellate_document(&doc, &ResolvedXrefs::default(), &SkCadCancellation::default());
    assert!(tess.lines.is_empty(), "hidden wipeout frame should emit no outline lines");
    assert!(!tess.triangles.is_empty(), "wipeout should emit opaque mask triangles");
    assert!(tess.triangles.iter().all(|v| (v.flags & 1) == 1), "wipeout mask triangles must carry flags=1");
}

#[test]
fn dynamic_block_child_measurements_are_in_world_space() {
    let mut doc = CadDocument::new();
    let mut block = BlockRecord::new("*U7");
    for i in 0..4 {
        let mut circle = Circle::new();
        circle.center = Vector3::new(i as f64 * 4., 0., 0.);
        block.entity_handles.push(doc.add_entity(EntityType::Circle(circle)).unwrap());
    }
    doc.block_records.get_mut("*Model_Space").unwrap().entity_handles.retain(|h| !block.entity_handles.contains(h));
    doc.block_records.add(block).unwrap();
    let mut insert = Insert::new("*U7", Vector3::new(20., 10., 0.));
    insert.set_x_scale(2.);
    insert.set_y_scale(2.);
    doc.add_entity(EntityType::Insert(insert)).unwrap();
    let tess = tessellate_document(&doc, &ResolvedXrefs::default(), &SkCadCancellation::default());
    assert_eq!(tess.entities.len(), 4);
    for meta in &tess.entities {
        assert!((meta.radius - 2.).abs() < 1e-6);
        assert!((meta.total_length - 2. * TAU).abs() < 1e-6);
        assert!((meta.area - 2. * TAU).abs() < 1e-6);
        assert!(f64::from(meta.min_x) + tess.layouts[0].origin_x >= 18. - 1e-5);
        assert!((f64::from(meta.min_y) + tess.layouts[0].origin_y - 8.).abs() < 1e-5);
    }
}

#[test]
fn repeated_insert_cache_emits_identical_transformed_geometry() {
    use acadrust::tables::BlockRecord;
    let mut doc = CadDocument::new();
    let mut br = BlockRecord::new("DOOR_SYM");
    br.base_point = Vector3::ZERO;

    // 4-line rectangle so block geometry caching activates
    let edges = [
        ((0.0, 0.0), (10.0, 0.0)),
        ((10.0, 0.0), (10.0, 20.0)),
        ((10.0, 20.0), (0.0, 20.0)),
        ((0.0, 20.0), (0.0, 0.0)),
    ];
    let mut block_handles = Vec::new();
    for (a, b) in edges {
        let mut line = Line::new();
        line.start = Vector3::new(a.0, a.1, 0.0);
        line.end = Vector3::new(b.0, b.1, 0.0);
        let h = doc.add_entity(EntityType::Line(line)).unwrap();
        br.entity_handles.push(h);
        block_handles.push(h);
    }
    if let Some(ms) = doc.block_records.get_mut("*Model_Space") {
        ms.entity_handles.retain(|h| !block_handles.contains(h));
    }
    doc.block_records.add(br).unwrap();

    for (x, rot, scale) in [(0.0, 0.0, 1.0), (100.0, std::f64::consts::FRAC_PI_2, 2.0), (250.0, 0.0, 1.5)] {
        let mut ins = Insert::new("DOOR_SYM", Vector3::new(x, 0.0, 0.0));
        ins.rotation = rot;
        ins.set_x_scale(scale);
        ins.set_y_scale(scale);
        doc.add_entity(EntityType::Insert(ins)).unwrap();
    }

    let tess = tessellate_document(&doc, &ResolvedXrefs::default(), &SkCadCancellation::default());
    assert_eq!(tess.lines.len(), 12, "3 cached inserts of 4-line block must emit 12 segments");
    assert_eq!(tess.block_inserts.len(), 3, "all 3 block inserts must be recorded");
    let max_x = tess.lines.iter().map(|l| l.p0x.max(l.p1x)).fold(f32::NEG_INFINITY, f32::max);
    let min_x = tess.lines.iter().map(|l| l.p0x.min(l.p1x)).fold(f32::INFINITY, f32::min);
    assert!((max_x - min_x - 265.0).abs() < 0.1, "expected transformed span 265.0, got {}", max_x - min_x);
}

#[test]
fn draworder_xclip_and_non_rect_viewport_clip_work() {
    use acadrust::entities::{LwPolyline, LwVertex, Solid};
    use acadrust::objects::{Dictionary, SortEntitiesTable, SpatialFilter};
    use acadrust::tables::BlockRecord;

    // 1) DRAWORDER swaps solid triangle order
    let mut doc = CadDocument::new();
    let mut s1 = Solid::new(
        Vector3::new(0.0, 0.0, 0.0),
        Vector3::new(10.0, 0.0, 0.0),
        Vector3::new(0.0, 10.0, 0.0),
        Vector3::new(10.0, 10.0, 0.0),
    );
    s1.common.color = Color::Rgb { r: 255, g: 0, b: 0 };
    let h1 = doc.add_entity(EntityType::Solid(s1)).unwrap();

    let mut s2 = Solid::new(
        Vector3::new(0.0, 0.0, 0.0),
        Vector3::new(10.0, 0.0, 0.0),
        Vector3::new(0.0, 10.0, 0.0),
        Vector3::new(10.0, 10.0, 0.0),
    );
    s2.common.color = Color::Rgb { r: 0, g: 255, b: 0 };
    let h2 = doc.add_entity(EntityType::Solid(s2)).unwrap();

    if let Some(ms) = doc.block_records.get("*Model_Space") {
        let mut table = SortEntitiesTable::for_block(ms.handle);
        table.add_entry(h1, Handle::new(1000)); // force red (h1) after green (h2)
        table.add_entry(h2, Handle::new(10));
        doc.objects.insert(Handle::new(0x9001), ObjectType::SortEntitiesTable(table));
    }
    let tess = tessellate_document(&doc, &ResolvedXrefs::default(), &SkCadCancellation::default());
    assert!(tess.triangles.len() >= 6);
    let last_color = tess.triangles.last().unwrap().color_dark_rgba;
    assert_eq!(last_color & 0xFF, 255, "red solid must be emitted last per SORTENTSTABLE");

    // 2) XCLIP clips a 100-wide block line to [20, 60]
    let mut doc2 = CadDocument::new();
    let mut br = BlockRecord::new("CLIP_BLK");
    let mut ln = Line::new();
    ln.start = Vector3::new(0.0, 5.0, 0.0);
    ln.end = Vector3::new(100.0, 5.0, 0.0);
    let hl = doc2.add_entity(EntityType::Line(ln)).unwrap();
    br.entity_handles.push(hl);
    if let Some(ms) = doc2.block_records.get_mut("*Model_Space") {
        ms.entity_handles.retain(|h| *h != hl);
    }
    doc2.block_records.add(br).unwrap();

    let mut sf = SpatialFilter::new();
    sf.handle = Handle::new(0x8003);
    sf.boundary_points = vec![Vector2::new(20.0, 0.0), Vector2::new(60.0, 10.0)];
    sf.display_enabled = true;
    let mut fdict = Dictionary::new();
    fdict.handle = Handle::new(0x8002);
    fdict.entries.push(("SPATIAL".to_string(), sf.handle));
    let mut xdict = Dictionary::new();
    xdict.handle = Handle::new(0x8001);
    xdict.entries.push(("ACAD_FILTER".to_string(), fdict.handle));
    doc2.objects.insert(sf.handle, ObjectType::SpatialFilter(sf));
    doc2.objects.insert(fdict.handle, ObjectType::Dictionary(fdict));
    doc2.objects.insert(xdict.handle, ObjectType::Dictionary(xdict));

    let mut ins = Insert::new("CLIP_BLK", Vector3::ZERO);
    ins.common.xdictionary_handle = Some(Handle::new(0x8001));
    doc2.add_entity(EntityType::Insert(ins)).unwrap();
    let tess2 = tessellate_document(&doc2, &ResolvedXrefs::default(), &SkCadCancellation::default());
    assert_eq!(tess2.lines.len(), 1);
    let clipped_len = (tess2.lines[0].p1x - tess2.lines[0].p0x).abs();
    assert!((clipped_len - 40.0).abs() < 0.1, "expected XCLIP length 40.0, got {clipped_len}");

    // 3) Concave L-shaped polygon clipping splits a crossing segment into two kept spans or clips accurately
    let l_poly = vec![[0.0, 0.0], [100.0, 0.0], [100.0, 50.0], [50.0, 50.0], [50.0, 100.0], [0.0, 100.0]];
    let kept = clip_param_spans_to_polygon([0.0, 75.0], [100.0, 75.0], vec![(0.0, 1.0)], &l_poly);
    assert_eq!(kept.len(), 1);
    assert!((kept[0].0 - 0.0).abs() < 1e-6 && (kept[0].1 - 0.5).abs() < 1e-6);

    // Ensure non-rectangular LwPolyline clip boundary resolves
    let mut vp_pl = LwPolyline::new();
    for p in &l_poly {
        vp_pl.vertices.push(LwVertex::from_coords(p[0], p[1]));
    }
    vp_pl.is_closed = true;
    let h_pl = doc2.add_entity(EntityType::LwPolyline(vp_pl)).unwrap();
    let mut vp = Viewport::new();
    vp.clip_boundary_handle = h_pl;
    assert_eq!(resolve_viewport_clip_polygon(&doc2, &vp).map(|p| p.len()), Some(6));
}

#[test]
fn dimension_leader_multileader_fallbacks_emit_lines_arrows_and_labels() {
    use acadrust::entities::{
        Dimension, DimensionLinear, Leader, LeaderLine, LeaderRoot, MultiLeader,
    };

    let mut doc = CadDocument::new();
    let mut dim = DimensionLinear::new(
        Vector3::new(0.0, 0.0, 0.0),
        Vector3::new(100.0, 0.0, 0.0),
    );
    dim.definition_point = Vector3::new(50.0, 20.0, 0.0);
    dim.base.actual_measurement = 100.0;
    dim.base.user_text = Some("L=<>".to_string());
    doc.add_entity(EntityType::Dimension(Box::new(Dimension::Linear(dim)))).unwrap();

    let mut leader = Leader::new();
    leader.arrow_enabled = true;
    leader.hookline_enabled = true;
    leader.text_height = 5.0;
    leader.vertices = vec![Vector3::new(0.0, 0.0, 0.0), Vector3::new(20.0, 20.0, 0.0)];
    doc.add_entity(EntityType::Leader(leader)).unwrap();

    let mut ml = MultiLeader::new();
    ml.enable_landing = true;
    ml.enable_dogleg = true;
    ml.context.has_text_contents = true;
    ml.context.text_string = "NOTE".to_string();
    ml.context.text_height = 4.0;
    ml.context.text_location = Vector3::new(40.0, 40.0, 0.0);
    let mut root = LeaderRoot::new(0);
    root.connection_point = Vector3::new(35.0, 40.0, 0.0);
    root.direction = Vector3::UNIT_X;
    root.landing_distance = 5.0;
    let mut line = LeaderLine::new(0);
    line.points = vec![Vector3::new(10.0, 10.0, 0.0), Vector3::new(30.0, 40.0, 0.0)];
    root.lines.push(line);
    ml.context.leader_roots.push(root);
    doc.add_entity(EntityType::MultiLeader(Box::new(ml))).unwrap();

    let tess = tessellate_document(&doc, &ResolvedXrefs::default(), &SkCadCancellation::default());
    // Dimension emits 2 ext lines + 1 dim line = 3; leader emits 1 + 1 hook = 2; mleader emits 1 + 1 landing + 1 dogleg = 3
    assert_eq!(tess.lines.len(), 8, "expected 8 segments, got {}", tess.lines.len());
    // Arrowheads: 2 (dim) + 1 (leader) + 1 (mleader) = 4 filled triangles = 12 verts
    assert_eq!(tess.triangles.len(), 12, "expected 12 arrowhead vertices, got {}", tess.triangles.len());
    let dim_txt_bytes = tess.texts.iter().map(|t| {
        let s = t.text_utf8_offset as usize;
        std::str::from_utf8(&tess.string_table[s..s + t.text_utf8_len as usize]).unwrap()
    }).collect::<Vec<_>>();
    assert!(dim_txt_bytes.contains(&"L=100"), "expected <> substitution 'L=100', got {:?}", dim_txt_bytes);
    assert!(dim_txt_bytes.contains(&"NOTE"));
}

#[test]
fn full_ellipse_has_projected_area_but_open_arc_does_not() {
    let doc = CadDocument::new();
    let mut strings = StringPool::new();
    let mut layers = LayerCatalog::from_document(&doc, &mut strings);
    let cancel = SkCadCancellation::default();
    let xrefs = ResolvedXrefs::default();
    let mut collector = LayoutCollector::new_with_budget(
        &doc, &xrefs, &cancel, &mut layers, &mut strings, 4096, 4096, 4096, 4096,
    );
    let mut ellipse = Ellipse::new();
    ellipse.major_axis = Vector3::new(3.0, 4.0, 0.0);
    ellipse.minor_axis_ratio = 0.4;
    for end in [TAU, TAU / 2.0] {
        ellipse.end_parameter = end;
        let scope = collector.begin_entity(SkCadEntityKind::Ellipse, None);
        collector.collect_ellipse(&ellipse, &Transform::identity(), "", Color::ByBlock);
        collector.finish_entity(scope);
    }
    assert!(collector.entities[0].is_closed);
    assert!((collector.entities[0].area - 10.0 * std::f64::consts::PI).abs() < 1e-9);
    assert!(!collector.entities[1].is_closed);
    assert_eq!(collector.entities[1].area, 0.0);
}

fn with_fill_collector(test: impl FnOnce(&mut LayoutCollector<'_>)) {
    let doc = CadDocument::new();
    let mut strings = StringPool::new();
    let mut layers = LayerCatalog::from_document(&doc, &mut strings);
    let cancellation = SkCadCancellation::default();
    let xrefs = ResolvedXrefs::default();
    let mut collector = LayoutCollector::new_with_budget(
        &doc, &xrefs, &cancellation, &mut layers, &mut strings, 4096, 4096, 128, MAX_HATCH_WORK_PER_DOCUMENT,
    );
    test(&mut collector);
}

#[test]
fn clipped_or_truncated_polylines_do_not_claim_a_closed_area() {
    use acadrust::entities::LwVertex;
    let mut pl = LwPolyline::new();
    pl.is_closed = true;
    pl.vertices = vec![
        LwVertex::from_coords(2., 2.), LwVertex::from_coords(4., 2.),
        LwVertex::from_coords(4., 4.), LwVertex::from_coords(2., 4.),
    ];
    let entity = EntityType::LwPolyline(pl);
    for (max_lines, rect, expected) in [(5, None, 4.), (3, None, 0.), (5, Some([3., 1., 5., 5.]), 0.)] {
        with_fill_collector(|collector| {
            collector.max_lines = max_lines;
            collector.clip_rect = rect;
            collector.collect_entity(&entity, &Transform::identity(), "", Color::ByBlock, 0);
            assert_eq!(collector.entities[0].area, expected);
            assert_eq!(collector.entities[0].is_closed, expected > 0.);
        });
    }
}

#[test]
fn arc_samples_use_the_safe_basis_and_a_single_wrapped_sweep() {
    let mut arc = Arc::new();
    arc.normal = Vector3::ZERO;
    arc.start_angle = 3. * TAU;
    arc.end_angle = TAU / 4.;
    with_fill_collector(|collector| {
        collector.collect_entity(&EntityType::Arc(arc), &Transform::identity(), "", Color::ByBlock, 0);
        let length = collector.entities[0].override_length.unwrap();
        assert!((length - TAU / 4.).abs() < 1e-8);
        assert!((collector.segments[0].p0[0] - 1.).abs() < 1e-8);
        assert!((collector.segments.last().unwrap().p1[1] - 1.).abs() < 1e-8);
    });
}

#[test]
fn frozen_and_clipped_replay_consume_work_before_emitting_geometry() {
    with_fill_collector(|collector| {
        collector.push_segment([0., 0.], [1., 0.], 0, 0, 0);
        let raw = ModelSpaceRaw {
            segments: std::mem::take(&mut collector.segments),
            triangles: vec![],
            texts: vec![],
        };
        collector.max_ops = 2;
        collector.frozen_layers.insert(0);
        collector.clip_rect = Some([5., 5., 10., 10.]);
        collector.replay_model_viewport(&raw, &Transform::identity(), 1., 0.);
        assert_eq!(collector.visited_ops, 1);
        collector.frozen_layers.clear();
        collector.replay_model_viewport(&raw, &Transform::identity(), 1., 0.);
        assert!(collector.at_budget());
        collector.clip_rect = Some([-1., -1., 10., 10.]);
        collector.replay_model_viewport(&raw, &Transform::identity(), 1., 0.);
        assert!(collector.segments.is_empty());
    });
}

#[test]
fn wipeout_charges_work_and_never_leaves_a_partial_mask() {
    let mut mask = Wipeout::new();
    mask.set_polygon(&(0..128).map(|i| {
        let t = TAU * i as f64 / 128.0;
        Vector2::new(t.cos() * 0.45, t.sin() * 0.45)
    }).collect::<Vec<_>>());
    with_fill_collector(|c| {
        c.hatch_work_remaining = 2048;
        c.collect_wipeout(&mask, &Transform::identity(), "", Color::ByBlock);
        assert!(c.triangles.is_empty());
        assert_eq!(c.unsupported_entity_count, 1);
        assert!(c.hatch_work_remaining < 2048);
    });
    with_fill_collector(|c| {
        c.max_tris = 1;
        c.collect_wipeout(&mask, &Transform::identity(), "", Color::ByBlock);
        assert!(c.triangles.is_empty());
        assert_eq!(c.unsupported_entity_count, 1);
    });
    with_fill_collector(|c| {
        c.collect_wipeout(&mask, &Transform::identity(), "", Color::ByBlock);
        assert!(!c.triangles.is_empty());
        assert!(c.triangles.iter().all(|v| v.flags == 1));
    });
}

#[test]
fn hatch_band_stream_stops_at_the_sink_and_checks_cancellation() {
    let rings = [vec![[0., 0.], [2., 0.], [3., 1.], [1., 2.], [0., 1.]]];
    let cancel = SkCadCancellation::default();
    let mut work = 500;
    let mut calls = 0;
    assert!(!hatch_bands(&rings, &mut work, &cancel, |_| { calls += 1; false }));
    assert_eq!(calls, 1);
    let result = std::panic::catch_unwind(|| {
        let mut work = 500;
        hatch_bands(&rings, &mut work, &cancel, |_| { cancel.cancel(); true })
    });
    assert!(result.unwrap_err().is::<crate::cancellation::Cancelled>());
}

#[test]
fn ellipse_reduces_extreme_angles_and_preserves_wrapped_arcs() {
    with_fill_collector(|c| {
        let mut e = Ellipse::new();
        e.major_axis = Vector3::new(10.0, 0.0, 0.0);
        e.minor_axis_ratio = 0.5;
        for (start, end) in [(TAU * 0.75, TAU * 0.25), (TAU, 0.0), (0.0, -1.0e30)] {
            e.start_parameter = start;
            e.end_parameter = end;
            let n = c.segments.len();
            c.collect_ellipse(&e, &Transform::identity(), "", Color::ByBlock);
            assert!(c.segments.len() > n);
            if start == TAU * 0.75 {
                assert!((c.segments[n].p0[1] + 5.0).abs() < 1e-8);
                assert!((c.segments.last().unwrap().p1[1] - 5.0).abs() < 1e-8);
            }
        }
        let n = c.segments.len();
        e.start_parameter = f64::MAX;
        e.end_parameter = -f64::MAX;
        c.collect_ellipse(&e, &Transform::identity(), "", Color::ByBlock);
        assert_eq!(c.segments.len(), n);
        assert_eq!(c.unsupported_entity_count, 1);
    });
}

#[test]
fn hatch_dashes_bound_gaps_preserve_dots_and_stop_on_precision_loss() {
    use acadrust::entities::hatch::HatchPatternLine;
    let run = |c: &mut LayoutCollector<'_>, x: f64, dash_lengths: Vec<f64>| {
        let mut hatch = Hatch::solid();
        hatch.pattern.add_line(HatchPatternLine {
            angle: 0.0, base_point: Vector2::new(x, 0.25),
            offset: Vector2::new(0.0, 1.0), dash_lengths,
        });
        let outline = vec![[x, 0.0], [x + 2.0, 0.0], [x + 2.0, 2.0], [x, 2.0]];
        c.emit_hatch_pattern_lines(&hatch, &[outline], 0, 0, 0)
    };
    with_fill_collector(|c| {
        assert!(run(c, 0.0, vec![-0.25]));
        assert!(c.segments.is_empty());
        assert!(!run(c, 0.0, vec![f64::NAN, 1.0]));
        assert!(!run(c, 1.0e14, vec![-0.001, 0.1]));
        assert!(run(c, 0.0, vec![0.0, -0.5]));
        assert_eq!(c.segments.len(), 8);
        c.hatch_work_remaining = 70;
        assert!(!run(c, 0.0, vec![-0.001, 0.001]));
        assert_eq!(c.hatch_work_remaining, 0);
    });
}

#[test]
fn text_narrowing_keeps_only_finite_representable_geometry() {
    with_fill_collector(|c| {
        for height in [f64::MAX, 1e-80, f64::NAN, 5.0] {
            c.push_text([0.0, 0.0], height, f64::MAX, 1.0, "A", 0, 0, 0, 0, 0);
        }
        assert_eq!(c.texts.len(), 1);
        assert_eq!(c.texts[0].height, 5.0);
        assert!(c.texts[0].rotation_rad.is_finite());
    });
}

#[test]
fn uncached_insert_keeps_exact_and_linear_child_lengths() {
    let mut doc = CadDocument::new();
    let mut block = BlockRecord::new("MIXED");
    let mut line = Line::new();
    line.end = Vector3::new(3., 4., 0.);
    for child in [EntityType::Circle(Circle::new()), EntityType::Line(line), EntityType::Arc(Arc::new())] {
        block.entity_handles.push(doc.add_entity(child).unwrap());
    }
    doc.block_records.get_mut("*Model_Space").unwrap().entity_handles.retain(|h| !block.entity_handles.contains(h));
    doc.block_records.add(block).unwrap();
    doc.add_entity(EntityType::Insert(Insert::new("MIXED", Vector3::ZERO))).unwrap();
    let tess = tessellate_document(&doc, &ResolvedXrefs::default(), &SkCadCancellation::default());
    assert_eq!(tess.entities.len(), 1);
    assert!((tess.entities[0].total_length - (1.25 * TAU + 5.)).abs() < 1e-6);
}

#[test]
fn inserted_arcs_keep_aggregate_length_on_first_and_cached_transforms() {
    let mut doc = CadDocument::new();
    let mut block = acadrust::tables::BlockRecord::new("ARCS");
    for i in 0..4 {
        let mut arc = Arc::new();
        arc.center = Vector3::new(i as f64 * 10., 0., 0.);
        arc.radius = 2.;
        arc.end_angle = std::f64::consts::FRAC_PI_2;
        block.entity_handles.push(doc.add_entity(EntityType::Arc(arc)).unwrap());
    }
    doc.block_records.get_mut("*Model_Space").unwrap().entity_handles.retain(|h| !block.entity_handles.contains(h));
    doc.block_records.add(block).unwrap();
    for scale in [2., 3.] {
        let mut ins = Insert::new("ARCS", Vector3::ZERO);
        ins.set_x_scale(scale);
        ins.set_y_scale(scale);
        doc.add_entity(EntityType::Insert(ins)).unwrap();
    }
    let tess = tessellate_document(&doc, &ResolvedXrefs::default(), &SkCadCancellation::default());
    let mut lengths: Vec<_> = tess.entities.iter().map(|m| m.total_length).collect();
    lengths.sort_by(f64::total_cmp);
    assert_eq!(lengths.len(), 2);
    for (length, scale) in lengths.iter().zip([2., 3.]) {
        assert!((length - 4. * std::f64::consts::PI * scale).abs() < 1e-6, "{lengths:?}");
    }
}
