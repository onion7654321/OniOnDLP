# Native rewrite

Experimental v0.2 development. The Python app remains the reference implementation and release target until feature parity is verified.

The Rust crate currently ports output formats, quality choices and format argument construction. It does not yet execute downloads. URL validation is only a basic scheme check; source restrictions must be ported before enabling execution.

Run core tests with:

```sh
cargo test --manifest-path native/core/Cargo.toml
```

Next: port tool discovery, source restrictions, download lifecycle and process-tree cancellation; implement Flutter UI and bridge; migrate settings/history without destructive changes; verify all desktop targets. Preserve existing assets and Inter fonts.
