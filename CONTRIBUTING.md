# Contributing

Report bugs in the [issue tracker](https://github.com/samuelwd/authzen-rust/issues). Include the crate version, the request, and the expected and actual response. If authzen-rust returns or accepts a permit where it shouldn't, follow the [security policy](SECURITY.md) instead of opening an issue.

Before you start a large change, open an issue to agree on the approach.

## Pull requests

1. Add a test that fails without your change.
2. Cite the section of the AuthZEN specification that defines the behavior.
3. If the text permits several behaviors, or the behavior differs from it, update [Conformance](docs/conformance.md).
4. Run all the checks:

   ```sh
   sh scripts/check.sh
   ```

## Conformance suite

```sh
cargo test -p authzen-rust --features server,signed-metadata --test conformance
```

A case in [`authzen-rust-conformance`](crates/authzen-rust-conformance/README.md) that fails is a bug in the library, or the known difference in [Conformance](docs/conformance.md#known-difference). Cite the specification if you change a case.

## Fuzz targets

[Testing](docs/testing.md#fuzzing) lists the targets and how to run them.

## License

Contributions are licensed under the [Apache License 2.0](LICENSE).
