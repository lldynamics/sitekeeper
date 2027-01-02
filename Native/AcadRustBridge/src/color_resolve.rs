use acadrust::types::Color;

#[inline]
pub fn pack_rgba8(r: u8, g: u8, b: u8, a: u8) -> u32 {
    ((a as u32) << 24) | ((b as u32) << 16) | ((g as u32) << 8) | (r as u32)
}

pub fn effective_color(entity_color: Color, layer_color: Color, block_color: Color) -> Color {
    match entity_color {
        Color::ByLayer => {
            if matches!(layer_color, Color::ByLayer | Color::ByBlock | Color::None) {
                Color::Index(7)
            } else {
                layer_color
            }
        }
        Color::ByBlock => match block_color {
            Color::ByLayer => effective_color(Color::ByLayer, layer_color, Color::Index(7)),
            Color::ByBlock | Color::None => Color::Index(7),
            other => other,
        },
        Color::None => Color::Index(7),
        other => other,
    }
}

pub fn resolve_color_pair(entity_color: Color, layer_color: Color, block_color: Color) -> (u32, u32) {
    let eff = effective_color(entity_color, layer_color, block_color);
    let is_default_white = matches!(eff, Color::Index(7))
        || matches!(eff, Color::Rgb { r: 255, g: 255, b: 255 });

    if is_default_white {
        // Dark background (#11161D): crisp off-white; Light background (#F7F9FC): deep slate
        return (pack_rgba8(237, 242, 247, 255), pack_rgba8(26, 32, 44, 255));
    }

    let (r, g, b) = eff.rgb().unwrap_or((255, 255, 255));
    let luma = 0.2126 * (r as f32) + 0.7152 * (g as f32) + 0.0722 * (b as f32);

    // Dark theme contrast adaptation
    let max_c = r.max(g).max(b);
    let (dr, dg, db) = if r == 0 && g == 0 && b == 0 {
        (237, 242, 247)
    } else if luma < 36.0 && max_c < 140 {
        if max_c < 20 {
            (214, 222, 232)
        } else {
            let boost = (92.0 / luma.max(12.0)).min(4.5);
            (
                ((r as f32) * boost).min(240.0) as u8,
                ((g as f32) * boost).min(240.0) as u8,
                ((b as f32) * boost).min(240.0) as u8,
            )
        }
    } else {
        (r, g, b)
    };

    // Light theme contrast adaptation
    let (lr, lg, lb) = if luma > 180.0 {
        let scale = 118.0 / luma.max(1.0);
        (
            ((r as f32) * scale).round().clamp(0.0, 210.0) as u8,
            ((g as f32) * scale).round().clamp(0.0, 210.0) as u8,
            ((b as f32) * scale).round().clamp(0.0, 210.0) as u8,
        )
    } else {
        (r, g, b)
    };

    (pack_rgba8(dr, dg, db, 255), pack_rgba8(lr, lg, lb, 255))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn aci7_resolves_to_contrasting_dark_and_light_colors() {
        let (dark, light) = resolve_color_pair(Color::ByLayer, Color::Index(7), Color::ByBlock);
        assert_eq!(dark, pack_rgba8(237, 242, 247, 255));
        assert_eq!(light, pack_rgba8(26, 32, 44, 255));
    }

    #[test]
    fn yellow_darkens_for_light_background_and_stays_bright_on_dark() {
        let (dark, light) = resolve_color_pair(Color::Index(2), Color::Index(7), Color::ByBlock);
        assert_eq!(dark, pack_rgba8(255, 255, 0, 255));
        let lr = (light & 0xFF) as u8;
        let lg = ((light >> 8) & 0xFF) as u8;
        let lb = ((light >> 16) & 0xFF) as u8;
        assert!(lr < 180 && lg < 180 && lb == 0);
    }

    #[test]
    fn by_block_inherits_parent_insert_color() {
        let (dark, _) = resolve_color_pair(Color::ByBlock, Color::Index(3), Color::Index(1));
        assert_eq!(dark, pack_rgba8(255, 0, 0, 255));
    }
}
