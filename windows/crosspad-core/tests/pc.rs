//! The PC state machine: every state and each of its ways out.

use crosspad_core::frame::{Edge, Frame, Hello, KeyReport, Main, Refusal};
use crosspad_core::geometry::{Desktop, Point, Rect};
use crosspad_core::keys::{ButtonChange, KeyChange};
use crosspad_core::pairing::token_hash;
use crosspad_core::pc::{
    Action, Choice, ConnId, Env, Input, KeyRepeat, Pc, Phase, Status, MAX_CONNECTIONS,
};

const TOKEN: [u8; 32] = [7; 32];
const MAC: ConnId = 1;

struct FakeEnv {
    cursor: Point,
    desktop: Desktop,
    random: u8,
    /// What `store_pairing` kept, and whether the disk refuses it.
    stored: Option<[u8; 32]>,
    disk_full: bool,
}

impl Env for FakeEnv {
    fn random32(&mut self) -> [u8; 32] {
        [self.random; 32]
    }
    fn cursor(&self) -> Point {
        self.cursor
    }
    fn desktop(&self) -> Desktop {
        self.desktop.clone()
    }
    fn key_repeat(&self) -> KeyRepeat {
        KeyRepeat {
            delay: 500,
            interval: 40,
        }
    }
    fn store_pairing(&mut self, token_hash: &[u8; 32]) -> bool {
        if !self.disk_full {
            self.stored = Some(*token_hash);
        }
        !self.disk_full
    }
}

struct H {
    pc: Pc,
    env: FakeEnv,
    now: u64,
}

impl H {
    fn with(paired: Option<[u8; 32]>, choice: Choice) -> H {
        let mut h = H {
            pc: Pc::new([0x11; 32], paired, choice),
            env: FakeEnv {
                cursor: Point::new(960, 540),
                desktop: Desktop::new(vec![Rect::new(0, 0, 1920, 1080)]),
                random: 0x33,
                stored: None,
                disk_full: false,
            },
            now: 1_000,
        };
        assert_eq!(h.run(Input::SwitchOn), vec![Action::Listen(true)]);
        h
    }

    fn new() -> H {
        H::with(
            Some(token_hash(&TOKEN)),
            Choice {
                change: 0,
                main: Main::Mac,
            },
        )
    }

    fn run(&mut self, input: Input) -> Vec<Action> {
        self.pc.handle(input, self.now, &mut self.env)
    }

    fn mac(&mut self, frame: Frame) -> Vec<Action> {
        self.run(Input::Received(MAC, frame))
    }

    fn after(&mut self, ms: u64) -> Vec<Action> {
        self.now += ms;
        self.pc.tick(self.now, &mut self.env)
    }

    fn authenticated(&mut self) -> Vec<Action> {
        self.run(Input::Connected(MAC));
        self.mac(Frame::Hello {
            version: 1,
            mode: Hello::Authenticate(TOKEN),
        })
    }

    /// Connected, authenticated, Mac main, the Mac on the PC's left.
    fn settled() -> H {
        let mut h = H::new();
        h.authenticated();
        h.mac(Frame::Placement(Edge::Left));
        h.mac(Frame::Main {
            change: 0,
            main: Main::Mac,
        });
        h.mac(Frame::MainOk { change: 0 });
        assert!(h.pc.is_settled());
        h
    }

    /// The Mac's cursor is on the PC.
    fn active() -> H {
        let mut h = H::settled();
        h.mac(Frame::Enter {
            edge: Edge::Left,
            height: 0x8000,
        });
        h.env.cursor = Point::new(0, 540);
        assert_eq!(h.pc.phase(), Phase::Active);
        h
    }

    /// Settled with the PC as the main one.
    fn pc_main() -> H {
        let mut h = H::new();
        h.authenticated();
        h.mac(Frame::Placement(Edge::Left));
        h.mac(Frame::Main {
            change: 1,
            main: Main::Pc,
        });
        h.mac(Frame::MainOk { change: 1 });
        assert!(h.pc.is_settled());
        h
    }

    /// The PC's cursor is on the Mac and the Mac confirmed it.
    fn remote() -> H {
        let mut h = H::pc_main();
        h.run(Input::PushedOut { height: 100 });
        h.mac(Frame::Entered { width: 1440 });
        assert_eq!(h.pc.phase(), Phase::Remote);
        h
    }
}

fn sent(actions: &[Action]) -> Vec<Frame> {
    actions
        .iter()
        .filter_map(|a| match a {
            Action::Send(MAC, f) => Some(f.clone()),
            _ => None,
        })
        .collect()
}

fn closed(actions: &[Action]) -> bool {
    actions.contains(&Action::Close(MAC))
}

fn held_left_and_a(h: &mut H) {
    h.mac(Frame::Buttons(1));
    h.mac(Frame::Keys(KeyReport {
        modifiers: 0,
        keys: [0x04, 0, 0, 0, 0, 0],
    }));
}

fn released_left_and_a(actions: &[Action]) -> bool {
    actions.contains(&Action::Button(ButtonChange {
        button: 1,
        down: false,
    })) && actions.contains(&Action::Key(KeyChange {
        usage: 0x04,
        down: false,
    }))
}

// ---- Connecting -------------------------------------------------------------------------

#[test]
fn a_valid_token_is_welcomed_and_both_start_settling() {
    let mut h = H::new();
    let a = h.authenticated();
    assert_eq!(
        sent(&a),
        vec![
            Frame::Welcome {
                version: 2,
                available: true
            },
            Frame::Main {
                change: 0,
                main: Main::Mac
            },
        ]
    );
}

#[test]
fn a_wrong_token_is_closed_after_one_second() {
    let mut h = H::new();
    h.run(Input::Connected(MAC));
    let a = h.mac(Frame::Hello {
        version: 1,
        mode: Hello::Authenticate([8; 32]),
    });
    assert!(sent(&a).is_empty() && !closed(&a));
    assert!(!closed(&h.after(999)));
    assert!(closed(&h.after(1)));
}

#[test]
fn without_a_pairing_any_token_is_wrong() {
    let mut h = H::with(
        None,
        Choice {
            change: 0,
            main: Main::Mac,
        },
    );
    h.run(Input::Connected(MAC));
    let a = h.mac(Frame::Hello {
        version: 1,
        mode: Hello::Authenticate(TOKEN),
    });
    assert!(sent(&a).is_empty());
    assert!(closed(&h.after(1_000)));
}

#[test]
fn another_version_is_closed() {
    let mut h = H::new();
    h.run(Input::Connected(MAC));
    assert!(closed(&h.mac(Frame::Hello {
        version: 2,
        mode: Hello::Authenticate(TOKEN)
    })));
}

#[test]
fn anything_but_the_handshake_before_welcome_is_closed() {
    let mut h = H::new();
    h.run(Input::Connected(MAC));
    assert!(closed(&h.mac(Frame::Ping)));
}

#[test]
fn a_connection_that_never_says_hello_is_closed() {
    let mut h = H::new();
    h.run(Input::Connected(MAC));
    assert!(!closed(&h.after(9_999)));
    assert!(closed(&h.after(1)));
}

#[test]
fn a_newer_authenticated_connection_replaces_the_old_one() {
    let mut h = H::active();
    held_left_and_a(&mut h);
    h.run(Input::Connected(2));
    let a = h.run(Input::Received(
        2,
        Frame::Hello {
            version: 1,
            mode: Hello::Authenticate(TOKEN),
        },
    ));
    assert!(closed(&a), "the old connection is closed");
    assert!(released_left_and_a(&a));
    assert!(a.contains(&Action::Send(
        2,
        Frame::Welcome {
            version: 2,
            available: true
        }
    )));
}

// ---- Settling who is the main one ---------------------------------------------------------

#[test]
fn equal_choices_settle_on_the_mac() {
    let mut h = H::new();
    h.authenticated();
    let a = h.mac(Frame::Main {
        change: 0,
        main: Main::Mac,
    });
    assert_eq!(sent(&a), vec![Frame::MainOk { change: 0 }]);
    assert!(!h.pc.is_settled());
    let a = h.mac(Frame::MainOk { change: 0 });
    assert!(h.pc.is_settled());
    assert!(a.contains(&Action::StoreMain(Choice {
        change: 0,
        main: Main::Mac
    })));
    assert!(!a.contains(&Action::Capture(true)));
}

#[test]
fn the_higher_change_number_wins() {
    let mut h = H::new();
    h.authenticated();
    assert_eq!(
        sent(&h.mac(Frame::Main {
            change: 5,
            main: Main::Pc
        })),
        vec![Frame::MainOk { change: 5 }]
    );
    let a = h.mac(Frame::MainOk { change: 5 });
    assert_eq!(
        h.pc.choice(),
        Choice {
            change: 5,
            main: Main::Pc
        }
    );
    assert!(
        a.contains(&Action::Capture(true)),
        "the PC is the main one: hooks on"
    );
}

#[test]
fn the_pc_keeps_its_choice_when_its_number_is_higher() {
    let mut h = H::with(
        Some(token_hash(&TOKEN)),
        Choice {
            change: 9,
            main: Main::Pc,
        },
    );
    h.authenticated();
    assert_eq!(
        sent(&h.mac(Frame::Main {
            change: 4,
            main: Main::Mac
        })),
        vec![Frame::MainOk { change: 9 }]
    );
    h.mac(Frame::MainOk { change: 9 });
    assert_eq!(
        h.pc.choice(),
        Choice {
            change: 9,
            main: Main::Pc
        }
    );
}

#[test]
fn equal_numbers_with_different_answers_settle_on_the_mac() {
    let mut h = H::with(
        Some(token_hash(&TOKEN)),
        Choice {
            change: 3,
            main: Main::Pc,
        },
    );
    h.authenticated();
    assert_eq!(
        sent(&h.mac(Frame::Main {
            change: 3,
            main: Main::Mac
        })),
        vec![Frame::MainOk { change: 3 }]
    );
    h.mac(Frame::MainOk { change: 3 });
    assert_eq!(
        h.pc.choice(),
        Choice {
            change: 3,
            main: Main::Mac
        }
    );
}

#[test]
fn a_refusal_while_settling_makes_the_mac_the_main_one() {
    // The PC's stored choice wins, but the Mac's person took back the permission meanwhile.
    let mut h = H::with(
        Some(token_hash(&TOKEN)),
        Choice {
            change: 9,
            main: Main::Pc,
        },
    );
    h.authenticated();
    h.mac(Frame::Main {
        change: 9,
        main: Main::Pc,
    });
    let a = h.mac(Frame::MainRefused {
        change: 9,
        reason: Refusal::NeedsPermission,
    });
    assert_eq!(
        h.pc.choice(),
        Choice {
            change: 9,
            main: Main::Mac
        }
    );
    assert!(a.contains(&Action::StoreMain(Choice {
        change: 9,
        main: Main::Mac
    })));
}

#[test]
fn the_answer_may_arrive_before_the_macs_choice() {
    let mut h = H::new();
    h.authenticated();
    h.mac(Frame::MainOk { change: 0 });
    assert!(!h.pc.is_settled());
    h.mac(Frame::Main {
        change: 0,
        main: Main::Mac,
    });
    assert!(h.pc.is_settled());
}

#[test]
fn input_while_settling_is_ignored() {
    let mut h = H::new();
    h.authenticated();
    let a = h.mac(Frame::Enter {
        edge: Edge::Left,
        height: 0,
    });
    assert!(a.is_empty());
    assert!(!closed(&h.mac(Frame::Move { dx: 1, dy: 1 })));
}

#[test]
fn settling_without_an_answer_in_three_seconds_loses_the_link() {
    let mut h = H::new();
    h.authenticated();
    h.mac(Frame::Main {
        change: 0,
        main: Main::Mac,
    });
    h.mac(Frame::Ping); // the link itself is alive
    assert!(!closed(&h.after(2_999)));
    assert!(closed(&h.after(1)));
    assert_eq!(h.pc.status(), Status::Waiting { paired: true });
}

// ---- Changing the main one --------------------------------------------------------------

#[test]
fn choosing_the_pc_asks_the_mac_and_waits_for_its_answer() {
    let mut h = H::settled();
    let a = h.run(Input::ChooseMain(Main::Pc));
    assert_eq!(
        sent(&a),
        vec![Frame::Main {
            change: 1,
            main: Main::Pc
        }]
    );
    assert_eq!(
        h.pc.choice().main,
        Main::Mac,
        "nothing changes before MAIN_OK"
    );
    let a = h.mac(Frame::MainOk { change: 1 });
    assert_eq!(
        h.pc.choice(),
        Choice {
            change: 1,
            main: Main::Pc
        }
    );
    assert!(a.contains(&Action::StoreMain(Choice {
        change: 1,
        main: Main::Pc
    })));
    assert!(a.contains(&Action::Capture(true)));
}

#[test]
fn a_refused_change_changes_nothing_and_says_why() {
    let mut h = H::settled();
    h.run(Input::ChooseMain(Main::Pc));
    h.mac(Frame::MainRefused {
        change: 1,
        reason: Refusal::NeedsPermission,
    });
    assert_eq!(
        h.pc.choice(),
        Choice {
            change: 0,
            main: Main::Mac
        }
    );
    assert_eq!(
        h.pc.status(),
        Status::Connected {
            main: Main::Mac,
            phase: Phase::Idle,
            refused: Some(Refusal::NeedsPermission),
            blocked: false
        }
    );
}

#[test]
fn a_change_without_an_answer_in_three_seconds_loses_the_link_and_keeps_the_old_choice() {
    let mut h = H::settled();
    h.run(Input::ChooseMain(Main::Pc));
    h.after(1_000);
    h.mac(Frame::Ping);
    h.after(1_000);
    h.mac(Frame::Ping);
    assert!(closed(&h.after(1_000)));
    assert_eq!(
        h.pc.choice(),
        Choice {
            change: 0,
            main: Main::Mac
        }
    );
}

#[test]
fn an_older_change_from_the_mac_is_refused() {
    let mut h = H::pc_main();
    let a = h.mac(Frame::Main {
        change: 1,
        main: Main::Mac,
    });
    assert_eq!(
        sent(&a),
        vec![Frame::MainRefused {
            change: 1,
            reason: Refusal::OlderChange
        }]
    );
    assert_eq!(h.pc.choice().main, Main::Pc);
}

#[test]
fn the_pc_cannot_become_the_main_one_while_locked() {
    let mut h = H::settled();
    h.run(Input::Blocked(true));
    let a = h.mac(Frame::Main {
        change: 1,
        main: Main::Pc,
    });
    assert_eq!(
        sent(&a),
        vec![Frame::MainRefused {
            change: 1,
            reason: Refusal::Locked
        }]
    );
}

#[test]
fn crossing_changes_with_equal_numbers_settle_on_the_mac() {
    let mut h = H::pc_main(); // change 1, the PC
    h.run(Input::ChooseMain(Main::Mac)); // PC asks for change 2, the Mac
    let a = h.mac(Frame::Main {
        change: 2,
        main: Main::Pc,
    }); // the Mac asked change 2, the PC
        // Equal numbers, different answers: the Mac. The PC refuses the Mac's request as older.
    assert_eq!(
        sent(&a),
        vec![Frame::MainRefused {
            change: 2,
            reason: Refusal::OlderChange
        }]
    );
    h.mac(Frame::MainOk { change: 2 });
    assert_eq!(
        h.pc.choice(),
        Choice {
            change: 2,
            main: Main::Mac
        }
    );
}

#[test]
fn crossing_changes_where_the_macs_wins() {
    let mut h = H::settled(); // change 0, the Mac
    h.run(Input::ChooseMain(Main::Pc)); // change 1, the PC
    let a = h.mac(Frame::Main {
        change: 1,
        main: Main::Mac,
    }); // the Mac: change 1, the Mac
    assert_eq!(sent(&a), vec![Frame::MainOk { change: 1 }]);
    h.mac(Frame::MainRefused {
        change: 1,
        reason: Refusal::OlderChange,
    });
    assert_eq!(
        h.pc.choice(),
        Choice {
            change: 1,
            main: Main::Mac
        }
    );
}

#[test]
fn crossing_changes_where_the_pcs_number_is_higher() {
    let mut h = H::with(
        Some(token_hash(&TOKEN)),
        Choice {
            change: 4,
            main: Main::Mac,
        },
    );
    h.authenticated();
    h.mac(Frame::Main {
        change: 4,
        main: Main::Mac,
    });
    h.mac(Frame::MainOk { change: 4 });
    h.run(Input::ChooseMain(Main::Pc)); // 5, the PC
    let a = h.mac(Frame::Main {
        change: 3,
        main: Main::Mac,
    });
    assert_eq!(
        sent(&a),
        vec![Frame::MainRefused {
            change: 3,
            reason: Refusal::OlderChange
        }]
    );
    h.mac(Frame::MainOk { change: 5 });
    assert_eq!(
        h.pc.choice(),
        Choice {
            change: 5,
            main: Main::Pc
        }
    );
}

#[test]
fn the_change_number_never_wraps() {
    let mut h = H::with(
        Some(token_hash(&TOKEN)),
        Choice {
            change: u32::MAX,
            main: Main::Mac,
        },
    );
    h.authenticated();
    h.mac(Frame::Main {
        change: u32::MAX,
        main: Main::Mac,
    });
    h.mac(Frame::MainOk { change: u32::MAX });
    let a = h.run(Input::ChooseMain(Main::Pc));
    assert!(sent(&a).is_empty());
    assert_eq!(h.pc.choice().main, Main::Mac);
}

#[test]
fn choosing_while_the_macs_cursor_is_here_sends_it_back_first() {
    let mut h = H::active();
    held_left_and_a(&mut h);
    let a = h.run(Input::ChooseMain(Main::Pc));
    assert!(released_left_and_a(&a));
    let frames = sent(&a);
    assert!(matches!(frames[0], Frame::Return { .. }));
    assert_eq!(
        frames[1],
        Frame::Main {
            change: 1,
            main: Main::Pc
        }
    );
    assert_eq!(h.pc.phase(), Phase::Idle);
}

#[test]
fn the_mac_choosing_the_pc_while_its_cursor_is_here_releases_everything() {
    let mut h = H::active();
    held_left_and_a(&mut h);
    let a = h.mac(Frame::Main {
        change: 1,
        main: Main::Pc,
    });
    assert!(released_left_and_a(&a));
    assert_eq!(sent(&a), vec![Frame::MainOk { change: 1 }]);
    assert_eq!(h.pc.phase(), Phase::Idle);
}

#[test]
fn whoever_stops_being_the_main_one_sends_its_availability() {
    let mut h = H::pc_main();
    let a = h.mac(Frame::Main {
        change: 2,
        main: Main::Mac,
    });
    assert_eq!(
        sent(&a),
        vec![Frame::MainOk { change: 2 }, Frame::Availability(true)]
    );
    assert!(a.contains(&Action::Capture(false)));
}

// ---- The Mac is the main one: active --------------------------------------------------------

#[test]
fn enter_places_the_cursor_and_answers_with_the_desktop_width() {
    let mut h = H::settled();
    let a = h.mac(Frame::Enter {
        edge: Edge::Left,
        height: 0x8000,
    });
    assert!(a.contains(&Action::PlaceCursor(Point::new(0, 540))));
    assert_eq!(sent(&a), vec![Frame::Entered { width: 1920 }]);
}

#[test]
fn moves_land_on_the_cursor_plus_the_delta() {
    let mut h = H::active();
    h.env.cursor = Point::new(100, 100);
    assert_eq!(
        h.mac(Frame::Move { dx: 5, dy: -3 }),
        vec![Action::MoveCursor(Point::new(105, 97))]
    );
}

#[test]
fn pushing_back_through_the_edge_returns_the_cursor_and_ignores_later_input() {
    let mut h = H::active();
    let a = h.mac(Frame::Move { dx: -4, dy: 0 });
    assert_eq!(sent(&a), vec![Frame::Return { height: 32_798 }]);
    assert_eq!(h.pc.phase(), Phase::Idle);
    assert!(h.mac(Frame::Move { dx: 3, dy: 3 }).is_empty());
    assert!(h.mac(Frame::Buttons(1)).is_empty());
}

#[test]
fn a_drag_is_not_cut_at_the_edge() {
    let mut h = H::active();
    h.mac(Frame::Buttons(1));
    let a = h.mac(Frame::Move { dx: -4, dy: 0 });
    assert!(sent(&a).is_empty());
    assert_eq!(h.pc.phase(), Phase::Active);
}

#[test]
fn buttons_keys_and_scrolling_are_applied() {
    let mut h = H::active();
    assert_eq!(
        h.mac(Frame::Buttons(2)),
        vec![Action::Button(ButtonChange {
            button: 2,
            down: true
        })]
    );
    assert_eq!(
        h.mac(Frame::Keys(KeyReport {
            modifiers: 2,
            keys: [0x04, 0, 0, 0, 0, 0]
        })),
        vec![
            Action::Key(KeyChange {
                usage: 0xE1,
                down: true
            }),
            Action::Key(KeyChange {
                usage: 0x04,
                down: true
            })
        ]
    );
    assert_eq!(
        h.mac(Frame::Scroll {
            vertical: -30,
            horizontal: 0
        }),
        vec![Action::Scroll {
            vertical: -30,
            horizontal: 0
        }]
    );
}

#[test]
fn leave_releases_everything() {
    let mut h = H::active();
    held_left_and_a(&mut h);
    assert!(released_left_and_a(&h.mac(Frame::Leave)));
    assert_eq!(h.pc.phase(), Phase::Idle);
}

#[test]
fn locking_returns_the_cursor_then_says_unavailable() {
    let mut h = H::active();
    held_left_and_a(&mut h);
    let a = h.run(Input::Blocked(true));
    assert!(released_left_and_a(&a));
    assert_eq!(
        sent(&a),
        vec![Frame::Return { height: 32_798 }, Frame::Availability(false)]
    );
    assert_eq!(
        sent(&h.run(Input::Blocked(false))),
        vec![Frame::Availability(true)]
    );
}

#[test]
fn enter_while_locked_is_answered_with_unavailable() {
    let mut h = H::settled();
    h.run(Input::Blocked(true));
    let a = h.mac(Frame::Enter {
        edge: Edge::Left,
        height: 0,
    });
    assert_eq!(sent(&a), vec![Frame::Availability(false)]);
    assert_eq!(h.pc.phase(), Phase::Idle);
}

#[test]
fn three_seconds_of_silence_lose_the_link_and_release_everything() {
    let mut h = H::active();
    held_left_and_a(&mut h);
    h.after(2_000);
    assert_eq!(sent(&h.mac(Frame::Ping)), vec![Frame::Pong]);
    assert!(!closed(&h.after(2_999)));
    let a = h.after(1);
    assert!(closed(&a) && released_left_and_a(&a));
    assert_eq!(h.pc.status(), Status::Waiting { paired: true });
}

#[test]
fn switching_off_returns_the_cursor_says_goodbye_and_stops_listening() {
    let mut h = H::active();
    held_left_and_a(&mut h);
    let a = h.run(Input::SwitchOff);
    assert!(released_left_and_a(&a));
    assert_eq!(
        sent(&a),
        vec![Frame::Return { height: 32_798 }, Frame::PcGoodbye]
    );
    assert!(closed(&a) && a.contains(&Action::Listen(false)));
    assert_eq!(h.pc.status(), Status::Off);
    assert_eq!(h.run(Input::SwitchOn), vec![Action::Listen(true)]);
}

#[test]
fn quitting_returns_the_cursor_and_releases_everything() {
    let mut h = H::active();
    held_left_and_a(&mut h);
    let a = h.run(Input::Quit);
    assert!(released_left_and_a(&a));
    assert_eq!(
        sent(&a),
        vec![Frame::Return { height: 32_798 }, Frame::PcGoodbye]
    );
}

#[test]
fn the_mac_closing_releases_everything() {
    for end in [
        Input::Closed(MAC),
        Input::Broken(MAC),
        Input::Received(MAC, Frame::MacGoodbye),
    ] {
        let mut h = H::active();
        held_left_and_a(&mut h);
        let a = h.run(end);
        assert!(released_left_and_a(&a));
        assert_eq!(h.pc.phase(), Phase::Idle);
        assert_eq!(h.pc.status(), Status::Waiting { paired: true });
    }
}

#[test]
fn frames_from_the_wrong_side_end_the_connection() {
    let mut h = H::settled();
    assert!(closed(&h.mac(Frame::Welcome {
        version: 2,
        available: true
    })));
    let mut h = H::settled();
    assert!(
        closed(&h.mac(Frame::PairNonce([0; 32]))),
        "no pairing frames after WELCOME"
    );
}

#[test]
fn input_from_the_mac_when_it_is_not_the_main_one_ends_the_connection() {
    let mut h = H::pc_main();
    // Input in flight when the main one changed is ignored for 3 seconds; after that it is wrong.
    h.after(1_500);
    h.mac(Frame::Ping);
    assert!(!closed(&h.mac(Frame::Move { dx: 1, dy: 1 })));
    h.after(1_500);
    h.mac(Frame::Ping);
    assert!(closed(&h.mac(Frame::Move { dx: 1, dy: 1 })));
}

#[test]
fn input_already_on_its_way_when_the_main_one_changes_is_ignored() {
    let mut h = H::active();
    h.mac(Frame::Main {
        change: 1,
        main: Main::Pc,
    });
    let a = h.mac(Frame::Move { dx: 1, dy: 1 });
    assert!(a.is_empty());
}

// ---- The PC is the main one: remote ---------------------------------------------------------

#[test]
fn pushing_out_sends_enter_to_the_macs_facing_edge() {
    let mut h = H::pc_main();
    let a = h.run(Input::PushedOut { height: 100 });
    // The Mac is on the PC's left, so the PC is on the Mac's right.
    assert_eq!(
        sent(&a),
        vec![Frame::Enter {
            edge: Edge::Right,
            height: 100
        }]
    );
    assert!(a.contains(&Action::LeaveScreen));
}

#[test]
fn input_waits_for_entered_and_keys_become_mac_shortcuts() {
    let mut h = H::pc_main();
    h.run(Input::PushedOut { height: 100 });
    assert!(sent(&h.run(Input::LocalMove { dx: 3, dy: 0 })).is_empty());
    h.mac(Frame::Entered { width: 1440 });
    assert_eq!(
        sent(&h.run(Input::LocalMove { dx: 3, dy: 0 })),
        vec![Frame::Move { dx: 3, dy: 0 }]
    );
    let ctrl_c = KeyReport {
        modifiers: 0b1,
        keys: [0x06, 0, 0, 0, 0, 0],
    };
    assert_eq!(
        sent(&h.run(Input::LocalKeys(ctrl_c))),
        vec![Frame::Keys(KeyReport {
            modifiers: 0b1000,
            keys: [0x06, 0, 0, 0, 0, 0]
        })]
    );
}

#[test]
fn what_is_held_before_entered_is_sent_when_the_mac_is_ready() {
    let mut h = H::pc_main();
    h.run(Input::PushedOut { height: 100 });
    let shift = KeyReport {
        modifiers: 0b10,
        keys: [0; 6],
    };
    assert!(sent(&h.run(Input::LocalKeys(shift))).is_empty());
    assert!(sent(&h.run(Input::LocalButtons(1))).is_empty());
    assert_eq!(
        sent(&h.mac(Frame::Entered { width: 1440 })),
        vec![Frame::Keys(shift), Frame::Buttons(1)]
    );
    // Pressed and released before ENTERED: nothing to say.
    let mut h = H::pc_main();
    h.run(Input::PushedOut { height: 100 });
    h.run(Input::LocalButtons(1));
    h.run(Input::LocalButtons(0));
    assert!(sent(&h.mac(Frame::Entered { width: 1440 })).is_empty());
}

#[test]
fn the_app_can_say_where_to_push_and_whether_the_mac_accepts() {
    let mut h = H::pc_main();
    assert_eq!(h.pc.placement(), Some(Edge::Left));
    assert!(h.pc.mac_accepts());
    h.mac(Frame::Availability(false));
    assert!(!h.pc.mac_accepts());
}

#[test]
fn no_entered_within_one_and_a_half_seconds_brings_the_cursor_home() {
    let mut h = H::pc_main();
    h.run(Input::PushedOut { height: 100 });
    assert!(h.after(1_499).is_empty());
    let a = h.after(1);
    assert_eq!(sent(&a), vec![Frame::Leave]);
    assert!(a.contains(&Action::BackHome {
        edge: Edge::Left,
        height: 100
    }));
    assert_eq!(h.pc.phase(), Phase::Idle);
}

#[test]
fn return_counts_only_after_entered() {
    let mut h = H::pc_main();
    h.run(Input::PushedOut { height: 100 });
    assert!(
        h.mac(Frame::Return { height: 7 }).is_empty(),
        "a late RETURN from an earlier crossing"
    );
    h.mac(Frame::Entered { width: 1440 });
    let a = h.mac(Frame::Return { height: 7 });
    assert!(a.contains(&Action::BackHome {
        edge: Edge::Left,
        height: 7
    }));
    assert_eq!(h.pc.phase(), Phase::Idle);
}

#[test]
fn a_long_push_home_brings_the_cursor_back_without_the_mac() {
    let mut h = H::remote(); // the Mac is 1440 wide: the push must pass 4000
    for _ in 0..39 {
        assert!(sent(&h.run(Input::LocalMove { dx: 100, dy: 0 }))
            .iter()
            .all(|f| !matches!(f, Frame::Leave)));
    }
    h.run(Input::LocalMove { dx: 100, dy: 0 }); // 4000: not yet longer
    let a = h.run(Input::LocalMove { dx: 1, dy: 0 });
    assert!(sent(&a).contains(&Frame::Leave));
    assert!(a.iter().any(|x| matches!(x, Action::BackHome { .. })));
}

#[test]
fn the_long_push_grows_with_a_wide_mac_desktop_and_resets_when_turning_back() {
    let mut h = H::pc_main();
    h.run(Input::PushedOut { height: 100 });
    h.mac(Frame::Entered { width: 6000 }); // threshold 7000
    for _ in 0..60 {
        h.run(Input::LocalMove { dx: 100, dy: 0 });
    }
    h.run(Input::LocalMove { dx: -1, dy: 0 }); // turned back: start again
    for _ in 0..69 {
        h.run(Input::LocalMove { dx: 100, dy: 0 });
    }
    assert_eq!(h.pc.phase(), Phase::Remote);
    h.run(Input::LocalButtons(1)); // a held button also resets it
    h.run(Input::LocalMove { dx: 6000, dy: 0 });
    h.run(Input::LocalButtons(0));
    h.run(Input::LocalMove { dx: 6000, dy: 0 });
    assert_eq!(h.pc.phase(), Phase::Remote);
    h.run(Input::LocalMove { dx: 1001, dy: 0 });
    assert_eq!(h.pc.phase(), Phase::Idle);
}

type WayBack = Box<dyn Fn(&mut H) -> Vec<Action>>;

#[test]
fn every_way_back_from_remote_releases_on_the_mac_and_shows_the_cursor_here() {
    let ways: Vec<(&str, WayBack)> = vec![
        ("emergency", Box::new(|h| h.run(Input::Emergency))),
        (
            "unavailable",
            Box::new(|h| h.mac(Frame::Availability(false))),
        ),
        ("locked", Box::new(|h| h.run(Input::Blocked(true)))),
        (
            "main changed here",
            Box::new(|h| h.run(Input::ChooseMain(Main::Mac))),
        ),
        (
            "main changed there",
            Box::new(|h| {
                h.mac(Frame::Main {
                    change: 2,
                    main: Main::Mac,
                })
            }),
        ),
        ("switched off", Box::new(|h| h.run(Input::SwitchOff))),
        ("quit", Box::new(|h| h.run(Input::Quit))),
        ("silence", Box::new(|h| h.after(3_000))),
        ("closed", Box::new(|h| h.run(Input::Closed(MAC)))),
    ];
    for (name, way) in ways {
        let mut h = H::remote();
        h.run(Input::LocalButtons(1));
        h.run(Input::LocalKeys(KeyReport {
            modifiers: 0,
            keys: [0x04, 0, 0, 0, 0, 0],
        }));
        let a = way(&mut h);
        assert!(
            a.iter().any(|x| matches!(
                x,
                Action::BackHome {
                    edge: Edge::Left,
                    ..
                }
            )),
            "{name}: cursor home"
        );
        assert_eq!(h.pc.phase(), Phase::Idle, "{name}");
        let f = sent(&a);
        // A link that is already gone cannot carry anything; the Mac releases on its own.
        if name != "silence" && name != "closed" {
            let leave = f
                .iter()
                .position(|x| *x == Frame::Leave)
                .unwrap_or_else(|| panic!("{name}: LEAVE"));
            assert!(
                f[..leave].contains(&Frame::Buttons(0)),
                "{name}: buttons released first"
            );
            assert!(
                f[..leave].contains(&Frame::Keys(KeyReport::default())),
                "{name}: keys released first"
            );
        }
    }
}

#[test]
fn the_pc_cannot_leave_while_unavailable_or_without_a_placement() {
    let mut h = H::pc_main();
    h.mac(Frame::Availability(false));
    assert!(sent(&h.run(Input::PushedOut { height: 0 })).is_empty());
    let mut h = H::new();
    h.authenticated();
    h.mac(Frame::Main {
        change: 1,
        main: Main::Pc,
    });
    h.mac(Frame::MainOk { change: 1 });
    assert!(
        sent(&h.run(Input::PushedOut { height: 0 })).is_empty(),
        "no PLACEMENT yet"
    );
}

// ---- Key repeat: Windows does not repeat injected keys ---------------------------------------

fn keys(modifiers: u8, held: &[u8]) -> Frame {
    let mut keys = [0; 6];
    keys[..held.len()].copy_from_slice(held);
    Frame::Keys(KeyReport { modifiers, keys })
}

fn press(usage: u8) -> Vec<Action> {
    vec![Action::Key(KeyChange { usage, down: true })]
}

#[test]
fn a_held_key_repeats_after_the_delay_until_it_is_released() {
    let mut h = H::active();
    h.mac(keys(0, &[0x04]));
    assert_eq!(h.pc.next_deadline(), Some(h.now + 500));
    assert!(h.after(499).is_empty());
    assert_eq!(h.after(1), press(0x04));
    assert!(h.after(39).is_empty());
    assert_eq!(h.after(1), press(0x04));
    h.mac(keys(0, &[]));
    assert!(h.after(1_000).is_empty());
}

#[test]
fn a_late_wake_repeats_once_instead_of_catching_up() {
    let mut h = H::active();
    h.mac(keys(0, &[0x04]));
    assert_eq!(h.after(900), press(0x04));
    assert!(h.after(39).is_empty());
}

#[test]
fn the_last_key_pressed_is_the_one_that_repeats() {
    let mut h = H::active();
    h.mac(keys(0, &[0x04]));
    h.after(500);
    h.mac(keys(0, &[0x04, 0x05]));
    assert!(h.after(499).is_empty(), "a new key starts its own delay");
    assert_eq!(h.after(1), press(0x05));
    // Letting go of the older one changes nothing; letting go of the last one stops it.
    h.mac(keys(0, &[0x05]));
    assert_eq!(h.after(40), press(0x05));
    h.mac(keys(0, &[0x05, 0x04]));
    h.mac(keys(0, &[0x05]));
    assert!(h.after(1_000).is_empty());
}

#[test]
fn modifiers_and_pause_do_not_repeat_and_a_modifier_stops_the_repeat() {
    for frame in [keys(0b10, &[]), keys(0, &[0x48])] {
        let mut h = H::active();
        h.mac(frame);
        assert!(h.after(1_000).is_empty());
    }
    let mut h = H::active();
    h.mac(keys(0, &[0x04]));
    h.mac(keys(0b10, &[0x04]));
    assert!(h.after(1_000).is_empty());
}

#[test]
fn a_key_does_not_repeat_while_the_mac_is_silent() {
    // The release may be stuck in the network; Backspace must not erase for three seconds.
    let mut h = H::active();
    h.mac(keys(0, &[0x2A]));
    let mut pressed = 0;
    for _ in 0..29 {
        pressed += h.after(100).len();
    }
    assert_eq!(pressed, 10, "from 500 ms until 1500 ms of silence");
    h.mac(Frame::Ping);
    assert_eq!(h.after(40), press(0x2A), "it goes on when the Mac is back");
}

#[test]
fn leaving_active_stops_the_repeat() {
    let mut h = H::active();
    h.mac(keys(0, &[0x04]));
    h.mac(Frame::Leave);
    assert!(h.after(1_000).is_empty());
}

#[test]
fn windows_repeat_settings_become_milliseconds() {
    let t = |delay, speed| {
        let r = KeyRepeat::from_windows(delay, speed);
        (r.delay, r.interval)
    };
    assert_eq!(t(0, 31), (250, 33));
    assert_eq!(t(1, 31), (500, 33));
    assert_eq!(t(3, 0), (1_000, 400));
    assert_eq!(t(99, 99), (1_000, 33), "out of range values are clamped");
}

// ---- Text: characters that sit elsewhere on the PC's keyboard ----------------------------------

const ALT: u8 = 0b100;
const SHIFT: u8 = 0b10;

fn text(s: &str) -> Frame {
    Frame::Text(s.into())
}

fn key(usage: u8, down: bool) -> Action {
    Action::Key(KeyChange { usage, down })
}

#[test]
fn text_is_typed_as_it_comes_and_only_while_the_cursor_is_here() {
    let mut h = H::active();
    assert_eq!(h.mac(text("(")), vec![Action::Text("(".into())]);
    assert_eq!(h.mac(text("👍")), vec![Action::Text("👍".into())]);
    let mut h = H::settled();
    assert!(h.mac(text("(")).is_empty());
    assert!(h.pc.is_settled(), "ignored, like KEYS");
}

#[test]
fn text_from_the_mac_when_it_is_not_the_main_one_ends_the_connection() {
    let mut h = H::pc_main();
    h.after(2_900);
    h.mac(Frame::Ping);
    h.now += 200;
    assert!(closed(&h.mac(text("("))));
}

#[test]
fn shift_may_stay_down_while_text_is_typed() {
    let mut h = H::active();
    h.mac(keys(SHIFT, &[]));
    assert_eq!(h.mac(text("(")), vec![Action::Text("(".into())]);
    assert_eq!(h.mac(keys(0, &[])), vec![key(0xE1, false)]);
}

#[test]
fn alt_goes_up_before_the_text_without_opening_the_menu_bar() {
    let mut h = H::active();
    h.mac(keys(ALT, &[]));
    assert_eq!(
        h.mac(text("é")),
        vec![
            Action::MaskModifiers,
            key(0xE2, false),
            Action::Text("é".into())
        ]
    );
    // Still held on the Mac: pressing it again would open the menu bar when it goes up.
    assert!(h.mac(keys(ALT, &[])).is_empty());
    assert_eq!(h.mac(text("ü")), vec![Action::Text("ü".into())]);
    assert!(h.mac(keys(0, &[])).is_empty());
    // And the next Alt is an ordinary one.
    assert_eq!(h.mac(keys(ALT, &[])), vec![key(0xE2, true)]);
}

#[test]
fn a_shortcut_after_text_presses_the_held_modifier_again() {
    let mut h = H::active();
    h.mac(keys(ALT, &[]));
    h.mac(text("é"));
    assert_eq!(
        h.mac(keys(ALT, &[0x2B])),
        vec![key(0xE2, true), key(0x2B, true)]
    );
    assert_eq!(
        h.mac(keys(0, &[])),
        vec![key(0x2B, false), key(0xE2, false)]
    );
}

#[test]
fn a_click_or_scroll_after_text_has_the_held_modifier_again() {
    for frame in [
        Frame::Buttons(1),
        Frame::Scroll {
            vertical: 120,
            horizontal: 0,
        },
    ] {
        let mut h = H::active();
        h.mac(keys(1, &[])); // Ctrl
        h.mac(text("ñ"));
        assert_eq!(h.mac(frame)[0], key(0xE0, true));
        assert_eq!(h.mac(keys(0, &[])), vec![key(0xE0, false)]);
    }
}

#[test]
fn text_stops_the_repeat_of_the_last_key() {
    let mut h = H::active();
    h.mac(keys(0, &[0x04]));
    h.mac(text("ñ"));
    assert!(h.after(1_000).is_empty(), "the Mac repeats text itself");
}

#[test]
fn nothing_stays_pressed_when_the_cursor_leaves_after_text() {
    let mut h = H::active();
    h.mac(keys(ALT | SHIFT, &[]));
    h.mac(text("É"));
    let a = h.mac(Frame::Leave);
    assert_eq!(a, vec![key(0xE1, false)], "Alt is already up");
}

// ---- Pairing -------------------------------------------------------------------------------

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

fn pairing() -> H {
    let mut h = H::with(
        None,
        Choice {
            change: 0,
            main: Main::Mac,
        },
    );
    h.run(Input::OpenPairing);
    h.run(Input::Connected(MAC));
    h
}

#[test]
fn pairing_end_to_end_with_the_shared_vectors() {
    let mut h = pairing();
    let a = h.mac(Frame::Hello {
        version: 1,
        mode: Hello::Pair,
    });
    match &sent(&a)[..] {
        [Frame::PairCommit(c)] => {
            assert_eq!(
                hex(c),
                "c34c55150e3bcdb7a49bb766a428f862b29412c43392e2146a79a4c5f6eca933"
            )
        }
        other => panic!("{other:?}"),
    }
    let a = h.mac(Frame::PairNonce([0x22; 32]));
    assert_eq!(sent(&a), vec![Frame::PairReveal([0x33; 32])]);
    assert!(a.contains(&Action::ShowCode("944352".into())));
    assert_eq!(
        h.pc.status(),
        Status::Pairing {
            code: Some("944352".into())
        }
    );
    h.mac(Frame::MacPairConfirm);
    assert_eq!(sent(&h.run(Input::ConfirmCode)), vec![Frame::PcPairConfirm]);
    let a = h.mac(Frame::PairToken(TOKEN));
    assert_eq!(sent(&a), vec![Frame::Paired]);
    assert_eq!(h.env.stored, Some(token_hash(&TOKEN)));
    assert!(a.contains(&Action::PairingEnded { saved: true }));
    assert!(a.contains(&Action::HideCode));
    // The Mac authenticates with its new token, on this connection or a new one.
    let a = h.mac(Frame::Hello {
        version: 1,
        mode: Hello::Authenticate(TOKEN),
    });
    assert!(sent(&a).contains(&Frame::Welcome {
        version: 2,
        available: true
    }));
}

#[test]
fn the_pc_may_confirm_before_the_mac() {
    let mut h = pairing();
    h.mac(Frame::Hello {
        version: 1,
        mode: Hello::Pair,
    });
    h.mac(Frame::PairNonce([0x22; 32]));
    h.run(Input::ConfirmCode);
    h.mac(Frame::MacPairConfirm);
    assert_eq!(sent(&h.mac(Frame::PairToken(TOKEN))), vec![Frame::Paired]);
}

#[test]
fn pairing_outside_the_window_is_closed() {
    let mut h = H::with(
        None,
        Choice {
            change: 0,
            main: Main::Mac,
        },
    );
    h.run(Input::Connected(MAC));
    assert!(closed(&h.mac(Frame::Hello {
        version: 1,
        mode: Hello::Pair
    })));
}

#[test]
fn the_window_closes_after_two_minutes() {
    let mut h = pairing();
    h.after(120_000);
    assert_eq!(h.pc.status(), Status::Waiting { paired: false });
    h.run(Input::Connected(2));
    assert!(h
        .run(Input::Received(
            2,
            Frame::Hello {
                version: 1,
                mode: Hello::Pair
            }
        ))
        .contains(&Action::Close(2)));
}

fn ended_with_nothing_stored(h: &H, a: &[Action]) -> bool {
    closed(a) && a.contains(&Action::HideCode) && h.env.stored.is_none()
}

#[test]
fn a_pairing_that_cannot_be_saved_is_not_paired_and_says_so() {
    let mut h = H::new(); // already paired with TOKEN
    h.env.disk_full = true;
    h.run(Input::OpenPairing);
    h.run(Input::Connected(MAC));
    h.mac(Frame::Hello {
        version: 1,
        mode: Hello::Pair,
    });
    h.mac(Frame::PairNonce([0x22; 32]));
    h.mac(Frame::MacPairConfirm);
    h.run(Input::ConfirmCode);
    let a = h.mac(Frame::PairToken([9; 32]));
    assert!(sent(&a).is_empty(), "the Mac must not hear PAIRED");
    assert!(ended_with_nothing_stored(&h, &a));
    assert!(a.contains(&Action::PairingEnded { saved: false }));
    // The Mac paired before still gets in.
    let a = h.authenticated();
    assert!(sent(&a).contains(&Frame::Welcome {
        version: 2,
        available: true
    }));
}

// ---- Connection limit ------------------------------------------------------------------------

#[test]
fn a_ninth_connection_is_refused_until_another_one_ends() {
    let mut h = H::settled(); // the Mac's link is one of them
    for id in 2..=MAX_CONNECTIONS as ConnId {
        assert!(h.run(Input::Connected(id)).is_empty());
    }
    let ninth = MAX_CONNECTIONS as ConnId + 1;
    assert_eq!(h.run(Input::Connected(ninth)), vec![Action::Close(ninth)]);
    assert!(h.pc.is_settled(), "the Mac's link is untouched");
    h.run(Input::Closed(2));
    assert!(h.run(Input::Connected(ninth + 1)).is_empty());
}

#[test]
fn a_second_nonce_ends_the_attempt() {
    let mut h = pairing();
    h.mac(Frame::Hello {
        version: 1,
        mode: Hello::Pair,
    });
    h.mac(Frame::PairNonce([0x22; 32]));
    let a = h.mac(Frame::PairNonce([0x22; 32]));
    assert!(ended_with_nothing_stored(&h, &a));
    assert_eq!(h.pc.status(), Status::Waiting { paired: false });
}

#[test]
fn a_token_before_both_confirmations_ends_the_attempt() {
    let mut h = pairing();
    h.mac(Frame::Hello {
        version: 1,
        mode: Hello::Pair,
    });
    h.mac(Frame::PairNonce([0x22; 32]));
    h.mac(Frame::MacPairConfirm);
    let a = h.mac(Frame::PairToken(TOKEN));
    assert!(ended_with_nothing_stored(&h, &a));
}

#[test]
fn cancelling_ends_the_attempt() {
    let mut h = pairing();
    h.mac(Frame::Hello {
        version: 1,
        mode: Hello::Pair,
    });
    h.mac(Frame::PairNonce([0x22; 32]));
    let a = h.run(Input::CancelPairing);
    assert!(ended_with_nothing_stored(&h, &a));
}

#[test]
fn the_mac_hanging_up_ends_the_attempt() {
    let mut h = pairing();
    h.mac(Frame::Hello {
        version: 1,
        mode: Hello::Pair,
    });
    h.mac(Frame::PairNonce([0x22; 32]));
    let a = h.run(Input::Closed(MAC));
    assert!(a.contains(&Action::HideCode));
    assert_eq!(h.pc.status(), Status::Waiting { paired: false });
}

#[test]
fn sixty_seconds_without_the_macs_answer_end_the_attempt() {
    let mut h = pairing();
    h.mac(Frame::Hello {
        version: 1,
        mode: Hello::Pair,
    });
    assert!(!closed(&h.after(59_999)));
    let a = h.after(1);
    assert!(ended_with_nothing_stored(&h, &a));
}

#[test]
fn the_whole_attempt_has_two_minutes() {
    let mut h = pairing();
    h.mac(Frame::Hello {
        version: 1,
        mode: Hello::Pair,
    });
    h.after(50_000);
    h.mac(Frame::PairNonce([0x22; 32]));
    h.after(50_000);
    h.mac(Frame::MacPairConfirm);
    assert!(!closed(&h.after(19_999)));
    let a = h.after(1);
    assert!(ended_with_nothing_stored(&h, &a));
}

#[test]
fn a_second_pairing_attempt_is_refused_while_one_is_running() {
    let mut h = pairing();
    h.mac(Frame::Hello {
        version: 1,
        mode: Hello::Pair,
    });
    h.run(Input::Connected(2));
    let a = h.run(Input::Received(
        2,
        Frame::Hello {
            version: 1,
            mode: Hello::Pair,
        },
    ));
    assert!(a.contains(&Action::Close(2)) && !closed(&a));
}

#[test]
fn a_new_pairing_replaces_the_old_mac() {
    let mut h = H::new();
    h.run(Input::OpenPairing);
    h.run(Input::Connected(MAC));
    h.mac(Frame::Hello {
        version: 1,
        mode: Hello::Pair,
    });
    h.mac(Frame::PairNonce([0x22; 32]));
    h.mac(Frame::MacPairConfirm);
    h.run(Input::ConfirmCode);
    h.mac(Frame::PairToken([9; 32]));
    h.run(Input::Connected(2));
    let a = h.run(Input::Received(
        2,
        Frame::Hello {
            version: 1,
            mode: Hello::Authenticate(TOKEN),
        },
    ));
    assert!(
        !a.iter()
            .any(|x| matches!(x, Action::Send(2, Frame::Welcome { .. }))),
        "the old token no longer works"
    );
}

#[test]
fn switching_off_closes_everything() {
    let mut h = pairing();
    h.mac(Frame::Hello {
        version: 1,
        mode: Hello::Pair,
    });
    let a = h.run(Input::SwitchOff);
    assert!(closed(&a) && a.contains(&Action::Listen(false)) && a.contains(&Action::HideCode));
    assert_eq!(h.pc.status(), Status::Off);
    assert_eq!(
        h.pc.next_deadline(),
        None,
        "nothing wakes the network thread while off"
    );
}

#[test]
fn the_next_deadline_is_the_earliest_timer() {
    let mut h = H::settled();
    assert_eq!(h.pc.next_deadline(), Some(h.now + 3_000), "heartbeat");
    h.run(Input::ChooseMain(Main::Pc));
    assert_eq!(h.pc.next_deadline(), Some(h.now + 3_000));
    h.now += 500;
    h.mac(Frame::Ping);
    assert_eq!(
        h.pc.next_deadline(),
        Some(h.now + 2_500),
        "the change answer is due first"
    );
}
