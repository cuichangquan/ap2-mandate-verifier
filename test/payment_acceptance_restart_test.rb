# frozen_string_literal: true
require_relative "runtime_dependencies"
$LOAD_PATH.unshift(File.expand_path("../lib", __dir__)) unless ENV["AP2_INSTALLED"] == "1"
require "ap2_mandate_verifier"
require "tmpdir"
require "stringio"
require "timeout"
require_relative "../examples/conditional_checkout"

module PaymentAcceptanceRestartTest
  M = AP2MandateVerifier
  A = M::PaymentAcceptance
  NOW = ConditionalCheckoutExample::NOW
  CRASH = 75
  @checks = 0

  def self.check(value, label)
    @checks += 1
    raise "direct restart: #{label}" unless value
  end

  # Each event is observable after the worker exits. Count requests before the
  # mock's deduplication so a single effect cannot hide an extra dispatch.
  class Journal
    def initialize(path) = @path = path
    def events
      return [] unless File.exist?(@path)
      File.readlines(@path).map { |line| JSON.parse(line) }
    end
    def record(type, key, **details)
      File.open(@path, "a", 0o600) do |file|
        file.puts(JSON.generate(type: type, key: key, **details))
        file.flush
        file.fsync
      end
    end
    def effect(key)
      events.find { |event| event.values_at("type", "key") == ["effect", key] }
    end
    def query(key)
      record("query", key)
      effect(key)
    end
    def dispatch(execution, issue_receipt)
      key = execution.processor_key
      record("request", key)
      unless effect(key)
        receipt = issue_receipt.call(execution.closed_sd_jwt)
        record("effect", key, reference: execution.reference, receipt: receipt)
      end
      yield if block_given?
      effect(key).fetch("receipt")
    end
  end

  def self.signer(key) = M::CheckoutJWT.es256_signer(private_key: key)

  def self.presentation(order, provider, merchant, now:)
    checkout = M::CheckoutJWT.sign(checkout: order, profile_ref: ConditionalCheckoutExample::PROFILE,
      signer: signer(merchant), public_key_pem: merchant.public_to_pem).jwt
    details = M::Payment.details(checkout_jwt: checkout, trusted_merchant_public_key_pem: merchant.public_to_pem,
      expected_merchant_id: "shop", payment_instrument: {"id" => "card", "type" => "card"})
    buyer = M::Buyer.issue_closed(checkout_jwt: checkout, approved_checkout_jwt: checkout,
      trusted_merchant_public_key_pem: merchant.public_to_pem, expected_merchant_id: "shop", issued_at: now,
      expires_at: now + 60, signer: signer(provider), public_key_pem: provider.public_to_pem).closed_sd_jwt
    payment = M::Payment.issue_direct(payment: details, approved_payment: details, issued_at: now,
      expires_at: now + 120, signer: signer(provider), public_key_pem: provider.public_to_pem).closed_sd_jwt
    {closed_sd_jwt: payment, checkout_mode: :direct, expected_payment: details,
      trusted_provider_public_key_pem: provider.public_to_pem, verified_at: now,
      checkout_inputs: {closed_sd_jwt: buyer, trusted_provider_public_key_pem: provider.public_to_pem,
        trusted_merchant_public_key_pem: merchant.public_to_pem, expected_checkout_jwt: checkout,
        expected_merchant_id: "shop", verified_at: now}}
  end

  def self.wires(raw)
    [raw.fetch(:checkout_inputs).fetch(:expected_checkout_jwt),
     raw.fetch(:checkout_inputs).fetch(:closed_sd_jwt), raw.fetch(:closed_sd_jwt)]
  end

  def self.identity(result)
    [result.processor_key, result.reference, result.closed_sd_jwt, result.signed_wires]
  end

  def self.accept(service, scope, raw)
    service.accept(**scope, mode: :direct, verification_inputs: raw)
  end

  def self.child_exit
    pid = Process.fork { yield }
    status = Timeout.timeout(20) { Process.wait2(pid).last }
    pid = nil
    check(status.exitstatus == CRASH, "worker reached the simulated response-loss boundary")
  ensure
    if pid
      begin
        Process.kill("KILL", pid)
      rescue Errno::ESRCH
      end
      begin
        Process.wait(pid)
      rescue Errno::ECHILD
      end
    end
  end

  def self.expect_events(journal, key, expected, phase)
    entries = journal.events
    check(entries.map { |event| event.fetch("type") } == expected, "#{phase}: exact start/request/effect/query order")
    check(entries.all? { |event| event.fetch("key") == key }, "#{phase}: first processor key only")
  end

  def self.attempt_states(path)
    db = SQLite3::Database.new(path, readonly: true)
    db.execute("SELECT state FROM ap2_attempts").flatten
  ensure
    db&.close
  end

  def self.scenario(directory, stop_before_send:)
    path = File.join(directory, "acceptance.sqlite3")
    journal = Journal.new(File.join(directory, "events.jsonl"))
    provider, merchant = Array.new(2) { OpenSSL::PKey::EC.generate("prime256v1") }
    old_output = $stdout
    begin
      $stdout = StringIO.new
      order = ConditionalCheckoutExample.run.fetch(:checkout)
    ensure
      $stdout = old_output
    end
    origin = presentation(order, provider, merchant, now: NOW)
    check(M::Payment.verify(**origin).verified?, "original Direct presentation verifies")
    scope = {tenant_id: "tenant", merchant_id: "shop", operation_id: "operation",
      approval_id: "approval", occurrence_id: "one", order_id: order.fetch("id")}
    receipt_context = {trusted_public_key_pem: merchant.public_to_pem, expected_issuer: "shop",
      expected_payment_id: "payment", not_before: NOW, not_after: NOW + 600}
    issue_receipt = ->(wire) do
      M::PaymentReceipt.sign(closed_sd_jwt: wire, issuer: "shop", outcome: "Success", payment_id: "payment",
        issued_at: NOW + 1, signer: signer(merchant), public_key_pem: merchant.public_to_pem,
        psp_confirmation_id: "synthetic-psp", network_confirmation_id: "synthetic-network").jwt
    end

    store = A::SQLiteStore.create(path: path)
    check(store.authorize!(**scope, mode: :direct, profile_ref: M::Payment::PROFILE_REF,
      checkout: order, payment: origin.fetch(:expected_payment), receipt_context: receipt_context), "protected enrollment once")
    store.close
    store = nil

    # Reopen in the first worker. exit! deliberately skips Host finalization and
    # cleanup; the parent never inherits the worker's Ticket or SQLite connection.
    child_exit do
      worker_store = A::SQLiteStore.new(path: path)
      worker = A::Service.new(store: worker_store)
      first = accept(worker, scope, origin)
      check(first.status == :reserved && first.ticket, "first reservation")
      execution = worker.start(ticket: first.ticket, verification_inputs: origin)
      check(execution && execution.closed_sd_jwt == origin.fetch(:closed_sd_jwt) &&
        execution.processor_key == first.processor_key && execution.reference == first.reference, "first start")
      journal.record("grant", execution.processor_key)
      exit!(CRASH) if stop_before_send
      journal.dispatch(execution, issue_receipt) { exit!(CRASH) }
      raise "unreachable: processor reply returned to Host"
    end

    store = A::SQLiteStore.new(path: path)
    service = A::Service.new(store: store)
    retained = service.lookup(**scope)
    key = retained.processor_key
    original_binding = identity(retained)
    check(retained.status == :pending && retained.ticket.nil? && retained.receipt_jwt.nil?, "restart has pending original without Receipt")
    retained_checkout, retained_payment = retained.signed_wires.values_at("checkout", "payment")
    check(key.is_a?(String) && !key.empty? && retained.closed_sd_jwt == origin.fetch(:closed_sd_jwt) &&
      retained.reference == M::PaymentReceipt.reference(closed_sd_jwt: origin.fetch(:closed_sd_jwt)) &&
      (retained_checkout.values_at("expected_checkout_jwt", "closed_sd_jwt") + [retained_payment.fetch("closed_sd_jwt")]) == wires(origin),
      "original exact wires and reference survived")
    check(attempt_states(path) == ["processing"], "one durable processing reservation after restart")
    expected = stop_before_send ? %w[grant] : %w[grant request effect]
    expect_events(journal, key, expected, "before retry")

    renewed = presentation(order, provider, merchant, now: NOW + 2)
    check(wires(origin).zip(wires(renewed)).all? { |old, new| old != new }, "Checkout, Buyer proof and Payment are freshly signed")
    check(M::Payment.verify(**renewed).verified?, "renewed Direct presentation verifies independently of acceptance")
    retry_result = accept(service, scope, renewed)
    check(retry_result.status == :pending && retry_result.ticket.nil? && retry_result.receipt_jwt.nil? &&
      identity(retry_result) == original_binding, "fresh valid retry neither starts nor replaces the first binding")
    expect_events(journal, key, expected, "after retry")
    unless stop_before_send
      # A coherent new price can be signed and verified on its own, but it
      # does not change the earlier approval enrolled by the Host.
      revision = JSON.parse(JSON.generate(order))
      row = revision.fetch("line_items").first
      row.fetch("item")["price"] = 101
      row["totals"] = ConditionalCheckoutExample.totals(101)
      revision["totals"] = ConditionalCheckoutExample.totals(301)
      repriced = presentation(revision, provider, merchant, now: NOW + 2)
      check(repriced.dig(:expected_payment, "payment_amount", "amount") == 301 &&
        M::Payment.verify(**repriced).verified?, "legitimate revised price verifies independently")
      declined = accept(service, scope, repriced)
      current = service.lookup(**scope)
      check(declined.status == :conflict && declined.ticket.nil? && attempt_states(path) == ["processing"] &&
        current.status == :pending && current.receipt_jwt.nil? &&
        identity(current) == original_binding, "old approval denies the verified price revision without changing original state")
      expect_events(journal, key, expected, "after denied price revision")
    end
    found = journal.query(key)
    expected += %w[query]
    if stop_before_send
      check(found.nil?, "no processor receipt is not success")
      outcome = :pending
    else
      check(found && found.fetch("reference") == retained.reference, "processor returned the original reference")
      receipt = found.fetch("receipt")
      verified = M::PaymentReceipt.verify(jwt: receipt, closed_sd_jwt: retained.closed_sd_jwt,
        verified_at: NOW + 3, **receipt_context)
      check(verified.verified? && verified.outcome == "Success", "authentic original-bound Receipt")
      final = service.reconcile(**scope, receipt_jwt: receipt, verified_at: NOW + 3)
      check(final.status == :receipt_success && final.ticket.nil? && final.receipt_jwt == receipt &&
        identity(final) == original_binding, "reconciliation confirms original outcome without granting execution")
      outcome = :receipt_success
    end
    retry_result = accept(service, scope, renewed)
    check(retry_result.status == outcome && retry_result.ticket.nil? &&
      retry_result.receipt_jwt == (found && found.fetch("receipt")) &&
      identity(retry_result) == original_binding, "further retry keeps original state and Receipt")
    state = stop_before_send ? "processing" : "receipt_success"
    check(attempt_states(path) == [state], "single durable attempt in expected state after reconciliation and retries")
    expect_events(journal, key, expected, "after reconciliation and further retry")
    actual = journal.events.map { |event| event.fetch("type") }.tally
    %w[grant request effect query].to_h { |event| [event, actual.fetch(event, 0)] }
  ensure
    store&.close
  end

  outcomes = [false, true].to_h do |stop|
    label = stop ? "stopped_before_dispatch" : "response_lost_after_effect"
    [label, Dir.mktmpdir("ap2-direct-restart-") { |dir| scenario(dir, stop_before_send: stop) }]
  end
  puts JSON.generate(suite: "payment_acceptance_restart", status: "PASS", checks: @checks, outcomes: outcomes)
end
