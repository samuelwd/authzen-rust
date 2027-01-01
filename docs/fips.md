# FIPS mode

- [Compliance](#compliance)
- [Choose a module](#choose-a-module)
- [What is refused](#what-is-refused)
- [AWS-LC](#aws-lc)
- [OpenSSL](#openssl)
- [Speed](#speed)
- [Run the tests](#run-the-tests)

In FIPS mode, authzen-rust uses a FIPS 140-3 validated module for its cryptography: the page tokens of the server, the TLS and request IDs of the client, and the signatures of `signed_metadata`.

## Compliance

These modules can do the cryptography in FIPS mode:

| | AWS-LC | OpenSSL |
|---|---|---|
| Module | AWS-LC 4 Cryptographic Module (static) | OpenSSL FIPS Provider |
| Version | 4.0.0 | 3.5.9 |
| Certificate | [5596](https://csrc.nist.gov/projects/cryptographic-module-validation-program/certificate/5596), FIPS 140-3, Level 1 | [5586](https://csrc.nist.gov/projects/cryptographic-module-validation-program/certificate/5586), FIPS 140-3, Level 1 |
| Status on December 30, 2026 | Active until November 18, 2031 | Active until November 12, 2031 |
| Tested systems | Amazon Linux 2023, on Intel Xeon, AMD EPYC, and Graviton4 processors | Ubuntu, Debian 11.5 and 12, FreeBSD, Windows, and macOS, on the processors in the security policy |
| Security policy | [140sp5596](https://csrc.nist.gov/CSRC/media/projects/cryptographic-module-validation-program/documents/security-policies/140sp5596.pdf) | [140sp5586](https://csrc.nist.gov/CSRC/media/projects/cryptographic-module-validation-program/documents/security-policies/140sp5586.pdf) |

The Rust libraries between authzen-rust and the module aren't covered by its certificate:

| Library | Purpose |
|---|---|
| `aws-lc-rs` | Rust API of AWS-LC |
| `aws-lc-fips-sys` | Compiles AWS-LC's module, or links the one that you built |
| `rustls`, `rustls-webpki` | TLS of the client, and the checks of its certificates, with the algorithms of `aws-lc-rs` |
| `openssl` | Rust API of OpenSSL |

If you must use validated cryptography:

1. **Version:** Use the version that the certificate names. By default, a build with AWS-LC compiles a later version, which this certificate doesn't cover. [Link the certified version](#link-the-certified-version) instead. For OpenSSL, install 3.5.9. The FIPS module of another vendor, such as a Linux distribution, needs a certificate of its own.
2. **System:** Run your program on a system that the security policy lists. A container uses the kernel and processor of its host.
3. **Assessor:** Ask your assessor about [two steps of TLS and RSA keys with a small exponent](#approved-operations), if you use the client with AWS-LC.

## Choose a module

| | AWS-LC | OpenSSL |
|---|---|---|
| Server | `server-fips-aws-lc` | `server-fips` |
| Client | `fips-aws-lc` with `client` | Not available |
| `signed_metadata` in the client | `fips-aws-lc` with `signed-metadata` | Not available |
| Types alone | `fips-aws-lc`, which adds nothing | `fips`, which adds nothing |
| Module | Linked into the program | A file that OpenSSL loads |
| Systems | Linux | Those of OpenSSL |

`server-fips-aws-lc` includes `fips-aws-lc`, and `server-fips` includes `fips`. Both replace `server` and have the same API.

These combinations fail to build, with an error that says what to use instead:

| Features | Reason |
|---|---|
| `fips` and `fips-aws-lc` | A program uses one module. |
| `server` and either of them | Its page tokens use RustCrypto. |
| `client` or `signed-metadata`, and `fips` | Their TLS and signatures use AWS-LC. |
| `fips-aws-lc` on another system than Linux | The certificate covers no other system. |

Cargo combines the features of all crates in a build. If another dependency uses authzen-rust with one of these features, the build fails with the same error. If another dependency uses only `client`, `fips-aws-lc` applies to that client too.

Other crates in your program, such as the one for the TLS of your server, can still bring their own cryptography. List them with `cargo tree -e normal,build`.

## What is refused

In FIPS mode, nothing falls back to other cryptography.

| | OpenSSL | AWS-LC |
|---|---|---|
| The module can't be used | `BuildError`, or 500 for a search | The same. In the client, an error of the kind `Configuration`. |
| HMAC keys of less than 112 bits | Can't occur: `page_token_key` has 256 bits | The same |
| TLS with only X25519, only ChaCha20-Poly1305, or TLS 1.2 without the extended master secret | No TLS | `Connect` |
| An RSA key of the PDP or its certificate authority with less than 2,048 bits or an odd number of bits | No TLS | `Connect` |
| Such a key for the client certificate | No TLS | `Configuration` |
| Such a key in the JWK Set for `signed_metadata` | No signatures | Skipped. If no key is left, `Configuration`. |
| Another `CryptoProvider` in `jsonwebtoken` | No signatures | `Configuration` |

The client offers these algorithms in TLS, and has no setting that adds others:

- **Versions:** TLS 1.2 and 1.3
- **Key exchange:** X25519MLKEM768 (TLS 1.3 only), P-384, and P-256
- **Encryption:** AES-256-GCM and AES-128-GCM
- **Signatures:** ECDSA with P-256, P-384, and P-521, Ed25519, ML-DSA, and RSA (PKCS #1 and PSS)

A normal build also accepts X25519, ChaCha20-Poly1305, and TLS 1.2 without the extended master secret.

## AWS-LC

### Build with AWS-LC

A server and a client with `signed_metadata`:

```toml
[dependencies]
authzen-rust = { version = "0.3", features = ["server-fips-aws-lc", "signed-metadata"] }
```

A client alone:

```toml
[dependencies]
authzen-rust = { version = "0.3", features = ["fips-aws-lc", "client"] }
```

The build compiles the module from the source in the crate `aws-lc-fips-sys`, and needs a C compiler, CMake, and Go. To use the certified version, link your own build of it instead.

### Link the certified version

Certificate 5596 is for the static module AWS-LC FIPS 4.0.0 on Amazon Linux 2023. No published `aws-lc-fips-sys` contains this version: 0.14.0 to 0.14.6 compile versions 4.1.0 to 4.3.0, which the certificate doesn't name.

1. Build the module from the source archive that its security policy names, as the policy describes.
2. Generate Rust bindings from the headers of that build with [bindgen](https://github.com/rust-lang/rust-bindgen).
3. Build your program with both. It then needs neither CMake nor Go.

   ```sh
   export AWS_LC_FIPS_SYS_SYSTEM_DIR=<folder with include and lib>
   export AWS_LC_FIPS_SYS_SYSTEM_BINDINGS=<bindings.rs>
   cargo build --release
   ```

4. Check the version in the program:

   ```sh
   strings <program> | grep '^AWS-LC FIPS [0-9]'
   ```

Without `AWS_LC_FIPS_SYS_SYSTEM_DIR`, `aws-lc-fips-sys` looks for an installed AWS-LC with `OPENSSL_DIR` and `pkg-config` before it compiles its own source. To turn off this search, set `AWS_LC_FIPS_SYS_USE_SYSTEM=0`.

### Checks of the AWS-LC module

The module tests itself when the program starts, and tests some algorithms at their first use. If a test fails, the module ends the process.

authzen-rust also checks that the module is in FIPS mode when it builds a server or a client, when it reads the keys for `signed_metadata`, and before each cryptographic operation of the server. A client is only built if rustls reports that its configuration is in FIPS mode. If the module can't be used, the text of the `BuildError` begins with `the AWS-LC FIPS module can't be used`. In the client, `invalid client setting: ` comes before it. [What is refused](#what-is-refused) lists the other errors.

These checks can't tell which version of the module is linked, or whether it was built as its security policy requires.

### Approved operations

AWS-LC has an indicator that shows whether an operation was approved. `aws-lc-rs` has no function that returns it. Measured with AWS-LC FIPS 4.0.0 on Linux x86-64, it reports every operation of authzen-rust as approved, except for two steps of a TLS connection:

- **TLS 1.2:** The derivation of the record keys and of the `Finished` messages
- **TLS 1.3:** HKDF-Extract

The module computes both. Its code sets the indicator of the TLS 1.2 derivation only for the label `extended master secret`, and has no indicator for HKDF-Extract alone. The module's security policy lists HKDF and the TLS 1.2 key derivation with the extended master secret as approved algorithms, but also says that the indicator shows which services are approved. If you must show that every operation is approved, ask your assessor about these two.

The indicator doesn't depend on the length of an HMAC key or the exponent of an RSA key. authzen-rust accepts RSA keys with an exponent of 65,536 or less, such as 3, although FIPS 186-5 requires a larger exponent.

### What runs outside the AWS-LC module

- **Certificates:** rustls-webpki parses them and checks names, dates, and the chain. The module verifies the signatures.
- **Parsing:** JSON, PEM, ASN.1, and Base64
- **Seeds of hash tables:** They have no security function, and come from the Rust standard library.
- **Your code:** Your `Pdp`, your HTTP server with its TLS, the verification of access tokens, and the function of `bearer_token_with`

The X25519 part of X25519MLKEM768 runs in the module, but X25519 isn't an approved algorithm by itself. The indicator reports the two parts together as approved.

rustls also adds `aws-lc-sys`, which is AWS-LC without the FIPS module, to the dependencies. Nothing calls it, so the linker leaves it out. The [tests](#run-the-tests) check that none of its functions is in the finished test program.

### Page tokens with AWS-LC

Page tokens are the same in all builds. Servers with `server`, `server-fips`, and `server-fips-aws-lc` accept each other's tokens if they have the same `page_token_key`. Without `page_token_key`, the key is 32 bytes from the module's random number generator.

## OpenSSL

With `server-fips`, the server uses the OpenSSL FIPS Provider for all its cryptographic operations: the SHA-256 and HMAC-SHA256 of [page tokens](reference.md#page-tokens), and the random key for them. The build has no other cryptography or random number generator.

### Requirements

- OpenSSL 3.5 or later, with its headers and `pkg-config` to build authzen-rust
- An OpenSSL FIPS Provider. Tested with 3.5.9 (certificate [5586](https://csrc.nist.gov/projects/cryptographic-module-validation-program/certificate/5586)) on Linux x86-64.

### Build

```toml
[dependencies]
authzen-rust = { version = "0.3", features = ["server-fips"] }
```

### Configure OpenSSL

Your program or its environment loads the module. authzen-rust doesn't load a provider, and doesn't change the OpenSSL settings of the process. For example, set `OPENSSL_CONF` to a file like this, with the configuration that `openssl fipsinstall` wrote:

```ini
config_diagnostics = 1
openssl_conf = init
.include /usr/local/ssl/fipsmodule.cnf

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
```

- **`default_properties = fips=yes`:** Required. The server isn't built without it, even if the module is the only provider.
- **`base`:** Reads and writes keys. It has no cryptography.
- **`default`:** Not needed. If your program loads it too, it can't answer while `default_properties` is `fips=yes`.

### Checks of the OpenSSL module

authzen-rust checks the module when it builds the server, and before each cryptographic operation:

1. SHA-256 requested with `provider=fips,fips=yes` is available.
2. SHA-256 requested by name only is the same object.
3. MD5 requested by name only is refused, and X25519 too, unless the module offers it as approved.
4. SHA-256 and HMAC keys requested with `provider!=fips` are refused as unsupported. When it builds the server, it checks the same for Ed25519 keys.

The properties of a request are combined with `default_properties`, so check 4 fails if another provider offers one of these algorithms with `fips=yes`, even if it can only generate keys. OpenSSL's `default` provider doesn't set that property. Check 4 also fails if your program replaced OpenSSL's method for HMAC or Ed25519 keys.

| Failed check | Result |
|---|---|
| In `PdpServiceBuilder::build`, before it reads the settings | `BuildError` |
| When a search arrives, with or without a page token | 500, before your `Pdp` searches |
| When the server creates a token for the next page | 500, without the results |

The text of the `BuildError` begins with `the OpenSSL FIPS module can't be used` and says which check failed, with OpenSSL's error codes and reasons if there are any. For a search, the PEP gets `the server can't use page tokens`, and the [`Error` in the extensions](guide.md#log-errors) of the response has the reason as its source. There is no fallback to another implementation.

Evaluations and metadata need no cryptography, so they still work when the module is lost.

SHA-256 and Ed25519 key generation are requested with `provider=fips,fips=yes`. The `openssl` crate has no way to do that for HMAC. OpenSSL selects its provider by the default properties of the process, which is why authzen-rust checks those before each operation.

Each check empties the OpenSSL error queue of its thread. Read the errors of your own OpenSSL calls before you call the server.

The checks don't detect:

- **OpenSSL engines:** An engine that replaces SHA-256, HMAC, or Ed25519 is used instead of the module. Don't load one.
- **Changes during an operation:** A change of the default properties between a check and its operation. For HMAC, the same is true of a provider loaded between them. Set the properties at startup, don't change them, and don't load another provider afterward.
- **The module itself:** The checks rely on the name `fips` of the provider. They can't tell whether the file is the validated module, or whether it's configured as its security policy requires.

### Page tokens with OpenSSL

Tokens are the same in both builds. With the same `page_token_key`, a server with `server-fips` accepts the tokens of one with `server`, and the reverse. The [conditions for instances that share a key](reference.md#page-tokens) still apply.

The module refuses HMAC keys of less than 14 bytes. `page_token_key` takes exactly 32, so no key is refused. If you set a key, generate it with an approved random number generator.

Without `page_token_key`, the key is the private key of an Ed25519 key pair that the module generates, which is 32 random bytes. OpenSSL's `RAND_priv_bytes` isn't used, because `RAND_set_rand_method` or a `[random]` section in the OpenSSL configuration can replace its source.

In both builds, the server overwrites its key in memory when its last clone is dropped. Other copies can stay in memory: those of your program and of OpenSSL, and those that Rust leaves when it moves a value.

### What runs outside the OpenSSL module

- **Seed of the module's generator:** The module gets it from the source that its security policy describes, such as the operating system.
- **Seeds of hash tables:** They have no security function, and come from the Rust standard library.
- **Your `Pdp` and your HTTP server:** This includes TLS, and the verification of access tokens.

## Speed

Evaluations cost the same as in a normal build. With OpenSSL, a page of a search takes 5 to 17 µs longer, and with AWS-LC less than 1 µs. With AWS-LC, TLS of the client made no measurable difference.

## Run the tests

[`check-fips.sh`](../scripts/check-fips.sh) checks that the builds have no other cryptography, and that features that exclude each other don't build together:

```sh
sh scripts/check-fips.sh [OpenSSL module folder]
```

### Tests with AWS-LC

With [`AWS_LC_FIPS_SYS_SYSTEM_DIR` and `AWS_LC_FIPS_SYS_SYSTEM_BINDINGS`](#link-the-certified-version) set, the script also runs the tests with `fips-aws-lc`.

### Tests with OpenSSL

With a folder, the script also runs the tests with `server-fips`. The folder contains `fips.so`, `libcrypto.so.3`, `libssl.so.3`, and `openssl`. [`fips-env.sh`](../scripts/fips-env.sh) writes an OpenSSL configuration to `target/fips` and runs a command with it:

```sh
sh scripts/fips-env.sh <module folder> cargo test -p authzen-rust --features server-fips
```
