//! Pairing: the PC commits to its nonce before it sees the Mac's, so somebody in the middle
//! cannot search for nonces that give the same six-digit code on both screens.

use ring::digest::{digest, Context, SHA256};

pub type Bytes32 = [u8; 32];

fn sha256(parts: &[&[u8]]) -> Bytes32 {
    let mut ctx = Context::new(&SHA256);
    for p in parts {
        ctx.update(p);
    }
    let mut out = [0; 32];
    out.copy_from_slice(ctx.finish().as_ref());
    out
}

pub fn commitment(pc_nonce: &Bytes32) -> Bytes32 {
    sha256(&[b"crosspad-commit-v1", pc_nonce])
}

pub fn pair_digest(fingerprint: &Bytes32, mac_nonce: &Bytes32, pc_nonce: &Bytes32) -> Bytes32 {
    sha256(&[b"crosspad-pair-v1", fingerprint, mac_nonce, pc_nonce])
}

/// First 8 bytes as a big-endian `u64`, modulo 1,000,000, padded to six digits.
pub fn code(digest: &Bytes32) -> String {
    let mut first = [0u8; 8];
    first.copy_from_slice(&digest[..8]);
    format!("{:06}", u64::from_be_bytes(first) % 1_000_000)
}

/// The PC keeps only the hash of the Mac's token.
pub fn token_hash(token: &Bytes32) -> Bytes32 {
    let mut out = [0; 32];
    out.copy_from_slice(digest(&SHA256, token).as_ref());
    out
}

/// Constant time, so the time to answer says nothing about how much of a token matched.
pub fn same_secret(a: &Bytes32, b: &Bytes32) -> bool {
    let mut diff = 0u8;
    for (x, y) in a.iter().zip(b) {
        diff |= x ^ y;
    }
    std::hint::black_box(diff) == 0
}
