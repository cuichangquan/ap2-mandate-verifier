# frozen_string_literal: true
require_relative "runtime_dependencies"
require "ap2_mandate_verifier"
data = JSON.parse(File.read(ARGV.fetch(0)))
%w[direct conditional other].each do |mode|
  args = data.fetch(mode).transform_keys(&:to_sym)
  args[:checkout_mode] = args.fetch(:checkout_mode).to_sym
  args[:checkout_inputs] = args.fetch(:checkout_inputs).transform_keys(&:to_sym)
  raise "Python Payment rejected: #{mode}" unless AP2MandateVerifier::Payment.verify(**args).verified?
end
receipts = data.fetch("receipts")
raise "missing positive Receipts" unless receipts.size == 4
receipts.zip(%w[Success Error Success Error]).each do |raw, outcome|
  args = raw.transform_keys(&:to_sym)
  result = AP2MandateVerifier::PaymentReceipt.verify(**args)
  raise "Python Receipt rejected" unless result.verified? && result.outcome == outcome &&
    result.payment_succeeded? == (outcome == "Success") && result.payment_rejected? == (outcome == "Error")
end
# Reference cases include positive controls and one independently approved
# transaction. A rejection must never be interpreted as a reported outcome.
cases = data.fetch("reference_cases")
expected = %w[direct conditional].product(%w[Success Error]).sort
raise "missing receipt reference cases" unless cases.map { |c| c.values_at("mode", "outcome") }.sort == expected
cases.each do |raw|
  control = AP2MandateVerifier::PaymentReceipt.verify(**raw.fetch("other_control").transform_keys(&:to_sym))
  outcome = raw.fetch("outcome")
  raise "different transaction control rejected" unless control.verified? && control.outcome == outcome &&
    control.payment_succeeded? == (outcome == "Success") && control.payment_rejected? == (outcome == "Error")
  %w[sample model_shape sample_default other_receipt other_wire_only].each do |variant|
    result = AP2MandateVerifier::PaymentReceipt.verify(**raw.fetch(variant).transform_keys(&:to_sym))
    raise "#{variant}: wrongly accepted Receipt" if result.verified? || result.payment_succeeded? || result.payment_rejected? || result.outcome
    if ENV.fetch("AP2_PAYMENT_DIAGNOSTICS_TESTS", "1") != "0"
      expected_reason = %w[model_shape sample_default].include?(variant) ? :signed_input_rejected : :receipt_reference_mismatch
      raise "#{variant}: incorrect rejection reason" unless result.diagnostic.reason == expected_reason
    end
  end
  puts "#{raw.fetch('mode')} #{raw.fetch('outcome')}: original-wire Receipt verified; SDK sample JWT-only, model null fields, other transaction rejected"
end
puts "PASS official Python SDK->Ruby: Direct, conditional, distinct transaction Checkout-bound; Success/Error and signed reference controls"
