//! Link frames: `type (u8)`, `length (u16)`, `payload`, big-endian.
//!
//! Bytes arrive from the network, so decoding never panics: anything the protocol does not
//! define is an error, and the caller ends the connection at the first one.

pub const VERSION: u16 = 1;
pub const MAX_PAYLOAD: usize = 4096;
const HEADER: usize = 3;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Edge {
    Left = 1,
    Right = 2,
}

/// Which computer's keyboard and mouse are shared.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Main {
    Mac = 0,
    Pc = 1,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Refusal {
    NeedsPermission = 1,
    Locked = 2,
    OlderChange = 3,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Hello {
    Pair,
    Authenticate([u8; 32]),
}

/// HID boot keyboard report without its reserved byte: every key held right now.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Hash)]
pub struct KeyReport {
    pub modifiers: u8,
    pub keys: [u8; 6],
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Frame {
    // Mac to PC.
    Hello { version: u16, mode: Hello },
    PairNonce([u8; 32]),
    MacPairConfirm,
    PairToken([u8; 32]),
    Ping,
    MacGoodbye,
    Placement(Edge),
    // PC to Mac.
    PairCommit([u8; 32]),
    PairReveal([u8; 32]),
    PcPairConfirm,
    Paired,
    Welcome { version: u16, available: bool },
    Pong,
    PcGoodbye,
    // Input, from the main computer.
    Enter { edge: Edge, height: u16 },
    Leave,
    Move { dx: i16, dy: i16 },
    Buttons(u8),
    Scroll { vertical: i16, horizontal: i16 },
    Keys(KeyReport),
    // Answers, from the other computer.
    Entered { width: u16 },
    Return { height: u16 },
    Availability(bool),
    // Choosing the main computer, both ways.
    Main { change: u32, main: Main },
    MainOk { change: u32 },
    MainRefused { change: u32, reason: Refusal },
}

/// Who may send a frame; the session refuses frames from the wrong side.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Sender {
    Mac,
    Pc,
    /// Input: only the main computer.
    Main,
    /// Answers to input: only the computer that is not the main one.
    Other,
    Either,
}

impl Frame {
    pub fn kind(&self) -> u8 {
        match self {
            Frame::Hello { .. } => 0x01,
            Frame::PairNonce(_) => 0x02,
            Frame::MacPairConfirm => 0x03,
            Frame::PairToken(_) => 0x04,
            Frame::Ping => 0x20,
            Frame::MacGoodbye => 0x21,
            Frame::Placement(_) => 0x33,
            Frame::PairCommit(_) => 0x71,
            Frame::PairReveal(_) => 0x72,
            Frame::PcPairConfirm => 0x73,
            Frame::Paired => 0x74,
            Frame::Welcome { .. } => 0x80,
            Frame::Pong => 0x84,
            Frame::PcGoodbye => 0x85,
            Frame::Enter { .. } => 0x10,
            Frame::Leave => 0x11,
            Frame::Move { .. } => 0x12,
            Frame::Buttons(_) => 0x13,
            Frame::Scroll { .. } => 0x14,
            Frame::Keys(_) => 0x15,
            Frame::Entered { .. } => 0x81,
            Frame::Return { .. } => 0x82,
            Frame::Availability(_) => 0x83,
            Frame::Main { .. } => 0x30,
            Frame::MainOk { .. } => 0x31,
            Frame::MainRefused { .. } => 0x32,
        }
    }

    pub fn sender(&self) -> Sender {
        match self.kind() {
            0x01..=0x04 | 0x20 | 0x21 | 0x33 => Sender::Mac,
            0x71..=0x74 | 0x80 | 0x84 | 0x85 => Sender::Pc,
            0x10..=0x15 => Sender::Main,
            0x81..=0x83 => Sender::Other,
            _ => Sender::Either,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FrameError {
    TooLong,
    UnknownType(u8),
    WrongLength(u8),
    BadValue(u8),
}

pub fn encode(frame: &Frame) -> Vec<u8> {
    let mut p: Vec<u8> = Vec::with_capacity(35);
    match frame {
        Frame::Hello { version, mode } => {
            p.extend_from_slice(&version.to_be_bytes());
            match mode {
                Hello::Pair => p.push(0),
                Hello::Authenticate(token) => {
                    p.push(1);
                    p.extend_from_slice(token);
                }
            }
        }
        Frame::PairNonce(b) | Frame::PairToken(b) | Frame::PairCommit(b) | Frame::PairReveal(b) => {
            p.extend_from_slice(b)
        }
        Frame::MacPairConfirm
        | Frame::Ping
        | Frame::MacGoodbye
        | Frame::PcPairConfirm
        | Frame::Paired
        | Frame::Pong
        | Frame::PcGoodbye
        | Frame::Leave => {}
        Frame::Placement(edge) => p.push(*edge as u8),
        Frame::Welcome { version, available } => {
            p.extend_from_slice(&version.to_be_bytes());
            p.push(u8::from(*available));
        }
        Frame::Enter { edge, height } => {
            p.push(*edge as u8);
            p.extend_from_slice(&height.to_be_bytes());
        }
        Frame::Move { dx, dy } => {
            p.extend_from_slice(&dx.to_be_bytes());
            p.extend_from_slice(&dy.to_be_bytes());
        }
        Frame::Buttons(b) => p.push(*b),
        Frame::Scroll {
            vertical,
            horizontal,
        } => {
            p.extend_from_slice(&vertical.to_be_bytes());
            p.extend_from_slice(&horizontal.to_be_bytes());
        }
        Frame::Keys(r) => {
            p.push(r.modifiers);
            p.push(0);
            p.extend_from_slice(&r.keys);
        }
        Frame::Entered { width } => p.extend_from_slice(&width.to_be_bytes()),
        Frame::Return { height } => p.extend_from_slice(&height.to_be_bytes()),
        Frame::Availability(a) => p.push(u8::from(*a)),
        Frame::Main { change, main } => {
            p.extend_from_slice(&change.to_be_bytes());
            p.push(*main as u8);
        }
        Frame::MainOk { change } => p.extend_from_slice(&change.to_be_bytes()),
        Frame::MainRefused { change, reason } => {
            p.extend_from_slice(&change.to_be_bytes());
            p.push(*reason as u8);
        }
    }
    let mut out = Vec::with_capacity(HEADER + p.len());
    out.push(frame.kind());
    out.extend_from_slice(&(p.len() as u16).to_be_bytes());
    out.extend_from_slice(&p);
    out
}

/// Payload lengths each type allows. HELLO has two: pair, or authenticate with a token.
fn lengths(kind: u8) -> Option<&'static [usize]> {
    Some(match kind {
        0x01 => &[3, 35],
        0x02 | 0x04 | 0x71 | 0x72 => &[32],
        0x03 | 0x20 | 0x21 | 0x73 | 0x74 | 0x84 | 0x85 | 0x11 => &[0],
        0x33 | 0x13 | 0x83 => &[1],
        0x80 | 0x10 => &[3],
        0x12 | 0x14 | 0x31 => &[4],
        0x15 => &[8],
        0x81 | 0x82 => &[2],
        0x30 | 0x32 => &[5],
        _ => return None,
    })
}

/// Accumulates bytes from the stream and yields whole frames.
#[derive(Debug, Default)]
pub struct Decoder {
    buf: Vec<u8>,
    failed: Option<FrameError>,
}

impl Decoder {
    pub fn push(&mut self, bytes: &[u8]) {
        if self.failed.is_none() {
            self.buf.extend_from_slice(bytes);
        }
    }

    /// `Ok(None)` means more bytes are needed. After an error every call returns it again.
    pub fn next_frame(&mut self) -> Result<Option<Frame>, FrameError> {
        if let Some(e) = self.failed {
            return Err(e);
        }
        match self.take() {
            Err(e) => {
                self.failed = Some(e);
                self.buf.clear();
                Err(e)
            }
            ok => ok,
        }
    }

    fn take(&mut self) -> Result<Option<Frame>, FrameError> {
        if self.buf.len() < HEADER {
            return Ok(None);
        }
        let kind = self.buf[0];
        let len = usize::from(u16::from_be_bytes([self.buf[1], self.buf[2]]));
        if len > MAX_PAYLOAD {
            return Err(FrameError::TooLong);
        }
        let allowed = lengths(kind).ok_or(FrameError::UnknownType(kind))?;
        if !allowed.contains(&len) {
            return Err(FrameError::WrongLength(kind));
        }
        if self.buf.len() < HEADER + len {
            return Ok(None);
        }
        let frame = parse(kind, &self.buf[HEADER..HEADER + len])?;
        self.buf.drain(..HEADER + len);
        Ok(Some(frame))
    }
}

fn u16_at(p: &[u8], i: usize) -> u16 {
    u16::from_be_bytes([p[i], p[i + 1]])
}

fn i16_at(p: &[u8], i: usize) -> i16 {
    i16::from_be_bytes([p[i], p[i + 1]])
}

fn u32_at(p: &[u8], i: usize) -> u32 {
    u32::from_be_bytes([p[i], p[i + 1], p[i + 2], p[i + 3]])
}

fn bytes32(p: &[u8]) -> [u8; 32] {
    let mut b = [0; 32];
    b.copy_from_slice(&p[..32]);
    b
}

fn edge(kind: u8, v: u8) -> Result<Edge, FrameError> {
    match v {
        1 => Ok(Edge::Left),
        2 => Ok(Edge::Right),
        _ => Err(FrameError::BadValue(kind)),
    }
}

fn flag(kind: u8, v: u8) -> Result<bool, FrameError> {
    match v {
        0 => Ok(false),
        1 => Ok(true),
        _ => Err(FrameError::BadValue(kind)),
    }
}

/// `p` already has one of the lengths `lengths(kind)` allows.
fn parse(kind: u8, p: &[u8]) -> Result<Frame, FrameError> {
    Ok(match kind {
        0x01 => {
            let version = u16_at(p, 0);
            let mode = match (p[2], p.len()) {
                (0, 3) => Hello::Pair,
                (1, 35) => Hello::Authenticate(bytes32(&p[3..])),
                (0 | 1, _) => return Err(FrameError::WrongLength(kind)),
                _ => return Err(FrameError::BadValue(kind)),
            };
            Frame::Hello { version, mode }
        }
        0x02 => Frame::PairNonce(bytes32(p)),
        0x03 => Frame::MacPairConfirm,
        0x04 => Frame::PairToken(bytes32(p)),
        0x20 => Frame::Ping,
        0x21 => Frame::MacGoodbye,
        0x33 => Frame::Placement(edge(kind, p[0])?),
        0x71 => Frame::PairCommit(bytes32(p)),
        0x72 => Frame::PairReveal(bytes32(p)),
        0x73 => Frame::PcPairConfirm,
        0x74 => Frame::Paired,
        0x80 => Frame::Welcome {
            version: u16_at(p, 0),
            available: flag(kind, p[2])?,
        },
        0x84 => Frame::Pong,
        0x85 => Frame::PcGoodbye,
        0x10 => Frame::Enter {
            edge: edge(kind, p[0])?,
            height: u16_at(p, 1),
        },
        0x11 => Frame::Leave,
        0x12 => Frame::Move {
            dx: i16_at(p, 0),
            dy: i16_at(p, 2),
        },
        0x13 => Frame::Buttons(p[0]),
        0x14 => Frame::Scroll {
            vertical: i16_at(p, 0),
            horizontal: i16_at(p, 2),
        },
        0x15 => {
            let mut keys = [0; 6];
            keys.copy_from_slice(&p[2..8]);
            Frame::Keys(KeyReport {
                modifiers: p[0],
                keys,
            })
        }
        0x81 => Frame::Entered {
            width: u16_at(p, 0),
        },
        0x82 => Frame::Return {
            height: u16_at(p, 0),
        },
        0x83 => Frame::Availability(flag(kind, p[0])?),
        0x30 => Frame::Main {
            change: u32_at(p, 0),
            main: match p[4] {
                0 => Main::Mac,
                1 => Main::Pc,
                _ => return Err(FrameError::BadValue(kind)),
            },
        },
        0x31 => Frame::MainOk {
            change: u32_at(p, 0),
        },
        0x32 => Frame::MainRefused {
            change: u32_at(p, 0),
            reason: match p[4] {
                1 => Refusal::NeedsPermission,
                2 => Refusal::Locked,
                3 => Refusal::OlderChange,
                _ => return Err(FrameError::BadValue(kind)),
            },
        },
        _ => return Err(FrameError::UnknownType(kind)),
    })
}
