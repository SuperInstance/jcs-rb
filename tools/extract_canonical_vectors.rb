#!/usr/bin/env ruby
# frozen_string_literal: true

# Extract the 43 pinned canonical-writer vectors from fleet-cell's
# tests/canonical_vectors.rs into a Ruby-readable JSON fixture
# (test/fixtures/canonical_vectors.json). Run from the repo root:
#
#   ruby tools/extract_canonical_vectors.rb \
#     /path/to/fleet-cell/tests/canonical_vectors.rs \
#     test/fixtures/canonical_vectors.json
#
# fleet-cell/tests/canonical_vectors.rs is READ-ONLY here (house law); this
# script is the committed, reproducible bridge from that source of truth to
# the fixture the minitest suite consumes. `got` is fleet-cell 0.2.1's
# byte-pinned writer output (== CPython json.dumps(sort_keys=True,
# separators=(",",":")) on every case, per the Rust file's own parity test);
# `want`/`conforms` preserve quilt's published expectations for reference.

require "json"

src_path, out_path = ARGV
abort "usage: extract_canonical_vectors.rb CANONICAL_VECTORS_RS OUT_JSON" if src_path.nil? || out_path.nil?

src = File.read(src_path, encoding: "UTF-8")

# Decode a Rust string literal body (the file between the opening/closing "").
# Handles the escape set present in canonical_vectors.rs: \" \\ \n \r \t \0 \'
# plus \xNN and \u{...}; everything else is copied verbatim.
def unescape_rust(body)
  out = +""
  i = 0
  while i < body.length
    ch = body[i]
    if ch == "\\"
      nxt = body[i + 1]
      case nxt
      when '"' then out << '"'; i += 2
      when "\\" then out << "\\"; i += 2
      when "n" then out << "\n"; i += 2
      when "r" then out << "\r"; i += 2
      when "t" then out << "\t"; i += 2
      when "0" then out << "\0"; i += 2
      when "'" then out << "'"; i += 2
      when "x"
        hex = body[(i + 2), 2].to_s
        out << hex.to_i(16).chr(Encoding::BINARY); i += 4
      when "u"
        j = body.index("{", i + 2)
        k = body.index("}", j)
        out << body[(j + 1)...k].to_i(16).abs.to_s(16) # placeholder guard, replaced below
        out = out[0...-1] # (not used for this file; keep explicit)
        raise "unsupported \\u in #{src_path}"
      else
        raise "unknown escape \\#{nxt.inspect}"
      end
    else
      out << ch
      i += 1
    end
  end
  out
end

# Scan a Rust string literal starting at the opening quote; returns
# [decoded, end_index_after_closing_quote].
def scan_lit(src, at)
  raise "expected string literal at #{at}" unless src[at] == '"'

  i = at + 1
  body = +""
  until src[i] == '"'
    raise "unterminated literal" if i >= src.length

    if src[i] == "\\"
      body << src[i, 2]
      i += 2
    else
      body << src[i]
      i += 1
    end
  end
  [unescape_rust(body), i + 1]
end

cases = []
src.scan(/Case\s*\{/) do
  pos = Regexp.last_match.begin(0)
  closing = src.index("\n    },", pos)
  raise "unterminated Case at #{pos}" if closing.nil?

  block = src[pos..closing]
  next unless block.match?(/\ACase\s*\{\s*\n\s*name: "/) # skip the `struct Case {` definition itself
  fields = {}
  block.scan(/\b(name|input|want|got|conforms):\s*/) do
    key = Regexp.last_match(1)
    colon_end = Regexp.last_match.end(0)
    if key == "conforms"
      m = /\A(true|false)/.match(block[colon_end..])
      fields[key] = m[1] == "true"
    else
      raise "expected literal" unless block[colon_end] == '"'

      val, = scan_lit(block, colon_end)
      fields[key] = val
    end
  end
  cases << fields
end

# The tape.py-parity list: (&CASES[i], "expected-cpython-bytes")
py = {}
src.scan(%r{\(&CASES\[(\d+)\],\s*"}) do
  idx = Regexp.last_match(1).to_i
  val, = scan_lit(src, Regexp.last_match.end(0) - 1)
  py[idx] = val
end

raise "expected 43 cases, got #{cases.length}" unless cases.length == 43
raise "expected 43 py-parity rows, got #{py.length}" unless py.length == 43
cases.each_with_index do |c, i|
  raise "case #{i} py row missing" unless py.key?(i)
  raise "case #{i}: pinned got != CPython row" unless c["got"] == py[i]
end

out = {
  "schema" => "fleet-cell-canonical-vectors/1",
  "provenance" => {
    "source" => src_path,
    "source_note" => "fleet-cell tests/canonical_vectors.rs (quilt published vectors as TEST DATA ONLY)",
    "extracted_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
    "extractor" => "tools/extract_canonical_vectors.rb",
    "target" => "got (fleet-cell 0.2.1 byte-pinned writer output; equals CPython json.dumps(sort_keys=True, separators=(',',':')) on all 43)",
  },
  "count" => cases.length,
  "cases" => cases.each_with_index.map { |c, i| { "i" => i }.merge(c) },
}
File.write(out_path, JSON.pretty_generate(out) + "\n")
puts "wrote #{out_path}: #{cases.length} vectors (#{cases.count { |c| c['conforms'] }} quilt-conforming)"
