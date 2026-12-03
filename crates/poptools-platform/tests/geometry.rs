use poptools_platform::{
    card_flight_geometry, decade_pack_geometry, edge_drawer_geometry, zio_dock_geometry, Rect,
    Size, WorkArea,
};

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
fn decade_pack_uses_the_inset_left_edge_and_clamps_both_sizes() {
    let area = WorkArea::new(-1280, -100, 1280, 720);
    let (closed, expanded) =
        decade_pack_geometry(area, Size::new(100, 200), Size::new(600, 800), 0.5);
    assert_eq!(closed, Rect::new(-1264, 160, 100, 200));
    assert_eq!(expanded, Rect::new(-1264, -84, 600, 688));
}

#[test]
fn zio_uses_the_bottom_center_and_reduces_margins_on_tiny_screens() {
    let area = WorkArea::new(-1280, -100, 1280, 720);
    assert_eq!(
        zio_dock_geometry(area, Size::new(320, 110)),
        Rect::new(-800, 494, 320, 110)
    );
    assert_eq!(
        zio_dock_geometry(WorkArea::new(2, 3, 1, 1), Size::new(300, 100)),
        Rect::new(2, 3, 1, 1)
    );
}

#[test]
fn card_flight_clips_to_the_source_screen_and_translates_to_local_coordinates() {
    let screen = WorkArea::new(-100, 20, 800, 600);
    let source = Rect::new(-110, 40, 50, 70);
    let target = Rect::new(200, 150, 100, 100);
    let Some(flight) = card_flight_geometry(source, target, screen, false) else {
        panic!("visible source should produce a flight");
    };
    assert_eq!(flight.bounds, Rect::new(-100, 20, 464, 294));
    assert_eq!(flight.source, Rect::new(0, 20, 40, 70));
    assert_eq!(flight.target, Rect::new(300, 130, 100, 100));
    let outside = Rect::new(-250, 40, 50, 70);
    assert!(card_flight_geometry(outside, target, screen, false).is_none());
    let Some(flight) = card_flight_geometry(outside, target, screen, true) else {
        panic!("preserved source should extend the overlay");
    };
    assert_eq!(flight.bounds, Rect::new(-314, -24, 678, 338));
    assert_eq!(flight.source, Rect::new(64, 64, 50, 70));
}
