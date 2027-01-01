# frozen_string_literal: true

module FleetJCS
  # Canonical JSON writer + token-preserving parser for the fleet dialect.
  # Extracted byte-for-byte (namespace rename only) from fleet-tape 0.1.1's
  # lib/fleet_tape/json.rb, itself an independent Ruby port of fleet-cell
  # src/json.rs (0.2.1).
  #
  # Ruby's stdlib JSON.parse collapses numeric tokens ("1.00000000000000000"
  # -> 1.0, "1e2" -> 100.0), which would re-hash a parsed tape record against
  # bytes the producer never wrote. fleet-cell keeps the raw token
  # (Value::Num(String)); this port mirrors that model exactly.

  class Error < StandardError; end

  # Raw JSON numeric token text ("17", "1.33", "6.02e23").
  class Num
    attr_reader :token

    def initialize(token)
      @token = token.dup.freeze
      freeze
    end

    def ==(other)
      other.is_a?(Num) && other.token == token
    end
    alias eql? ==

    def hash
      self.class.hash ^ token.hash
    end
  end

  # Ordered [key, value] pairs, like fleet-cell's Value::Obj(Vec<(String, Value)>)
  # -- duplicate keys are PRESERVED (Python's json keeps only the last; we
  # follow Rust, see README "Dialect").
  class Pairs
    attr_reader :list

    def initialize(list = [])
      @list = list
    end

    def [](key)
      @list.each { |k, v| return v if k == key }
      nil
    end

    def key?(key)
      @list.any? { |k, _| k == key }
    end

    def ==(other)
      other.is_a?(Pairs) && other.list == list
    end
  end

  # Token-preserving recursive-descent parser mirroring fleet-cell's hand-rolled
  # P struct: same accept/reject boundaries on non-canonical JSON.
  class Parser
    class ParseError < Error; end

    NUM_BYTES = "0123456789.eE+-".bytes.freeze

    def self.parse(text)
      p = new(text.dup.force_encoding(Encoding::BINARY))
      p.ws
      v = p.value
      p.ws
      raise ParseError, "trailing bytes at offset #{p.i}" if p.i != p.n

      v
    end

    attr_reader :i

    def initialize(b)
      @b = b
      @n = b.bytesize
      @i = 0
    end

    def n
      @n
    end

    def ws
      @i += 1 while @i < @n && (c = @b.getbyte(@i)) && (c == 32 || c == 9 || c == 10 || c == 13)
    end

    def value
      ws
      c = @b.getbyte(@i)
      raise ParseError, "unexpected end of input" if c.nil?

      case c
      when 123 then object   # {
      when 91 then array     # [
      when 34 then Str_(string)
      when 116 then lit("true", true)   # t
      when 102 then lit("false", false) # f
      when 110 then lit("null", nil)    # n
      else
        if c == 45 || (c >= 48 && c <= 57) # '-' or digit
          number
        else
          raise ParseError, "unexpected byte #{rust_char_debug(@b.getbyte(@i))} at offset #{@i}"
        end
      end
    end

    def Str_(s)
      s
    end

    def lit(w, v)
      if @b.byteslice(@i, w.bytesize) == w.b
        @i += w.bytesize
        v
      else
        raise ParseError, "invalid literal at offset #{@i}"
      end
    end

    def number
      start = @i
      @i += 1 if @b.getbyte(@i) == 45
      @i += 1 while @i < @n && NUM_BYTES.include?(@b.getbyte(@i))
      tok = @b.byteslice(start, @i - start)
      raise ParseError, "invalid number \"\"" if tok.empty?

      x = Float(tok, exception: false)
      # Rust's tok.parse::<f64>() rejects overflow ("1e400") as well as
      # malformed tokens; Ruby's Float() returns Infinity for the former.
      raise ParseError, "invalid number #{tok.inspect}" if x.nil? || !x.finite?

      Num.new(tok)
    end

    def string
      raise ParseError, "expected string at offset #{@i}" unless @b.getbyte(@i) == 34

      @i += 1
      out = +""
      out.force_encoding(Encoding::UTF_8)
      loop do
        raise ParseError, "unterminated string" if @i >= @n

        c = @b.getbyte(@i)
        @i += 1
        case c
        when 34 then return out
        when 92 # '\\'
          raise ParseError, "bad escape" if @i >= @n

          e = @b.getbyte(@i)
          @i += 1
          case e
          when 34 then out << '"'
          when 92 then out << '\\'
          when 47 then out << '/'
          when 98 then out << "\b"
          when 102 then out << "\f"
          when 110 then out << "\n"
          when 114 then out << "\r"
          when 116 then out << "\t"
          when 117 # 'u'
            cp = hex4
            if cp >= 0xD800 && cp < 0xDC00
              if @b.byteslice(@i, 2) == "\\u"
                @i += 2
                lo = hex4
                if lo >= 0xDC00 && lo < 0xE000
                  full = 0x1_0000 + ((cp - 0xD800) << 10) + (lo - 0xDC00)
                  out << (full <= 0x10FFFF ? [full].pack("U") : "\uFFFD")
                else
                  out << "\uFFFD\uFFFD"
                end
              else
                out << "\uFFFD"
              end
            else
              out << (cp <= 0x10FFFF && !(cp >= 0xD800 && cp <= 0xDFFF) ? [cp].pack("U") : "\uFFFD")
            end
          else
            raise ParseError, "bad escape \\#{e.chr}"
          end
        else
          len = utf8_len(c)
          raise ParseError, "invalid utf-8" if @i - 1 + len > @n

          slice = @b.byteslice(@i - 1, len).dup.force_encoding(Encoding::UTF_8)
          raise ParseError, "invalid utf-8" unless slice.valid_encoding?

          out << slice
          @i += len - 1
        end
      end
    end

    def hex4
      raise ParseError, "bad \\u escape" if @i + 4 > @n

      s = @b.byteslice(@i, 4)
      raise ParseError, "bad \\u#{s}" unless s.match(/\A[0-9a-fA-F]{4}\z/)

      @i += 4
      s.to_i(16)
    end

    def object
      @i += 1 # {
      m = []
      ws
      if @b.getbyte(@i) == 125 # }
        @i += 1
        return Pairs.new(m)
      end
      loop do
        ws
        k = string
        ws
        unless @b.getbyte(@i) == 58 # :
          raise ParseError, "expected ':' after key at offset #{@i}"
        end

        @i += 1
        m << [k, value]
        ws
        case @b.getbyte(@i)
        when 44 then @i += 1 # ,
        when 125
          @i += 1
          return Pairs.new(m) # }
        else raise ParseError, "expected ',' or '}' at offset #{@i}"
        end
      end
    end

    def array
      @i += 1 # [
      a = []
      ws
      if @b.getbyte(@i) == 93 # ]
        @i += 1
        return a
      end
      loop do
        a << value
        ws
        case @b.getbyte(@i)
        when 44 then @i += 1 # ,
        when 93
          @i += 1
          return a # ]
        else raise ParseError, "expected ',' or ']' at offset #{@i}"
        end
      end
    end

    # Rust `format!("{:?}", c as char)` for a single byte, as fleet-cell prints
    # it in "unexpected byte ...": printable ASCII in single quotes, escapes
    # named, control bytes as \u{NN}.
    def rust_char_debug(b)
      ch = b.chr(Encoding::BINARY)
      s =
        case b
        when 39 then "\\'"
        when 92 then "\\\\"
        when 8 then "\\b"
        when 12 then "\\f"
        when 10 then "\\n"
        when 13 then "\\r"
        when 9 then "\\t"
        else b < 0x20 || b == 0x7F ? format("\\u{%x}", b) : ch
        end
      "'#{s}'"
    end

    def utf8_len(b)
      return 1 if b < 0x80
      return 4 if b >= 0xF0
      return 3 if b >= 0xE0
      return 2 if b >= 0xC0

      1
    end
  end

  module Canon
    module_function

    # Canonical bytes (sorted keys, compact) -- the tape-chain hash input.
    # Mirrors fleet-cell Value::canonical().
    def canonical(value)
      out = +""
      write(to_model(value), out)
      out
    end

    # Normalize native Ruby input (Hash/Integer/Float/...) to the model.
    def to_model(v)
      case v
      when nil, true, false, String, Num, Pairs, Parser then v
      when Array then v.map { |x| to_model(x) }
      when Hash
        Pairs.new(v.map { |k, x| [k.to_s, to_model(x)] })
      when Integer then Num.new(v.to_s)
      when Float then v # handled directly by writer (f64 -> py_float)
      else raise Error, "cannot canonicalize #{v.class}"
      end
    end

    def write(v, out)
      case v
      when nil then out << "null"
      when true then out << "true"
      when false then out << "false"
      when Num then write_num(v.token, out)
      when Float
        # f64_token(): non-finite refuses to emit invalid JSON -> "0.0"
        out << (v.finite? ? py_float(v) : "0.0")
      when String then escape_json(v, out)
      when Array
        out << "["
        v.each_with_index { |x, i| out << "," if i.positive?; write(x, out) }
        out << "]"
      when Pairs
        keys = v.list.map(&:first).sort_by { |k| k.b }
        out << "{"
        keys.each_with_index do |k, i|
          out << "," if i.positive?
          escape_json(k, out)
          out << ":"
          write(v[k], out) # first occurrence wins, like Rust's find()
        end
        out << "}"
      else raise Error, "cannot canonicalize #{v.class}"
      end
    end

    # Canonical numeric token: pure-integer literals pass through untouched
    # (Python keeps arbitrary-precision ints verbatim); anything with
    # . / e / E re-emits via Python-repr spelling. "-0" collapses to "0".
    def write_num(t, out)
      is_int = !t.empty? && t.each_byte.all? { |b| (b >= 48 && b <= 57) || b == 45 }
      if is_int
        out << (t == "-0" ? "0" : t)
        return
      end
      x = Float(t, exception: false)
      if x && x.finite?
        out << py_float(x)
      else
        out << t
      end
    end

    # Python-identical float rendering for finite x (port of py_float).
    def py_float(x)
      # MRI has no Math.signbit; -0.0 sign via IEEE bit 63 (big-endian pack).
      neg = x < 0.0 || (x.zero? && ([x].pack("G").unpack1("Q>") >> 63) == 1)
      ax = x.abs
      digits, decpt = shortest_digits(ax)
      s = +""
      if ax.zero?
        s << "0.0"
      elsif !(-3..16).cover?(decpt)
        s << digits[0]
        s << "." << digits[1..] if digits.length > 1
        e2 = decpt - 1
        s << "e" << (e2 < 0 ? "-" : "+") << e2.abs.to_s.rjust(2, "0")
      elsif decpt <= 0
        s << "0." << ("0" * -decpt) << digits
      elsif decpt >= digits.length
        s << digits << ("0" * (decpt - digits.length)) << ".0"
      else
        s << digits[0, decpt] << "." << digits[decpt..]
      end
      s = "-" + s if neg
      s
    end

    # Shortest round-trip significant digits + decimal-point position for a
    # non-negative finite double. Ruby's Float#to_s is shortest round-trip
    # (dtoa/ryu, round-half-even like CPython repr); this normalizes it to the
    # same (digits, decpt) pair fleet-cell derives from Rust's {:e} plus the
    # round-half-even tie correction.
    def shortest_digits(x)
      s = x.to_s
      a, exp_field = s.split(/[eE]/, 2)
      e = exp_field ? exp_field.to_i : 0
      ip, fp = a.split(".", 2)
      fp = fp.to_s
      d = ip + fp
      expo = e - fp.length # value == d * 10**expo
      d = d.sub(/\A0+/, "")
      if d.empty?
        return ["0", 0]
      end
      tz = d.length - d.sub(/0+\z/, "").length
      d = d[0, d.length - tz]
      expo += tz
      [d, expo + d.length]
    end

    # David Gay / ryu tie correction (fleet-cell tie_even_digit): when the
    # double is exactly at a decimal midpoint between the two adjacent
    # shortest forms, take the EVEN digit. Bignum-free midpoint test:
    # ax = m * 2^e2 (m odd); tie iff den == digits.length + 1 - decpt.
    def tie_even_digit(ax, digits, decpt)
      last = digits[-1].ord - 48
      return digits unless [1, 3, 5, 7, 9].include?(last)

      bits = [ax].pack("G").unpack1("Q>")
      raw_exp = (bits >> 52) & 0x7FF
      if raw_exp.zero?
        mant = bits & ((1 << 52) - 1)
        e2 = -1074
      else
        mant = bits | (1 << 52)
        e2 = raw_exp - 1075
      end
      return digits if mant.zero?

      tz = (mant & -mant).bit_length - 1
      den = -(e2 + tz)
      return digits unless den == digits.length + 1 - decpt

      hits = 0
      pick = nil
      [last - 1, last + 1].each do |nd|
        next unless (0..9).cover?(nd)

        cand = digits[0..-2] + nd.to_s
        v = Float("#{cand}e#{decpt - digits.length}", exception: false)
        if v == ax
          hits += 1
          pick = cand
        end
      end
      hits == 1 ? pick : digits
    end

    # Escape a string exactly like Python json.dumps with ensure_ascii=True
    # (fleet-cell escape_json): ASCII specials, \u00xx for C0 control,
    # printable ASCII literal, \uXXXX (lowercase hex) for BMP, surrogate
    # pairs for astral.
    def escape_json(str, out)
      out << '"'
      str.each_codepoint do |cp|
        case cp
        when 34 then out << '\\"'
        when 92 then out << '\\\\'
        when 8 then out << "\\b"
        when 12 then out << "\\f"
        when 10 then out << "\\n"
        when 13 then out << "\\r"
        when 9 then out << "\\t"
        else
          if cp < 0x20
            out << format("\\u%04x", cp)
          elsif cp < 0x7F
            out << cp.chr(Encoding::UTF_8)
          elsif cp <= 0xFFFF
            out << format("\\u%04x", cp)
          else
            v = cp - 0x1_0000
            out << format("\\u%04x\\u%04x", 0xD800 + (v >> 10), 0xDC00 + (v & 0x3FF))
          end
        end
      end
      out << '"'
    end
  end

  # Public entry: token-preserving canonical JSON string from a Ruby value.
  # Accepts native Ruby (Hash/Array/String/Integer/Float/nil/true/false) and
  # the model types FleetJCS::Num / FleetJCS::Pairs for raw-token control.
  def self.canonical_json(value)
    Canon.canonical(value)
  end

  # Parse JSON text into the token-preserving model (nil/true/false/String/
  # FleetJCS::Num/Array/FleetJCS::Pairs). Raises FleetJCS::Parser::ParseError.
  def self.parse(text)
    Parser.parse(text)
  end
end
