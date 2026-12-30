# Changelog

This project uses [Semantic Versioning](https://semver.org). Before version 1.0, a minor version can break the API.

## 0.3.0

### Added

- FIPS mode with AWS-LC, a FIPS 140-3 validated module, for the server, the client, and `signed_metadata`, on Linux ([FIPS mode](docs/fips.md#aws-lc)):
  - `fips-aws-lc`, a Cargo feature that applies to `client` and `signed-metadata`
  - `server-fips-aws-lc`, a Cargo feature that replaces `server`. Page tokens stay the same.

### Changed

- The client takes the random numbers of request IDs from AWS-LC, which it already used for TLS, instead of the operating system.
- `client` needs `aws-lc-rs` 1.20 or later.

## 0.2.0

### Added

- `server-fips`, a Cargo feature that replaces `server`. It uses the OpenSSL FIPS Provider for all cryptography of the server ([FIPS mode](docs/fips.md)). Page tokens stay the same.
- `fips`, a Cargo feature that can't be combined with `server`, `client`, or `signed-metadata`, which use other cryptography

### Changed

- The server overwrites the page token key in memory when its last clone is dropped.
- `cargo --all-features` fails, because `fips` excludes `server` and `client`. Use `--features server,signed-metadata`.

## 0.1.0

First release, for the OpenID AuthZEN Authorization API 1.0 Final of January 11, 2026.

### Types

- Requests and responses of the Access Evaluation, Access Evaluations, and Search APIs
- `json::parse`, a parser for the I-JSON profile
- `ParseError` with the path or offset of the error
- `Metadata` and `PdpIdentifier`
- Re-exports of the crates whose types are in the API: `serde_json`, and with `server` also `bytes`, `http`, `http_body`, and `tower_service`

### Server

- `PdpService`, a tower `Service` over your `Pdp` or `BlockingPdp`
- Page tokens for searches, with an HMAC-SHA256 and no state on the server
- `Limits` on the size, number of values, nesting, and time of a request, on the time to send the response, and on concurrent requests and searches
- The metadata document, with your `signed_metadata`
- `Error` and `EvaluationErrors` in the extensions of a response, for your log

### Client

- Async and blocking clients with connection reuse. The blocking client also works inside an async runtime.
- Bearer tokens, custom headers, and client certificates
- Metadata discovery and `signed_metadata` verification. `exp` is required by default.
- `RequestIdCheck` for a PDP that doesn't return `X-Request-ID`
- `is_unconditional_permit`, and `evaluate` for permits with a `context`
- `search_pages` for all pages of a search

### Tests and tools

- `authzen-rust-conformance`, a conformance suite for any AuthZEN server and any Rust client
- Runs of the OpenID Foundation's conformance suite and the working group's interop scenarios against the server
- Benchmarks of the server, beside other servers with an AuthZEN API
- Five fuzz targets
