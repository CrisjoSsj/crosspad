//! The network thread: one `mio` poll for the listener, every TLS connection and commands from
//! the tray. It also injects the Mac's input, so a MOVE goes from the socket to `SendInput`
//! without a thread hop. It blocks until the next byte, command or deadline; it never polls.

use std::collections::HashMap;
use std::io::{ErrorKind, Read, Write};
use std::net::{Ipv4Addr, Ipv6Addr, SocketAddr};
use std::sync::mpsc::{Receiver, TryRecvError};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use crosspad_core::frame::{encode, Decoder, Edge, Main};
use crosspad_core::geometry::{Desktop, Point};
use crosspad_core::pc::{Action, ConnId, Env, Input, KeyRepeat, Pc, Status};
use mio::net::{TcpListener, TcpStream};
use mio::{Events, Interest, Poll, Token, Waker};
use ring::rand::SecureRandom;
use rustls::{ServerConfig, ServerConnection};

use crate::discovery::{Discovery, PORT};
use crate::hooks::HookThread;
use crate::inject::{self, Injector};
use crate::store::{self, log};
use crate::ui::{UiPost, WM_HIDECODE, WM_NETDIED, WM_SHOWCODE, WM_STATUS};

pub const WAKER: Token = Token(0);
const LISTENERS: [Token; 2] = [Token(1), Token(2)];
const FIRST_CONN: usize = 16;

/// Where the listener is reachable. Loopback is never exposed, so it needs no firewall rule.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Exposure {
    Loopback,
    Network,
}

/// Reachable from the network only when it is private and a Mac has a reason to connect. Being
/// switched off does not matter here: switching on again must find the right answer.
pub fn exposure_for(public: bool, paired: bool, pairing: bool) -> Exposure {
    if !public && (paired || pairing) {
        Exposure::Network
    } else {
        Exposure::Loopback
    }
}

pub enum Command {
    Core(Input),
    Expose(Exposure),
    /// An address or a network changed: announce the service again.
    NetworkChanged,
}

/// What the tray shows. Written here, read by the UI thread after a post.
pub struct Shared {
    pub status: Status,
    pub paired: bool,
    /// The main computer chosen, also while no Mac is connected.
    pub main: Main,
    /// The edge of this PC to push against to reach the Mac.
    pub toward: Option<Edge>,
    pub mac_accepts: bool,
    /// Windows refused the hooks, so this PC cannot be the main one.
    pub hooks_failed: bool,
    pub exposure: Exposure,
    pub listen_failed: bool,
    pub code: Option<String>,
    /// How the last confirmed pairing ended, taken by the UI to tell the person.
    pub pairing_saved: Option<bool>,
}

struct SysEnv {
    rng: ring::rand::SystemRandom,
}

impl Env for SysEnv {
    fn random32(&mut self) -> [u8; 32] {
        let mut b = [0; 32];
        // The OS generator does not fail in practice; if it did, pairing must not go on.
        self.rng
            .fill(&mut b)
            .expect("the system random generator failed");
        b
    }
    fn cursor(&self) -> Point {
        inject::cursor()
    }
    fn desktop(&self) -> Desktop {
        inject::desktop()
    }
    fn key_repeat(&self) -> KeyRepeat {
        inject::key_repeat()
    }
    fn store_pairing(&mut self, token_hash: &[u8; 32]) -> bool {
        match store::save_pairing(token_hash) {
            Ok(()) => {
                log("paired with a Mac");
                true
            }
            Err(e) => {
                log(&format!("saving the pairing failed: {e}"));
                false
            }
        }
    }
}

struct Conn {
    stream: TcpStream,
    tls: ServerConnection,
    decoder: Decoder,
    token: Token,
}

pub struct Net {
    poll: Poll,
    rx: Receiver<Command>,
    pc: Pc,
    env: SysEnv,
    tls: Arc<ServerConfig>,
    fingerprint: [u8; 32],
    listeners: Vec<TcpListener>,
    conns: HashMap<ConnId, Conn>,
    next: usize,
    inject: Injector,
    waker: Arc<Waker>,
    /// Exists only while this PC is the main one.
    hooks: Option<HookThread>,
    hooks_failed: bool,
    /// Motion on its way to the Mac, added up while the network is slower than the mouse.
    motion: (i32, i32),
    exposure: Exposure,
    listening: bool,
    discovery: Option<Discovery>,
    shared: Arc<Mutex<Shared>>,
    ui: UiPost,
    start: Instant,
    quit: bool,
}

/// Tells the tray if the thread ends for any reason, including a panic.
struct DiedGuard(UiPost);

impl Drop for DiedGuard {
    fn drop(&mut self) {
        if std::thread::panicking() {
            log("network thread panicked; input released");
        }
        self.0.post(WM_NETDIED);
    }
}

fn describe(s: &Status) -> String {
    // Never the code: logs hold states only.
    match s {
        Status::Pairing { code } => format!("pairing (code shown: {})", code.is_some()),
        other => format!("{other:?}"),
    }
}

impl Net {
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        poll: Poll,
        waker: Arc<Waker>,
        rx: Receiver<Command>,
        pc: Pc,
        tls: Arc<ServerConfig>,
        fingerprint: [u8; 32],
        exposure: Exposure,
        shared: Arc<Mutex<Shared>>,
        ui: UiPost,
    ) -> Net {
        Net {
            poll,
            rx,
            pc,
            env: SysEnv {
                rng: ring::rand::SystemRandom::new(),
            },
            tls,
            fingerprint,
            listeners: Vec::new(),
            conns: HashMap::new(),
            next: FIRST_CONN,
            inject: Injector::default(),
            waker,
            hooks: None,
            hooks_failed: false,
            motion: (0, 0),
            exposure,
            listening: false,
            discovery: None,
            shared,
            ui,
            start: Instant::now(),
            quit: false,
        }
    }

    fn now(&self) -> u64 {
        self.start.elapsed().as_millis() as u64
    }

    pub fn run(mut self) {
        let _guard = DiedGuard(self.ui);
        let mut events = Events::with_capacity(64);
        self.handle(Input::SwitchOn);
        while !self.quit {
            let timeout = self
                .pc
                .next_deadline()
                .map(|d| Duration::from_millis(d.saturating_sub(self.now())));
            if let Err(e) = self.poll.poll(&mut events, timeout) {
                if e.kind() == ErrorKind::Interrupted {
                    continue;
                }
                log(&format!("poll failed: {e}"));
                break;
            }
            for ev in events.iter() {
                match ev.token() {
                    WAKER => {
                        self.commands();
                        self.hook_events();
                    }
                    t if LISTENERS.contains(&t) => self.accept(t),
                    t => self.conn_event(t.0 as ConnId, ev.is_readable(), ev.is_writable()),
                }
            }
            let now = self.now();
            let actions = self.pc.tick(now, &mut self.env);
            self.apply(actions);
        }
        self.hooks = None;
        self.inject.release_all();
        self.listeners.clear();
        self.discovery = None;
        log("network thread stopped");
    }

    fn handle(&mut self, input: Input) {
        let now = self.now();
        let actions = self.pc.handle(input, now, &mut self.env);
        self.apply(actions);
    }

    fn commands(&mut self) {
        loop {
            match self.rx.try_recv() {
                Ok(Command::Core(input)) => {
                    if input == Input::Quit {
                        self.quit = true;
                    }
                    self.handle(input);
                }
                Ok(Command::Expose(e)) => {
                    if e != self.exposure {
                        self.exposure = e;
                        log(&format!("exposure {e:?}"));
                        if self.listening {
                            self.rebind();
                        }
                        self.publish();
                    }
                }
                Ok(Command::NetworkChanged) => {
                    if self.discovery.take().is_some() {
                        self.discovery = Discovery::register(&self.fingerprint);
                    }
                }
                Err(TryRecvError::Empty) => break,
                Err(TryRecvError::Disconnected) => {
                    self.quit = true;
                    self.handle(Input::Quit);
                    break;
                }
            }
        }
    }

    /// The person's own input, from the hooks. Motion is added up so that a slow network makes the
    /// cursor jump instead of lag; everything else keeps its place in the order.
    fn hook_events(&mut self) {
        while let Some(input) = self.hooks.as_ref().and_then(HookThread::next) {
            if let Input::LocalMove { dx, dy } = input {
                self.motion.0 = self.motion.0.saturating_add(dx.into());
                self.motion.1 = self.motion.1.saturating_add(dy.into());
            } else {
                self.send_motion();
                self.handle(input);
            }
        }
        if !self.conns.values().any(|c| c.tls.wants_write()) {
            self.send_motion();
        }
    }

    fn send_motion(&mut self) {
        while let Some((dx, dy)) = next_step(&mut self.motion) {
            self.handle(Input::LocalMove { dx, dy });
        }
    }

    fn rebind(&mut self) {
        for mut l in self.listeners.drain(..) {
            let _ = self.poll.registry().deregister(&mut l);
        }
        self.discovery = None;
        let mut failed = false;
        if self.listening {
            let port = crate::test_port().unwrap_or(PORT);
            let addrs: [SocketAddr; 2] = match self.exposure {
                Exposure::Loopback => [
                    (Ipv4Addr::LOCALHOST, port).into(),
                    (Ipv6Addr::LOCALHOST, port).into(),
                ],
                Exposure::Network => [
                    (Ipv4Addr::UNSPECIFIED, port).into(),
                    (Ipv6Addr::UNSPECIFIED, port).into(),
                ],
            };
            for addr in addrs {
                match TcpListener::bind(addr) {
                    Ok(mut l) => {
                        let token = LISTENERS[self.listeners.len()];
                        if self
                            .poll
                            .registry()
                            .register(&mut l, token, Interest::READABLE)
                            .is_ok()
                        {
                            self.listeners.push(l);
                        }
                    }
                    Err(e) => {
                        failed = true;
                        log(&format!(
                            "listening on {} failed: {e}",
                            if addr.is_ipv4() { "IPv4" } else { "IPv6" }
                        ));
                    }
                }
            }
            log(&format!(
                "listening: {} sockets, {:?}",
                self.listeners.len(),
                self.exposure
            ));
            if self.exposure == Exposure::Network && !self.listeners.is_empty() {
                self.discovery = Discovery::register(&self.fingerprint);
            }
        }
        if let Ok(mut s) = self.shared.lock() {
            s.listen_failed = self.listening && (failed && self.listeners.is_empty());
        }
    }

    fn accept(&mut self, token: Token) {
        let Some(i) = LISTENERS.iter().position(|t| *t == token) else {
            return;
        };
        loop {
            let Some(listener) = self.listeners.get(i) else {
                return;
            };
            match listener.accept() {
                Ok((mut stream, _addr)) => {
                    let _ = stream.set_nodelay(true);
                    let token = Token(self.next);
                    self.next += 1;
                    if self
                        .poll
                        .registry()
                        .register(&mut stream, token, Interest::READABLE)
                        .is_err()
                    {
                        continue;
                    }
                    let tls = match ServerConnection::new(self.tls.clone()) {
                        Ok(t) => t,
                        Err(e) => {
                            log(&format!("TLS setup failed: {e}"));
                            continue;
                        }
                    };
                    let id = token.0 as ConnId;
                    self.conns.insert(
                        id,
                        Conn {
                            stream,
                            tls,
                            decoder: Decoder::default(),
                            token,
                        },
                    );
                    log("connection opened");
                    self.handle(Input::Connected(id));
                }
                Err(e) if e.kind() == ErrorKind::WouldBlock => return,
                Err(e) => {
                    log(&format!("accept failed: {e}"));
                    return;
                }
            }
        }
    }

    fn conn_event(&mut self, id: ConnId, readable: bool, writable: bool) {
        if writable {
            self.flush(id);
            self.hook_events();
        }
        if !readable {
            return;
        }
        let mut frames = Vec::new();
        let mut end: Option<Input> = None;
        if let Some(c) = self.conns.get_mut(&id) {
            let mut buf = [0u8; 4096];
            'read: loop {
                match c.tls.read_tls(&mut c.stream) {
                    Ok(0) => {
                        end = Some(Input::Closed(id));
                        break;
                    }
                    Ok(_) => {}
                    Err(e) if e.kind() == ErrorKind::WouldBlock => break,
                    Err(_) => {
                        end = Some(Input::Broken(id));
                        break;
                    }
                }
                if c.tls.process_new_packets().is_err() {
                    end = Some(Input::Broken(id));
                    break;
                }
                loop {
                    match c.tls.reader().read(&mut buf) {
                        Ok(0) => {
                            end = Some(Input::Closed(id));
                            break 'read;
                        }
                        Ok(n) => c.decoder.push(&buf[..n]),
                        Err(e) if e.kind() == ErrorKind::WouldBlock => break,
                        Err(_) => {
                            end = Some(Input::Broken(id));
                            break 'read;
                        }
                    }
                }
                loop {
                    match c.decoder.next_frame() {
                        Ok(Some(f)) => frames.push(f),
                        Ok(None) => break,
                        Err(e) => {
                            log(&format!("bad frame from the peer: {e:?}"));
                            end = Some(Input::Broken(id));
                            break 'read;
                        }
                    }
                }
            }
        }
        // Handshake replies and alerts go out before anything else happens.
        self.flush(id);
        for f in frames {
            self.handle(Input::Received(id, f));
        }
        if let Some(e) = end {
            if self.drop_conn(id, false) {
                log("connection closed by the peer");
                self.handle(e);
            }
        }
    }

    fn flush(&mut self, id: ConnId) {
        let mut broken = false;
        if let Some(c) = self.conns.get_mut(&id) {
            while c.tls.wants_write() {
                match c.tls.write_tls(&mut c.stream) {
                    Ok(_) => {}
                    Err(e) if e.kind() == ErrorKind::WouldBlock => break,
                    Err(_) => {
                        broken = true;
                        break;
                    }
                }
            }
            let interest = if c.tls.wants_write() {
                Interest::READABLE | Interest::WRITABLE
            } else {
                Interest::READABLE
            };
            let _ = self
                .poll
                .registry()
                .reregister(&mut c.stream, c.token, interest);
        }
        if broken && self.drop_conn(id, false) {
            self.handle(Input::Broken(id));
        }
    }

    /// Removes the connection; with `notify`, the peer gets a TLS close first.
    fn drop_conn(&mut self, id: ConnId, notify: bool) -> bool {
        let Some(mut c) = self.conns.remove(&id) else {
            return false;
        };
        if notify {
            c.tls.send_close_notify();
            let _ = c.tls.write_tls(&mut c.stream);
        }
        let _ = self.poll.registry().deregister(&mut c.stream);
        true
    }

    fn apply(&mut self, actions: Vec<Action>) {
        for a in actions {
            match a {
                Action::Send(id, f) => {
                    if let Some(c) = self.conns.get_mut(&id) {
                        if c.tls.writer().write_all(&encode(&f)).is_ok() {
                            self.flush(id);
                        } else if self.drop_conn(id, false) {
                            // Part of the frame may be in the buffer: the stream is useless.
                            log("the connection is too slow; closed");
                            self.handle(Input::Broken(id));
                        }
                    }
                }
                Action::Close(id) => {
                    if self.drop_conn(id, true) {
                        log("connection closed here");
                    }
                }
                Action::Listen(on) => {
                    self.listening = on;
                    self.rebind();
                }
                Action::PlaceCursor(p) | Action::MoveCursor(p) => {
                    self.inject.move_to(p);
                }
                Action::Button(c) => {
                    self.inject.button(c);
                }
                Action::Key(k) => {
                    self.inject.key(k);
                }
                Action::Text(t) => {
                    self.inject.text(&t);
                }
                Action::MaskModifiers => {
                    self.inject.mask_modifiers();
                }
                Action::Scroll {
                    vertical,
                    horizontal,
                } => {
                    self.inject.scroll(vertical, horizontal);
                }
                Action::ShowCode(code) => {
                    if let Ok(mut s) = self.shared.lock() {
                        s.code = Some(code);
                    }
                    self.ui.post(WM_SHOWCODE);
                }
                Action::HideCode => {
                    if let Ok(mut s) = self.shared.lock() {
                        s.code = None;
                    }
                    self.ui.post(WM_HIDECODE);
                }
                Action::PairingEnded { saved } => {
                    if let Ok(mut s) = self.shared.lock() {
                        s.pairing_saved = Some(saved);
                    }
                }
                Action::StoreMain(c) => store::save_main(c),
                Action::Capture(on) => {
                    self.hooks = None;
                    self.hooks_failed = false;
                    if on {
                        match HookThread::start(self.waker.clone()) {
                            Ok(h) => self.hooks = Some(h),
                            Err(e) => {
                                log(&format!("the mouse and keyboard hooks failed: {e}"));
                                self.hooks_failed = true;
                            }
                        }
                    }
                }
                Action::LeaveScreen => {
                    self.motion = (0, 0);
                    if let Some(h) = &self.hooks {
                        h.leave();
                    }
                }
                Action::BackHome { edge, height } => {
                    self.motion = (0, 0);
                    if let Some(h) = &self.hooks {
                        h.come_back();
                    }
                    self.inject.move_to(inject::desktop().entry(edge, height));
                }
            }
        }
        self.publish();
    }

    fn publish(&mut self) {
        let status = self.pc.status();
        let toward = self.pc.placement();
        if let Some(h) = &self.hooks {
            h.set_edge(toward);
        }
        let extra = (
            self.pc.choice().main,
            toward,
            self.pc.mac_accepts(),
            self.hooks_failed,
        );
        let changed = match self.shared.lock() {
            Ok(mut s) => {
                let logged = s.status != status || s.exposure != self.exposure;
                let changed = logged || extra != (s.main, s.toward, s.mac_accepts, s.hooks_failed);
                (s.main, s.toward, s.mac_accepts, s.hooks_failed) = extra;
                if logged {
                    log(&format!("status {}", describe(&status)));
                }
                s.status = status;
                s.paired = self.pc.is_paired();
                s.exposure = self.exposure;
                changed
            }
            Err(_) => false,
        };
        if changed {
            self.ui.post(WM_STATUS);
        }
    }
}

/// The next MOVE of `motion`, which can be longer than one frame carries.
fn next_step(motion: &mut (i32, i32)) -> Option<(i16, i16)> {
    if *motion == (0, 0) {
        return None;
    }
    let part = |v: i32| v.clamp(i16::MIN.into(), i16::MAX.into()) as i16;
    let step = (part(motion.0), part(motion.1));
    motion.0 -= i32::from(step.0);
    motion.1 -= i32::from(step.1);
    Some(step)
}

/// Builds the poll and the waker the tray uses to hand over commands.
pub fn poll_and_waker() -> std::io::Result<(Poll, Arc<Waker>)> {
    let poll = Poll::new()?;
    let waker = Arc::new(Waker::new(poll.registry(), WAKER)?);
    Ok((poll, waker))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn long_motion_is_split_without_losing_any() {
        let mut m = (40_000, -3);
        assert_eq!(next_step(&mut m), Some((i16::MAX, -3)));
        assert_eq!(next_step(&mut m), Some((7_233, 0)));
        assert_eq!(next_step(&mut m), None);
    }

    #[test]
    fn the_network_is_used_only_when_private_and_needed() {
        assert_eq!(exposure_for(false, true, false), Exposure::Network);
        assert_eq!(exposure_for(false, false, true), Exposure::Network);
        assert_eq!(exposure_for(false, false, false), Exposure::Loopback);
        assert_eq!(exposure_for(true, true, true), Exposure::Loopback);
    }
}
