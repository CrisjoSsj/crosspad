//! The PC's screens in physical pixels over the virtual desktop: where the cursor enters,
//! where a move lands, and when a move pushes it back out through the edge facing the Mac.

use crate::frame::Edge;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Point {
    pub x: i32,
    pub y: i32,
}

impl Point {
    pub const fn new(x: i32, y: i32) -> Self {
        Point { x, y }
    }
}

/// `right` and `bottom` are exclusive, as in Win32 `RECT`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Rect {
    pub left: i32,
    pub top: i32,
    pub right: i32,
    pub bottom: i32,
}

impl Rect {
    pub const fn new(left: i32, top: i32, right: i32, bottom: i32) -> Self {
        Rect {
            left,
            top,
            right,
            bottom,
        }
    }

    fn contains(&self, p: Point) -> bool {
        p.x >= self.left && p.x < self.right && p.y >= self.top && p.y < self.bottom
    }

    fn height(&self) -> i32 {
        self.bottom - self.top
    }

    fn clamp(&self, p: Point) -> Point {
        Point::new(
            p.x.clamp(self.left, self.right - 1),
            p.y.clamp(self.top, self.bottom - 1),
        )
    }

    fn distance(&self, p: Point) -> i64 {
        let c = self.clamp(p);
        let (dx, dy) = (i64::from(c.x - p.x), i64::from(c.y - p.y));
        dx * dx + dy * dy
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Moved {
    pub to: Point,
    /// The height to send in RETURN when the move pushed out through the home edge.
    pub returned: Option<u16>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Desktop {
    monitors: Vec<Rect>,
}

impl Desktop {
    /// At least one monitor; an empty list becomes a single 1 × 1 screen so nothing divides by 0.
    pub fn new(monitors: Vec<Rect>) -> Self {
        let monitors: Vec<Rect> = monitors
            .into_iter()
            .filter(|r| r.right > r.left && r.bottom > r.top)
            .collect();
        if monitors.is_empty() {
            return Desktop {
                monitors: vec![Rect::new(0, 0, 1, 1)],
            };
        }
        Desktop { monitors }
    }

    /// The units of MOVE across the whole desktop, sent in ENTERED for the long push back.
    pub fn width(&self) -> u16 {
        let left = self.monitors.iter().map(|m| m.left).min().unwrap_or(0);
        let right = self.monitors.iter().map(|m| m.right).max().unwrap_or(1);
        u16::try_from(right - left).unwrap_or(u16::MAX)
    }

    fn nearest(&self, p: Point) -> &Rect {
        self.monitors
            .iter()
            .min_by_key(|m| m.distance(p))
            .unwrap_or(&self.monitors[0])
    }

    pub fn entry(&self, edge: Edge, height: u16) -> Point {
        let outermost = match edge {
            Edge::Left => self.monitors.iter().map(|m| m.left).min(),
            Edge::Right => self.monitors.iter().map(|m| m.right).max(),
        }
        .unwrap_or(0);
        let m = self
            .monitors
            .iter()
            .filter(|m| match edge {
                Edge::Left => m.left == outermost,
                Edge::Right => m.right == outermost,
            })
            .max_by_key(|m| m.height())
            .unwrap_or(&self.monitors[0]);
        let span = i64::from(m.height() - 1);
        let y = m.top + ((i64::from(height) * span + 32_767) / 65_535) as i32;
        let x = match edge {
            Edge::Left => m.left,
            Edge::Right => m.right - 1,
        };
        Point::new(x, y)
    }

    pub fn height_of(&self, p: Point) -> u16 {
        let m = self.nearest(p);
        let span = i64::from(m.height() - 1);
        if span == 0 {
            return 0;
        }
        let y = i64::from(m.clamp(p).y - m.top);
        ((y * 65_535 + span / 2) / span) as u16
    }

    /// The Mac already applied its acceleration, so the delta is added as is.
    pub fn apply_move(&self, from: Point, dx: i16, dy: i16, home: Edge) -> Moved {
        let current = *self.nearest(from);
        let from = current.clamp(from);
        let target = Point::new(from.x + i32::from(dx), from.y + i32::from(dy));
        if self.monitors.iter().any(|m| m.contains(target)) {
            return Moved {
                to: target,
                returned: None,
            };
        }
        let beside = Point::new(target.x, from.y);
        let out_home = match home {
            Edge::Left => target.x < current.left,
            Edge::Right => target.x >= current.right,
        } && !self.monitors.iter().any(|m| m.contains(beside));
        Moved {
            to: current.clamp(target),
            returned: out_home.then(|| self.height_of(from)),
        }
    }
}
