//! Crosspad link logic for the Windows app. No Win32 here, so it builds and tests on any OS.
//! The protocol is specified in `docs/windows-client.md`.

pub mod capture;
pub mod frame;
pub mod geometry;
pub mod keys;
pub mod pairing;
pub mod pc;
