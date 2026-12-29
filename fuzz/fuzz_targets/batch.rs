//! Batches: a request reads the same after it is written, its defaults fill
//! every evaluation, and an answer is accepted only by the rule of its
//! semantic.

#![no_main]

use authzen_rust::{Decision, Evaluation, EvaluationsRequest, Semantic};
use libfuzzer_sys::fuzz_target;
use serde_json::json;

fn request(body: &[u8]) {
    let Ok(request) = EvaluationsRequest::from_slice(body) else {
        return;
    };
    let written = serde_json::to_vec(&request).unwrap();
    assert_eq!(EvaluationsRequest::from_slice(&written).unwrap(), request);
    let Ok(resolved) = request.resolve() else {
        return;
    };
    assert_eq!(resolved.len(), request.evaluations.len().max(1));
    for (item, whole) in request.evaluations.iter().zip(&resolved) {
        // An error is a `null` in the place of a default.
        let Ok(whole) = whole else {
            assert!(serde_json::to_string(item).unwrap().contains(":null"));
            continue;
        };
        assert!(
            item.subject
                .as_ref()
                .is_none_or(|own| *own == whole.subject)
        );
        assert!(item.context.is_none() || item.context == whole.context);
        assert!(item.context.is_some() || request.context == whole.context);
    }
}

/// `bytes`: the semantic, the number of evaluations, and a decision each.
fn answer(bytes: &[u8]) {
    let [semantic, asked, decisions @ ..] = bytes else {
        return;
    };
    let semantic = match semantic % 3 {
        0 => Semantic::ExecuteAll,
        1 => Semantic::DenyOnFirstDeny,
        _ => Semantic::PermitOnFirstPermit,
    };
    let asked = usize::from(asked % 16);
    let request = EvaluationsRequest::new(vec![Evaluation::new(); asked]).with_semantic(semantic);
    let decisions: Vec<bool> = decisions.iter().take(20).map(|b| b & 1 == 1).collect();
    let items: Vec<_> = decisions.iter().map(|d| Decision::from(*d)).collect();
    let body = json!({ "evaluations": items }).to_string();
    let result = request.read_response(body.as_bytes());

    let (last, before) = match decisions.split_last() {
        Some((last, before)) => (Some(*last), before),
        None => (None, &[][..]),
    };
    let stopped = match semantic {
        Semantic::ExecuteAll => false,
        Semantic::DenyOnFirstDeny => last == Some(false) && before.iter().all(|d| *d),
        _ => last == Some(true) && before.iter().all(|d| !*d),
    };
    let valid = decisions.len() == asked || (decisions.len() < asked && stopped);
    assert_eq!(result.is_ok(), valid);
    if let Ok(result) = result {
        for index in 0..20 {
            let permitted = index < asked && decisions.get(index) == Some(&true);
            assert_eq!(result.is_unconditional_permit(index), permitted);
        }
        let all = asked > 0 && decisions.len() == asked && decisions.iter().all(|d| *d);
        assert_eq!(result.all_unconditional_permits(), all);
    }
}

fuzz_target!(|bytes: &[u8]| {
    request(bytes);
    answer(bytes);
});
