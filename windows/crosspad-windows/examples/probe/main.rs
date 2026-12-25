//! Plays the Mac against the Windows app, for tests before the real Mac side exists.
//!
//! ```text
//! crosspad-probe pair   [--yes] [host:port]   pair like the Mac; --yes confirms the code here
//! crosspad-probe square [host:port]           enter, draw a square with the cursor, push back
//! crosspad-probe input  [host:port]           click, drag, scroll and type into its own window
//! crosspad-probe text   [host:port]           type symbols, accents and emoji with TEXT
//! crosspad-probe hold [--freeze] [host:port]  hold a button and a key until the link ends;
//!                                            --freeze stops answering, like a hung Mac
//! crosspad-probe away [--freeze] [host:port]  the laptop is the main one; the probe is the Mac
//!                                            and the person who moves the laptop's mouse
//! ```
//!
//! The default address is 127.0.0.1:47811. The probe's token and the PC's certificate
//! fingerprint are sealed with DPAPI under `%LOCALAPPDATA%\Crosspad\probe-mac.bin`.

mod away;
#[path = "../../src/dpapi.rs"]
mod dpapi;
mod input;
mod target;

use std::io::{ErrorKind, Read, Write};
use std::net::TcpStream;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use crosspad_core::frame::{encode, Decoder, Edge, Frame, Hello, Main};
use crosspad_core::pairing::{code, commitment, pair_digest, same_secret, Bytes32};
use crosspad_core::pc::Choice;
use ring::rand::{SecureRandom, SystemRandom};
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::{ClientConfig, ClientConnection, DigitallySignedStruct, SignatureScheme, StreamOwned};
use windows::Win32::Foundation::POINT;
use windows::Win32::UI::HiDpi::{
    SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2,
};
use windows::Win32::UI::WindowsAndMessaging::GetCursorPos;

type Result<T> = std::result::Result<T, String>;

/// Records the certificate's fingerprint and, once paired, refuses any other one.
/// While pairing nothing is pinned yet: the fingerprint goes into the six-digit code instead,
/// so a certificate swapped in the middle shows a different code on each screen.
#[derive(Debug)]
struct Pinned {
    want: Option<Bytes32>,
    seen: Mutex<Option<Bytes32>>,
    provider: Arc<rustls::crypto::CryptoProvider>,
}

impl ServerCertVerifier for Pinned {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _server_name: &ServerName<'_>,
        _ocsp: &[u8],
        _now: UnixTime,
    ) -> std::result::Result<ServerCertVerified, rustls::Error> {
        let mut fp = [0u8; 32];
        fp.copy_from_slice(
            ring::digest::digest(&ring::digest::SHA256, end_entity.as_ref()).as_ref(),
        );
        if let Ok(mut s) = self.seen.lock() {
            *s = Some(fp);
        }
        match self.want {
            Some(w) if !same_secret(&w, &fp) => Err(rustls::Error::General(
                "certificate fingerprint changed".into(),
            )),
            _ => Ok(ServerCertVerified::assertion()),
        }
    }

    fn verify_tls12_signature(
        &self,
        _message: &[u8],
        _cert: &CertificateDer<'_>,
        _dss: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, rustls::Error> {
        Err(rustls::Error::General("TLS 1.2 is not allowed".into()))
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls13_signature(
            message,
            cert,
            dss,
            &self.provider.signature_verification_algorithms,
        )
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.provider
            .signature_verification_algorithms
            .supported_schemes()
    }
}

struct Link {
    tls: StreamOwned<ClientConnection, TcpStream>,
    decoder: Decoder,
    verifier: Arc<Pinned>,
    /// PING starts after WELCOME: before it, only handshake frames are allowed.
    welcomed: bool,
    last_ping: Instant,
    /// The change number both sides settled on.
    change: u32,
}

impl Link {
    fn connect(addr: &str, pin: Option<Bytes32>) -> Result<Link> {
        // Same provider as the app; see the note in main.rs.
        #[allow(deprecated)]
        let provider = Arc::new(rustls::crypto::ring::default_provider());
        let verifier = Arc::new(Pinned {
            want: pin,
            seen: Mutex::new(None),
            provider: provider.clone(),
        });
        let config = ClientConfig::builder_with_provider(provider)
            .with_protocol_versions(&[&rustls::version::TLS13])
            .map_err(|e| e.to_string())?
            .dangerous()
            .with_custom_certificate_verifier(verifier.clone())
            .with_no_client_auth();
        let name = ServerName::try_from("crosspad.local").map_err(|e| e.to_string())?;
        let conn = ClientConnection::new(Arc::new(config), name).map_err(|e| e.to_string())?;
        let sock = TcpStream::connect(addr).map_err(|e| format!("connecting to {addr}: {e}"))?;
        sock.set_nodelay(true).map_err(|e| e.to_string())?;
        sock.set_read_timeout(Some(Duration::from_millis(20)))
            .map_err(|e| e.to_string())?;
        Ok(Link {
            tls: StreamOwned::new(conn, sock),
            decoder: Decoder::default(),
            verifier,
            welcomed: false,
            change: 0,
            last_ping: Instant::now(),
        })
    }

    fn fingerprint(&self) -> Option<Bytes32> {
        *self.verifier.seen.lock().ok()?
    }

    fn send(&mut self, f: Frame) -> Result<()> {
        self.tls
            .write_all(&encode(&f))
            .map_err(|e| format!("sending: {e}"))?;
        self.tls.flush().map_err(|e| format!("sending: {e}"))
    }

    /// Keeps the link alive the way the Mac does: a PING every second.
    fn keep_alive(&mut self) -> Result<()> {
        if self.welcomed && self.last_ping.elapsed() >= Duration::from_secs(1) {
            self.last_ping = Instant::now();
            self.send(Frame::Ping)?;
        }
        Ok(())
    }

    fn next(&mut self, wait: Duration) -> Result<Option<Frame>> {
        let until = Instant::now() + wait;
        let mut buf = [0u8; 4096];
        loop {
            if let Some(f) = self
                .decoder
                .next_frame()
                .map_err(|e| format!("bad frame from the PC: {e:?}"))?
            {
                return Ok(Some(f));
            }
            self.keep_alive()?;
            match self.tls.read(&mut buf) {
                Ok(0) => return Err("the PC closed the connection".into()),
                Ok(n) => self.decoder.push(&buf[..n]),
                Err(e) if matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => {}
                Err(e) => return Err(format!("reading: {e}")),
            }
            if Instant::now() >= until {
                return Ok(None);
            }
        }
    }

    /// Waits for the first frame `pick` accepts; PONG and other chatter are skipped.
    fn expect<T>(
        &mut self,
        what: &str,
        wait: Duration,
        mut pick: impl FnMut(&Frame) -> Option<T>,
    ) -> Result<T> {
        let until = Instant::now() + wait;
        while Instant::now() < until {
            if let Some(f) = self.next(until.saturating_duration_since(Instant::now()))? {
                if let Some(t) = pick(&f) {
                    return Ok(t);
                }
                if !matches!(f, Frame::Pong) {
                    println!("  (meanwhile: {})", name(&f));
                }
            }
        }
        Err(format!("no {what} within {} s", wait.as_secs_f32()))
    }
}

/// Frame names without payloads, so nothing secret reaches the console.
fn name(f: &Frame) -> String {
    let s = format!("{f:?}");
    s.split(['(', ' ', '{']).next().unwrap_or("?").to_string()
}

fn state_path() -> PathBuf {
    let base = std::env::var_os("LOCALAPPDATA")
        .map(PathBuf::from)
        .unwrap_or_else(std::env::temp_dir);
    base.join("Crosspad").join("probe-mac.bin")
}

fn random32(rng: &SystemRandom) -> Result<Bytes32> {
    let mut b = [0; 32];
    rng.fill(&mut b)
        .map_err(|_| "the system random generator failed".to_string())?;
    Ok(b)
}

fn pair(addr: &str, auto_confirm: bool) -> Result<()> {
    let rng = SystemRandom::new();
    let mut link = Link::connect(addr, None)?;
    link.send(Frame::Hello {
        version: 1,
        mode: Hello::Pair,
    })?;
    let commit = link.expect("PAIR_COMMIT", Duration::from_secs(5), |f| match f {
        Frame::PairCommit(c) => Some(*c),
        _ => None,
    })?;
    let mac_nonce = random32(&rng)?;
    link.send(Frame::PairNonce(mac_nonce))?;
    let pc_nonce = link.expect("PAIR_REVEAL", Duration::from_secs(5), |f| match f {
        Frame::PairReveal(n) => Some(*n),
        _ => None,
    })?;
    if !same_secret(&commitment(&pc_nonce), &commit) {
        return Err("the PC's nonce does not match its commitment: stopping".into());
    }
    let fingerprint = link.fingerprint().ok_or("no certificate seen")?;
    let shown = code(&pair_digest(&fingerprint, &mac_nonce, &pc_nonce));
    // The probe plays the Mac's screen here: the person compares this with the PC's dialog.
    println!("Code on the probe: {} {}", &shown[..3], &shown[3..]);
    if !auto_confirm {
        println!("Press Enter if the laptop shows the same code (Ctrl+C to cancel).");
        let mut line = String::new();
        std::io::stdin()
            .read_line(&mut line)
            .map_err(|e| e.to_string())?;
    }
    link.send(Frame::MacPairConfirm)?;
    println!("Waiting for Match on the laptop…");
    link.expect("PAIR_CONFIRM from the PC", Duration::from_secs(120), |f| {
        matches!(f, Frame::PcPairConfirm).then_some(())
    })?;
    let token = random32(&rng)?;
    link.send(Frame::PairToken(token))?;
    link.expect("PAIRED", Duration::from_secs(5), |f| {
        matches!(f, Frame::Paired).then_some(())
    })?;
    let mut plain = token.to_vec();
    plain.extend_from_slice(&fingerprint);
    let sealed = dpapi::protect(&plain).map_err(|e| e.to_string())?;
    std::fs::create_dir_all(state_path().parent().ok_or("bad path")?).map_err(|e| e.to_string())?;
    std::fs::write(state_path(), sealed).map_err(|e| e.to_string())?;
    println!("Paired. The certificate is pinned for the next connections.");
    Ok(())
}

fn cursor() -> (i32, i32) {
    let mut p = POINT::default();
    // SAFETY: plain out-parameter.
    let _ = unsafe { GetCursorPos(&mut p) };
    (p.x, p.y)
}

/// Connects with the stored token and settles on `main`, as the Mac would after the person
/// chose it there.
fn authenticate(addr: &str, main: Main) -> Result<Link> {
    let sealed =
        std::fs::read(state_path()).map_err(|_| "not paired yet: run `pair` first".to_string())?;
    let plain = dpapi::unprotect(&sealed).map_err(|e| e.to_string())?;
    let (token, fingerprint): (Bytes32, Bytes32) = match (plain.get(..32), plain.get(32..64)) {
        (Some(t), Some(f)) => (
            t.try_into().map_err(|_| "bad state")?,
            f.try_into().map_err(|_| "bad state")?,
        ),
        _ => return Err("the probe's state file is damaged: pair again".into()),
    };
    let mut link = Link::connect(addr, Some(fingerprint))?;
    link.send(Frame::Hello {
        version: 1,
        mode: Hello::Authenticate(token),
    })?;
    link.expect("WELCOME", Duration::from_secs(3), |f| {
        matches!(f, Frame::Welcome { .. }).then_some(())
    })?;
    link.welcomed = true;
    let theirs = link.expect("the PC's MAIN", Duration::from_secs(3), |f| match f {
        Frame::Main { change, main } => Some(Choice {
            change: *change,
            main: *main,
        }),
        _ => None,
    })?;
    // One more than the PC's number, unless it already says the same.
    let ours = Choice {
        change: theirs.change + u32::from(theirs.main != main),
        main,
    };
    let winner = Choice::winner(theirs, ours);
    link.send(Frame::Main {
        change: ours.change,
        main: ours.main,
    })?;
    link.send(Frame::MainOk {
        change: winner.change,
    })?;
    link.expect("the PC's MAIN_OK", Duration::from_secs(3), |f| {
        matches!(f, Frame::MainOk { .. }).then_some(())
    })?;
    link.change = winner.change;
    Ok(link)
}

/// The Mac is the main one, on the PC's left.
fn connect_as_main_mac(addr: &str) -> Result<Link> {
    let mut link = authenticate(addr, Main::Mac)?;
    link.send(Frame::Placement(Edge::Left))?;
    Ok(link)
}

fn square(addr: &str) -> Result<()> {
    let mut link = connect_as_main_mac(addr)?;
    let started = Instant::now();
    link.send(Frame::Enter {
        edge: Edge::Left,
        height: 0x8000,
    })?;
    let width = link.expect("ENTERED", Duration::from_millis(1500), |f| match f {
        Frame::Entered { width } => Some(*width),
        _ => None,
    })?;
    println!(
        "Entered in {} ms; the laptop desktop is {width} units wide",
        started.elapsed().as_millis()
    );
    let start = cursor();
    println!("Cursor placed at {start:?}");

    let (side, step) = (300i32, 10i16);
    let mut expected = start;
    let mut worst = 0;
    for (dx, dy) in [(step, 0), (0, step), (-step, 0), (0, -step)] {
        for _ in 0..side / i32::from(step) {
            link.send(Frame::Move { dx, dy })?;
            expected = (expected.0 + i32::from(dx), expected.1 + i32::from(dy));
            std::thread::sleep(Duration::from_millis(8));
            let _ = link.next(Duration::ZERO)?;
        }
        std::thread::sleep(Duration::from_millis(30));
        let got = cursor();
        let err = (got.0 - expected.0).abs().max((got.1 - expected.1).abs());
        worst = worst.max(err);
        println!("  corner expected {expected:?}, cursor at {got:?}, off by {err} px");
    }
    println!("Square drawn: worst error {worst} px");

    link.send(Frame::Move { dx: -20, dy: 0 })?;
    let height = link.expect("RETURN", Duration::from_secs(1), |f| match f {
        Frame::Return { height } => Some(*height),
        _ => None,
    })?;
    println!("Pushed back through the left edge: RETURN at height {height} (entered at 32768)");
    link.send(Frame::MacGoodbye)?;
    if worst > 0 {
        return Err(format!("the cursor drifted {worst} px from the square"));
    }
    Ok(())
}

fn main() {
    // SAFETY: first call in the process; physical pixels, like the app.
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    }
    let args: Vec<String> = std::env::args().skip(1).collect();
    let auto = args.iter().any(|a| a == "--yes");
    let freeze = args.iter().any(|a| a == "--freeze");
    let rest: Vec<&String> = args.iter().filter(|a| !a.starts_with("--")).collect();
    let addr = rest.get(1).map(|s| s.as_str()).unwrap_or("127.0.0.1:47811");
    let result = match rest.first().map(|s| s.as_str()) {
        Some("pair") => pair(addr, auto),
        Some("square") => square(addr),
        Some("input") => input::run(addr),
        Some("text") => input::text(addr),
        Some("away") => away::run(addr, freeze),
        Some("hold") => input::hold(addr, freeze),
        _ => Err("usage: crosspad-probe pair [--yes] | square | input | text | hold [--freeze] | away [--freeze], then [host:port]".into()),
    };
    if let Err(e) = result {
        eprintln!("crosspad-probe: {e}");
        std::process::exit(1);
    }
}
