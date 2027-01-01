# frozen_string_literal: true

require_relative "test_helper"

# Adversarial additions beyond the 43 pinned fleet-cell vectors: every case is
# BEHAVIOR-PINNED against this writer on 2026-12-31 (float bands including the
# RFC 8785 Appendix B even-tie example, arbitrary-precision int tokens,
# unicode escaping incl. C0/DEL/astral surrogate pairs, duplicate keys, depth,
# and the strict model-boundary guards). Where the fleet dialect diverges from
# RFC 8785 the test name says so — see README "Not RFC 8785".
class AdversarialTest < Minitest::Test
  J = FleetJCS
  N = FleetJCS::Num
  P = FleetJCS::Pairs

  def test_float_notation_band_boundaries
    assert_equal "1e+16", J.canonical_json(1e16) # >= 1e16 exponential (CPython band; ES prints 10000000000000000)
    assert_equal "1000000000000000.0", J.canonical_json(1e15)
    assert_equal "1e+21", J.canonical_json(1e21)
    assert_equal "1e-07", J.canonical_json(1e-7) # < 1e-4 exponential; ES spelling is 1e-7
    assert_equal "0.0001", J.canonical_json(1e-4)
    assert_equal "25000000000000.0", J.canonical_json(2.5e13)
    assert_equal "5e-324", J.canonical_json(5e-324) # smallest subnormal
    assert_equal "1.7976931348623157e+308", J.canonical_json(Float::MAX)
  end

  def test_shortest_roundtrip_and_ties
    assert_equal "0.30000000000000004", J.canonical_json(0.1 + 0.2)
    assert_equal "0.3333333333333333", J.canonical_json(1.0 / 3)
    assert_equal "574536394552473.2", J.canonical_json(574536394552473.2) # case-40 even tie
    assert_equal "1424953923781206.2", J.canonical_json(1424953923781206.25) # RFC 8785 App B even-tie example
  end

  def test_negative_zero_and_non_finite
    assert_equal "-0.0", J.canonical_json(-0.0) # DIVERGES from RFC 8785 (JCS emits "0")
    assert_equal "0", J.canonical_json(J.parse("-0"))
    assert_equal "-0.0", J.canonical_json(J.parse("-0.0"))
    assert_equal "0.0", J.canonical_json(Float::INFINITY) # DIVERGES: RFC 8785 rejects non-finite
    assert_equal "0.0", J.canonical_json(Float::NAN)
    assert_equal "0.0", J.canonical_json(-Float::INFINITY)
  end

  def test_integer_tokens_arbitrary_precision_verbatim
    assert_equal "9007199254740993", J.canonical_json(J.parse("9007199254740993")) # beyond f64 exact range, kept
    assert_equal "1234567890123456789012345678901234567890", J.canonical_json(J.parse("1234567890123456789012345678901234567890"))
    assert_equal "-17", J.canonical_json(J.parse("-17"))
    assert_equal "00", J.canonical_json(J.parse("00")) # pure-digit token verbatim (Rust parity; KNOWN-LIMIT, not strict JSON)
    assert_equal "100000000000000000000000000000", J.canonical_json(10**29) # native Integer verbatim
  end

  def test_float_tokens_rewritten_not_parsed_away
    assert_equal "1.0", J.canonical_json(J.parse("1.00000000000000000"))
    assert_equal "100.0", J.canonical_json(J.parse("1e2"))
    assert_equal "1000.0", J.canonical_json(J.parse("1E3"))
    assert_equal "1.5", J.canonical_json(J.parse("01.5"))
    assert_equal "1500.0", J.canonical_json(J.parse("1.5e+3"))
    assert_equal "0.0", J.canonical_json(J.parse("1e-400")) # MRI underflow to zero, pinned behavior
  end

  def test_parser_rejects_match_rust_class
    assert_raises(J::Parser::ParseError) { J.parse("1e400") } # overflow rejected, like Rust parse::<f64>
    err = assert_raises(J::Parser::ParseError) { J.parse("+5") }
    assert_equal "unexpected byte '+' at offset 0", err.message # Rust {:?} char-debug spelling
    assert_raises(J::Parser::ParseError) { J.parse("[1,2") }
    assert_raises(J::Parser::ParseError) { J.parse("") }
    assert_raises(J::Parser::ParseError) { J.parse('"a\\uZZ12"') }
    assert_raises(J::Parser::ParseError) { J.parse("[1,2,]") }
  end

  def test_recursive_key_sort_utf8_byte_order
    assert_equal '{"a":[{"y":null,"z":1},{}],"b":{"c":2,"d":1}}',
                 J.canonical_json({ "b" => { "d" => 1, "c" => 2 }, "a" => [{ "z" => 1, "y" => nil }, {}] })
    assert_equal '{"0":4,"A":1,"_":2,"z":3}', J.canonical_json({ "A" => 1, "_" => 2, "z" => 3, "0" => 4 })
  end

  def test_sort_order_astral_vs_bmp_diverges_from_rfc8785
    # UTF-8 byte order puts U+FFFF (efbf bf) BEFORE U+1F600 (f0 9f 98 80).
    # RFC 8785 sorts by UTF-16 code units, which would put the surrogate pair
    # (D83D DE00) FIRST. Pinned: this writer is byte-order, NOT RFC 8785 order.
    assert_equal '{"\\uffff":"b","\\ud83d\\ude00":"a"}', J.canonical_json({ "\u{1f600}" => "a", "\uFFFF" => "b" })
  end

  def test_empty_structures_and_empty_key
    assert_equal "{}", J.canonical_json({})
    assert_equal "[]", J.canonical_json([])
    assert_equal '{"":1}', J.canonical_json({ "" => 1 })
    assert_equal "[[],{},null,true,false]", J.canonical_json([[], {}, nil, true, false])
    assert_equal '""', J.canonical_json("")
  end

  def test_control_and_del_escaping
    assert_equal '"\\u0000a\\u001f"', J.canonical_json("\u0000a\u001F")
    assert_equal '"\\u007f"', J.canonical_json("\u007F")
    assert_equal '"a\\bb\\fc"', J.canonical_json("a\bb\fc") # 0x08/0x0C take SHORT escapes, like json.dumps
    assert_equal '"\\n\\r\\t"', J.canonical_json("\n\r\t")
  end

  def test_astral_surrogate_pair_escaping_ensure_ascii
    assert_equal '"\\ud83d\\ude00"', J.canonical_json("\u{1F600}") # DIVERGES from RFC 8785: JCS emits raw UTF-8
    assert_equal '"\\udbff\\udfff"', J.canonical_json("\u{10FFFF}")
    assert_equal '"\\u0080"', J.canonical_json("\u0080")
    assert_equal '"caf\\u00e9"', J.canonical_json("caf\u00e9")
  end

  def test_parser_surrogate_pair_decoding
    assert_equal "\u{1F600}", J.parse('"\\ud83d\\ude00"')
    assert_equal "\uFFFD", J.parse('"\\ud800"') # lone high surrogate -> U+FFFD (Rust behavior)
    assert_equal "\uFFFD\uFFFD", J.parse('"\\ud800\\ud800"') # bad pair -> two replacement chars
  end

  def test_duplicate_keys_emit_all_first_wins
    assert_equal '{"a":{"n":1,"n":1},"b":1}', J.canonical_json(J.parse('{"b":1,"a":{"n":1,"n":2}}'))
    assert_equal '[{"q":1,"q":1}]', J.canonical_json(J.parse('[{"q":1,"q":[2,{"r":1,"r":2}]}]'))
    assert_equal '{"k":"a","k":"a"}', J.canonical_json(P.new([["k", "a"], ["k", "b"]]))
  end

  def test_deep_nesting_200_levels
    deep = (0...200).inject({ "m" => 1 }) { |acc, i| { format("k%d", i) => acc } }
    s = J.canonical_json(deep)
    assert_equal 1697, s.length
    assert_equal '{"k199":{"k198":', s[0, 16]
    assert s.end_with?("}}}}}}")
    assert_equal s, J.canonical_json(J.parse(s)) # canonical bytes are a parse fixpoint
  end

  def test_strict_model_boundaries
    # native Integer/Float inside a HAND-BUILT Pairs is refused, not silently
    # tokenized: model containers require model values (use J.parse or N.new).
    assert_raises(J::Error) { J.canonical_json(P.new([["k", 1]])) }
    assert_raises(J::Error) { J.canonical_json(Object.new) }
    assert_raises(J::Error) { J.canonical_json(3i) }
  end

  def test_native_hash_keys_stringified_and_symbols
    assert_equal '{"1":"a","2":"b"}', J.canonical_json({ 1 => "a", 2 => "b" })
    assert_equal '{"a":1}', J.canonical_json({ a: 1 })
    assert_equal '[1,2.0,"3",null,true,false,{"a":1}]', J.canonical_json([1, 2.0, "3", nil, true, false, { a: 1 }])
  end

  def test_extraction_purity_no_tape_vocabulary
    src = File.read(File.expand_path("../lib/jcs_rb/canon.rb", __dir__))
    %w[prev_hash sha256 tape_seq quilt-cell measurement ingest].each do |w|
      refute_includes src, w, "canon.rb must not know about #{w}"
    end
  end

  def test_whitespace_tolerant_parse_canonical_output
    assert_equal '{"a":[1,2]}', J.canonical_json(J.parse('  {"a": [ 1 , 2 ] } '))
  end

  def test_canonical_output_is_always_ascii
    # ensure_ascii escaping means output bytes are 0x20..0x7E for strings;
    # spot check on the vector set + this file's own unicode cases
    s = J.canonical_json({ "é" => "\u{1f600}", "" => [0.1, true] })
    assert_equal true, s.ascii_only? || s.each_byte.all? { |b| b < 0x80 }, "non-ASCII byte in #{s.inspect}"
  end
end
