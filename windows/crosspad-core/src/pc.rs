//! The PC side of the link as a state machine without I/O.
//!
//! The app feeds it every [`Input`] with the current time and carries out the [`Action`]s it
//! returns. It never waits by itself: the network thread blocks until [`Pc::next_deadline`]
//! and then calls [`Pc::tick`], so nothing polls.

use std::collections::BTreeMap;

use crate::frame::{
    Edge, Frame, Hello, KeyReport, Main, Refusal, Sender, HELLO_VERSION, WELCOME_VERSION,
};
use crate::geometry::{Desktop, Point};
use crate::keys::{
    diff_buttons, diff_keys, is_rollover, mac_shortcuts, ButtonChange, KeyChange, BUTTON_MASK,
};
use crate::pairing::{self, Bytes32};

pub type Millis = u64;
pub type ConnId = u64;

/// A connection that says nothing is dropped; ours, not the protocol's, to free the slot.
pub const HELLO_LIMIT: Millis = 10_000;
pub const WRONG_TOKEN_DELAY: Millis = 1_000;
pub const SILENCE_LIMIT: Millis = 3_000;
pub const MAIN_ANSWER_LIMIT: Millis = 3_000;
/// Input sent before the other side saw a change of the main one is ignored this long.
pub const STRAY_INPUT_GRACE: Millis = 3_000;
pub const ENTERED_LIMIT: Millis = 1_500;
pub const PAIRING_WINDOW: Millis = 120_000;
pub const PAIR_ANSWER_LIMIT: Millis = 60_000;
pub const PAIR_ATTEMPT_LIMIT: Millis = 120_000;
/// The Mac sends PING every second. With this much silence a key release may be on its way, so
/// a held key stops repeating until something arrives.
pub const REPEAT_SILENCE: Millis = 1_500;
pub const LONG_PUSH_MIN: i64 = 4_000;
pub const LONG_PUSH_MARGIN: i64 = 1_000;
/// The Mac needs one or two; the limit keeps anybody on the network from filling the app.
pub const MAX_CONNECTIONS: usize = 8;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Choice {
    pub change: u32,
    pub main: Main,
}

impl Choice {
    /// The higher change number wins; equal numbers with different answers, the Mac.
    pub fn winner(a: Choice, b: Choice) -> Choice {
        if a.change != b.change {
            return if a.change > b.change { a } else { b };
        }
        if a.main == b.main {
            a
        } else {
            Choice {
                change: a.change,
                main: Main::Mac,
            }
        }
    }
}

/// How the person set key repeat in Windows.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct KeyRepeat {
    pub delay: Millis,
    pub interval: Millis,
}

impl KeyRepeat {
    /// From `SPI_GETKEYBOARDDELAY` (0 to 3: 250 ms to 1 s) and `SPI_GETKEYBOARDSPEED` (0 to 31:
    /// 2.5 to 30 keys a second).
    pub fn from_windows(delay: u32, speed: u32) -> KeyRepeat {
        let per_ten_seconds = 25 + 275 * Millis::from(speed.min(31)) / 31;
        KeyRepeat {
            delay: 250 * (Millis::from(delay.min(3)) + 1),
            interval: 10_000 / per_ten_seconds,
        }
    }
}

pub trait Env {
    fn random32(&mut self) -> Bytes32;
    fn cursor(&self) -> Point;
    fn desktop(&self) -> Desktop;
    fn key_repeat(&self) -> KeyRepeat;
    /// Keeps the paired Mac's token hash; false when it could not be written.
    fn store_pairing(&mut self, token_hash: &Bytes32) -> bool;
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Input {
    Connected(ConnId),
    Received(ConnId, Frame),
    /// Bytes that are not frames, or a TLS failure: the connection must end.
    Broken(ConnId),
    /// The other side or the network closed it.
    Closed(ConnId),
    SwitchOn,
    SwitchOff,
    Quit,
    OpenPairing,
    CancelPairing,
    ConfirmCode,
    ChooseMain(Main),
    /// Locked, asleep, a UAC prompt, or an administrator window in front: input cannot reach
    /// the desktop and the hooks are blind.
    Blocked(bool),
    /// After sleep the clock jumped; that silence was not the Mac's.
    Woke,
    // From the hooks, only while the PC is the main one.
    PushedOut {
        height: u16,
    },
    LocalMove {
        dx: i16,
        dy: i16,
    },
    LocalButtons(u8),
    LocalKeys(KeyReport),
    LocalScroll {
        vertical: i16,
        horizontal: i16,
    },
    Emergency,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Action {
    Send(ConnId, Frame),
    Close(ConnId),
    Listen(bool),
    PlaceCursor(Point),
    MoveCursor(Point),
    Button(ButtonChange),
    Key(KeyChange),
    /// Types these characters whatever the keyboard layout is.
    Text(String),
    /// Taps a key that does nothing, so that releasing Alt or the Windows key after it does not
    /// open the menu bar or the Start menu.
    MaskModifiers,
    Scroll {
        vertical: i16,
        horizontal: i16,
    },
    ShowCode(String),
    HideCode,
    /// Both sides confirmed the code. Not `saved`: the disk refused it and nothing changed.
    PairingEnded {
        saved: bool,
    },
    StoreMain(Choice),
    /// Low-level hooks on or off. On only while the PC is the main one.
    Capture(bool),
    /// The PC's cursor went to the Mac: freeze and hide it here.
    LeaveScreen,
    /// The PC's cursor is back: show it just inside this edge at this height.
    BackHome {
        edge: Edge,
        height: u16,
    },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Phase {
    /// Each computer has its own cursor.
    Idle,
    /// The Mac is the main one and its cursor is here.
    Active,
    /// The PC is the main one and its cursor is on the Mac.
    Remote,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Status {
    Off,
    Waiting {
        paired: bool,
    },
    Pairing {
        code: Option<String>,
    },
    Connected {
        main: Main,
        phase: Phase,
        refused: Option<Refusal>,
        blocked: bool,
    },
}

#[derive(Debug)]
enum PairStep {
    Nonce,
    Compare { mac_ok: bool, pc_ok: bool },
    Token,
}

#[derive(Debug)]
struct Attempt {
    pc_nonce: Bytes32,
    ends: Millis,
    /// When the Mac owes an answer.
    answer_due: Option<Millis>,
    step: PairStep,
}

#[derive(Debug)]
enum Conn {
    AwaitHello { until: Millis },
    Rejected { close_at: Millis },
    Pairing(Attempt),
}

#[derive(Debug, Clone, Copy)]
enum Answer {
    Ok(u32),
    Refused(u32),
}

#[derive(Debug)]
struct Settle {
    theirs: Option<Choice>,
    answer: Option<Answer>,
    due: Millis,
}

#[derive(Debug)]
struct Pending {
    want: Choice,
    due: Millis,
}

/// The key held on the Mac that Windows would repeat if it were its own.
#[derive(Debug, Clone, Copy)]
struct Repeat {
    usage: u8,
    due: Millis,
}

#[derive(Debug)]
enum Away {
    None,
    Active {
        home: Edge,
        buttons: u8,
        /// What Windows has down, which is the Mac's report without `lifted`.
        keys: KeyReport,
        repeat: Option<Repeat>,
        /// Modifiers held on the Mac but released here so that text could be typed.
        lifted: u8,
    },
    Remote {
        entered: bool,
        due: Millis,
        height: u16,
        width: u16,
        push: i64,
        buttons: u8,
        keys: KeyReport,
    },
}

#[derive(Debug)]
struct Link {
    id: ConnId,
    heard: Millis,
    settle: Option<Settle>,
    pending: Option<Pending>,
    away: Away,
    changed_at: Millis,
    refused: Option<Refusal>,
    mac_available: bool,
}

pub struct Pc {
    fingerprint: Bytes32,
    paired: Option<Bytes32>,
    choice: Choice,
    on: bool,
    blocked: bool,
    window: Option<Millis>,
    code: Option<String>,
    placement: Option<Edge>,
    conns: BTreeMap<ConnId, Conn>,
    link: Option<Link>,
    capturing: bool,
    out: Vec<Action>,
}

/// A keyboard repeats the last key pressed; modifiers and Pause do not repeat.
fn repeats(usage: u8) -> bool {
    const PAUSE: u8 = 0x48;
    usage < 0xE0 && usage != PAUSE
}

/// Ctrl, Alt and the Windows key, both sides: with them down a character becomes a shortcut.
const NOT_WITH_TEXT: u8 = 0b1101_1101;
/// Alt and the Windows key open a menu when they go up without another key in between.
const OPENS_A_MENU: u8 = 0b1100_1100;

/// Presses again what was released for text, because it changes what a click or the wheel does.
fn press_lifted(keys: &mut KeyReport, lifted: &mut u8) -> Vec<Action> {
    let down = KeyReport {
        modifiers: keys.modifiers | std::mem::take(lifted),
        ..*keys
    };
    let out = diff_keys(keys, &down).into_iter().map(Action::Key);
    let out = out.collect();
    *keys = down;
    out
}

fn opposite(e: Edge) -> Edge {
    match e {
        Edge::Left => Edge::Right,
        Edge::Right => Edge::Left,
    }
}

impl Pc {
    /// Starts switched off; `Input::SwitchOn` opens the listener.
    pub fn new(fingerprint: Bytes32, paired: Option<Bytes32>, choice: Choice) -> Pc {
        Pc {
            fingerprint,
            paired,
            choice,
            on: false,
            blocked: false,
            window: None,
            code: None,
            placement: None,
            conns: BTreeMap::new(),
            link: None,
            capturing: false,
            out: Vec::new(),
        }
    }

    pub fn choice(&self) -> Choice {
        self.choice
    }

    /// A Mac may connect, now or later, whether or not sharing is on.
    pub fn is_paired(&self) -> bool {
        self.paired.is_some()
    }

    /// The PC edge that faces the Mac, once the Mac said it.
    pub fn placement(&self) -> Option<Edge> {
        self.placement
    }

    /// False while the connected Mac is locked or switched off.
    pub fn mac_accepts(&self) -> bool {
        self.link.as_ref().is_none_or(|l| l.mac_available)
    }

    pub fn is_settled(&self) -> bool {
        self.link.as_ref().is_some_and(|l| l.settle.is_none())
    }

    pub fn phase(&self) -> Phase {
        match self.link.as_ref().map(|l| &l.away) {
            Some(Away::Active { .. }) => Phase::Active,
            Some(Away::Remote { .. }) => Phase::Remote,
            _ => Phase::Idle,
        }
    }

    pub fn status(&self) -> Status {
        if !self.on {
            return Status::Off;
        }
        let attempt = self.conns.values().any(|c| matches!(c, Conn::Pairing(_)));
        if attempt || self.window.is_some() {
            return Status::Pairing {
                code: self.code.clone(),
            };
        }
        match &self.link {
            Some(l) => Status::Connected {
                main: self.choice.main,
                phase: self.phase(),
                refused: l.refused,
                blocked: self.blocked,
            },
            None => Status::Waiting {
                paired: self.paired.is_some(),
            },
        }
    }

    pub fn next_deadline(&self) -> Option<Millis> {
        let mut all: Vec<Millis> = Vec::new();
        all.extend(self.window);
        for c in self.conns.values() {
            match c {
                Conn::AwaitHello { until } => all.push(*until),
                Conn::Rejected { close_at } => all.push(*close_at),
                Conn::Pairing(a) => {
                    all.push(a.ends);
                    all.extend(a.answer_due);
                }
            }
        }
        if let Some(l) = &self.link {
            all.push(l.heard + SILENCE_LIMIT);
            all.extend(l.settle.as_ref().map(|s| s.due));
            all.extend(l.pending.as_ref().map(|p| p.due));
            match l.away {
                Away::Remote {
                    entered: false,
                    due,
                    ..
                } => all.push(due),
                Away::Active {
                    repeat: Some(r), ..
                } => all.push(r.due),
                _ => {}
            }
        }
        all.into_iter().min()
    }

    pub fn handle(&mut self, input: Input, now: Millis, env: &mut impl Env) -> Vec<Action> {
        match input {
            Input::SwitchOn => {
                if !self.on {
                    self.on = true;
                    self.out.push(Action::Listen(true));
                }
            }
            Input::SwitchOff | Input::Quit => {
                if self.on {
                    self.shutdown(env);
                    self.on = false;
                    self.out.push(Action::Listen(false));
                }
            }
            Input::OpenPairing => {
                if self.on {
                    self.window = Some(now + PAIRING_WINDOW);
                }
            }
            Input::CancelPairing => {
                let ids: Vec<ConnId> = self.attempt_ids();
                for id in ids {
                    self.end_attempt(id);
                }
                self.window = None;
            }
            Input::ConfirmCode => self.confirm_code(now),
            Input::ChooseMain(m) => self.choose(m, now, env),
            Input::Blocked(b) => self.set_blocked(b, env),
            Input::Woke => {
                if let Some(l) = &mut self.link {
                    l.heard = now;
                }
            }
            Input::Connected(id) => {
                let open = self.conns.len() + usize::from(self.link.is_some());
                if self.on && open < MAX_CONNECTIONS {
                    self.conns.insert(
                        id,
                        Conn::AwaitHello {
                            until: now + HELLO_LIMIT,
                        },
                    );
                } else {
                    self.out.push(Action::Close(id));
                }
            }
            Input::Received(id, f) => self.received(id, f, now, env),
            Input::Broken(id) => self.drop_conn(id, true),
            Input::Closed(id) => self.drop_conn(id, false),
            Input::PushedOut { height } => self.leave_screen(height, now),
            Input::LocalMove { dx, dy } => self.local_move(dx, dy),
            Input::LocalButtons(b) => self.local_buttons(b),
            Input::LocalKeys(r) => self.local_keys(r),
            Input::LocalScroll {
                vertical,
                horizontal,
            } => {
                if self.remote_entered() {
                    self.send(Frame::Scroll {
                        vertical,
                        horizontal,
                    });
                }
            }
            Input::Emergency => self.end_remote(true, None),
        }
        self.finish()
    }

    pub fn tick(&mut self, now: Millis, env: &mut impl Env) -> Vec<Action> {
        if self.window.is_some_and(|end| now >= end) {
            self.window = None;
        }
        let ids: Vec<ConnId> = self.conns.keys().copied().collect();
        for id in ids {
            let expired_attempt = match self.conns.get(&id) {
                Some(Conn::AwaitHello { until }) if now >= *until => {
                    self.conns.remove(&id);
                    self.out.push(Action::Close(id));
                    false
                }
                Some(Conn::Rejected { close_at }) if now >= *close_at => {
                    self.conns.remove(&id);
                    self.out.push(Action::Close(id));
                    false
                }
                Some(Conn::Pairing(a)) => now >= a.ends || a.answer_due.is_some_and(|d| now >= d),
                _ => false,
            };
            if expired_attempt {
                self.end_attempt(id);
            }
        }
        let lost = self.link.as_ref().is_some_and(|l| {
            now >= l.heard + SILENCE_LIMIT
                || l.settle.as_ref().is_some_and(|s| now >= s.due)
                || l.pending.as_ref().is_some_and(|p| now >= p.due)
        });
        if lost {
            self.lose_link(true);
        } else if let Some(Link {
            heard,
            away: Away::Active {
                repeat: Some(r), ..
            },
            ..
        }) = &mut self.link
        {
            if now >= r.due {
                // From now, not from when it was due: a late wake must not type a burst.
                r.due = now + env.key_repeat().interval.max(1);
                if now < *heard + REPEAT_SILENCE {
                    self.out.push(Action::Key(KeyChange {
                        usage: r.usage,
                        down: true,
                    }));
                }
            }
        } else if let Some(Away::Remote {
            entered: false,
            due,
            ..
        }) = self.link.as_ref().map(|l| &l.away)
        {
            if now >= *due {
                self.end_remote(true, None);
            }
        }
        self.finish()
    }

    // ---- plumbing ------------------------------------------------------------------------

    fn finish(&mut self) -> Vec<Action> {
        let want = self.on && !self.blocked && self.is_settled() && self.choice.main == Main::Pc;
        if want != self.capturing {
            self.capturing = want;
            self.out.push(Action::Capture(want));
        }
        std::mem::take(&mut self.out)
    }

    fn send(&mut self, f: Frame) {
        if let Some(l) = &self.link {
            self.out.push(Action::Send(l.id, f));
        }
    }

    fn available(&self) -> bool {
        self.on && !self.blocked
    }

    fn store_main(&mut self, c: Choice, now: Millis) {
        self.choice = c;
        self.out.push(Action::StoreMain(c));
        if let Some(l) = &mut self.link {
            l.changed_at = now;
        }
    }

    fn attempt_ids(&self) -> Vec<ConnId> {
        self.conns
            .iter()
            .filter(|(_, c)| matches!(c, Conn::Pairing(_)))
            .map(|(id, _)| *id)
            .collect()
    }

    fn end_attempt(&mut self, id: ConnId) {
        self.conns.remove(&id);
        self.out.push(Action::Close(id));
        self.out.push(Action::HideCode);
        self.code = None;
        self.window = None;
    }

    fn drop_conn(&mut self, id: ConnId, close: bool) {
        if self.link.as_ref().is_some_and(|l| l.id == id) {
            self.lose_link(close);
            return;
        }
        if let Some(c) = self.conns.remove(&id) {
            if matches!(c, Conn::Pairing(_)) {
                self.out.push(Action::HideCode);
                self.code = None;
                self.window = None;
            }
            if close {
                self.out.push(Action::Close(id));
            }
        }
    }

    fn shutdown(&mut self, env: &mut impl Env) {
        if self.link.is_some() {
            self.end_active(true, env);
            self.end_remote(true, None);
            self.send(Frame::PcGoodbye);
            if let Some(l) = self.link.take() {
                self.out.push(Action::Close(l.id));
            }
        }
        let ids: Vec<ConnId> = self.conns.keys().copied().collect();
        for id in ids {
            self.drop_conn(id, true);
        }
        self.window = None;
        self.code = None;
    }

    /// The link is gone: nothing can be sent, but everything held here is released and the
    /// PC's own cursor comes home.
    fn lose_link(&mut self, close: bool) {
        let Some(mut l) = self.link.take() else {
            return;
        };
        match std::mem::replace(&mut l.away, Away::None) {
            Away::Active { buttons, keys, .. } => self.release_here(buttons, keys),
            Away::Remote { height, .. } => self.out.push(Action::BackHome {
                edge: self.placement.unwrap_or(Edge::Left),
                height,
            }),
            Away::None => {}
        }
        if close {
            self.out.push(Action::Close(l.id));
        }
    }

    fn release_here(&mut self, buttons: u8, keys: KeyReport) {
        for c in diff_buttons(buttons, 0) {
            self.out.push(Action::Button(c));
        }
        for k in diff_keys(&keys, &KeyReport::default()) {
            self.out.push(Action::Key(k));
        }
    }

    /// Leaves `active`, releasing everything; RETURN tells the Mac its cursor is back.
    fn end_active(&mut self, send_return: bool, env: &impl Env) {
        let Some(l) = &mut self.link else { return };
        if !matches!(l.away, Away::Active { .. }) {
            return;
        }
        if let Away::Active { buttons, keys, .. } = std::mem::replace(&mut l.away, Away::None) {
            self.release_here(buttons, keys);
            if send_return {
                let height = env.desktop().height_of(env.cursor());
                self.send(Frame::Return { height });
            }
        }
    }

    /// Leaves `remote`: with `say`, the Mac is told to release and that the cursor left.
    fn end_remote(&mut self, say: bool, at: Option<u16>) {
        let Some(l) = &mut self.link else { return };
        if !matches!(l.away, Away::Remote { .. }) {
            return;
        }
        if let Away::Remote {
            buttons,
            keys,
            height,
            ..
        } = std::mem::replace(&mut l.away, Away::None)
        {
            if say {
                if buttons != 0 {
                    self.send(Frame::Buttons(0));
                }
                if keys != KeyReport::default() {
                    self.send(Frame::Keys(KeyReport::default()));
                }
                self.send(Frame::Leave);
            }
            self.out.push(Action::BackHome {
                edge: self.placement.unwrap_or(Edge::Left),
                height: at.unwrap_or(height),
            });
        }
    }

    fn end_away(&mut self, env: &impl Env) {
        self.end_active(true, env);
        self.end_remote(true, None);
    }

    // ---- frames --------------------------------------------------------------------------

    fn received(&mut self, id: ConnId, f: Frame, now: Millis, env: &mut impl Env) {
        if self.link.as_ref().is_some_and(|l| l.id == id) {
            self.link_frame(f, now, env);
            return;
        }
        match self.conns.get(&id) {
            None | Some(Conn::Rejected { .. }) => {}
            Some(Conn::AwaitHello { .. }) => self.hello(id, f, now, env),
            Some(Conn::Pairing(_)) => self.pairing_frame(id, f, now, env),
        }
    }

    fn hello(&mut self, id: ConnId, f: Frame, now: Millis, env: &mut impl Env) {
        let Frame::Hello {
            version: HELLO_VERSION,
            mode,
        } = f
        else {
            self.drop_conn(id, true);
            return;
        };
        match mode {
            Hello::Authenticate(token) => {
                let ok = self
                    .paired
                    .is_some_and(|p| pairing::same_secret(&p, &pairing::token_hash(&token)));
                if ok {
                    self.welcome(id, now);
                } else {
                    self.conns.insert(
                        id,
                        Conn::Rejected {
                            close_at: now + WRONG_TOKEN_DELAY,
                        },
                    );
                }
            }
            Hello::Pair => {
                let open = self.window.is_some_and(|end| now < end);
                if !open || !self.attempt_ids().is_empty() {
                    self.drop_conn(id, true);
                    return;
                }
                let pc_nonce = env.random32();
                self.out.push(Action::Send(
                    id,
                    Frame::PairCommit(pairing::commitment(&pc_nonce)),
                ));
                self.conns.insert(
                    id,
                    Conn::Pairing(Attempt {
                        pc_nonce,
                        ends: now + PAIR_ATTEMPT_LIMIT,
                        answer_due: Some(now + PAIR_ANSWER_LIMIT),
                        step: PairStep::Nonce,
                    }),
                );
            }
        }
    }

    fn welcome(&mut self, id: ConnId, now: Millis) {
        self.conns.remove(&id);
        self.lose_link(true);
        self.link = Some(Link {
            id,
            heard: now,
            settle: Some(Settle {
                theirs: None,
                answer: None,
                due: now + MAIN_ANSWER_LIMIT,
            }),
            pending: None,
            away: Away::None,
            changed_at: now,
            refused: None,
            mac_available: true,
        });
        let available = self.available();
        self.send(Frame::Welcome {
            version: WELCOME_VERSION,
            available,
        });
        self.send(Frame::Main {
            change: self.choice.change,
            main: self.choice.main,
        });
    }

    fn pairing_frame(&mut self, id: ConnId, f: Frame, now: Millis, env: &mut impl Env) {
        let Some(Conn::Pairing(a)) = self.conns.get_mut(&id) else {
            return;
        };
        match (&mut a.step, f) {
            (PairStep::Nonce, Frame::PairNonce(mac_nonce)) => {
                let digest = pairing::pair_digest(&self.fingerprint, &mac_nonce, &a.pc_nonce);
                let code = pairing::code(&digest);
                let reveal = Frame::PairReveal(a.pc_nonce);
                a.step = PairStep::Compare {
                    mac_ok: false,
                    pc_ok: false,
                };
                a.answer_due = Some(now + PAIR_ANSWER_LIMIT);
                self.out.push(Action::Send(id, reveal));
                self.out.push(Action::ShowCode(code.clone()));
                self.code = Some(code);
            }
            (
                PairStep::Compare {
                    mac_ok: mac_ok @ false,
                    pc_ok,
                },
                Frame::MacPairConfirm,
            ) => {
                *mac_ok = true;
                if *pc_ok {
                    a.step = PairStep::Token;
                    a.answer_due = Some(now + PAIR_ANSWER_LIMIT);
                } else {
                    a.answer_due = None;
                }
            }
            (PairStep::Token, Frame::PairToken(token)) => {
                let hash = pairing::token_hash(&token);
                let saved = env.store_pairing(&hash);
                self.out.push(Action::PairingEnded { saved });
                if !saved {
                    // Without PAIRED the Mac keeps nothing either, so both sides agree.
                    self.end_attempt(id);
                    return;
                }
                self.paired = Some(hash);
                self.out.push(Action::Send(id, Frame::Paired));
                self.out.push(Action::HideCode);
                self.code = None;
                self.window = None;
                // The Mac now authenticates with its token, here or on a new connection.
                self.conns.insert(
                    id,
                    Conn::AwaitHello {
                        until: now + HELLO_LIMIT,
                    },
                );
            }
            _ => self.end_attempt(id),
        }
    }

    fn confirm_code(&mut self, now: Millis) {
        for id in self.attempt_ids() {
            let Some(Conn::Pairing(a)) = self.conns.get_mut(&id) else {
                continue;
            };
            if let PairStep::Compare {
                mac_ok,
                pc_ok: pc_ok @ false,
            } = &mut a.step
            {
                *pc_ok = true;
                if *mac_ok {
                    a.step = PairStep::Token;
                    a.answer_due = Some(now + PAIR_ANSWER_LIMIT);
                }
                self.out.push(Action::Send(id, Frame::PcPairConfirm));
            }
        }
    }

    fn link_frame(&mut self, f: Frame, now: Millis, env: &mut impl Env) {
        let Some(l) = &mut self.link else { return };
        l.heard = now;
        match f.sender() {
            Sender::Pc => self.lose_link(true),
            Sender::Mac => match f {
                Frame::Ping => self.send(Frame::Pong),
                Frame::MacGoodbye => self.lose_link(true),
                Frame::Placement(e) => self.placement = Some(e),
                _ => self.lose_link(true),
            },
            Sender::Either => self.main_frame(f, now, env),
            Sender::Main => {
                if self.input_allowed(Main::Mac, now) {
                    self.mac_input(f, now, env);
                }
            }
            Sender::Other => {
                if self.input_allowed(Main::Pc, now) {
                    self.mac_answer(f);
                }
            }
        }
    }

    /// Whether a frame meant for `main`'s job may be used. Frames still on their way when the
    /// main one changed are ignored; anything else from the wrong side ends the connection.
    fn input_allowed(&mut self, main: Main, now: Millis) -> bool {
        let Some(l) = &self.link else { return false };
        if l.settle.is_some() || l.pending.is_some() {
            return false;
        }
        if self.choice.main == main {
            return true;
        }
        if now < l.changed_at + STRAY_INPUT_GRACE {
            return false;
        }
        self.lose_link(true);
        false
    }

    fn main_frame(&mut self, f: Frame, now: Millis, env: &mut impl Env) {
        let settling = self.link.as_ref().is_some_and(|l| l.settle.is_some());
        if settling {
            self.settle_frame(f, now);
        } else {
            self.change_frame(f, now, env);
        }
    }

    fn settle_frame(&mut self, f: Frame, now: Millis) {
        let Some(l) = &mut self.link else { return };
        let Some(s) = &mut l.settle else { return };
        let mut answer_now = None;
        let duplicate = match f {
            Frame::Main { change, main } => {
                let first = s.theirs.is_none();
                let theirs = Choice { change, main };
                s.theirs = Some(theirs);
                answer_now = Some(Choice::winner(self.choice, theirs).change);
                !first
            }
            Frame::MainOk { change } => s.answer.replace(Answer::Ok(change)).is_some(),
            Frame::MainRefused { change, .. } => {
                s.answer.replace(Answer::Refused(change)).is_some()
            }
            _ => false,
        };
        if duplicate {
            self.lose_link(true);
            return;
        }
        if let Some(change) = answer_now {
            // Only the Mac can refuse while settling: being controlled needs its consent.
            self.send(Frame::MainOk { change });
        }
        let Some(l) = &mut self.link else { return };
        let Some(Settle {
            theirs: Some(theirs),
            answer: Some(answer),
            ..
        }) = l.settle
        else {
            return;
        };
        let winner = Choice::winner(self.choice, theirs);
        let result = match answer {
            Answer::Ok(n) if n == winner.change => winner,
            Answer::Ok(_) => {
                self.lose_link(true);
                return;
            }
            Answer::Refused(n) => Choice {
                change: n,
                main: Main::Mac,
            },
        };
        l.settle = None;
        self.store_main(result, now);
    }

    fn change_frame(&mut self, f: Frame, now: Millis, env: &mut impl Env) {
        match f {
            Frame::Main { change, main } => {
                let theirs = Choice { change, main };
                let pending = self
                    .link
                    .as_ref()
                    .and_then(|l| l.pending.as_ref())
                    .map(|p| p.want);
                let refusal = match pending {
                    Some(want) if Choice::winner(want, theirs) != theirs => {
                        Some(Refusal::OlderChange)
                    }
                    None if change <= self.choice.change => Some(Refusal::OlderChange),
                    _ if main == Main::Pc && !self.available() => Some(Refusal::Locked),
                    _ => None,
                };
                match refusal {
                    Some(reason) => self.send(Frame::MainRefused { change, reason }),
                    None => self.accept_main(theirs, now, env),
                }
            }
            Frame::MainOk { change } => {
                let Some(l) = &mut self.link else { return };
                let Some(p) = l.pending.take_if(|p| p.want.change == change) else {
                    return;
                };
                if p.want.change > self.choice.change {
                    let was = self.choice.main;
                    self.end_away(env);
                    if let Some(l) = &mut self.link {
                        l.refused = None;
                    }
                    self.store_main(p.want, now);
                    if was == Main::Pc && p.want.main == Main::Mac {
                        let a = self.available();
                        self.send(Frame::Availability(a));
                    }
                }
            }
            Frame::MainRefused { change, reason } => {
                let Some(l) = &mut self.link else { return };
                if l.pending.take_if(|p| p.want.change == change).is_some()
                    && self.choice.change < change
                {
                    l.refused = Some(reason);
                }
            }
            _ => {}
        }
    }

    fn accept_main(&mut self, theirs: Choice, now: Millis, env: &mut impl Env) {
        let was = self.choice.main;
        // The Mac takes its own cursor back; only the PC's cursor needs bringing home.
        self.end_active(false, env);
        self.end_remote(true, None);
        if let Some(l) = &mut self.link {
            l.refused = None;
        }
        self.store_main(theirs, now);
        self.send(Frame::MainOk {
            change: theirs.change,
        });
        if was == Main::Pc && theirs.main == Main::Mac {
            let a = self.available();
            self.send(Frame::Availability(a));
        }
    }

    fn choose(&mut self, main: Main, now: Millis, env: &mut impl Env) {
        if !self.on || main == self.choice.main {
            return;
        }
        let Some(l) = &self.link else {
            // Nobody to ask: the next connection settles it, and the Mac can still refuse.
            if self.choice.change < u32::MAX {
                let c = Choice {
                    change: self.choice.change + 1,
                    main,
                };
                self.store_main(c, now);
            }
            return;
        };
        if l.settle.is_some() || l.pending.is_some() || self.choice.change == u32::MAX {
            return;
        }
        self.end_away(env);
        let want = Choice {
            change: self.choice.change + 1,
            main,
        };
        self.send(Frame::Main {
            change: want.change,
            main,
        });
        if let Some(l) = &mut self.link {
            l.pending = Some(Pending {
                want,
                due: now + MAIN_ANSWER_LIMIT,
            });
            l.refused = None;
        }
    }

    fn set_blocked(&mut self, blocked: bool, env: &mut impl Env) {
        if blocked == self.blocked {
            return;
        }
        if blocked {
            self.end_away(env);
        }
        self.blocked = blocked;
        if self.is_settled() && self.choice.main == Main::Mac {
            let a = self.available();
            self.send(Frame::Availability(a));
        }
    }

    // ---- the Mac is the main one ---------------------------------------------------------

    fn mac_input(&mut self, f: Frame, now: Millis, env: &mut impl Env) {
        if let Frame::Enter { edge, height } = f {
            if !self.available() {
                self.send(Frame::Availability(false));
                return;
            }
            self.end_active(false, env);
            let d = env.desktop();
            self.out.push(Action::PlaceCursor(d.entry(edge, height)));
            self.send(Frame::Entered { width: d.width() });
            if let Some(l) = &mut self.link {
                l.away = Away::Active {
                    home: edge,
                    buttons: 0,
                    keys: KeyReport::default(),
                    repeat: None,
                    lifted: 0,
                };
            }
            return;
        }
        let Some(l) = &mut self.link else { return };
        let Away::Active {
            home,
            buttons,
            keys,
            repeat,
            lifted,
        } = &mut l.away
        else {
            return;
        };
        match f {
            Frame::Leave => self.end_active(false, env),
            Frame::Move { dx, dy } => {
                let moved = env.desktop().apply_move(env.cursor(), dx, dy, *home);
                match moved.returned {
                    Some(height) if *buttons == 0 => {
                        self.send(Frame::Return { height });
                        self.end_active(false, env);
                    }
                    _ => self.out.push(Action::MoveCursor(moved.to)),
                }
            }
            Frame::Buttons(b) => {
                let b = b & BUTTON_MASK;
                if b & !*buttons != 0 {
                    self.out.extend(press_lifted(keys, lifted));
                }
                for c in diff_buttons(*buttons, b) {
                    self.out.push(Action::Button(c));
                }
                *buttons = b;
            }
            Frame::Keys(r) if is_rollover(&r) => {}
            Frame::Keys(r) => {
                // A lifted modifier comes back only for a shortcut. Pressing it for nothing would
                // open the menu bar when it goes up.
                *lifted &= r.modifiers;
                if r.keys.iter().any(|k| *k != 0 && !keys.keys.contains(k)) {
                    *lifted = 0;
                }
                let r = KeyReport {
                    modifiers: r.modifiers & !*lifted,
                    ..r
                };
                for k in diff_keys(keys, &r) {
                    if k.down {
                        *repeat = repeats(k.usage).then(|| Repeat {
                            usage: k.usage,
                            due: now + env.key_repeat().delay,
                        });
                    } else if repeat.is_some_and(|held| held.usage == k.usage) {
                        *repeat = None;
                    }
                    self.out.push(Action::Key(k));
                }
                *keys = r;
            }
            Frame::Text(t) => {
                // The Mac repeats text itself.
                *repeat = None;
                let lift = keys.modifiers & NOT_WITH_TEXT;
                if lift & OPENS_A_MENU != 0 {
                    self.out.push(Action::MaskModifiers);
                }
                let up = KeyReport {
                    modifiers: keys.modifiers & !lift,
                    ..*keys
                };
                self.out
                    .extend(diff_keys(keys, &up).into_iter().map(Action::Key));
                *keys = up;
                *lifted |= lift;
                self.out.push(Action::Text(t));
            }
            Frame::Scroll {
                vertical,
                horizontal,
            } => {
                self.out.extend(press_lifted(keys, lifted));
                self.out.push(Action::Scroll {
                    vertical,
                    horizontal,
                });
            }
            _ => {}
        }
    }

    // ---- the PC is the main one ----------------------------------------------------------

    fn leave_screen(&mut self, height: u16, now: Millis) {
        let Some(placement) = self.placement else {
            return;
        };
        let ok = self.is_settled()
            && self.choice.main == Main::Pc
            && self.available()
            && self.link.as_ref().is_some_and(|l| {
                l.pending.is_none() && l.mac_available && matches!(l.away, Away::None)
            });
        if !ok {
            return;
        }
        self.send(Frame::Enter {
            edge: opposite(placement),
            height,
        });
        self.out.push(Action::LeaveScreen);
        if let Some(l) = &mut self.link {
            l.away = Away::Remote {
                entered: false,
                due: now + ENTERED_LIMIT,
                height,
                width: 0,
                push: 0,
                buttons: 0,
                keys: KeyReport::default(),
            };
        }
    }

    fn remote_entered(&self) -> bool {
        matches!(
            self.link.as_ref().map(|l| &l.away),
            Some(Away::Remote { entered: true, .. })
        )
    }

    fn local_move(&mut self, dx: i16, dy: i16) {
        let home_is_right = self.placement == Some(Edge::Left);
        let Some(l) = &mut self.link else { return };
        let Away::Remote {
            entered: true,
            push,
            width,
            buttons,
            ..
        } = &mut l.away
        else {
            return;
        };
        let toward_home = if home_is_right { dx > 0 } else { dx < 0 };
        if *buttons != 0 || (dx != 0 && !toward_home) {
            *push = 0;
        } else if dx != 0 {
            *push += i64::from(dx).abs();
        }
        let limit = LONG_PUSH_MIN.max(i64::from(*width) + LONG_PUSH_MARGIN);
        let escaped = *push > limit;
        self.send(Frame::Move { dx, dy });
        if escaped {
            self.end_remote(true, None);
        }
    }

    fn local_buttons(&mut self, b: u8) {
        let Some(l) = &mut self.link else { return };
        let Away::Remote {
            entered,
            buttons,
            push,
            ..
        } = &mut l.away
        else {
            return;
        };
        let b = b & BUTTON_MASK;
        if b != 0 {
            *push = 0;
        }
        if b != *buttons {
            *buttons = b;
            // Before ENTERED it waits: the state then goes out whole.
            if *entered {
                self.send(Frame::Buttons(b));
            }
        }
    }

    fn local_keys(&mut self, r: KeyReport) {
        let Some(l) = &mut self.link else { return };
        let Away::Remote { entered, keys, .. } = &mut l.away else {
            return;
        };
        let r = mac_shortcuts(r);
        if r != *keys {
            *keys = r;
            if *entered {
                self.send(Frame::Keys(r));
            }
        }
    }

    fn mac_answer(&mut self, f: Frame) {
        let Some(l) = &mut self.link else { return };
        match f {
            Frame::Availability(a) => {
                l.mac_available = a;
                if !a {
                    self.end_remote(true, None);
                }
            }
            Frame::Entered { width: w } => {
                if let Away::Remote {
                    entered: entered @ false,
                    width,
                    buttons,
                    keys,
                    ..
                } = &mut l.away
                {
                    *entered = true;
                    *width = w;
                    let (buttons, keys) = (*buttons, *keys);
                    if keys != KeyReport::default() {
                        self.send(Frame::Keys(keys));
                    }
                    if buttons != 0 {
                        self.send(Frame::Buttons(buttons));
                    }
                }
            }
            Frame::Return { height } => {
                if matches!(l.away, Away::Remote { entered: true, .. }) {
                    self.end_remote(false, Some(height));
                }
            }
            _ => {}
        }
    }
}
