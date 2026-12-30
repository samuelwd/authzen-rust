#!/bin/sh
# Checks the builds with the features `fips`, `server-fips`, `fips-aws-lc`, and `server-fips-aws-lc`:
#   scripts/check-fips.sh [module folder]
#
# Without a folder, the script only checks the dependencies of these builds for cryptography and
# random numbers, that `fips` passes Clippy, and that features that exclude each other can't be
# combined. With the folder of an OpenSSL FIPS module, it also runs the tests of `server-fips`, which
# need the headers of OpenSSL 3.5 or later. `scripts/fips-env.sh` lists the files in the folder.
#
# With AWS_LC_FIPS_SYS_SYSTEM_DIR and AWS_LC_FIPS_SYS_SYSTEM_BINDINGS set to an AWS-LC FIPS build
# (docs/fips.md), it also runs the tests of `fips-aws-lc`, which need `nm` and the `openssl` program,
# version 3.5 or later.
set -eu
cd "$(dirname "$0")/.."

# Crates with cryptography or random numbers, by exact name or by family prefix.
others='aws-lc.*|bssl.*|boring.*|openssl-src|ring|rustls.*|native-tls|untrusted|webpki.*|graviola|libsodium.*|sodium.*|mbedtls.*|wolfssl.*|libcrux.*|orion|blake.*|sha[0-9-].*|sha1.*|sha2.*|keccak|tiny-keccak|md-?[0-9].*|md5|ripemd|digest|crypto.*|hmac.*|hkdf|pbkdf2|argon2|scrypt|bcrypt|ctutils|cmov|subtle.*|constant_time_eq|signature|rsa|dsa|ecdsa.*|ed25519.*|ed448.*|curve25519.*|x25519.*|elliptic-curve|primeorder|p[0-9]{3}|k256|secp256k1.*|ml-dsa|ml-kem|slh-dsa|pqcrypto.*|aes.*|chacha20.*|poly1305|ghash|jsonwebtoken|jose.*|rand|rand[_-].*|getrandom|fastrand|oorandom|nanorand|ahash|uuid'
# Prints all crates of a build with these features, for a target, or by default for all targets.
crates() {
  cargo tree --locked -p authzen-rust --features "$1" \
    -e normal,build --target "${2:-all}" --prefix none -f '{p}' >"$list"
  sed 's/ .*//' "$list" | sort -u
}
# Prints the crates of the build that match `others`.
cryptography() {
  crates "$1" "${2:-all}" >"$list.names"
  grep -Ex "$others" "$list.names" || true
}
list=$(mktemp)
trap 'rm -f "$list" "$list.names"' EXIT
# Fails if Cargo.toml has a feature that this list lacks, so that a new feature is
# added to the checks below.
known='client default fips fips-aws-lc server server-fips server-fips-aws-lc signed-metadata'
has=$(sed -n '/^\[features\]/,/^\[dep/s/^\([A-Za-z0-9_-]*\) = .*/\1/p' crates/authzen-rust/Cargo.toml | sort | tr '\n' ' ')
[ "$has" = "$known " ] || { echo "the features are $has, not $known" >&2; exit 1; }
# Every combination of features that can be built with `fips`.
for features in fips fips,default server-fips,default fips,server-fips server-fips; do
  found=$(cryptography "$features")
  [ -z "$found" ] || { echo "the build with $features has other cryptography:" "$found" >&2; exit 1; }
done
grep -qx openssl "$list.names" || { echo "server-fips doesn't have openssl" >&2; exit 1; }
# `fips` alone builds only the types, which don't need OpenSSL.
crates fips >"$list.names"
if grep -q openssl "$list.names"; then
  echo "\`fips\` alone brings openssl" >&2
  exit 1
fi
# Checks that `cryptography` finds these crates in a build that contains them.
found=$(cryptography server,signed-metadata)
for crate in aws-lc-rs aws-lc-sys digest getrandom hmac jsonwebtoken rustls sha2; do
  printf '%s\n' "$found" | grep -qx "$crate" ||
    { echo "the search for other cryptography misses $crate" >&2; exit 1; }
done
echo "The FIPS builds with OpenSSL have no other cryptography."

# The crates for cryptography in each build with `fips-aws-lc`, which is only for Linux.
# - rustls always adds aws-lc-sys, which is AWS-LC without the FIPS module. With `fips-aws-lc`,
#   aws-lc-rs doesn't use aws-lc-sys. The check with `nm` below shows this on a finished program.
# - rustls, rustls-webpki, and rustls-platform-verifier get their cryptography from aws-lc-rs.
#   rustls-native-certs loads the certificates of the system. rustls-pki-types, signature, and
#   rand_core have only types and traits. subtle compares bytes in constant time, and untrusted
#   reads DER.
module='aws-lc-fips-sys aws-lc-rs'
tls="$module aws-lc-sys rustls rustls-native-certs rustls-pki-types rustls-platform-verifier"
tls="$tls rustls-webpki subtle untrusted"
jwt="$tls jsonwebtoken rand_core signature"
for build in "fips-aws-lc:" "server-fips-aws-lc:$module" "fips-aws-lc,client:$tls" \
  "fips-aws-lc,signed-metadata:$jwt" "server-fips-aws-lc,signed-metadata:$jwt"; do
  for target in x86_64-unknown-linux-gnu aarch64-unknown-linux-gnu; do
    found=$(cryptography "${build%%:*}" "$target" | tr '\n' ' ')
    expected=$(printf '%s\n' ${build#*:} | sort | tr '\n' ' ')
    [ "${found% }" = "${expected% }" ] ||
      { echo "the build with ${build%%:*} has the cryptography $found, not $expected" >&2; exit 1; }
  done
done
echo "The FIPS builds with AWS-LC have no other cryptography, except for aws-lc-sys, which isn't used."

# Combining `fips` with one of these features must fail with an error that names
# the feature. This needs neither the module nor OpenSSL's headers.
cargo clippy --quiet --locked -p authzen-rust --lib --features fips -- -D warnings
for feature in server client signed-metadata; do
  if said=$(cargo check --locked -p authzen-rust --lib --features "fips,$feature" 2>&1); then
    echo "\`fips\` builds together with \`$feature\`" >&2
    exit 1
  fi
  printf '%s\n' "$said" | grep -q "^error: the feature \`fips\` can't be used with .*\`$feature\`" ||
    { printf '%s\n' "$said" >&2; exit 1; }
done

# The same for the features that exclude `fips-aws-lc`.
for features in fips,fips-aws-lc fips-aws-lc,server; do
  if said=$(cargo check --locked -p authzen-rust --lib --features "$features" 2>&1); then
    echo "$features builds" >&2
    exit 1
  fi
  printf '%s\n' "$said" | grep -q "^error: the feature \`fips-aws-lc\` can't be used with" ||
    { printf '%s\n' "$said" >&2; exit 1; }
done

if [ -z "${AWS_LC_FIPS_SYS_SYSTEM_DIR:-}" ]; then
  echo "SKIPPED: the tests of the FIPS build with AWS-LC. To run them, set AWS_LC_FIPS_SYS_SYSTEM_DIR"
else
  # Prints the path of the integration test program of a build with these features.
  program() {
    cargo test --quiet --locked -p authzen-rust --features "$1" --test it --no-run \
      --message-format json >"$list"
    sed -n 's/.*"name":"it".*"executable":"\([^"]*\)".*/\1/p' "$list"
  }
  # The test program of the normal build, for the tests between the two builds below.
  normal=$(program server,signed-metadata)
  (
    export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/target}/fips-aws-lc"
    for features in fips-aws-lc server-fips-aws-lc fips-aws-lc,client server-fips-aws-lc,signed-metadata
    do
      # The library alone first: the crates for the tests turn on features of its dependencies.
      cargo clippy --quiet --locked -p authzen-rust --features "$features" --lib -- -D warnings
      cargo clippy --quiet --locked -p authzen-rust --features "$features" --all-targets -- -D warnings
      cargo test --quiet --locked -p authzen-rust --features "$features" --no-fail-fast
    done
    fips=$(program "$features")
    # The names of the functions of aws-lc-sys begin with `aws_lc_` and its version.
    outside='aws_lc_[0-9]'
    nm "$normal" | grep -q "$outside" ||
      { echo "the search for aws-lc-sys misses it in a normal build" >&2; exit 1; }
    if nm "$fips" | grep "$outside" >&2; then
      echo "the FIPS build uses aws-lc-sys" >&2
      exit 1
    fi
    for pair in "$normal:$fips" "$fips:$normal"; do
      AUTHZEN_RUST_OTHER_BUILD=${pair#*:} "${pair%%:*}" --quiet --ignored \
        --exact tls::a_client_of_one_build_reaches_a_server_of_the_other
    done
  )
fi

if [ -z "${1:-}" ]; then
  echo "SKIPPED: the tests of the FIPS build with OpenSSL. To run them: scripts/check-fips.sh <module folder>"
  exit 0
fi
module=$(cd "$1" && pwd)
# A separate target folder, so that the FIPS build and the normal build don't
# invalidate each other's cache.
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/target}/fips-build"
if said=$(cargo check --locked -p authzen-rust --lib --features server-fips,server 2>&1); then
  echo "\`server-fips\` builds together with \`server\`" >&2
  exit 1
fi
printf '%s\n' "$said" | grep -q "^error: the feature \`fips\` can't be used with \`server\`" ||
  { printf '%s\n' "$said" >&2; exit 1; }
cargo test --quiet --locked -p authzen-rust --features fips
cargo clippy --quiet --locked -p authzen-rust --features server-fips --all-targets -- -D warnings
sh scripts/fips-env.sh "$module" \
  cargo test --quiet --locked -p authzen-rust --features server-fips --no-fail-fast
