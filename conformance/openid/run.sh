#!/bin/sh
# Runs the AuthZEN plans of the OpenID Foundation's conformance suite against certification-pdp.
# Needs Docker with Compose, openssl, and Cargo (or PDP=<path to a built certification-pdp for
# Linux>).
#
#   sh conformance/openid/run.sh [folder for the results]
#   sh conformance/openid/run.sh faults [folder for the results]
#
# The first command runs every plan with every variant, and exits with 1 if a test failed or didn't
# finish. The second runs the suite against one PDP for each fault in
# crates/certification-pdp/src/fault.rs, and against a PDP that accepts any key. It exits with 1
# unless the suite finds exactly the faults that aren't in `missed` below. The containers are
# removed at the end.
set -eu
FAULTS=
if [ "${1:-}" = faults ]; then
  shift
  FAULTS="permit-all deny-all ignore-subject ignore-properties ignore-defaults ignore-semantic reverse-batch search-all ignore-limit deny-invalid drop-request-id decision-as-string accept-any-key"
fi
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
WORK=${1:-$root/target/openid-suite${FAULTS:+-faults}}
mkdir -p "$WORK/tls" "$WORK/results"
WORK=$(cd "$WORK" && pwd)
if [ -z "${PDP:-}" ]; then
  cargo build --manifest-path "$root/Cargo.toml" --locked --release -p certification-pdp
  PDP=${CARGO_TARGET_DIR:-$root/target}/release/certification-pdp
fi
OWNER=$(id -u):$(id -g)
export WORK PDP OWNER FAULTS

cd "$WORK/tls"
new_key() { openssl genpkey -quiet -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$1"; }
names=DNS:pdp-none,DNS:pdp-api-key,DNS:pdp-basic,DNS:pdp-mtls,DNS:pdp-no-metadata
for fault in $FAULTS; do names=$names,DNS:pdp-$fault; done
new_key pdp.key
openssl req -x509 -key pdp.key -days 30 -subj /CN=pdp -addext "subjectAltName=$names" -out pdp.crt
new_key client-ca.key
openssl req -x509 -key client-ca.key -days 30 -subj /CN=client-ca -out client-ca.crt
new_key client.key
printf 'basicConstraints=CA:FALSE\nextendedKeyUsage=clientAuth\n' > client.ext
openssl req -new -key client.key -subj /CN=suite-pep -out client.csr
openssl x509 -req -in client.csr -CA client-ca.crt -CAkey client-ca.key -days 30 -extfile client.ext -out client.crt
new_key signing.key
openssl pkey -in signing.key -pubout -out signing.pub

docker run --rm -i -e FAULTS --network none --user "$OWNER" -v "$WORK:/work" python:3.14-alpine@sha256:9d944bbbe74e157fd2489f44c5217fdf29c5edde90a11f1a99626570ae0ce193 python3 -I - <<'P'
import base64, json, os, pathlib
tls = pathlib.Path("/work/tls")
public = "".join((tls / "signing.pub").read_text().splitlines()[1:-1])
point = base64.b64decode(public)[-64:]
part = lambda part: base64.urlsafe_b64encode(part).decode().rstrip("=")
jwk = {"kty": "EC", "crv": "P-256", "alg": "ES256", "use": "sig", "kid": "certification",
       "x": part(point[:32]), "y": part(point[32:])}

def target(name, auth, path="", signed=False, client=None, **more):
    pdp = {"policy_decision_point": f"https://pdp-{name}:8443{path}"}
    if signed:
        pdp |= {"jwks": {"keys": [jwk]}, "metadata_issuer": pdp["policy_decision_point"]}
    config = {"description": f"authzen-rust, {name}", "publish": "everything", "pdp": pdp}
    if client:
        config |= {"client": client}
    return {"name": name, "auth": auth, "config": config} | more

mtls = target("mtls", "mtls")
mtls["config"]["mtls"] = {
    "cert": (tls / "client.crt").read_text(),
    "key": (tls / "client.key").read_text(),
    "ca": (tls / "client-ca.crt").read_text(),
}
apis = ["evaluation", "evaluations-comprehensive", "subject-search", "resource-search", "action-search"]
targets = [
    target("none", "none", signed=True),
    target("api-key", "api_key", "/tenant-1", signed=True, client={"api_key": "suite-api-key"}),
    target("basic", "client_secret_basic",
           client={"client_id": "suite-pep", "client_secret": "suite+secret/="}),
    mtls,
    # The suite sends the key in the X-API-Key header, and the PDP has no metadata.
    target("no-metadata", "api_key", client={"api_key": "suite-api-key", "api_key_header": "X-API-Key"},
           metadata=["discovery"], plans=apis),
]
if faults := os.environ["FAULTS"].split():
    # The suite skips its tests of pages if a PDP returns all results at once, so it doesn't find
    # this fault.
    missed = ["ignore-limit"]
    targets = []
    for name in faults:
        auth, client = "none", None
        if name == "accept-any-key":
            # The suite sends a key, but this PDP checks none.
            auth, client = "api_key", {"api_key": "suite-api-key"}
        targets.append(target(name, auth, client=client, metadata=["static"],
                              plans=[apis[0], "evaluations", *apis[1:]], fault="missed" if name in missed else "found"))
pathlib.Path("/work/targets.json").write_text(json.dumps(targets, indent=1))
P

cd "$here"
profile=${FAULTS:+faults}
profile=${profile:-pdps}
trap 'docker compose logs --no-color server > "$WORK/server.log" 2>&1; docker compose --profile run --profile pdps --profile faults down --volumes --timeout 2' EXIT
docker compose --profile "$profile" up --detach --quiet-pull
docker compose run --rm --quiet-pull runner
