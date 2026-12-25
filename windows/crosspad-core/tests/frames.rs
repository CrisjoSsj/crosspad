use crosspad_core::frame::{
    encode, Decoder, Edge, Frame, FrameError, Hello, KeyReport, Main, Refusal,
};

fn hex(s: &str) -> Vec<u8> {
    (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap())
        .collect()
}

fn decode_one(bytes: &[u8]) -> Result<Option<Frame>, FrameError> {
    let mut d = Decoder::default();
    d.push(bytes);
    d.next_frame()
}

/// The vectors in docs/windows-client.md; the Mac tests use the same bytes.
fn vectors() -> Vec<(Frame, &'static str)> {
    vec![
        (
            Frame::Enter {
                edge: Edge::Right,
                height: 0x8000,
            },
            "100003028000",
        ),
        (Frame::Move { dx: 5, dy: -3 }, "1200040005fffd"),
        (Frame::Buttons(1), "13000101"),
        (
            Frame::Scroll {
                vertical: -120,
                horizontal: 0,
            },
            "140004ff880000",
        ),
        (
            Frame::Keys(KeyReport {
                modifiers: 0x02,
                keys: [0x04, 0, 0, 0, 0, 0],
            }),
            "1500080200040000000000",
        ),
        (Frame::Leave, "110000"),
        (Frame::Entered { width: 1920 }, "8100020780"),
        (Frame::Return { height: 0 }, "8200020000"),
        (
            Frame::Main {
                change: 7,
                main: Main::Pc,
            },
            "3000050000000701",
        ),
        (Frame::MainOk { change: 7 }, "31000400000007"),
        (
            Frame::MainRefused {
                change: 7,
                reason: Refusal::NeedsPermission,
            },
            "3200050000000701",
        ),
        (Frame::Placement(Edge::Left), "33000101"),
        (Frame::Text("(".into()), "16000128"),
        (Frame::Text("ñ".into()), "160002c3b1"),
        (Frame::Text("€".into()), "160003e282ac"),
    ]
}

#[test]
fn encodes_the_shared_vectors() {
    for (frame, bytes) in vectors() {
        assert_eq!(encode(&frame), hex(bytes), "{frame:?}");
    }
}

#[test]
fn decodes_the_shared_vectors() {
    for (frame, bytes) in vectors() {
        assert_eq!(decode_one(&hex(bytes)), Ok(Some(frame)), "{bytes}");
    }
}

#[test]
fn every_frame_survives_a_round_trip() {
    let token = [0xAB; 32];
    let frames = vec![
        Frame::Hello {
            version: 1,
            mode: Hello::Pair,
        },
        Frame::Hello {
            version: 1,
            mode: Hello::Authenticate(token),
        },
        Frame::PairNonce([0x22; 32]),
        Frame::MacPairConfirm,
        Frame::PairToken(token),
        Frame::Ping,
        Frame::MacGoodbye,
        Frame::Placement(Edge::Right),
        Frame::PairCommit([1; 32]),
        Frame::PairReveal([2; 32]),
        Frame::PcPairConfirm,
        Frame::Paired,
        Frame::Welcome {
            version: 2,
            available: true,
        },
        Frame::Pong,
        Frame::PcGoodbye,
        Frame::Availability(false),
        Frame::MainOk { change: u32::MAX },
        Frame::MainRefused {
            change: 3,
            reason: Refusal::OlderChange,
        },
        Frame::Main {
            change: 0,
            main: Main::Mac,
        },
    ];
    for f in frames {
        assert_eq!(decode_one(&encode(&f)), Ok(Some(f.clone())), "{f:?}");
    }
}

#[test]
fn waits_for_the_rest_of_a_frame() {
    let bytes = hex("1200040005fffd");
    let mut d = Decoder::default();
    for (i, b) in bytes.iter().enumerate() {
        d.push(&[*b]);
        let got = d.next_frame().unwrap();
        if i + 1 < bytes.len() {
            assert_eq!(
                got,
                None,
                "complete after {} of {} bytes",
                i + 1,
                bytes.len()
            );
        } else {
            assert_eq!(got, Some(Frame::Move { dx: 5, dy: -3 }));
        }
    }
}

#[test]
fn reads_several_frames_from_one_chunk() {
    let mut d = Decoder::default();
    d.push(&hex("11000013000101"));
    assert_eq!(d.next_frame(), Ok(Some(Frame::Leave)));
    assert_eq!(d.next_frame(), Ok(Some(Frame::Buttons(1))));
    assert_eq!(d.next_frame(), Ok(None));
}

#[test]
fn rejects_a_payload_over_4096_bytes_from_the_header() {
    assert_eq!(decode_one(&hex("121001")), Err(FrameError::TooLong));
}

#[test]
fn rejects_an_unknown_type() {
    assert_eq!(
        decode_one(&hex("7f0000")),
        Err(FrameError::UnknownType(0x7f))
    );
}

#[test]
fn rejects_a_wrong_length_for_the_type() {
    assert_eq!(
        decode_one(&hex("110001")),
        Err(FrameError::WrongLength(0x11))
    );
    assert_eq!(
        decode_one(&hex("12000300")),
        Err(FrameError::WrongLength(0x12))
    );
    // HELLO in pair mode carries no token.
    assert_eq!(
        decode_one(&[&hex("010023000100")[..], &[0u8; 32]].concat()),
        Err(FrameError::WrongLength(0x01))
    );
    assert_eq!(
        decode_one(&hex("010003000101")),
        Err(FrameError::WrongLength(0x01))
    );
}

#[test]
fn rejects_field_values_the_protocol_does_not_define() {
    for bad in [
        "010003000102",     // HELLO mode 2
        "33000100",         // PLACEMENT edge 0
        "33000103",         // PLACEMENT edge 3
        "10000300ffff",     // ENTER edge 0
        "3000050000000702", // MAIN main 2
        "3200050000000700", // MAIN_REFUSED reason 0
        "3200050000000704", // MAIN_REFUSED reason 4
        "83000102",         // AVAILABILITY 2
        "800003000102",     // WELCOME availability 2
    ] {
        assert!(
            matches!(decode_one(&hex(bad)), Err(FrameError::BadValue(_))),
            "{bad} should be refused"
        );
    }
}

fn text_frame(payload: &[u8]) -> Vec<u8> {
    let mut b = vec![0x16];
    b.extend_from_slice(&(payload.len() as u16).to_be_bytes());
    b.extend_from_slice(payload);
    b
}

#[test]
fn text_has_from_1_to_256_bytes() {
    assert_eq!(
        decode_one(&text_frame(b"")),
        Err(FrameError::WrongLength(0x16))
    );
    let longest = "a".repeat(256);
    assert_eq!(
        decode_one(&text_frame(longest.as_bytes())),
        Ok(Some(Frame::Text(longest)))
    );
    assert_eq!(
        decode_one(&text_frame(&[b'a'; 257])),
        Err(FrameError::WrongLength(0x16))
    );
}

#[test]
fn text_must_be_utf8_without_control_characters() {
    for bad in [
        &b"\xff"[..],
        b"\xc3",         // half of a letter
        b"\xed\xa0\x80", // a surrogate
        b"a\0",
        b"\x1b",
        b"\r",
        b"\x7f",
        "\u{80}".as_bytes(),
        "a\u{9f}".as_bytes(),
    ] {
        assert_eq!(
            decode_one(&text_frame(bad)),
            Err(FrameError::BadValue(0x16)),
            "{bad:02x?}"
        );
    }
    for good in [" ", "~", "\u{a0}", "é", "👍🏽"] {
        assert_eq!(
            decode_one(&text_frame(good.as_bytes())),
            Ok(Some(Frame::Text(good.into())))
        );
    }
}

#[test]
fn ignores_the_reserved_byte_of_keys_and_sends_zero() {
    let got = decode_one(&hex("1500080255040000000000")).unwrap().unwrap();
    let want = Frame::Keys(KeyReport {
        modifiers: 2,
        keys: [4, 0, 0, 0, 0, 0],
    });
    assert_eq!(got, want);
    assert_eq!(encode(&want)[4], 0);
}

#[test]
fn an_error_is_sticky() {
    let mut d = Decoder::default();
    d.push(&hex("7f0000110000"));
    assert!(d.next_frame().is_err());
    assert!(
        d.next_frame().is_err(),
        "the connection ends at the first error"
    );
}

#[test]
fn random_and_truncated_bytes_never_panic() {
    // xorshift: deterministic, no extra dependency.
    let mut s: u64 = 0x9E37_79B9_7F4A_7C15;
    let mut next = || {
        s ^= s << 13;
        s ^= s >> 7;
        s ^= s << 17;
        s
    };
    let valid: Vec<Vec<u8>> = vectors().into_iter().map(|(_, h)| hex(h)).collect();
    for round in 0..20_000 {
        let mut bytes: Vec<u8> = if round % 2 == 0 {
            (0..(next() % 64)).map(|_| next() as u8).collect()
        } else {
            let v = &valid[(next() as usize) % valid.len()];
            let cut = (next() as usize) % (v.len() + 1);
            v[..cut].to_vec()
        };
        if round % 3 == 0 && !bytes.is_empty() {
            let i = (next() as usize) % bytes.len();
            bytes[i] ^= next() as u8;
        }
        let mut d = Decoder::default();
        for chunk in bytes.chunks(1 + (next() as usize) % 5) {
            d.push(chunk);
            while let Ok(Some(_)) = d.next_frame() {}
        }
    }
}
