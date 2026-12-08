# frozen_string_literal: true

# Load the exact published Gem before the repository's synthetic fixture.
gem "ap2_mandate_verifier", "= 1.7.0"
require "ap2_mandate_verifier"

spec = Gem.loaded_specs.fetch("ap2_mandate_verifier")
entrypoint = File.realpath(File.join(spec.full_gem_path, "lib/ap2_mandate_verifier.rb"))
loaded = $LOADED_FEATURES.any? do |path|
  path.end_with?("/ap2_mandate_verifier.rb") && File.realpath(path) == entrypoint
end
abort "Expected to load the installed Gem, not a source checkout" unless loaded

require_relative "../../test/support/multi_item_fixture"

puts "ap2_mandate_verifier #{spec.version} (installed Gem)"
puts "Approved: Coffee 2, Tea 3"

fixture = MultiItemFixture
approved = [fixture.requirement("coffee", 2, ["coffee"]), fixture.requirement("tea", 3, ["tea"])]

# Both orders are separately signed, with valid line and order totals.
# The buyer's quantity requirements are identical in both cases.
checks = [3, 2].map do |tea_quantity|
  lines = [fixture.line("coffee-line", "coffee", 2, 120),
           fixture.line("tea-line", "tea", tea_quantity, 80)]
  inputs = fixture.build(requirements: approved, checkout: fixture.checkout(lines)).fetch(:args)
  saved = AP2MandateVerifier::InputBuilder.restore(saved_challenge: inputs.fetch(:saved_challenge))
  result = AP2MandateVerifier::InputBuilder.verify(**inputs.merge(saved_challenge: saved))
  evidence = !result.evidence.nil?
  puts "Order: Coffee 2, Tea #{tea_quantity} | #{result.status} (#{result.code}) | Evidence: #{evidence ? 'yes' : 'no'}"

  if tea_quantity == 3
    result.success? && evidence
  else
    !result.success? && result.code.to_s == "constraint_mismatch" && !evidence
  end
end

puts "Checkout verification only. No payment is executed."
abort "Unexpected verification result" unless checks.all?
