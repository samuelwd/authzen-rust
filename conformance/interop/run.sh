#!/bin/sh
# Runs the requests of the working group's interop scenarios against
# certification-pdp. Needs curl, Python 3, and Cargo (or PDP=<path to a built
# certification-pdp>).
#
#   sh conformance/interop/run.sh [folder for the files]
#
# Some of these files have no license, so the script downloads them instead of
# keeping copies in this repository.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
files=${1:-$root/target/interop}
commit=a73f46c17b648cb3b72a8a1e1eb37f3a72a892b2
mkdir -p "$files"
fetch() {
  [ -s "$files/$1" ] || curl --fail --silent --show-error --output "$files/$1" \
    "https://raw.githubusercontent.com/openid/authzen/$commit/interop/$2"
}
for draft in 00 01 02; do
  fetch todo-$draft.json authzen-todo-backend/test/decisions-authorization-api-1_0-$draft.json
done
fetch gateway.json authzen-api-gateways/test-harness/test/decisions.json
for of in subject resource action; do
  fetch search-$of.json authzen-search-demo/test-harness/src/$of/results.json
done
fetch idp.json authzen-idp/test-harness/src/results.json
fetch users.json authzen-search-demo/data/users.json
fetch records.json authzen-search-demo/data/records.json

if [ -z "${PDP:-}" ]; then
  cargo build --manifest-path "$root/Cargo.toml" --locked --release -p certification-pdp
  PDP=${CARGO_TARGET_DIR:-$root/target}/release/certification-pdp
fi
port=${PORT:-18080}
"$PDP" --listen "127.0.0.1:$port" --interop "$files" &
trap 'kill $!' EXIT
sleep 1
python3 -I "$here/run.py" "http://127.0.0.1:$port" "$files"
