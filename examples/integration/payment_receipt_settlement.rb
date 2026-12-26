# frozen_string_literal: true
# Synthetic read-only settlement query; no processor dispatch or external IO.
require_relative "inputs"
require "json"

module PaymentReceiptSettlementExample
  M = AP2MandateVerifier
  I = RubyIntegration::Inputs
  NOW = 1_800_000_000

  def self.reconcile(verified_receipt:, expected:, result:)
    # Caller must first verify the Receipt against this Host's saved original
    # Closed wire and trusted issuer/key/time. Also check the trusted payment ID.
    return :hold unless verified_receipt.verified? && verified_receipt.payment_succeeded? &&
      verified_receipt.payment_id == expected.fetch(:payment_id)
    # The Host queries its original protected processor key. A missing, unrelated
    # or nonfinal lookup cannot justify completing or retrying the payment.
    return :hold unless result.is_a?(Hash) && result[:payment_id] == expected.fetch(:payment_id) &&
      result[:state] == "settled" && result[:amount_minor].instance_of?(Integer) && result[:currency].is_a?(String)
    return :mismatch unless result[:amount_minor] == expected.fetch(:amount_minor) &&
      result[:currency] == expected.fetch(:currency)
    :match
  end

  def self.run
    data = I.bootstrap(now: NOW)
    raw = I.verification(data, now: NOW)
    raise "synthetic Payment verification failed" unless M::Payment.verify(**raw).verified?
    wire = raw.fetch(:closed_sd_jwt)
    receipt = I.receipt(data, wire: wire, outcome: "Success", now: NOW)
    checked = M::PaymentReceipt.verify(jwt: receipt, closed_sd_jwt: wire, verified_at: NOW,
      **data.fetch("receipt_context").transform_keys(&:to_sym))
    raise "synthetic Receipt verification failed" unless checked.verified? && checked.payment_succeeded?
    # Expected amount/currency come from the protected approved order, not the Receipt.
    order = data.fetch("order")
    expected = {payment_id: data.fetch("receipt_context").fetch("expected_payment_id"),
      processor_key: "synthetic-original-processor-key",
      amount_minor: order.fetch("expected_total"), currency: order.fetch("currency")}
    # Independent alternative mock processor responses, never constructed from
    # the expectation or the Receipt. They are NOT repeated payment executions.
    scenarios = [
      ["same", {payment_id: "payment-1", state: "settled", amount_minor: 300, currency: "USD"}, :match],
      ["amount_differs", {payment_id: "payment-1", state: "settled", amount_minor: 350, currency: "USD"}, :mismatch],
      ["currency_differs", {payment_id: "payment-1", state: "settled", amount_minor: 300, currency: "EUR"}, :mismatch],
      ["other_payment", {payment_id: "payment-2", state: "settled", amount_minor: 300, currency: "USD"}, :hold],
      ["unavailable", nil, :hold],
      ["pending", {payment_id: "payment-1", state: "pending", amount_minor: 300, currency: "USD"}, :hold],
      ["invalid_amount", {payment_id: "payment-1", state: "settled", amount_minor: 300.0, currency: "USD"}, :hold]
    ]
    rows = scenarios.map do |label, independent_response, wanted|
      # In a real integration use an authenticated PSP lookup of this saved key.
      ledger = {"synthetic-original-processor-key" => independent_response}
      decision = reconcile(verified_receipt: checked, expected: expected, result: ledger[expected.fetch(:processor_key)])
      raise "settlement decision mismatch: #{label}" unless decision == wanted
      {case: label, verified: checked.verified?, payment_succeeded: checked.payment_succeeded?, app_settlement: decision}
    end
    # Even an authentic Success for payment-1 must not satisfy a different
    # protected expected payment ID, despite a matching synthetic query result.
    different_expected = expected.merge(payment_id: "payment-2")
    other_response = {payment_id: "payment-2", state: "settled", amount_minor: 300, currency: "USD"}
    raise "Receipt identity mismatch" unless reconcile(verified_receipt: checked,
      expected: different_expected, result: other_response) == :hold
    # Report no key, ID, wire, amount, or raw response.
    feature = $LOADED_FEATURES.find { |path| path.end_with?("/ap2_mandate_verifier.rb") }
    spec = Gem.loaded_specs["ap2_mandate_verifier"]
    {sdk_load: spec && feature.start_with?(spec.full_gem_path + "/") ? "installed_gem" : "repository_lib",
      sdk_version: spec&.version&.to_s || "source", cases: rows}
  end
end

puts JSON.generate(PaymentReceiptSettlementExample.run) if $PROGRAM_NAME == __FILE__
