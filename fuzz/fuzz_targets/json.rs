//! Compares `json::parse` with `serde_json`. `serde_json` must also accept
//! everything that the strict parser accepts, except for the deepest nesting
//! level, and must return the same value, except for small differences in
//! rounding.

#![no_main]

use authzen_rust::{ParseErrorCode, json};
use libfuzzer_sys::fuzz_target;
use serde_json::Value;

fn same(a: &Value, b: &Value) -> bool {
    match (a, b) {
        (Value::Number(a), Value::Number(b)) if a.is_f64() || b.is_f64() => {
            let (Some(a), Some(b)) = (a.as_f64(), b.as_f64()) else {
                return false;
            };
            // Without its feature `float_roundtrip`, `serde_json` rounds some
            // numbers slightly less exactly.
            a == b || ((a - b) / a).abs() < 1e-14
        }
        (Value::Array(a), Value::Array(b)) => {
            a.len() == b.len() && a.iter().zip(b).all(|(a, b)| same(a, b))
        }
        (Value::Object(a), Value::Object(b)) => {
            a.len() == b.len() && a.iter().all(|(k, a)| b.get(k).is_some_and(|b| same(a, b)))
        }
        _ => a == b,
    }
}

fuzz_target!(|document: &[u8]| {
    let ours = json::parse(document, json::DEEPEST, usize::MAX);
    let theirs = serde_json::from_slice::<Value>(document);
    match (ours, theirs) {
        (Ok(ours), Ok(theirs)) => {
            assert!(same(&ours, &theirs));
            let written = serde_json::to_vec(&ours).unwrap();
            assert!(same(
                &json::parse(&written, json::DEEPEST, usize::MAX).unwrap(),
                &ours
            ));
        }
        // `serde_json` allows one nesting level less than `json::parse`.
        (Ok(_), Err(e)) => assert!(e.to_string().contains("recursion limit"), "{e}"),
        (Err(e), Ok(_)) => {
            assert!(
                matches!(
                    e.code(),
                    ParseErrorCode::DuplicateMember
                        | ParseErrorCode::NumberOutOfRange
                        | ParseErrorCode::InvalidUnicode
                        | ParseErrorCode::TooDeep
                ),
                "{e}"
            );
            assert!(e.offset().is_some_and(|offset| offset <= document.len()));
        }
        (Err(_), Err(_)) => {}
    }
});
