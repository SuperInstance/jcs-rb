# frozen_string_literal: true

require_relative "lib/jcs_rb/version"

Gem::Specification.new do |spec|
  spec.name = "jcs-rb"
  spec.version = FleetJCS::VERSION
  spec.authors = ["SuperInstance Fleet"]
  spec.email = ["fleet@superinstance.local"]

  spec.summary = "The SuperInstance fleet canonical-JSON writer as a standalone zero-dependency gem (token-preserving, CPython-parity)"
  spec.description = <<~DESC
    FleetJCS.canonical_json(value) is the identity substrate behind every
    SuperInstance quilt-cell/v1 tape hash: a token-preserving canonical JSON
    writer (recursive UTF-8-byte key sort, arbitrary-precision integer
    tokens verbatim, CPython-repr float spelling with the even-tie digit,
    ensure_ascii escaping, -0 -> 0, non-finite -> 0.0) extracted
    byte-for-byte (namespace rename only) from fleet-tape 0.1.1, itself an
    independent Ruby port of fleet-cell's src/json.rs. KAT-gated: 43/43
    pinned fleet-cell canonical vectors byte-exact, plus 10,364-double
    CPython repr differential (0 mismatches), 3,000-string escaping
    differential (0 mismatches), and 20,000-case parse-fixpoint fuzz.
    NOT RFC 8785 (dialect differences are enumerated and pinned in the
    README). Zero runtime dependencies.
  DESC
  spec.homepage = "https://github.com/SuperInstance/jcs-rb"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.0"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = "https://github.com/SuperInstance/jcs-rb"
  spec.metadata["changelog_uri"] = "https://github.com/SuperInstance/jcs-rb/blob/main/CHANGELOG.md"
  spec.metadata["bug_tracker_uri"] = "https://github.com/SuperInstance/jcs-rb/issues"

  spec.files = Dir["lib/**/*.rb", "README.md", "CHANGELOG.md", "LICENSE.txt", "jcs-rb.gemspec"]
  spec.require_paths = ["lib"]

  spec.add_development_dependency "minitest", "~> 5.0"
  spec.metadata["rubygems_mfa_required"] = "false"
end
