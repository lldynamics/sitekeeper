#[repr(i32)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SkCadStatusCode {
    Ok = 0,
    FileMissing = 1,
    PasswordRequired = 2,
    InvalidPassword = 3,
    UnsupportedOrCorrupt = 4,
    Cancelled = 5,
}

#[repr(u8)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SkCadPreviewFormat {
    None = 0,
    Bmp = 1,
    Png = 2,
}

#[repr(u8)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SkCadEntityKind {
    Unknown = 0,
    Line = 1,
    Polyline = 2,
    Circle = 3,
    Arc = 4,
    Ellipse = 5,
    Spline = 6,
    Hatch = 7,
    BlockInsert = 8,
    Dimension = 9,
    Other = 10,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct SkCadEntityMeta {
    pub total_length: f64,
    pub area: f64,
    pub radius: f64,
    pub min_x: f32,
    pub min_y: f32,
    pub max_x: f32,
    pub max_y: f32,
    pub block_name_utf8_offset: u32,
    pub block_name_utf8_len: u32,
    pub layer_index: u16,
    pub kind: u8,
    pub is_closed: u8,
    pub pad: u32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct SkCadBlockInsertEntry {
    pub pos_x: f32,
    pub pos_y: f32,
    pub min_x: f32,
    pub min_y: f32,
    pub max_x: f32,
    pub max_y: f32,
    pub name_utf8_offset: u32,
    pub name_utf8_len: u32,
    pub layer_index: u16,
    pub pad: u16,
}

/// Line segment instance sent directly to Metal GPU.
/// `flags` bit layout:
/// - bits `0..4`: line pattern (`0` Continuous, `1` Dashed, `2` Center/Axis, `3` DashDot, `4` Dotted, `5` Hidden)
/// - bits `4..10`: quantized line weight (`0` default/ByLayer-default, `1..=45` = `round(mm * 20).clamp(1, 45)`)
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct SkCadLineInstance {
    pub p0x: f32,
    pub p0y: f32,
    pub p1x: f32,
    pub p1y: f32,
    pub color_dark_rgba: u32,
    pub color_light_rgba: u32,
    pub length_world: f32,
    pub layer_index: u16,
    pub flags: u16,
    pub dash_offset_world: f32,
    pub dash_period_world: f32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct SkCadTriangleVertex {
    pub x: f32,
    pub y: f32,
    pub color_dark_rgba: u32,
    pub color_light_rgba: u32,
    pub layer_index: u16,
    pub flags: u16,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct SkCadTileChunk {
    pub min_x: f32,
    pub min_y: f32,
    pub max_x: f32,
    pub max_y: f32,
    pub line_offset: u32,
    pub line_count_lod0: u32,
    pub line_count_lod1: u32,
    pub line_count_lod2: u32,
    pub tri_offset: u32,
    pub tri_count: u32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct SkCadTextEntry {
    pub pos_x: f32,
    pub pos_y: f32,
    pub height: f32,
    pub rotation_rad: f32,
    pub width_factor: f32,
    pub text_utf8_offset: u32,
    pub text_utf8_len: u32,
    pub color_dark_rgba: u32,
    pub color_light_rgba: u32,
    pub layer_index: u16,
    pub h_align: u8,
    pub v_align: u8,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct SkCadLayerEntry {
    pub name_utf8_offset: u32,
    pub name_utf8_len: u32,
    pub color_dark_rgba: u32,
    pub color_light_rgba: u32,
    pub layer_index: u16,
    pub default_visible: u8,
    pub pad: u8,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct SkCadLayoutSlice {
    pub origin_x: f64,
    pub origin_y: f64,
    pub min_x: f32,
    pub min_y: f32,
    pub max_x: f32,
    pub max_y: f32,
    pub name_utf8_offset: u32,
    pub name_utf8_len: u32,
    pub chunk_offset: u32,
    pub chunk_count: u32,
    pub line_offset: u32,
    pub line_count: u32,
    pub tri_offset: u32,
    pub tri_count: u32,
    pub text_offset: u32,
    pub text_count: u32,
    pub entity_offset: u32,
    pub entity_count: u32,
    pub block_insert_offset: u32,
    pub block_insert_count: u32,
    pub is_model_space: u8,
    pub pad: [u8; 7],
}

const _: () = {
    assert!(std::mem::size_of::<SkCadLineInstance>() == 40);
    assert!(std::mem::size_of::<SkCadTriangleVertex>() == 20);
    assert!(std::mem::size_of::<SkCadTileChunk>() == 40);
    assert!(std::mem::size_of::<SkCadTextEntry>() == 40);
    assert!(std::mem::size_of::<SkCadLayerEntry>() == 20);
    assert!(std::mem::size_of::<SkCadEntityMeta>() == 56);
    assert!(std::mem::size_of::<SkCadBlockInsertEntry>() == 36);
    assert!(std::mem::size_of::<SkCadLayoutSlice>() == 96);
};
