use crosspad_core::pairing::{code, commitment, pair_digest, same_secret, token_hash};

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

#[test]
fn commitment_matches_the_shared_vector() {
    assert_eq!(
        hex(&commitment(&[0x33; 32])),
        "c34c55150e3bcdb7a49bb766a428f862b29412c43392e2146a79a4c5f6eca933"
    );
}

#[test]
fn digest_and_code_match_the_shared_vector() {
    let digest = pair_digest(&[0x11; 32], &[0x22; 32], &[0x33; 32]);
    assert_eq!(
        hex(&digest),
        "b7e79c59ba8f37e088746cd981662d21ab6953112ed14609849c83f56a65f6ef"
    );
    assert_eq!(code(&digest), "944352");
}

#[test]
fn the_code_always_has_six_digits() {
    let mut digest = [0u8; 32];
    digest[7] = 7; // 7 modulo 1,000,000
    assert_eq!(code(&digest), "000007");
}

#[test]
fn tokens_are_compared_by_their_hash() {
    let stored = token_hash(&[9; 32]);
    assert!(same_secret(&stored, &token_hash(&[9; 32])));
    let mut other = [9; 32];
    other[31] = 8;
    assert!(!same_secret(&stored, &token_hash(&other)));
}
