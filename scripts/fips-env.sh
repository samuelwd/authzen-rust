#!/bin/sh
# Runs a command with an OpenSSL FIPS module that the default properties select:
#   scripts/fips-env.sh <module folder> <command> [arguments]
#
# The folder contains the module (fips.so) and the OpenSSL that loads it
# (libcrypto.so.3, libssl.so.3, and openssl). The script writes the OpenSSL
# configuration to a temporary folder in $CARGO_TARGET_DIR/fips (by default,
# target/fips), and changes nothing else. The module runs its self-tests during
# `openssl fipsinstall`, and again when a process loads it.
set -eu
module=$(cd "$1" && pwd)
shift
for file in fips.so libcrypto.so.3 libssl.so.3 openssl; do
  [ -f "$module/$file" ] || { echo "$module has no $file" >&2; exit 1; }
done
root=$(cd "$(dirname "$0")/.." && pwd)
out=${CARGO_TARGET_DIR:-$root/target}/fips
mkdir -p "$out"
# Each run has its own folder, so that parallel runs don't overwrite each other's
# files.
conf=$(mktemp -d "$out/conf.XXXXXX")
trap 'rm -rf "$conf"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

unset LD_PRELOAD OPENSSL_CONF_INCLUDE
export LD_LIBRARY_PATH="$module" OPENSSL_MODULES="$module"
OPENSSL_CONF=/dev/null "$module/openssl" fipsinstall -pedantic \
  -module "$module/fips.so" -out "$conf/module.cnf" >"$conf/install.log" 2>&1 ||
  { cat "$conf/install.log" >&2; exit 1; }

# openssl.cnf: the module and the `base` provider, which reads keys and has no
# cryptography.
cat > "$conf/openssl.cnf" <<END
config_diagnostics = 1
openssl_conf = init
.include $conf/module.cnf
[init]
providers = providers
alg_section = algorithms
[providers]
fips = fips_sect
base = base_sect
[base_sect]
activate = 1
[algorithms]
default_properties = fips=yes
END
# default.cnf: only OpenSSL's `default` provider, for the tests without the module.
cat > "$conf/default.cnf" <<END
openssl_conf = init
[init]
providers = providers
[providers]
default = default_sect
[default_sect]
activate = 1
END
# loose.cnf: the module without `default_properties`, so that a request by name can
# select its unapproved algorithms.
grep -v '^default_properties' "$conf/openssl.cnf" > "$conf/loose.cnf"
# beside.cnf and both.cnf: the module and OpenSSL's `default` provider, with
# `default_properties` and without.
sed 's/^base = base_sect/&\ndefault = base_sect/' "$conf/openssl.cnf" > "$conf/beside.cnf"
sed 's/^base = base_sect/&\ndefault = base_sect/' "$conf/loose.cnf" > "$conf/both.cnf"
# random.cnf: beside.cnf, with the random number generator of the `default`
# provider.
sed -e 's/^providers = providers/random = random_sect\n&/' "$conf/beside.cnf" > "$conf/random.cnf"
cat >> "$conf/random.cnf" <<END
[random_sect]
random = CTR-DRBG
random_provider = default
cipher = AES-256-CTR
properties = provider=default,-fips
END
export OPENSSL_CONF="$conf/openssl.cnf" AUTHZEN_RUST_FIPS="$conf"
"$module/openssl" list -providers >"$conf/providers.txt"
grep -q 'OpenSSL FIPS Provider' "$conf/providers.txt" ||
  { echo "the module isn't loaded" >&2; exit 1; }
"$@"
