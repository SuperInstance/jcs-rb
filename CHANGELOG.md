# Changelog

All notable changes to this project are documented here.
This project adheres to semantic versioning.

## 0.1.0 - 2026-12-31

Initial extraction: the fleet canonical-JSON writer as a standalone gem.

- `FleetJCS.canonical_json(value)` — token-preserving canonical writer
  (recursive UTF-8-byte key sort, arbitrary-precision integer tokens
  verbatim, CPython-repr float spelling with the exact-midpoint even-tie
  resolution, ensure_ascii escaping, `-0` int token -> `0`, non-finite
  floats -> `0.0`).
- `FleetJCS.parse(text)` — companion token-preserving parser (`Num` /
  `Pairs` model types) so parsed records re-serialize byte-identically;
  accept/reject boundaries mirror fleet-cell's Rust parser.
- KAT gate: 43/43 pinned fleet-cell canonical vectors byte-exact, plus 60+
  adversarial additions pinned in-repo (see README "KAT gate").
- Zero runtime dependencies. Not RFC 8785-compliant by design; divergences
  are enumerated in the README.
