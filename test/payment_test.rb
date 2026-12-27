# frozen_string_literal: true
require_relative "runtime_dependencies"
if ENV["AP2_INSTALLED"] == "1"
  require "ap2_mandate_verifier"
else
  $LOAD_PATH.unshift(File.expand_path("../lib", __dir__))
  require_relative "../lib/ap2_mandate_verifier"
end
require_relative "../examples/conditional_checkout"
module PaymentTest
  M = AP2MandateVerifier
  P = M::Payment
  R = M::PaymentReceipt
  NOW = 1_800_000_000
  @count = 0
  def self.assert(value, label)
    @count += 1
    raise "payment: #{label}" unless value
  end
  def self.invalid
    yield
    raise "payment accepted invalid issuance"
  rescue P::Invalid, R::Invalid => e
    assert(e.cause.nil? && !e.message.include?("secret"), "redacted")
  end
  def self.sign_claims(claims, key, typ)
    JWT.encode(claims, key, "ES256", {"typ" => typ}) + "~"
  end
  def self.payload(wire)
    jwt, disclosure = wire.split("~", -1)
    claims = JWT.decode(jwt, nil, false).first
    unless disclosure.empty?
      content = JSON.parse(Base64.urlsafe_decode64(disclosure))
      claims = claims.merge("delegate_payload" => [content[1]])
    end
    claims
  end
  state = ConditionalCheckoutExample.run
  provider, agent, merchant = state.fetch(:keys)
  signer = ->(key) { M::CheckoutJWT.es256_signer(private_key: key) }
  checkout = state.fetch(:closed).checkout_jwt
  details = P.details(checkout_jwt: checkout, trusted_merchant_public_key_pem: merchant.public_to_pem,
    expected_merchant_id: "shop", payment_instrument: {"id" => "synthetic-card", "type" => "card"})
  assert(details.frozen? && details["payment_amount"].frozen?, "immutable details")
  assert(details["transaction_id"] == Base64.urlsafe_encode64(Digest::SHA256.digest(checkout), padding: false), "independent transaction hash")
  direct_checkout = M::Buyer.issue_closed(checkout_jwt: checkout, approved_checkout_jwt: checkout,
    trusted_merchant_public_key_pem: merchant.public_to_pem, expected_merchant_id: "shop",
    issued_at: NOW, expires_at: NOW + 60, signer: signer.call(provider), public_key_pem: provider.public_to_pem)
  direct_inputs = {closed_sd_jwt: direct_checkout.closed_sd_jwt, trusted_provider_public_key_pem: provider.public_to_pem,
    trusted_merchant_public_key_pem: merchant.public_to_pem, expected_checkout_jwt: checkout,
    expected_merchant_id: "shop", verified_at: NOW}
  issued = P.issue_direct(payment: details, approved_payment: details, issued_at: NOW, expires_at: NOW + 60,
    signer: signer.call(provider), public_key_pem: provider.public_to_pem)
  direct_args = {closed_sd_jwt: issued.closed_sd_jwt, checkout_mode: :direct, checkout_inputs: direct_inputs,
    expected_payment: details, trusted_provider_public_key_pem: provider.public_to_pem, verified_at: NOW}
  assert(P.verify(**direct_args).verified?, "direct public lifecycle")
  assert(P.verify(**direct_args.merge(verified_at: NOW + 59,
    checkout_inputs: direct_inputs.merge(verified_at: NOW + 59))).verified?, "last valid Direct second")
  assert(P.present(closed_sd_jwt: issued.closed_sd_jwt).closed_sd_jwt == issued.closed_sd_jwt, "restore direct")
  wrong = OpenSSL::PKey::EC.generate("prime256v1")
  [direct_args.merge(trusted_provider_public_key_pem: wrong.public_to_pem),
   direct_args.merge(checkout_inputs: direct_inputs.merge(trusted_merchant_public_key_pem: wrong.public_to_pem)),
   direct_args.merge(checkout_inputs: direct_inputs.merge(expected_checkout_jwt: "secret")),
   direct_args.merge(verified_at: NOW + 60, checkout_inputs: direct_inputs.merge(verified_at: NOW + 60)),
   direct_args.merge(verified_at: NOW - 1, checkout_inputs: direct_inputs.merge(verified_at: NOW - 1)),
   direct_args.merge(closed_sd_jwt: "x" * 32_770), direct_args.merge(unknown: true),
   direct_args.merge(open_sd_jwt: issued.closed_sd_jwt)].each { |args| assert(!P.verify(**args).verified?, "direct rejects") }
  invalid { P.issue_direct(payment: details, approved_payment: details.merge("payment_instrument" => {"id" => "other", "type" => "card"}),
    issued_at: NOW, expires_at: NOW+60, signer: signer.call(provider), public_key_pem: provider.public_to_pem) }
  # Correct signatures over wrong details must reach and fail business checks.
  original = payload(issued.closed_sd_jwt)
  bad_payments = [details.merge("transaction_id" => "A" * 43),
    details.merge("payee" => {"id" => "other", "name" => "Office supplies"}),
    details.merge("payment_amount" => {"amount" => 301, "currency" => "USD"}),
    details.merge("payment_amount" => {"amount" => 300, "currency" => "EUR"}),
    details.merge("payment_instrument" => {"id" => "other", "type" => "card"}),
    details.merge("payment_instrument" => details.fetch("payment_instrument").merge("type" => "network_token")),
    details.merge("payment_instrument" => details.fetch("payment_instrument").merge("unknown" => true))]
  bad_payments.each do |value|
    claims = original.merge("delegate_payload" => [original["delegate_payload"][0].merge(value)])
    wire = sign_claims(claims, provider, "example+sd-jwt")
    assert(!P.verify(**direct_args.merge(closed_sd_jwt: wire)).verified?, "signed direct business mismatch")
  end
  bad_shapes = [original.merge("unknown" => true), original.merge("_sd_alg" => "sha-512")]
  closed_content = original.fetch("delegate_payload").first
  [closed_content.merge("vct" => "mandate.payment"), closed_content.merge("risk_data" => {}),
   closed_content.merge("iat" => NOW.to_f), closed_content.merge("exp" => NOW),
   closed_content.merge("payment_amount" => {"amount" => 300.0, "currency" => "USD"}),
   closed_content.merge("payment_amount" => {"amount" => true, "currency" => "USD"}),
   closed_content.merge("payment_amount" => {"amount" => -1, "currency" => "USD"}),
   closed_content.merge("payment_amount" => {"amount" => 9_007_199_254_740_992, "currency" => "USD"})].each do |v|
    bad_shapes << original.merge("delegate_payload" => [v])
  end
  bad_shapes.each do |v|
    assert(!P.verify(**direct_args.merge(closed_sd_jwt: sign_claims(v, provider, "example+sd-jwt"))).verified?, "signed unsupported closed shape")
  end
  # The established profile accepts integer iat/exp only, with no nbf claim.
  # Exercise the signed payload grammar separately from signature validity.
  clock_shapes = [closed_content.merge("nbf" => NOW + 1)]
  %w[iat exp].each do |field|
    [true, false, NOW.to_s, nil, -1, 9_007_199_254_740_992].each do |value|
      clock_shapes << closed_content.merge(field => value)
    end
    clock_shapes << closed_content.reject { |name, _| name == field }
  end
  clock_shapes.each do |body|
    claims = original.merge("delegate_payload" => [body])
    signed_clock = sign_claims(claims, provider, "example+sd-jwt")
    assert(JWT.decode(signed_clock.split("~").first, provider, true, algorithms: ["ES256"]).first == claims,
      "independently authenticated signed time payload")
    verification = P.verify(**direct_args.merge(closed_sd_jwt: signed_clock))
    assert(!verification.verified? && verification.payment.nil? && verification.expires_at.nil?, "strict signed time fields")
  end
  wire = issued.closed_sd_jwt
  [wire.chomp("~"), wire + "extra~", wire.sub("~", "~~"), wire.sub(/~[^~]+~\z/, "~e30~")].each do |v|
    assert(!P.verify(**direct_args.merge(closed_sd_jwt: v)).verified?, "disclosure wire rejection")
  end
  attacker = sign_claims(original, wrong, "example+sd-jwt")
  [nil, false].each { |v| assert(!P.verify(**direct_args.merge(closed_sd_jwt: attacker, trusted_provider_public_key_pem: v)).verified?, "attacker root never bypasses missing trust") }
  conditions = [{"type" => "payment.amount_range", "currency" => "USD", "min" => 100, "max" => 300},
    {"type" => "payment.allowed_payees", "allowed" => [details["payee"]]},
    {"type" => "payment.allowed_payment_instruments", "allowed" => [details["payment_instrument"]]}]
  open_args = {open_checkout_sd_jwt: state.fetch(:opening).root_presentation, constraints: conditions,
    fixed: {"payment_instrument" => details["payment_instrument"]}, agent_public_key_pem: agent.public_to_pem,
    issued_at: NOW, expires_at: NOW + 60, signer: signer.call(provider), public_key_pem: provider.public_to_pem}
  opening = P.issue_open(**open_args)
  close_args = {open_sd_jwt: opening, payment: details, trusted_provider_public_key_pem: provider.public_to_pem,
    agent_public_key_pem: agent.public_to_pem, audience: "credential-provider", nonce: "payment-nonce",
    verified_at: NOW, signer: signer.call(agent)}
  closed = P.issue_closed(**close_args)
  raw = M::InputBuilder.inputs(**state.fetch(:host_inputs), saved_challenge: state.fetch(:saved),
    terminal_jws: state.fetch(:closed).terminal_jws, expected_challenge_issuer_id: "host",
    clock_source_id: "synthetic-clock", verified_at: NOW)
  args = {closed_sd_jwt: closed.closed_sd_jwt, open_sd_jwt: opening, checkout_mode: :conditional,
    checkout_inputs: raw, expected_payment: details, trusted_provider_public_key_pem: provider.public_to_pem,
    expected_agent_public_key_pem: agent.public_to_pem, expected_audience: "credential-provider",
    expected_nonce: "payment-nonce", verified_at: NOW}
  assert(P.verify(**args).verified?, "conditional public lifecycle")
  [nil, false].each do |missing|
    assert(!P.verify(**direct_args.merge(trusted_provider_public_key_pem: missing)).verified?, "missing direct trust key")
    assert(!P.verify(**args.merge(trusted_provider_public_key_pem: missing)).verified?, "missing conditional trust key")
    invalid { P.issue_closed(**close_args.merge(trusted_provider_public_key_pem: missing)) }
  end
  mutable = raw.dup
  original_verify = M.method(:verify_checkout)
  M.define_singleton_method(:verify_checkout) do |**inputs|
    result = original_verify.call(**inputs)
    mutable[:host_checkout_jws] = "secret"
    mutable[:root_presentation] = "secret"
    result
  end
  begin
    assert(P.verify(**args.merge(checkout_inputs: mutable)).verified?, "snapshot survives caller hash mutation after nested verification")
  ensure
    M.define_singleton_method(:verify_checkout, original_verify)
  end
  assert(P.present(closed_sd_jwt: closed.closed_sd_jwt, open_sd_jwt: opening).chain == closed.chain, "restore chain")
  terminal = payload(closed.closed_sd_jwt)
  # Concurrent key rotation must not bind cnf with A and authenticate B.
  %i[verify issue_closed].each do |entry|
    shared_agent = agent.public_to_pem.dup
    original_jwk = M::RootSignature.method(:public_jwk!)
    changed = false
    M::RootSignature.define_singleton_method(:public_jwk!) do |key|
      value = original_jwk.call(key)
      caller = caller_locations(1, 1).first
      if !changed && caller.path.end_with?("/payment.rb") && caller.base_label == entry.to_s
        shared_agent.replace(wrong.public_to_pem)
        changed = true
      end
      value
    end
    begin
      if entry == :verify
        forged = sign_claims(terminal, wrong, "kb+sd-jwt")
        assert(!P.verify(**args.merge(expected_agent_public_key_pem: shared_agent, closed_sd_jwt: forged)).verified?, "Agent cnf/signature snapshot consistency")
      else
        invalid { P.issue_closed(**close_args.merge(agent_public_key_pem: shared_agent, signer: signer.call(wrong))) }
      end
      assert(changed, "Agent mutation stage exercised")
    ensure
      M::RootSignature.define_singleton_method(:public_jwk!, original_jwk)
    end
  end
  clock_inputs = raw.dup
  original_snapshot = M::InputValidator.method(:snapshot!)
  changed_clock = false
  M::InputValidator.define_singleton_method(:snapshot!) do |source, **options|
    if !changed_clock && source.equal?(clock_inputs[:trust_json])
      clock_inputs[:verified_at] = NOW + 1
      changed_clock = true
    end
    original_snapshot.call(source, **options)
  end
  begin
    assert(!P.verify(**args.merge(checkout_inputs: clock_inputs)).verified?, "copied Checkout clock equals Payment clock")
    assert(changed_clock, "clock mutation stage exercised")
  ensure
    M::InputValidator.define_singleton_method(:snapshot!, original_snapshot)
  end
  {expected_agent_public_key_pem: wrong.public_to_pem, expected_audience: "wrong", expected_nonce: "wrong",
   trusted_provider_public_key_pem: wrong.public_to_pem,
   checkout_inputs: raw.merge(host_checkout_jws: "secret")}.each do |k, v|
    assert(!P.verify(**args.merge(k => v)).verified?, "conditional #{k}")
  end
  bad_payments.each do |value|
    wire = sign_claims(terminal.merge("delegate_payload" => [terminal["delegate_payload"][0].merge(value)]), agent, "kb+sd-jwt")
    assert(!P.verify(**args.merge(closed_sd_jwt: wire)).verified?, "signed conditional business mismatch")
  end
  # Re-sign both hops after mutating Open policy; isolate each constraint/fixed-field check.
  mutate_open = lambda do |content|
    new_open = sign_claims({"delegate_payload" => [content], "_sd_alg" => "sha-256"}, provider, "example+sd-jwt")
    bound = terminal.merge("sd_hash" => Base64.urlsafe_encode64(Digest::SHA256.digest(new_open), padding: false))
    [new_open, sign_claims(bound, agent, "kb+sd-jwt")]
  end
  content = payload(opening)["delegate_payload"][0]
  changes = [content.merge("payment_amount" => {"amount" => 301, "currency" => "USD"}),
    content.merge("payee" => details["payee"].merge("name" => "Other")),
    content.merge("payment_instrument" => {"id" => "other", "type" => "card"})]
  %w[payment.amount_range payment.allowed_payees payment.allowed_payment_instruments payment.reference].each do |type|
    copy = Marshal.load(Marshal.dump(content))
    c = copy["constraints"].find { |v| v["type"] == type }
    case type
    when "payment.amount_range" then c["max"] = 299
    when "payment.allowed_payees" then c["allowed"][0]["id"] = "other"
    when "payment.allowed_payment_instruments" then c["allowed"][0]["id"] = "other"
    when "payment.reference" then c["conditional_transaction_id"] = "A" * 43
    end
    changes << copy
  end
  changes.each do |value|
    new_open, new_closed = mutate_open.call(value)
    assert(!P.verify(**args.merge(open_sd_jwt: new_open, closed_sd_jwt: new_closed)).verified?, "signed policy rejection")
  end
  # Keep the approved Closed instrument and fixed fields identical; vary only
  # the signed Open allowlist candidate type or add an unsupported property.
  control_open, control_closed = mutate_open.call(content)
  assert(P.verify(**args.merge(open_sd_jwt: control_open, closed_sd_jwt: control_closed)).verified?, "re-signed policy control")
  [{"type" => "network_token"}, {"payee_address" => "unsupported"}].each do |mutation|
    modified = Marshal.load(Marshal.dump(content))
    candidate = modified.fetch("constraints").find { |c| c["type"] == "payment.allowed_payment_instruments" }.fetch("allowed").first
    candidate.merge!(mutation)
    new_open, new_closed = mutate_open.call(modified)
    result = P.verify(**args.merge(open_sd_jwt: new_open, closed_sd_jwt: new_closed))
    assert(!result.verified?, "signed allowed instrument policy mismatch")
    if ENV.fetch("AP2_PAYMENT_DIAGNOSTICS_TESTS", "1") != "0" && mutation.key?("type")
      assert(result.diagnostic.reason == :payment_conditions_mismatch, "same ID/different type reaches policy comparison")
    end
  end
  [{"iat" => NOW+1}, {"iat" => NOW-301}, {"sd_hash" => "A"*43}, {"aud" => "wrong"},
   {"nonce" => "wrong"}, {"_sd_alg" => "sha-512"}].each do |change|
    forged = sign_claims(terminal.merge(change), agent, "kb+sd-jwt")
    assert(!P.verify(**args.merge(closed_sd_jwt: forged)).verified?, "signed Agent time/binding check")
  end
  [content.merge("constraints" => content["constraints"] + [{"type" => "payment.budget", "currency" => "USD", "max" => 500}]),
   content.merge("risk_data" => {}), content.merge("pisp" => {}), content.merge("execution_date" => "2026-01-01"),
   content.merge("cnf" => {"jwk" => M::RootSignature.public_jwk!(wrong.public_to_pem)})].each do |value|
    new_open, new_closed = mutate_open.call(value)
    assert(!P.verify(**args.merge(open_sd_jwt: new_open, closed_sd_jwt: new_closed)).verified?, "signed unsupported form")
  end
  invalid { P.issue_open(**open_args.merge(constraints: [])) }
  oversized = Marshal.load(Marshal.dump(conditions))
  oversized[1]["allowed"] = Array.new(8) { |i| {"id" => i.to_s + "i"*511, "name" => "n"*512, "website" => "w"*512} }
  oversized[2]["allowed"] = Array.new(8) { |i| {"id" => i.to_s + "i"*511, "type" => "t"*512, "description" => "d"*512} }
  called = false
  invalid { P.issue_open(**open_args.merge(constraints: oversized, signer: ->(_) { called = true; raise "secret" })) }
  assert(!called, "oversize rejection occurs before signer side effects")
  # JSON escape expansion can fit the terminal's decoded limit yet exceed its
  # compact wire limit. Open excludes aud/nonce and remains a usable root.
  control = "\u0001" * 512
  large_payment = details.merge("payee" => {"id" => control, "name" => control, "website" => control},
    "payment_instrument" => {"id" => control, "type" => control, "description" => control})
  large_conditions = [conditions[0], {"type" => "payment.allowed_payees", "allowed" => [large_payment["payee"]]},
    {"type" => "payment.allowed_payment_instruments", "allowed" => [large_payment["payment_instrument"]]}]
  large_open = P.issue_open(**open_args.merge(constraints: large_conditions, fixed: {}))
  candidate = nil
  (1..512).each do |n|
    claim = {"delegate_payload" => [large_payment.merge("vct" => "mandate.payment.1", "iat" => NOW, "exp" => NOW+60)],
      "iat" => NOW, "aud" => control, "nonce" => "\u0001"*n,
      "sd_hash" => Base64.urlsafe_encode64(Digest::SHA256.digest(large_open), padding: false)}
    body = JSON.generate(claim)
    preview = Base64.urlsafe_encode64(JSON.generate({"alg" => "ES256", "typ" => "kb+sd-jwt"}), padding: false) + "." +
      Base64.urlsafe_encode64(body, padding: false) + "." + "A"*86
    candidate = "\u0001"*n if body.bytesize <= 24_576 && preview.bytesize > 32_768
    break if candidate
  end
  assert(!candidate.nil?, "independent decoded-valid compact-oversize terminal boundary")
  called = false
  invalid { P.issue_closed(**close_args.merge(open_sd_jwt: large_open, payment: large_payment, audience: control,
    nonce: candidate, signer: ->(_) { called = true; raise "secret" })) }
  assert(!called, "terminal preflight occurs before signer side effects")
  invalid { P.issue_open(**open_args.merge(fixed: {"unknown" => "secret"})) }
  invalid { P.issue_closed(**close_args.merge(agent_public_key_pem: wrong.public_to_pem, signer: signer.call(wrong))) }
  # Separate approved Checkout and different signed transaction, not re-signing
  # the original transaction. Receipt issuer below remains the original mock processor.
  other_order = state.fetch(:checkout).merge("id" => "office-2")
  other_checkout = M::CheckoutJWT.sign(checkout: other_order, profile_ref: ConditionalCheckoutExample::PROFILE,
    signer: signer.call(merchant), public_key_pem: merchant.public_to_pem).jwt
  other_payment = P.details(checkout_jwt: other_checkout, trusted_merchant_public_key_pem: merchant.public_to_pem,
    expected_merchant_id: "shop", payment_instrument: details.fetch("payment_instrument"))
  other_buyer = M::Buyer.issue_closed(checkout_jwt: other_checkout, approved_checkout_jwt: other_checkout,
    trusted_merchant_public_key_pem: merchant.public_to_pem, expected_merchant_id: "shop",
    issued_at: NOW, expires_at: NOW + 60, signer: signer.call(provider), public_key_pem: provider.public_to_pem)
  other_issued = P.issue_direct(payment: other_payment, approved_payment: other_payment, issued_at: NOW, expires_at: NOW + 60,
    signer: signer.call(provider), public_key_pem: provider.public_to_pem)
  other_args = direct_args.merge(closed_sd_jwt: other_issued.closed_sd_jwt, expected_payment: other_payment,
    checkout_inputs: direct_inputs.merge(closed_sd_jwt: other_buyer.closed_sd_jwt, expected_checkout_jwt: other_checkout))
  assert(other_payment.fetch("transaction_id") != details.fetch("transaction_id") && P.verify(**other_args).verified?, "separate authentic transaction")
  receipts = []
  [issued, closed].each do |presentation|
    ref = Base64.urlsafe_encode64(Digest::SHA256.digest(presentation.closed_sd_jwt), padding: false)
    assert(R.reference(closed_sd_jwt: presentation.closed_sd_jwt) == ref, "independent final-only receipt hash")
    %w[Success Error].each do |outcome|
      result_fields = outcome == "Success" ? {psp_confirmation_id: "psp-1", network_confirmation_id: "network-1"} :
        {error: "declined", error_description: "Synthetic rejection"}
      receipt = R.sign(closed_sd_jwt: presentation.closed_sd_jwt, issuer: "processor", outcome: outcome,
        payment_id: "payment-1", issued_at: NOW, signer: signer.call(merchant), public_key_pem: merchant.public_to_pem, **result_fields)
      rargs = {jwt: receipt.jwt, closed_sd_jwt: presentation.closed_sd_jwt, trusted_public_key_pem: merchant.public_to_pem,
        expected_issuer: "processor", expected_payment_id: "payment-1", not_before: NOW, not_after: NOW + 60, verified_at: NOW}
      checked = R.verify(**rargs)
      receipts << rargs
      assert(checked.verified? && checked.payment_succeeded? == (outcome == "Success") && checked.payment_rejected? == (outcome == "Error"), "receipt outcome #{outcome}")
      {expected_issuer: "other", expected_payment_id: "other", trusted_public_key_pem: wrong.public_to_pem,
       verified_at: NOW - 1, closed_sd_jwt: presentation.closed_sd_jwt + "~", unknown: true}.each do |k, v|
        r = R.verify(**rargs.merge(k => v))
        assert(!r.verified? && !r.payment_succeeded? && !r.payment_rejected?, "receipt rejects #{k}")
      end
      # Reproduce only the upstream sample calculation locally (no Python SDK here).
      # Keep issuer, key, algorithm, payment ID, outcome and time unchanged.
      claims = JWT.decode(receipt.jwt, merchant, true, algorithms: ["ES256"]).first
      jwt_ref = Base64.urlsafe_encode64(Digest::SHA256.digest(presentation.closed_sd_jwt.split("~", 2).first), padding: false)
      assert(jwt_ref != ref, "JWT-only reference differs from original-wire hash")
      jwt_only = JWT.encode(claims.merge("reference" => jwt_ref), merchant, "ES256", {"typ" => "JWT"})
      assert(JWT.decode(jwt_only, merchant, true, algorithms: ["ES256"]).first == claims.merge("reference" => jwt_ref), "reference-only Receipt is authentically signed")
      mismatched = R.verify(**rargs.merge(jwt: jwt_only))
      assert(!mismatched.verified? && !mismatched.payment_succeeded? && !mismatched.payment_rejected?, "JWT-only Receipt is not an outcome")
      if ENV.fetch("AP2_PAYMENT_DIAGNOSTICS_TESTS", "1") != "0"
        assert(mismatched.diagnostic.reason == :receipt_reference_mismatch, "reference-only failure reaches binding")
      end
      other_receipt = R.sign(closed_sd_jwt: other_issued.closed_sd_jwt, issuer: "processor", outcome: outcome,
        payment_id: "payment-2", issued_at: NOW, signer: signer.call(merchant), public_key_pem: merchant.public_to_pem, **result_fields)
      assert(R.verify(**rargs.merge(jwt: other_receipt.jwt, closed_sd_jwt: other_issued.closed_sd_jwt, expected_payment_id: "payment-2")).verified?, "different-transaction Receipt valid in own context")
      other_result = R.verify(**rargs.merge(jwt: other_receipt.jwt))
      assert(!other_result.verified? && !other_result.payment_succeeded? && !other_result.payment_rejected?, "different transaction never finalizes original")
      # Even with the alternate payment ID supplied as the expected ID, the
      # different final Closed reference must reject against the first wire.
      other_wire_only = R.verify(**rargs.merge(jwt: other_receipt.jwt, expected_payment_id: "payment-2"))
      assert(!other_wire_only.verified? && !other_wire_only.payment_succeeded? && !other_wire_only.payment_rejected?, "different transaction reference alone rejects")
      if ENV.fetch("AP2_PAYMENT_DIAGNOSTICS_TESTS", "1") != "0"
        assert(other_wire_only.diagnostic.reason == :receipt_reference_mismatch, "different transaction reaches reference")
      end
      bad_receipt = claims.merge("reference" => "A" * 43)
      assert(!R.verify(**rargs.merge(jwt: JWT.encode(bad_receipt, merchant, "ES256", {"typ" => "JWT"}))).verified?, "signed wrong receipt reference")
    end
  end
  # Enabled explicitly by the source/candidate lanes, never the published 1.6.0 lane.
  if ENV.fetch("AP2_PAYMENT_DIAGNOSTICS_TESTS", "1") != "0"
    # Supplemental diagnostics use fixed catalog reasons without changing decisions.
    assert(P.verify(**direct_args).diagnostic.nil?, "success has no failure diagnostic")
    expired_content = closed_content.merge("iat" => NOW - 61, "exp" => NOW - 1)
    expired_wire = sign_claims(original.merge("delegate_payload" => [expired_content]), provider, "example+sd-jwt")
    timed = P.verify(**direct_args.merge(closed_sd_jwt: expired_wire))
    assert(!timed.verified? && timed.code == :payment_verification_failed && timed.diagnostic.reason == :payment_time_mismatch,
      "valid signature and valid Checkout reach Payment time check")
    changed = P.verify(**direct_args.merge(expected_payment: details.merge("transaction_id" => "A" * 43)))
    assert(changed.diagnostic.reason == :checkout_binding_mismatch, "Checkout binding reason")
    signed_other = sign_claims(original.merge("delegate_payload" => [closed_content.merge("payment_instrument" => {"id" => "other", "type" => "card"})]), provider, "example+sd-jwt")
    assert(P.verify(**direct_args.merge(closed_sd_jwt: signed_other)).diagnostic.reason == :payment_binding_mismatch, "signed differing payment reaches final binding")
    # A valid signature over an out-of-range conditional amount reaches conditions.
    conditional_claims = payload(closed.closed_sd_jwt)
    conditional_body = conditional_claims.fetch("delegate_payload").first
    conditioned = conditional_claims.merge("delegate_payload" => [conditional_body.merge("payment_amount" => {"amount" => 301, "currency" => "USD"})])
    assert(P.verify(**args.merge(closed_sd_jwt: sign_claims(conditioned, agent, "kb+sd-jwt"))).diagnostic.reason == :payment_conditions_mismatch,
      "signed amount reaches conditions without substituting signature failure")
    good_receipt = receipts.first
    valid_claims = JWT.decode(good_receipt.fetch(:jwt), nil, false).first
    wrong_ref = JWT.encode(valid_claims.merge("reference" => "A" * 43), merchant, "ES256", {"typ" => "JWT"})
    assert(R.verify(**good_receipt).diagnostic.nil?, "success receipt has no failure diagnostic")
    assert(R.verify(**good_receipt.merge(jwt: wrong_ref)).diagnostic.reason == :receipt_reference_mismatch, "signed Receipt reference check")
    wrong_time = JWT.encode(valid_claims.merge("iat" => NOW - 1), merchant, "ES256", {"typ" => "JWT"})
    assert(R.verify(**good_receipt.merge(jwt: wrong_time)).diagnostic.reason == :receipt_time_mismatch, "signed Receipt time check")
    error_result = R.verify(**receipts[1])
    assert(error_result.verified? && error_result.payment_rejected? && !error_result.payment_succeeded? && error_result.diagnostic.reason == :reported_error,
      "authentic Error is not verification failure")
    [timed.diagnostic, changed.diagnostic, error_result.diagnostic].each do |diagnostic|
      assert(diagnostic.frozen? && diagnostic.to_h.frozen? && diagnostic.hint(locale: :ja) != diagnostic.hint,
        "immutable localized catalog")
      assert(!diagnostic.to_h.to_s.include?(issued.closed_sd_jwt) && !diagnostic.to_h.to_s.include?("synthetic-card"), "no raw payment data")
    end
    assert(M::Diagnostic.payment_flow(:untrusted_stage, :undetermined).nil? && M::Diagnostic.payment_flow(:payment_verification, "secret-input").nil?, "closed catalog")
    original_catalog = M::Diagnostic.method(:payment_flow)
    M::Diagnostic.define_singleton_method(:payment_flow) { |*| raise "secret-diagnostic-error" }
    begin
      no_diagnostic = P.verify(**direct_args.merge(closed_sd_jwt: expired_wire))
      assert(no_diagnostic.code == timed.code && !no_diagnostic.verified? && no_diagnostic.diagnostic.nil?, "diagnostic failure preserves rejection")
      authentic_error = R.verify(**receipts[1])
      assert(authentic_error.verified? && authentic_error.payment_rejected? && authentic_error.diagnostic.nil?, "diagnostic failure preserves authentic Error")
    ensure
      M::Diagnostic.define_singleton_method(:payment_flow, original_catalog)
    end
    original_signature = M::RootSignature.method(:verified_payload!)
    M::RootSignature.define_singleton_method(:verified_payload!) { |*_, **_| raise M::RootSignature::Unavailable.new(:signature_dependency_unavailable) }
    begin
      unavailable = R.verify(**good_receipt)
      assert(!unavailable.verified? && unavailable.diagnostic.reason == :verification_unavailable, "Unavailable subclass is not signed-input rejection")
    ensure
      M::RootSignature.define_singleton_method(:verified_payload!, original_signature)
    end
  end
  if ENV["PAYMENT_EXPORT"]
    File.write(ENV.fetch("PAYMENT_EXPORT"), JSON.generate(direct: direct_args, conditional: args,
      open_content: content, other: other_args, receipts: receipts))
  end
  puts "payment: #{@count} assertions passed"
end
