/// Exact auto-cycle palette from Lapis `category_colors.hpp` ({1, 4, 6, 3, 7, 5, 2, 0}).
const CATEGORY_PALETTE: [&str; 8] = [
    "#6fa6ff", // blue
    "#71cf8a", // green
    "#b69cff", // purple
    "#e6c36a", // yellow
    "#56d0e0", // cyan
    "#f29ac6", // pink
    "#f2777e", // red
    "#9ba5b2", // grey
];



pub fn named_category_color(raw: &str) -> Option<&'static str> {
    match raw.trim().to_ascii_lowercase().as_str() {
        "blue" => Some("#6fa6ff"),
        "green" => Some("#71cf8a"),
        "purple" => Some("#b69cff"),
        "yellow" => Some("#e6c36a"),
        "cyan" => Some("#56d0e0"),
        "pink" => Some("#f29ac6"),
        "red" => Some("#f2777e"),
        "grey" | "gray" => Some("#9ba5b2"),
        _ => None,
    }
}

pub fn category_color_by_order(order: usize) -> &'static str {
    CATEGORY_PALETTE[order % CATEGORY_PALETTE.len()]
}

/// Deterministic command-deck color for a category name.
pub fn category_color_for(category: &str) -> &'static str {
    let normalized = category.trim().to_ascii_lowercase();
    if normalized.is_empty() {
        return CATEGORY_PALETTE[0];
    }
    // FNV-1a 64-bit hash so palette assignment never varies across runs/platforms.
    let mut hash: u64 = 0xcbf29ce484222325;
    for b in normalized.as_bytes() {
        hash ^= u64::from(*b);
        hash = hash.wrapping_mul(0x100000001b3);
    }
    CATEGORY_PALETTE[(hash as usize) % CATEGORY_PALETTE.len()]
}

pub fn resolve_color_hex(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.starts_with('#') && trimmed.len() >= 4 {
        return Some(trimmed.to_string());
    }
    named_category_color(trimmed).map(str::to_string)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deterministic_category_colors_from_palette() {
        let c1 = category_color_for("apps");
        let c2 = category_color_for("Apps ");
        assert_eq!(c1, c2);
        assert!(CATEGORY_PALETTE.contains(&c1));
        assert!(CATEGORY_PALETTE.contains(&category_color_for("infinity")));
    }
}
