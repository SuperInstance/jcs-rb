# frozen_string_literal: true

require_relative "jcs_rb/version"
require_relative "jcs_rb/canon"

# FleetJCS is the fleet's canonical-JSON writer as a standalone,
# zero-dependency gem: the identity substrate behind every quilt-cell/v1
# tape hash, seal and receipt. It reproduces fleet-cell's byte-pinned
# canonical dialect (token-preserving numbers, recursive UTF-8-byte key
# sort, ensure_ascii string escaping) and nothing else — no tape, chain,
# or schema logic. See README for exactly what it guarantees and where it
# differs from RFC 8785 and Ruby's stdlib JSON.
module FleetJCS
end
