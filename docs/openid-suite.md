# OpenID conformance suite

`conformance/openid/run.sh` runs the AuthZEN test plans of the [OpenID Foundation's conformance suite](https://gitlab.com/openid/conformance-suite) against `PdpService`, with the policy and the users of the [certification scenario](https://openid.github.io/authzen/authorization-api-1_0-certification-scenario.html). authzen-rust isn't certified by the OpenID Foundation.

## Result

None of the 4,033 tests failed. The 405 warnings are about two test configurations, which deliberately have no authentication or no metadata.

Results of suite release-v5.3.6 on December 25, 2026:

| Plan | Runs | Tests | Passed | Warnings | Failed | Skipped |
|---|---|---|---|---|---|---|
| `evaluation` | 18 | 698 | 616 | 82 | 0 | 0 |
| `evaluations` | 16 | 620 | 616 | 4 | 0 | 0 |
| `evaluations-comprehensive` | 18 | 788 | 696 | 92 | 0 | 0 |
| `subject-search` | 18 | 653 | 576 | 77 | 0 | 0 |
| `resource-search` | 18 | 653 | 576 | 77 | 0 | 0 |
| `action-search` | 18 | 617 | 544 | 73 | 0 | 0 |
| `discovery` | 4 | 4 | 4 | 0 | 0 | 0 |
| All | 110 | 4,033 | 3,628 | 405 | 0 | 0 |

`evaluations-comprehensive` has the tests of `evaluations` and more. It isn't one of the certification plans.

Each plan except `discovery` runs with its variants `pdp_server_metadata` (`static`, `discovery`) and `authzen_support` (`core`, `properties`) against the first four configurations. The last one runs with `discovery` only, and without the plan `evaluations`:

| Configuration | `pdp_auth_type` | Metadata |
|---|---|---|
| No authentication | `none` | With `signed_metadata` |
| Bearer token, identifier with a path (`/tenant-1`) | `api_key` | With `signed_metadata` |
| HTTP Basic | `client_secret_basic` | Yes |
| Client certificate | `mtls` | Yes |
| Key in `X-API-Key` | `api_key` | None, so the suite uses the default paths |

## Run it

Needs Docker with Compose, OpenSSL, Cargo, and 3 GB of memory:

```sh
sh conformance/openid/run.sh
```

It takes about 5 minutes, and exits with 1 if a test fails or doesn't finish. `target/openid-suite/results/summary.md` has the counts, and `results.json` the HTTP messages of every test with a finding.

The suite runs in containers without internet access, from the images that its own pipeline publishes. `compose.yaml` pins their digests. `PDP=<file>` uses a `certification-pdp` that you built for Linux, instead of building it.

## Interop scenarios

`conformance/interop/run.sh` sends the requests of the working group's [interop scenarios](https://github.com/openid/authzen/tree/a73f46c17b648cb3b72a8a1e1eb37f3a72a892b2/interop) and compares the responses:

| Scenario | API | Requests | Same as expected |
|---|---|---|---|
| Todo, draft 00 | Access Evaluation | 40 | 40 |
| Todo, draft 01 | Access Evaluation | 40 | 40 |
| Todo, draft 02 | Access Evaluation | 40 | 40 |
| Todo, draft 02 | Access Evaluations | 3 | 3 |
| API gateway | Access Evaluation | 25 | 25 |
| Search | Subject Search | 60 | 60 |
| Search | Resource Search | 18 | 18 |
| Search | Action Search | 120 | 120 |
| Identity provider | Resource Search | 6 | 6 |

It needs curl, Python 3, and Cargo. It downloads the files, because some have no license. In draft 00, the owner of a todo is in an `ownerID` member outside `properties`, which `Resource` ignores: the policy looks the owner up by the todo's `id`.
