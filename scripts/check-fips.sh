#!/bin/sh
# Checks the builds with the features `fips` and `server-fips`:
#   scripts/check-fips.sh [module folder]
#
# That they have no cryptography or random numbers but OpenSSL's is checked
# everywhere. The rest needs an OpenSSL FIPS module and OpenSSL's headers, 3.5 or
# later, so it runs only when the module's folder is given. `scripts/fips-env.sh`
# says what is in it.
set -eu
cd "$(dirname "$0")/.."

# By whole names, and by the beginnings that families of crates share.
others='aws-lc.*|bssl.*|boring.*|openssl-src|ring|rustls.*|native-tls|untrusted|webpki.*|graviola|libsodium.*|sodium.*|mbedtls.*|wolfssl.*|libcrux.*|orion|blake.*|sha[0-9-].*|sha1.*|sha2.*|keccak|tiny-keccak|md-?[0-9].*|md5|ripemd|digest|crypto.*|hmac.*|hkdf|pbkdf2|argon2|scrypt|bcrypt|ctutils|cmov|subtle.*|constant_time_eq|signature|rsa|dsa|ecdsa.*|ed25519.*|ed448.*|curve25519.*|x25519.*|elliptic-curve|primeorder|p[0-9]{3}|k256|secp256k1.*|ml-dsa|ml-kem|slh-dsa|pqcrypto.*|aes.*|chacha20.*|poly1305|ghash|jsonwebtoken|jose.*|rand|rand[_-].*|getrandom|fastrand|oorandom|nanorand|ahash|uuid'
# Prints the crates of a build, and of those the ones that do cryptography or
# make random numbers.
crates() {
  cargo tree --locked -p authzen-rust --features "$1" \
    -e normal,build --target all --prefix none -f '{p}' >"$list"
  sed 's/ .*//' "$list" | sort -u
}
cryptography() {
  crates "$1" >"$list.names"
  grep -Ex "$others" "$list.names" || true
}
list=$(mktemp)
trap 'rm -f "$list" "$list.names"' EXIT
# Every feature is one of these, so a new one can't be forgotten here.
known='client default fips server server-fips signed-metadata'
has=$(sed -n '/^\[features\]/,/^\[dep/s/^\([A-Za-z0-9_-]*\) = .*/\1/p' crates/authzen-rust/Cargo.toml | sort | tr '\n' ' ')
[ "$has" = "$known " ] || { echo "the features are $has, not $known" >&2; exit 1; }
# Every combination that `fips` allows.
for features in fips fips,default server-fips,default fips,server-fips server-fips; do
  found=$(cryptography "$features")
  [ -z "$found" ] || { echo "the build with $features has other cryptography:" "$found" >&2; exit 1; }
done
grep -qx openssl "$list.names" || { echo "server-fips doesn't have openssl" >&2; exit 1; }
# The types alone need no cryptography at all.
crates fips >"$list.names"
if grep -q openssl "$list.names"; then
  echo "\`fips\` alone brings openssl" >&2
  exit 1
fi
# The same search finds each one in a build that has them.
found=$(cryptography server,signed-metadata)
for crate in aws-lc-rs aws-lc-sys digest getrandom hmac jsonwebtoken rustls sha2; do
  printf '%s\n' "$found" | grep -qx "$crate" ||
    { echo "the search for other cryptography misses $crate" >&2; exit 1; }
done
echo "The FIPS builds have no cryptography but OpenSSL's."

# A build that would bring other cryptography says why it can't be made. These
# need no module and no headers.
cargo clippy --quiet --locked -p authzen-rust --lib --features fips -- -D warnings
for feature in server client signed-metadata; do
  if said=$(cargo check --locked -p authzen-rust --lib --features "fips,$feature" 2>&1); then
    echo "\`fips\` builds together with \`$feature\`" >&2
    exit 1
  fi
  printf '%s\n' "$said" | grep -q "^error: the feature \`fips\` can't be used with .*\`$feature\`" ||
    { printf '%s\n' "$said" >&2; exit 1; }
done

if [ -z "${1:-}" ]; then
  echo "SKIPPED: the tests of the FIPS build. To run them: scripts/check-fips.sh <module folder>"
  exit 0
fi
module=$(cd "$1" && pwd)
# A build folder of its own, so that the two builds don't undo each other.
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
