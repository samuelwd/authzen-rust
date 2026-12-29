#!/bin/sh
# Every check: the library with each set of features, the conformance suite, the
# documentation, and the fuzz targets.
set -eu
cd "$(dirname "$0")/.."
cargo fmt --all --check
cargo fmt --manifest-path fuzz/Cargo.toml --check
# A feature that needs another one without naming it fails here.
for features in "" server client signed-metadata server,signed-metadata; do
  echo "features: ${features:-none}"
  cargo clippy --quiet --locked -p authzen-rust --lib --features "$features" -- -D warnings
  cargo test --quiet --locked -p authzen-rust --features "$features"
done
# The conformance suite's own tests. The last set of features above ran the
# suite against the server and the client.
cargo test --quiet --locked -p authzen-rust-conformance
cargo clippy --locked --workspace --all-targets --all-features -- -D warnings
RUSTDOCFLAGS="-D warnings" cargo doc --locked --workspace --all-features --no-deps
# The fuzz targets are a workspace of their own, which nothing above reads.
# cargo-fuzz sets `fuzzing`, and the library has an entry for one of them then.
RUSTFLAGS="--cfg fuzzing" cargo clippy --quiet --locked --manifest-path fuzz/Cargo.toml --all-targets -- -D warnings
echo "Every check passed."
