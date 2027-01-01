#!/usr/bin/env ruby
# frozen_string_literal: true

# Differential check of the FleetJCS float writer against CPython repr.
# Exchanges doubles as IEEE-754 BIT PATTERNS (no decimal round-trip risk):
# Ruby pack("G") hex -> python float.fromhex -> repr -> back to Ruby.
# Prints one line per value: hex, ruby_token, cpython_repr, ok/FAIL.
#
#   ruby tools/cpython_diff.rb N_RAND SEED > /tmp/cpd.txt
#
# Requires python3 on PATH. Used tonight to build
# test/cpython_parity_test.rb's pinned table; kept as the reproducible bridge.

require_relative "../lib/jcs_rb"

n_rand = (ARGV[0] || 100).to_i
seed = (ARGV[1] || 1).to_i

# boundary bit patterns (decimal literals are fine — parsed by BOTH sides from hex below)
fixed_dec = [
  "0.0", "-0.0", "1.0", "-1.0", "1e15", "1e16", "1e17", "1e20", "1e21", "1e22", "1e23",
  "5e-324", "1e-4", "1e-5", "1e-6", "1e-7", "1.7976931348623157e308", "2.2250738585072014e-308",
  "0.30000000000000004", "0.3333333333333333", "574536394552473.2", "1424953923781206.25",
  "1e100", "1.5e15", "9.999999999999999e22", "0.000123456789", "3.141592653589793",
  "2.718281828459045", "-1e-10", "123456789012345678901234567890.0", "100.0", "2.5e13"
]

srand(seed)
rand_hex = Array.new(n_rand) { rand(1 << 53).to_s(16) + "." + rand(1 << 53).to_s(16) + "e" + (rand(60) - 30).to_s }

lines = []
fixed_dec.each { |d| lines << format("%016x", [Float(d)].pack("G").unpack1("Q>")) }
# random finite doubles via bit patterns
rnd = []
while rnd.length < n_rand
  bits = rand(1 << 64)
  x = [bits].pack("Q>").unpack1("G")
  next unless x.finite? && !x.zero? && x != x.abs # mix signs; keep finite nonzero
  rnd << bits
end
lines.concat(rnd.map { |b| format("%016x", b) })

py_in = lines.join("\n")
require "tempfile"
f = Tempfile.new("cpd.py")
f.write(<<~PY)
  import sys, struct
  for line in sys.stdin:
      bits = int(line.strip(), 16)
      x = struct.unpack(">d", struct.pack(">Q", bits))[0]
      print(repr(x))
PY
f.close
py_out = IO.popen(["python3", f.path], "r+") { |io| io.write(py_in + "\n"); io.close_write; io.read }.split("\n")
abort "python3 mismatch: #{py_in.split.length} in, #{py_out.length} out" unless py_in.split.length == py_out.length

bad = 0
py_out.each_with_index do |pyr, i|
  bits = lines[i].to_i(16)
  x = [bits].pack("Q>").unpack1("G")
  ruby_out = FleetJCS.canonical_json(x)
  ok = ruby_out == pyr
  bad += 1 unless ok
  puts "#{ok ? 'ok  ' : 'FAIL'} #{lines[i]} ruby=#{ruby_out} py=#{pyr}"
end
puts "SUMMARY rand=#{n_rand} seed=#{seed} total=#{py_out.length} mismatches=#{bad}"
