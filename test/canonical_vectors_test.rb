# frozen_string_literal: true

require_relative "test_helper"
require "json"

# KAT gate (kill criterion): the 43 pinned canonical-writer vectors from
# fleet-cell tests/canonical_vectors.rs (extracted with the committed
# tools/extract_canonical_vectors.rb; cases verified byte-identical to the
# fleet-tape 0.1.1 committed fixture) must reproduce BYTE-EXACTLY under this
# extracted writer.
class CanonicalVectorsTest < Minitest::Test
  include JCFixtures

  DATA = JSON.parse(File.read(File.join(JCFixtures::FIX, "canonical_vectors.json")))

  def test_fixture_pinned_at_43_vectors_33_quilt_conforming
    assert_equal 43, DATA["count"]
    assert_equal 43, DATA["cases"].size
    assert_equal 33, DATA["cases"].count { |c| c["conforms"] }
  end

  def test_all_43_vectors_byte_exact
    wrong = []
    DATA["cases"].each do |c|
      got = FleetJCS::Canon.canonical(FleetJCS.parse(c["input"]))
      wrong << [c["i"], c["input"], got, c["got"]] if got != c["got"]
    end
    assert_empty wrong.map { |i, inp, _| "case #{i} #{inp}" }, "vectors diverged: #{wrong.first(3).inspect}"
  end

  def test_int_float_distinction_preserved
    assert_equal "[40,40.0]", FleetJCS.canonical_json(FleetJCS.parse("[40,40.0]"))
    assert_equal "[40,40.0]", FleetJCS.canonical_json([40, 40.0])
  end

  def test_token_preservation_is_what_stdlib_cannot_do
    tok = FleetJCS.parse("[1.00000000000000000, 1e2]")
    assert_equal "[1.0,100.0]", FleetJCS::Canon.canonical(tok)
    assert_equal "9007199254740993", FleetJCS::Canon.canonical(FleetJCS.parse("9007199254740993"))
  end
end
