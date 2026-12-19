# frozen_string_literal: true

require_relative "runtime_dependencies"
$LOAD_PATH.unshift(File.expand_path("../lib", __dir__)) unless ENV["AP2_INSTALLED"] == "1"
require "ap2_mandate_verifier"
require "timeout"
require "tmpdir"
require "json"
require_relative "../examples/long_payment_acceptance"

# Synthetic Host policy, not an AP2 status format or a production adapter.
module PaymentRevocationHostTest
  E = LongPaymentAcceptanceExample
  M = AP2MandateVerifier
  A = M::PaymentAcceptance
  ISSUER = "synthetic-status-issuer"
  TYPE = "synthetic-payment-status+jwt"
  PERIOD = "2028-01"
  T0 = LongPaymentExample.now(PERIOD)
  @checks = 0

  def self.check(value, label)
    @checks += 1
    raise "Host revocation test: #{label}" unless value
  end

  class StatusGate
    def initialize(key:, subject:, clock:, fetch:)
      @key, @subject, @clock, @fetch = key, subject, clock, fetch
    end

    def observe
      wire = @fetch.call
      return :unavailable unless wire
      return :malformed_status unless wire.is_a?(String) && wire.count(".") == 2
      now = @clock.call
      claims, header = JWT.decode(wire, @key, true, algorithms: ["ES256"], verify_expiration: false)
      return :invalid_status unless header["typ"] == TYPE
      return :wrong_issuer unless claims["iss"] == ISSUER
      return :wrong_subject unless claims["sub"] == @subject

      seq, observed, expires, status = claims.values_at("generation", "observed_at", "exp", "status")
      return :invalid_status unless seq.is_a?(Integer) && seq.positive? &&
        observed.is_a?(Integer) && expires.is_a?(Integer) && observed < expires &&
        observed <= now && %w[active revoked].include?(status)
      return :expired if now >= expires
      return :stale if now - observed > 15

      if @latest
        old_seq, old_observed = @latest
        return :out_of_order if seq < old_seq || observed < old_observed ||
          (seq == old_seq && [seq, observed, expires, status] != @latest)
      end
      @latest = [seq, observed, expires, status]
      status == "active" ? :active : :revoked
    rescue JWT::DecodeError
      :invalid_signature
    rescue IOError, Timeout::Error
      :unavailable
    end
  end

  # Separate from the authorization ledger. An entry records an actual call.
  class MockProcessor
    def initialize(path)
      @path = path
    end

    def dispatch(execution)
      File.open(@path, "a", 0o600) do |file|
        file.puts(JSON.generate(key: execution.processor_key))
        file.flush
        file.fsync
      end
    end

    def effects
      File.exist?(@path) ? File.readlines(@path, chomp: true).map { |line| JSON.parse(line).fetch("key") } : []
    end
  end

  def self.at(raw, time)
    raw.merge(verified_at: time, checkout_inputs: raw.fetch(:checkout_inputs).merge(verified_at: time))
  end

  def self.state(path)
    db = SQLite3::Database.new(path, readonly: true)
    db.execute("SELECT state FROM ap2_attempts")
  ensure
    db&.close
  end

  CASES = {
    active: [10, :active, 1, 1],
    revoked_before_start: [10, :revoked, 0, 0],
    expired: [21, :expired, 0, 0],
    exactly_exp: [20, :expired, 0, 0],
    refetched_stale: [16, :stale, 0, 0],
    wrong_issuer: [10, :wrong_issuer, 0, 0],
    wrong_key: [10, :invalid_signature, 0, 0],
    malformed_status: [10, :malformed_status, 0, 0],
    wrong_subject: [10, :wrong_subject, 0, 0],
    fetch_failed: [10, :unavailable, 0, 0],
    fetch_timeout: [10, :unavailable, 0, 0],
    generation_rollback: [10, :out_of_order, 0, 0],
    observation_rollback: [10, :out_of_order, 0, 0],
    changed_same_generation: [10, :out_of_order, 0, 0],
    local_revocation: [10, :local_start_denied, 1, 0]
  }.freeze

  results = CASES.map do |name, (offset, expected, expected_calls, expected_grants)|
    Dir.mktmpdir("ap2-revocation-host-") do |dir|
      path = File.join(dir, "ledger.sqlite3")
      store = A::LongSQLiteStore.create(path: path)
      fixture = E.build
      series = fixture.fetch(:series_scope)
      check(E.enroll_series(store, fixture), "#{name}: enroll trusted fixture")
      item = E.occurrence(fixture, period: PERIOD)
      raw = item.fetch(:raw)
      scope = item.fetch(:scope)
      subject = store.usage(**series).fetch(:root_reference)
      check(subject.is_a?(String) && !subject.empty?, "#{name}: Host subject from enrolled authority")

      trusted = OpenSSL::PKey::EC.generate("prime256v1")
      pinned_public = OpenSSL::PKey.read(trusted.public_to_pem)
      base = {"iss" => ISSUER, "sub" => subject, "generation" => 1,
        "observed_at" => T0, "exp" => T0 + 20, "status" => "active"}
      sign = ->(claims = {}, key = trusted) { JWT.encode(base.merge(claims), key, "ES256", {"typ" => TYPE}) }
      original = sign.call
      next_wire = -> { original }
      now = T0
      gate = StatusGate.new(key: pinned_public, subject: subject, clock: -> { now }, fetch: -> { next_wire.call })
      check(gate.observe == :active, "#{name}: active at reservation")
      service = A::Service.new(store: store)
      store.authorize!(**item.fetch(:authorization))
      reserved = service.accept(**scope, mode: :conditional, verification_inputs: raw)
      check(reserved.status == :reserved && reserved.ticket, "#{name}: real public reservation")
      check(state(path) == [["reserved"]], "#{name}: initial durable reservation")
      quota = -> { store.usage(**series).values_at(:currency, :reserved_occurrences, :reserved_amount) }
      check(quota.call == ["JPY", 1, 40000], "#{name}: initial debit")

      if %i[generation_rollback observation_rollback].include?(name)
        now = T0 + 5
        newer = sign.call({"generation" => 2, "observed_at" => now, "exp" => now + 20})
        next_wire = -> { newer }
        check(gate.observe == :active, "#{name}: newer observation was independently accepted")
      end
      now = T0 + offset
      case name
      when :revoked_before_start
        revoked = sign.call({"generation" => 2, "observed_at" => now, "status" => "revoked"})
        next_wire = -> { revoked }
      when :wrong_issuer
        mismatch = sign.call({"iss" => "another-status-issuer"})
        next_wire = -> { mismatch }
      when :wrong_key
        mismatch = sign.call({}, OpenSSL::PKey::EC.generate("prime256v1"))
        next_wire = -> { mismatch }
      when :malformed_status
        next_wire = -> { original.rpartition(".").first }
      when :wrong_subject
        mismatch = sign.call({"sub" => "another-protected-root"})
        next_wire = -> { mismatch }
      when :fetch_failed
        next_wire = -> { raise IOError, "synthetic feed failure" }
      when :fetch_timeout
        next_wire = -> { raise Timeout::Error, "synthetic feed timeout" }
      when :generation_rollback
        # Keep the accepted observation time and expiry; only generation regresses.
        older_generation = sign.call({"observed_at" => T0 + 5, "exp" => T0 + 25})
        next_wire = -> { older_generation }
      when :observation_rollback
        earlier = sign.call({"generation" => 3, "observed_at" => T0 + 4})
        next_wire = -> { earlier }
      when :changed_same_generation
        replacement = sign.call({"exp" => T0 + 60})
        next_wire = -> { replacement }
      when :local_revocation
        check(store.invalidate_authority!(**series, expected_epoch: 1) == 2, "#{name}: local invalidation committed")
        check(!store.usage(**series).fetch(:authority_active), "#{name}: authority is durably inactive")
      end

      current = at(raw, now)
      check(M::LongPayment.verify(**current).verified?, "#{name}: payment wire still valid at start clock")
      reason = gate.observe
      starts = 0
      execution = nil
      processor = MockProcessor.new(File.join(dir, "effects.jsonl"))
      if reason == :active
        starts += 1
        execution = service.start(ticket: reserved.ticket, verification_inputs: current)
        processor.dispatch(execution) if execution
        reason = :local_start_denied unless execution
      end
      grants = execution ? 1 : 0
      check(reason == expected && starts == expected_calls && grants == expected_grants,
        "#{name}: decision/start calls/grants expected #{[expected, expected_calls, expected_grants].inspect}, observed #{[reason, starts, grants].inspect}")
      check(processor.effects == (execution ? [execution.processor_key] : []), "#{name}: independent processor observations")
      expected_state = execution ? "processing" : "reserved"
      check(state(path) == [[expected_state]] && quota.call == ["JPY", 1, 40000], "#{name}: durable reservation and debit retained")

      if %i[fetch_failed fetch_timeout].include?(name)
        restored = sign.call({"generation" => 2, "observed_at" => now, "exp" => now + 20})
        next_wire = -> { restored }
        check(gate.observe == :active, "#{name}: recovered fetch is not itself authorization to dispatch")
        check(processor.effects.empty? && state(path) == [["reserved"]] &&
          quota.call == ["JPY", 1, 40000], "#{name}: no automatic start or dispatch on recovery")
      end
      {case: name, reason: reason, start_calls: starts, start_grants: grants,
        mock_effects: processor.effects.length, ledger_state: expected_state, retained_quota: quota.call}
    ensure
      store&.close
    end
  end
  puts JSON.generate(suite: "payment_revocation_host", result: "PASS", checks: @checks, cases: results)
end
