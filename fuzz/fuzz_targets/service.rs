//! Fuzzes the whole service. It must respond to any body with a JSON object. The
//! status must be 413 for a body over the size limit, and 200 or 400 for any
//! other body. The service must accept only its own page tokens.

#![no_main]

use std::convert::Infallible;
use std::pin::Pin;
use std::sync::OnceLock;
use std::task::{Context, Poll};

use authzen_rust::server::{Body, Call, Error, Found, Limits, Pdp, PdpService};
use authzen_rust::{Api, Decision, EvaluationRequest, Subject, SubjectSearchRequest, json};
use http::{Request, Response};
use http_body::Frame;
use libfuzzer_sys::fuzz_target;
use serde_json::json as value;
use tower_service::Service;

struct Toy;

impl Pdp for Toy {
    type Caller = ();

    async fn authenticate(&self, _: &http::request::Parts) -> Result<(), Error> {
        Ok(())
    }

    fn apis(&self) -> &[Api] {
        &[Api::Evaluations, Api::SubjectSearch]
    }

    async fn evaluate(&self, _: &Call<()>, r: &EvaluationRequest) -> Result<Decision, Error> {
        Ok(Decision::from(r.subject.id == r.resource.id))
    }

    async fn search_subjects(
        &self,
        _: &Call<()>,
        r: &SubjectSearchRequest,
    ) -> Result<Found<Subject>, Error> {
        let kind = &r.subject.r#type;
        Ok(Found::all(
            (0..5).map(|id| Subject::new(kind.clone(), id.to_string())),
        ))
    }
}

/// A body that arrives in one piece.
struct Bytes(Option<bytes::Bytes>);

impl http_body::Body for Bytes {
    type Data = bytes::Bytes;
    type Error = Infallible;
    fn poll_frame(
        mut self: Pin<&mut Self>,
        _: &mut Context<'_>,
    ) -> Poll<Option<Result<Frame<bytes::Bytes>, Infallible>>> {
        Poll::Ready(self.0.take().map(|data| Ok(Frame::data(data))))
    }
}

fn post(path: &str, body: &[u8]) -> (u16, serde_json::Value) {
    static STATE: OnceLock<(tokio::runtime::Runtime, PdpService<Toy>)> = OnceLock::new();
    let (runtime, service) = STATE.get_or_init(|| {
        let runtime = tokio::runtime::Builder::new_current_thread()
            .enable_time()
            .build();
        let service = PdpService::builder(Toy).page_token_key([7; 32]).build();
        (runtime.unwrap(), service.unwrap())
    });
    let request = Request::post(path)
        .header("content-type", "application/json")
        .body(Bytes(Some(bytes::Bytes::copy_from_slice(body))))
        .unwrap();
    let response: Response<Body> = runtime.block_on(service.clone().call(request)).unwrap();
    let status = response.status().as_u16();
    let too_large = body.len() > Limits::default().max_body_bytes;
    let body = json::parse(&response.body().to_bytes(), 128, usize::MAX).unwrap();
    assert!(body.is_object());
    if too_large {
        assert_eq!(status, 413, "{body}");
    } else {
        assert!(matches!(status, 200 | 400), "{status} {body}");
    }
    (status, body)
}

fuzz_target!(|bytes: &[u8]| {
    for path in [
        "/access/v1/evaluation",
        "/access/v1/evaluations",
        "/access/v1/search/subject",
    ] {
        let (status, body) = post(path, bytes);
        if status == 200 && path.ends_with("evaluation") {
            let request = EvaluationRequest::from_slice(bytes).unwrap();
            assert_eq!(body["decision"], request.subject.id == request.resource.id);
        }
    }
    // Use the bytes as the page token of a search that is otherwise valid.
    let search = |token: &str| {
        let body = value!({
            "subject": { "type": "user" },
            "action": { "name": "read" },
            "resource": { "type": "record", "id": "1" },
            "page": { "limit": 2, "token": token }
        });
        post("/access/v1/search/subject", body.to_string().as_bytes())
    };
    // The search has five results, so the service issues tokens for two more pages.
    static ISSUED: OnceLock<Vec<String>> = OnceLock::new();
    let issued = ISSUED.get_or_init(|| {
        let mut tokens = Vec::new();
        let mut token = String::new();
        loop {
            let (_, body) = search(&token);
            token = body["page"]["next_token"].as_str().unwrap().to_string();
            if token.is_empty() {
                assert_eq!(tokens.len(), 2);
                return tokens;
            }
            tokens.push(token.clone());
        }
    });
    let accepted = |token: &str| {
        let own = issued.iter().any(|issued| issued == token);
        // `post` checks that every other status is right.
        assert_eq!(search(token).0 == 200, own || token.is_empty());
    };
    if let Ok(token) = std::str::from_utf8(bytes) {
        accepted(token);
    }
    // Use the bytes as changes to a page token from the service.
    let mut changed = issued[0].clone().into_bytes();
    for [at, to] in bytes.as_chunks().0 {
        let at = usize::from(*at) % changed.len();
        changed[at] = to & 0x7F;
    }
    let changed = String::from_utf8(changed).unwrap();
    // Control characters such as NUL are escaped in the JSON.
    accepted(&changed);
});
