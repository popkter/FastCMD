use fastcmd_platform::{edge_drawer_geometry, Rect, Size, WorkArea};

#[test]
fn edge_drawer_on_a_secondary_screen_stays_adjacent_at_the_bottom() {
    let area = WorkArea::new(-1280, -100, 1280, 720);
    let (notch, drawer) = edge_drawer_geometry(area, Size::new(24, 80), Size::new(320, 420), 1.2);
    assert_eq!(notch, Rect::new(-24, 540, 24, 80));
    assert_eq!(drawer, Rect::new(-344, 200, 320, 420));
    let (notch, drawer) = edge_drawer_geometry(
        WorkArea::new(0, 0, 1, 1),
        Size::new(30, 80),
        Size::new(320, 420),
        0.5,
    );
    assert_eq!(notch, Rect::new(0, 0, 1, 1));
    assert_eq!(drawer.width, 0);
}

#[test]
fn edge_drawer_clamps_the_drawer_inside_the_work_area() {
    let area = WorkArea::new(0, 0, 1280, 720);
    let (notch, drawer) = edge_drawer_geometry(area, Size::new(40, 80), Size::new(320, 480), 0.5);
    assert_eq!(notch, Rect::new(1240, 320, 40, 80));
    // The drawer keeps its top at the notch but never crosses the bottom edge.
    assert_eq!(drawer, Rect::new(920, 240, 320, 480));
    // Oversized requests shrink instead of leaving the work area.
    let (notch, drawer) =
        edge_drawer_geometry(area, Size::new(5000, 10000), Size::new(5000, 10000), 0.0);
    assert_eq!(notch, Rect::new(0, 0, 1280, 720));
    assert_eq!(drawer, Rect::new(0, 0, 0, 720));
}
