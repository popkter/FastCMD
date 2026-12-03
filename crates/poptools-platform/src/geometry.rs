//! Window positions use logical pixels in desktop coordinates, including negative screen origins.
//! Rectangles are half-open. A card flight's source and target are local to its overlay.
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

    fn from_edges(left: i32, top: i32, right: i32, bottom: i32) -> Self {
        Self::new(
            left,
            top,
            right.saturating_sub(left).max(0),
            bottom.saturating_sub(top).max(0),
        )
    }

    fn intersection(self, other: Self) -> Self {
        Self::from_edges(
            self.x.max(other.x),
            self.y.max(other.y),
            self.right().min(other.right()),
            self.bottom().min(other.bottom()),
        )
    }

    fn local_to(self, origin: Point) -> Self {
        Self {
            x: self.x.saturating_sub(origin.x),
            y: self.y.saturating_sub(origin.y),
            ..self
        }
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

    fn inset(self) -> Rect {
        let area = self.bounds();
        let margin = ((area.width.min(area.height) - 1) / 2).clamp(0, 16);
        Rect::new(
            area.x.saturating_add(margin),
            area.y.saturating_add(margin),
            area.width - 2 * margin,
            area.height - 2 * margin,
        )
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

/// Both the closed Decade pack and its expanded panel align to the inset left edge.
pub fn decade_pack_geometry(
    area: WorkArea,
    closed: Size,
    expanded: Size,
    ratio: f64,
) -> (Rect, Rect) {
    let bounds = area.inset();
    let height = closed.height.clamp(0, bounds.height);
    let closed = Rect::new(
        bounds.x,
        anchor_y(bounds, height, ratio),
        closed.width.clamp(0, bounds.width),
        height,
    );
    let height = expanded.height.clamp(0, bounds.height);
    let expanded = Rect::new(
        bounds.x,
        closed.y.min(bounds.bottom().saturating_sub(height)),
        expanded.width.clamp(0, bounds.width),
        height,
    );
    (closed, expanded)
}

/// Center the ZIO dock above the bottom margin, including on very small screens.
pub fn zio_dock_geometry(area: WorkArea, dock: Size) -> Rect {
    let bounds = area.inset();
    let width = dock.width.clamp(0, bounds.width);
    let height = dock.height.clamp(0, bounds.height);
    Rect::new(
        bounds.x.saturating_add((bounds.width - width) / 2),
        bounds.bottom().saturating_sub(height),
        width,
        height,
    )
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct CardFlightGeometry {
    pub bounds: Rect,
    pub source: Rect,
    pub target: Rect,
    pub screen: WorkArea,
    pub preserve_source: bool,
}

/// Compute a padded animation overlay. Preserve the source when a handoff starts
/// outside the work area, e.g. a launcher overlapping the screen boundary.
pub fn card_flight_geometry(
    source: Rect,
    target: Rect,
    area: WorkArea,
    preserve_source: bool,
) -> Option<CardFlightGeometry> {
    let screen = area.bounds();
    let source = if preserve_source {
        source
    } else {
        source.intersection(screen)
    };
    if source.width <= 0 || source.height <= 0 {
        return None;
    }
    let mut bounds = Rect::from_edges(
        source.x.min(target.x).saturating_sub(64),
        source.y.min(target.y).saturating_sub(64),
        source.right().max(target.right()).saturating_add(64),
        source.bottom().max(target.bottom()).saturating_add(64),
    );
    if !preserve_source {
        bounds = bounds.intersection(screen);
    }
    let origin = Point {
        x: bounds.x,
        y: bounds.y,
    };
    Some(CardFlightGeometry {
        bounds,
        source: source.local_to(origin),
        target: target.local_to(origin),
        screen: area,
        preserve_source,
    })
}
