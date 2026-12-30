#!/bin/sh
# Runs every check: the library with each set of features, the conformance suite,
# the documentation, and the fuzz targets:
#   scripts/check.sh [FIPS module folder]
# Without the folder, the tests of the FIPS build with OpenSSL don't run. Those with AWS-LC need
# AWS_LC_FIPS_SYS_SYSTEM_DIR (scripts/check-fips.sh).
set -eu
cd "$(dirname "$0")/.."
cargo fmt --all --check
cargo fmt --manifest-path fuzz/Cargo.toml --check
# Building each set alone finds a feature that needs another feature but doesn't
# enable it.
for features in "" server client signed-metadata server,signed-metadata; do
  echo "features: ${features:-none}"
  cargo clippy --quiet --locked -p authzen-rust --lib --features "$features" -- -D warnings
  cargo test --quiet --locked -p authzen-rust --features "$features"
done
# `--all-features` would fail, because `fips` can't be combined with these features.
all=authzen-rust/server,authzen-rust/signed-metadata
sh scripts/check-fips.sh "${1:-}"
# The conformance suite's own tests. The last set of features above already ran the
# suite against the server and the client.
cargo test --quiet --locked -p authzen-rust-conformance
cargo clippy --locked --workspace --all-targets --features "$all" -- -D warnings
RUSTDOCFLAGS="-D warnings" cargo doc --locked --workspace --features "$all" --no-deps
# The fuzz targets are a separate workspace, which the Clippy command above doesn't check.
# cargo-fuzz sets `cfg(fuzzing)`, and the library exports a function for one of the
# targets only with that setting.
RUSTFLAGS="--cfg fuzzing" cargo clippy --quiet --locked --manifest-path fuzz/Cargo.toml --all-targets -- -D warnings
if [ -n "${1:-}" ] && [ -n "${AWS_LC_FIPS_SYS_SYSTEM_DIR:-}" ]; then
  echo "Every check passed."
else
  echo "Every check passed, except for those that scripts/check-fips.sh skipped: they need a FIPS module."
fi
