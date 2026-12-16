# Contributing

Thanks for checking out the project. Fixes and ideas are welcome.

For bugs, please include your OS and architecture, app version, steps to reproduce and the error message. Remove private links, cookies and tokens from logs.

For a pull request, fork the repo, make a small branch, and explain what changed and where you tested it. The desktop build uses Flutter and Rust.

```sh
cargo test --locked --manifest-path native/core/Cargo.toml
cd native/desktop
flutter pub get
flutter analyze
flutter test
```

Platform-specific fixes are welcome. See [the build notes](native/README.md) for build instructions.
