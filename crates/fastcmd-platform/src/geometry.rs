//! Window positions use logical pixels in desktop coordinates, including negative screen origins.
//! Rectangles are half-open.
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Point {
    pub x: i32,
    pub y: i32,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Size {
    pub width: i32,
    pub height: i32,
}

impl Size {
    pub const fn new(width: i32, height: i32) -> Self {
        Self { width, height }
    }
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub width: i32,
    pub height: i32,
}

impl Rect {
    pub const fn new(x: i32, y: i32, width: i32, height: i32) -> Self {
        Self {
            x,
            y,
            width,
            height,
        }
    }

    fn right(self) -> i32 {
        self.x.saturating_add(self.width.max(0))
    }

    fn bottom(self) -> i32 {
        self.y.saturating_add(self.height.max(0))
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(transparent)]
pub struct WorkArea(pub Rect);

impl WorkArea {
    pub const fn new(x: i32, y: i32, width: i32, height: i32) -> Self {
        Self(Rect::new(x, y, width, height))
    }

    fn bounds(self) -> Rect {
        Rect {
            width: self.0.width.max(0),
            height: self.0.height.max(0),
            ..self.0
        }
    }
}

fn anchor_y(bounds: Rect, height: i32, ratio: f64) -> i32 {
    let ratio = if ratio.is_nan() {
        0.5
    } else {
        ratio.clamp(0.0, 1.0)
    };
    bounds
        .y
        .saturating_add((f64::from(bounds.height - height) * ratio).round_ties_even() as i32)
}

/// The notch hugs the right edge. The open drawer adjoins it on the left.
pub fn edge_drawer_geometry(area: WorkArea, notch: Size, drawer: Size, ratio: f64) -> (Rect, Rect) {
    let area = area.bounds();
    let width = notch.width.clamp(0, area.width);
    let height = notch.height.clamp(0, area.height);
    let notch = Rect::new(
        area.right().saturating_sub(width),
        anchor_y(area, height, ratio),
        width,
        height,
    );
    let width = drawer.width.clamp(0, area.width - width);
    let height = drawer.height.clamp(0, area.height);
    let drawer = Rect::new(
        notch.x.saturating_sub(width),
        notch.y.min(area.bottom().saturating_sub(height)),
        width,
        height,
    );
    (notch, drawer)
}
