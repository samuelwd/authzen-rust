//! Fuzzes what a client reads from a PDP. It must never report a permit that
//! isn't in the response.

#![no_main]

use authzen_rust::{
    Action, ActionSearchRequest, Decision, EntityType, Metadata, PdpIdentifier, Resource,
    ResourceSearchRequest, Scheme, SearchRequest, Subject,
};
use libfuzzer_sys::fuzz_target;
use serde_json::Value;

fuzz_target!(|body: &[u8]| {
    let plain = serde_json::from_slice::<Value>(body).ok();
    if let Ok(decision) = Decision::from_slice(body) {
        let plain = plain.as_ref().unwrap();
        assert_eq!(plain["decision"], decision.is_permit());
        let bare = plain["context"].as_object().is_none_or(|c| c.is_empty());
        assert_eq!(
            decision.is_unconditional_permit(),
            decision.is_permit() && bare
        );
        let written = serde_json::to_vec(&decision).unwrap();
        assert_eq!(Decision::from_slice(&written).unwrap(), decision);
    }

    let (subject, resource) = (Subject::new("user", "a"), Resource::new("doc", "1"));
    let actions = ActionSearchRequest::new(subject.clone(), resource);
    let found = actions.read_response(body).ok().map(|r| r.results.len());
    let resources =
        ResourceSearchRequest::new(subject, Action::new("read"), EntityType::new("doc"));
    if let Ok(response) = resources.read_response(body) {
        assert!(
            response
                .results
                .iter()
                .all(|r| r.r#type == "doc" && !r.id.is_empty())
        );
        let written = serde_json::to_vec(&response).unwrap();
        assert_eq!(resources.read_response(&written).unwrap(), response);
    }
    if let Some(found) = found {
        assert_eq!(
            plain.as_ref().unwrap()["results"].as_array().unwrap().len(),
            found
        );
    }

    if let Ok(metadata) = Metadata::from_slice(body) {
        let written = serde_json::to_vec(&metadata).unwrap();
        assert_eq!(Metadata::from_slice(&written).unwrap(), metadata);
        if let Ok(identifier) =
            PdpIdentifier::new(&metadata.policy_decision_point, Scheme::HttpsOnly)
            && metadata.validate(&identifier, Scheme::HttpsOnly).is_ok()
        {
            assert!(metadata.access_evaluation_endpoint.starts_with("https://"));
            assert!(identifier.metadata_url().starts_with("https://"));
        }
    }
});
