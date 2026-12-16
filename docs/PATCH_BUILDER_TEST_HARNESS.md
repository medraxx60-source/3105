# FireSiX Patch Builder — codec test harness

This is a separate macOS command-line smoke test for the existing 3105 codec. It does not add a target to the production iOS app and does not modify the FireSiX IPA.

## Run

On a Mac with Swift 5.9+ and Xcode command-line tools:

```sh
swift run firesix-patch-test
```

Optionally provide an output path:

```sh
swift run firesix-patch-test /tmp/FireSiX-Controlled-Test.3105
```

The harness creates a tiny project for the dedicated test identifier
`com.firesix.patchtest`, encodes it with the actual `PatchPackageCodec`,
inspects it, decodes it using the returned content key, writes the package,
and decodes the bytes read back from disk.

This validates the codec round-trip only. It does **not** yet connect the web
ZIP analyzer to the project model or prove that the iOS app can import/apply
the package. Those are separate integration tests.
