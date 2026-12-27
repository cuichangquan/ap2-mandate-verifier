# Mandate validity and execution deadline audit

Date: 2026-12-27. Baseline: `c193239df573d8656732cb4a53ede6303335a74d`;
adopted AP2 v0.2.0 `b4587ac1d055888a73b4b21750973cffba961793`.
[AP2 PR #428](https://github.com/google-agentic-commerce/AP2/pull/428)
is an unmerged Python SDK proposal concerning `nbf`, time types and clock
skew. It is not a new requirement for this fixed 1.x profile. This audit
does not add `nbf`, allow negative/float/string/Boolean timestamps, or
adopt a clock-skew allowance for mandate content.

## Supported time contracts (source inspection)

| Path | Contract and existing evidence |
| --- | --- |
| Direct Checkout (`Buyer.verify`) | Exact content fields and bounded integer epochs, strict `iat <= verified_at < exp`; Direct buyer tests check future and expiry. |
| Conditional and selective Checkout | Open and Closed claims are checked together; fresh key-binding proof is no earlier than Open, no later than trusted verification time and at most 300 seconds old. Host evidence intersects proof, content, challenge, trust windows. See purchase binding and selective integration tests. |
| Direct and conditional Payment | Integer `iat` / `exp`, exact supported shape; strict half-open interval, Open/Closed binding; conditional proof has its own 300-second freshness window. |
| Selective Payment, PISP/date, recurring and Long | Reuse Payment time/grammar checks with profile-specific content lifetimes and separate policy dates/authority and occurrence rules; no general AP2 conformance claim. See selective, payment policy, recurring, long and constraint regression suites. |
| Receipt | Receipt issuer, expected reference and observation window are separate from mandate execution; reconciliation can be permitted after mandate expiry within its own trusted receipt window. |
| Trusted Host | Re-verify current input at execution start. Expired or invalid verification cannot grant a new execution; external revocation and real processor effects remain Host/integration responsibilities. |

`InputValidator` rejects invalid/non-finite JSON; `CheckoutReceipt.epoch!` requires
a real Integer within the profile epoch range. Unrecognized `nbf` is rejected
by the fixed exact field grammar, not honored as a new extension.

## Candidate adjustment and verification

The returned `PaymentAcceptance::Execution#valid_until` now intersects
the already authenticated Payment key-binding proof's freshness end for
all conditional/selective profiles (Long already included it). This makes
the reported deadline agree with the verified time window. Existing
`start` already re-verifies before returning an execution; the change is
not evidence of a previously accepted expired execution. No new API or
dependency and no change to Direct or Receipt semantics.

The regression suites add signed normal and malformed time-field checks
using the existing test signer (with a separate JWT signature check),
a last valid Direct second, and conditional/selective normal public API
fixtures with different valid proof times. They check a reservation and
first start, the earliest verified deadline, and refusal when the proof's
freshness window ends; a separate Checkout control remains valid.
No real payment, external Issuer or production key is used.

Execute through the existing source/candidate compatibility CI on both
supported Ruby versions (3.4.13 and 4.0.10), including
`test/payment_test.rb` and `test/payment_acceptance_test.rb`,
and all sibling regression suites. Historical published 1.6.0
validation is a separate lane, not a test of this candidate's runtime
change. CI result is the linked pull request's run; do not claim PASS
until actual verification. Public 1.7.0 has not been rebuilt or replaced.

## Remaining scope

This audit does not claim a new normative interpretation of upstream
proposal #428 or a full independent test of every time field combination
in every profile. External trusted time, revocation, execution
authorization/consumption, real PSP behavior and live issuer integration
are not proved by these synthetic tests. No release is authorized by this
document.
