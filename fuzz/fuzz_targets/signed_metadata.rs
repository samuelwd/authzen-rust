//! Fuzzes how a client reads metadata with `signed_metadata`. It must use only
//! the values that the issuer signed, and must reject everything that isn't
//! signed with the issuer's key.

#![no_main]

use std::sync::LazyLock;

use authzen_rust::client::{SignedMetadataKeys, fuzz_metadata};
use authzen_rust::{Api, PdpIdentifier, Scheme};
use base64::Engine as _;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use jsonwebtoken::{Algorithm, EncodingKey, crypto};
use libfuzzer_sys::fuzz_target;
use rcgen::PublicKeyData;
use serde_json::{Value, json};

const PDP: &str = "https://pdp.example.com";
const ISSUER: &str = "https://signer.example.com";

static KEYS: LazyLock<(EncodingKey, SignedMetadataKeys)> = LazyLock::new(|| {
    let key = rcgen::KeyPair::generate_for(&rcgen::PKCS_ED25519).unwrap();
    let x = URL_SAFE_NO_PAD.encode(key.der_bytes());
    let jwks = json!({ "keys": [{ "kty": "OKP", "crv": "Ed25519", "x": x }] }).to_string();
    let trusted = SignedMetadataKeys::from_jwks(ISSUER, jwks.as_bytes()).unwrap();
    (EncodingKey::from_ed_der(key.serialized_der()), trusted)
});

fuzz_target!(|input: &[u8]| {
    let (key, trusted) = &*KEYS;
    let pdp = PdpIdentifier::new(PDP, Scheme::HttpsOnly).unwrap();
    // The raw input isn't signed with the key, so the client must reject it.
    assert!(fuzz_metadata(input, &pdp, trusted.clone()).is_err());

    // Use the input as the claims, or as the header and the claims if it has a
    // line break between them. Then sign the message with the key.
    let mut parts = input.splitn(2, |byte| *byte == b'\n');
    let first = parts.next().unwrap_or_default();
    let (header, claims) = match parts.next() {
        Some(claims) => (first, claims),
        None => (&br#"{"alg":"EdDSA"}"#[..], first),
    };
    let message = format!(
        "{}.{}",
        URL_SAFE_NO_PAD.encode(header),
        URL_SAFE_NO_PAD.encode(claims)
    );
    let signature = crypto::sign(message.as_bytes(), key, Algorithm::EdDSA).unwrap();
    let plain = "https://pdp.example.com/plain";
    let document = json!({
        "policy_decision_point": PDP,
        "access_evaluation_endpoint": plain,
        "access_evaluations_endpoint": plain,
        "search_subject_endpoint": plain,
        "search_resource_endpoint": plain,
        "search_action_endpoint": plain,
        "capabilities": ["urn:plain"],
        "signed_metadata": format!("{message}.{signature}"),
    });
    let document = document.to_string();
    let Ok(metadata) = fuzz_metadata(document.as_bytes(), &pdp, trusted.clone()) else {
        return;
    };
    let claims: Value = serde_json::from_slice(claims).unwrap();
    assert!(claims["exp"].is_number());
    assert_eq!(claims["iss"], ISSUER);
    assert_eq!(claims["policy_decision_point"], PDP);
    for (api, name) in [
        (Api::Evaluation, "access_evaluation_endpoint"),
        (Api::Evaluations, "access_evaluations_endpoint"),
        (Api::SubjectSearch, "search_subject_endpoint"),
        (Api::ResourceSearch, "search_resource_endpoint"),
        (Api::ActionSearch, "search_action_endpoint"),
    ] {
        assert_eq!(metadata.endpoint(api), claims[name].as_str());
    }
    let signed = claims["capabilities"].as_array().map_or(0, Vec::len);
    assert_eq!(metadata.capabilities.len(), signed);
});
