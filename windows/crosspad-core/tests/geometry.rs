use crosspad_core::frame::Edge;
use crosspad_core::geometry::{Desktop, Point, Rect};

fn one_screen() -> Desktop {
    Desktop::new(vec![Rect::new(0, 0, 1920, 1080)])
}

/// A 1920 x 1080 laptop with a taller 2560 x 1440 screen on its left, top-aligned.
fn two_screens() -> Desktop {
    Desktop::new(vec![
        Rect::new(0, 0, 1920, 1080),
        Rect::new(-2560, 0, 0, 1440),
    ])
}

#[test]
fn width_spans_every_screen() {
    assert_eq!(one_screen().width(), 1920);
    assert_eq!(two_screens().width(), 4480);
}

#[test]
fn entering_places_the_cursor_just_inside_the_edge_at_the_same_height() {
    let d = one_screen();
    assert_eq!(d.entry(Edge::Left, 0), Point::new(0, 0));
    assert_eq!(d.entry(Edge::Right, 65535), Point::new(1919, 1079));
    assert_eq!(d.entry(Edge::Right, 0x8000), Point::new(1919, 540));
}

#[test]
fn entering_uses_the_outermost_screen_on_that_side() {
    let d = two_screens();
    assert_eq!(d.entry(Edge::Left, 65535), Point::new(-2560, 1439));
    assert_eq!(d.entry(Edge::Right, 65535), Point::new(1919, 1079));
}

#[test]
fn among_screens_sharing_the_edge_the_tallest_wins() {
    let d = Desktop::new(vec![
        Rect::new(0, 0, 1920, 1080),
        Rect::new(0, 1080, 1280, 1800),
    ]);
    assert_eq!(d.entry(Edge::Left, 0), Point::new(0, 0));
}

#[test]
fn moves_add_the_delta_and_stay_on_a_real_screen() {
    let d = two_screens();
    let home = Edge::Right;
    assert_eq!(
        d.apply_move(Point::new(100, 100), 5, -3, home).to,
        Point::new(105, 97)
    );
    // Into the gap below the laptop screen: the cursor slides along instead of vanishing.
    assert_eq!(
        d.apply_move(Point::new(100, 1070), 0, 50, home).to,
        Point::new(100, 1079)
    );
    // Across onto the taller screen.
    assert_eq!(
        d.apply_move(Point::new(5, 500), -10, 0, home).to,
        Point::new(-5, 500)
    );
    assert_eq!(
        d.apply_move(Point::new(-5, 1200), 20, 0, home).to,
        Point::new(-1, 1200)
    );
}

#[test]
fn a_push_out_through_the_home_edge_returns_with_its_height() {
    let d = one_screen();
    let m = d.apply_move(Point::new(1919, 540), 3, 0, Edge::Right);
    assert_eq!(m.returned, Some(32_798));
    let m = d.apply_move(Point::new(1919, 0), 1, 0, Edge::Right);
    assert_eq!(m.returned, Some(0));
    // Pushing out through the other side, top or bottom does not return.
    assert_eq!(
        d.apply_move(Point::new(0, 540), -3, 0, Edge::Right)
            .returned,
        None
    );
    assert_eq!(
        d.apply_move(Point::new(500, 0), 0, -9, Edge::Right)
            .returned,
        None
    );
}

#[test]
fn a_push_out_needs_the_edge_to_be_outermost_at_that_height() {
    let d = two_screens();
    // The laptop's left edge continues onto the other screen: no return to a Mac on the left.
    assert_eq!(
        d.apply_move(Point::new(0, 500), -3, 0, Edge::Left).returned,
        None
    );
    assert_eq!(
        d.apply_move(Point::new(-2560, 500), -3, 0, Edge::Left)
            .returned,
        Some(22_771)
    );
}

#[test]
fn height_is_a_fraction_of_the_screen_the_cursor_is_on() {
    let d = two_screens();
    assert_eq!(d.height_of(Point::new(-100, 1439)), 65535);
    assert_eq!(d.height_of(Point::new(100, 0)), 0);
}

#[test]
fn a_cursor_off_every_screen_is_brought_back() {
    let d = two_screens();
    assert_eq!(
        d.apply_move(Point::new(5000, 5000), 0, 0, Edge::Right).to,
        Point::new(1919, 1079)
    );
}
