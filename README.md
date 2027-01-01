# jcs-rb

**The fleet's canonical-JSON writer as a standalone, zero-dependency Ruby gem**
— the identity substrate behind every SuperInstance quilt-cell/v1 tape hash,
seal and receipt, without the verifier attached.

```ruby
require "jcs_rb"
FleetJCS.canonical_json({ "b" => 1, "a" => [40, 40.0] })  # => '{"a":[40,40.0],"b":1}'
FleetJCS.canonical_json(FleetJCS.parse('{"n":1e2}'))       # => '{"n":100.0}'  (token-preserving)
```

``
gem install jcs-rb
```

## Provenance (exactly what this is)

- `lib/jcs_rb/canon.rb` is an **extraction, not a rewrite**: a byte-for-byte
  copy of fleet-tape 0.1.1's `lib/fleet_tape/json.rb` with one change —
  the module rename `FleetTape` → `FleetJCS` — plus header comments.
  (`diff <(sed 's/FleetJCS/FleetTape/g' lib/jcs_rb/canon.rb) <fleet-tape repo>`
  shows only the 5-line header block.)
- fleet-tape's writer is itself an independent Ruby port of **fleet-cell
  `src/json.rs` (0.2.1/0.3.0)**, the Rust canonicalizer that hashes every
  record on the live fleet-state tape.
- **Extraction-purity verdict: PURE.** The writer needed zero tape-specific
  changes to pass: all 43 pinned fleet-cell vectors byte-exact, 150/150
  live-tape excerpt records canonicalizing identically to fleet-tape, and —
  end-to-end — re-computing the live150 chain head `76c4994256ef0f74e95dceb167beeea87d4b0732a88aaad84812ad3b61c61745`
  with `FleetJCS + Digest::SHA256` alone, equal to fleet-cell's verified head.
  No tape vocabulary (`prev_hash`, `seq`, `sha256`, `measurement`, `ingest`,
  `quilt-cell`) appears in `canon.rb` — a committed test
  (`test/adversarial_test.rb#test_extraction_purity_no_tape_vocabulary`)
  fails the build if it ever does.

## What this gem does — and does NOT

- **DOES**: `FleetJCS.canonical_json(value)` → canonical String for the
  *fleet dialect* (below), from native Ruby values (Hash/Array/String/
  Integer/Float/nil/true/false, symbol keys stringified) or the
  token-preserving model types `FleetJCS::Num` / `FleetJCS::Pairs` produced
  by `FleetJCS.parse(text)`.
- **DOES**: `FleetJCS.parse(text)` — companion hand-rolled parser that keeps
  raw numeric tokens (Ruby's stdlib `JSON.parse` collapses `1e2` to `100.0`
  and would re-hash bytes a producer never wrote) and mirrors fleet-cell's
  Rust parser accept/reject boundaries byte-for-byte, including error
  spellings (`unexpected byte '+' at offset 0`, `invalid number "1e400"`).
- **DOES NOT**: verify tapes, walk chains, hash records, speak
  quilt-cell/v1, or enforce strict JSON (a pure-digit token `00` passes
  through verbatim, like Rust's writer — a pinned KNOWN-LIMIT). Those live
  in [fleet-tape](https://rubygems.org/gems/fleet-tape).

## The dialect (and where it differs — all pinned, all tested)

The fleet dialect is **CPython-repr-flavored**, not ECMAScript: numbers
render with shortest round-trip digits but *CPython notation bands*
(`1e16` → `"1e+16"`; ECMAScript `Number::toString` would print
`"10000000000000000"`; `1e-7` → `"1e-07"` with the 2-digit exponent CPython
style). Object keys are sorted recursively by **UTF-8 byte order**.
Strings escape like Python `json.dumps(ensure_ascii=True)`.

Concretely:

| rule | this writer | RFC 8785 (JCS) | Ruby `JSON.generate` |
|------|-------------|----------------|----------------------|
| float spelling | CPython repr bands (−3..16), `e±NN`, even-tie digit | ECMAScript `Number::toString` bands | Ruby `Float#to_s` bands |
| `1e16` | `1e+16` | `1e16` | `1.0e16` |
| big int tokens (`1234…7890`) | **verbatim, arbitrary width** | n/a (IEEE doubles only, 17 digits max) | collapses via to_f in some paths |
| `-0` int token | `0` | `0` ✓ | `-0` |
| `-0.0` float | `-0.0` | `0` | `-0.0` |
| `Infinity` / `NaN` | `0.0` | rejected | crash or `NaN` |
| key sort | UTF-8 byte order | **UTF-16 code-unit order** (astral keys sort differently) | none (insertion) |
| non-ASCII strings | `\uXXXX` escapes + surrogate pairs | raw UTF-8 output | raw UTF-8 |
| duplicate keys | all emitted, first value wins | not defined for the canonicalizer | last wins (stdlib parse) |
| symbol keys / Integer keys | accepted from native Hash (`to_s`) | n/a | n/a |

**Do not read this as "almost JCS".** It is *not RFC 8785 compliant and has
not been KAT'd against it* — the escaping, number bands, and sort order
above are spec-visible differences, each pinned by a named test. If you
need RFC 8785 bytes, this is not that; if you need *fleet-parity* bytes
(the ones our tape hashes were computed over), this is exactly that.

## KAT gate

| gate | result | evidence (in-repo) |
|------|--------|--------------------|
| 43 pinned fleet-cell vectors (`fleet-cell-canonical-vectors/1`) | **PASS 43/43 byte-exact** | `test/fixtures/canonical_vectors.json` (regenerated 2026-12-31 with the committed `tools/extract_canonical_vectors.rb` from fleet-cell's READ-ONLY `tests/canonical_vectors.rs`; `cases` verified byte-identical to fleet-tape 0.1.1's committed fixture) + `test/canonical_vectors_test.rb` |
| live150 tape-record writer identity vs fleet-tape | **PASS 150/150** + chain head `76c49942…1745` re-derived with FleetJCS alone | build report §jcs-rb |
| adversarial pins (1e21, 0.1+0.2, subnormal 5e-324, Float::MAX, 40-digit ints, `-0`/`-0.0`, `\u0000–\u001f`, DEL, C1, astral surrogate pairs, lone-surrogate decode → U+FFFD, dup keys, 200-level nesting, empty `{}`/`[]`/`""`, non-finite → `0.0`, reject parity) | **PASS** 18 tests | `test/adversarial_test.rb` |
| CPython `repr` differential (same IEEE bits via hex exchange) | **PASS 10,364 doubles, 0 mismatches**; 100 rows pinned in-suite | `tools/cpython_diff.rb` + `test/cpython_parity_test.rb` |
| CPython `json.dumps(ensure_ascii=True)` escaping differential | **PASS 3,000 strings, 0 mismatches** | build report |
| canonical-output parse-fixpoint fuzz | **PASS 20,000 cases, 0 failures** | build report |
| full suite from installed gem | **PASS 34 runs / 124 assertions / 0F / 0E** | build report |

One honest port artifact: `tie_even_digit` is present (from fleet-cell) but
**not wired** — MRI's `Float#to_s` is already shortest-round-trip with
round-half-even ties, so the correction has nothing to fix here (the CPython
differential above and case 40 `574536394552473.2` pass byte-exact). Keeping
it preserves byte-auditability against the fleet-tape original; it is dead
code under MRI, documented as such. (fleet-tape 0.1.1 has the same
unwired function — proven correct by its own goldens.)

## Use as identity substrate

```ruby
require "jcs_rb"
require "digest/sha2"

# re-derive a quilt-cell record hash WITHOUT fleet-tape:
model   = FleetJCS.parse(File.readline(tape_io))          # token-preserving
pairs   = model.list.reject { |k, _| k == "sha256" }      # drop self-hash
hash    = Digest::SHA256.hexdigest(FleetJCS::Canon.canonical(FleetJCS::Pairs.new(pairs)))
```

(That is literally what fleet-tape's chain walk does per record; jcs-rb is
that corner, extracted and independently installable.)

## Notes

- Zero runtime dependencies. `required_ruby_version >= 3.0` (tested on 3.2.3).
- `require "jcs_rb"` or the `require "jcs-rb"` shim, either works.
- Model containers require model values: `Pairs.new([["k", 1]])` raises
  `FleetJCS::Error` (no silent tokenizing of native ints inside hand-built
  pairs — strictness protects the hash promise; use `FleetJCS::Num.new("1")`
  or `FleetJCS.parse`).
- Sister crates: [jcs-float](https://crates.io/crates/jcs-float) ships the
  RFC 8785 *ES-number* corner in Rust — a different dialect question; don't
  mix the two expectations.

## License

MIT — see `LICENSE.txt`. Copyright (c) 2026 SuperInstance.
