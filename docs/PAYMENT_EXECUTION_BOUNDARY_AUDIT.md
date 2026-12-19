# Payment execution boundary audit

Baseline: AP2 v0.2.0, `b4587ac1d055888a73b4b21750973cffba961793`. SDK main before this audit: `f5f3aa5dd582e9a76cd8fc2d1fa3763b48aa7f1b`. [AP2 #386](https://github.com/google-agentic-commerce/AP2/issues/386#issuecomment-7670955544) and [AP2 #402](https://github.com/google-agentic-commerce/AP2/issues/402#issuecomment-7671447822) are discussion, not adopted protocol requirements. The [third-party fixture](https://github.com/prokura-network/prokura-verify/pull/23) is evidence about record integrity; it was not imported and is not evidence of processor behavior.

| Boundary | Bounded guarantee | Outside that guarantee |
| --- | --- | --- |
| Verification | Conditional Payment checks the signed proof against Host-supplied expected audience and nonce. Verification by itself does not reserve or start anything. | Host owns how expected values are issued, obtained, and durably consumed. |
| Reservation | The application supplies trusted tenant, merchant, approval, occurrence, operation and order state. Acceptance reverifies, checks the enrolled approval, binds the saved instruction and first signed wires, and reserves quota locally. The long profile derives the eligible period from the Host clock and schedule. | No proof that a caller took those IDs from authenticated state; no universal global nonce registry. |
| Start | The long adapter checks current local authority and its epoch and transitions the existing reservation once under the SQLite writer transaction. If the Host invalidation commits first, the old Ticket yields no Execution. | No external revocation source, monotonic remote-read/freshness validator, nor cancellation of an Execution already returned to the Host. |
| Processor | The mock app dispatches only on a returned Execution. The mock effect journal is read independently of the SDK ledger. | The real Host must enforce the checked deadline, current authority at dispatch, and processor idempotency/reconciliation. SQLite alone cannot order a remote settlement against a concurrent revocation. |

## Evidence

`ruby test/long_payment_process_oracle.rb` uses the same signed synthetic fixture in two isolated databases. Read-only verification twice precedes reservation in both. A separate worker pauses after reservation. The Host either retains authority or commits and observes invalidation before releasing the worker. The oracle independently compares the start grant, the SQLite attempt state, and the mock effect journal:

- Active: one start, one mock record for JPY 40,000, attempt in processing.
- Invalidated: no start, no mock record, attempt still reserved. The prior quota debit is retained; a repeat creates neither a Ticket nor a mock record.

Existing suites separately cover expected audience/nonce and enrolled execution context, wrong period and reused reference rejection, same-period contention, root and key replacement, old-Ticket retirement, and restart/unknown recovery. The new scenario verifies one specific order across processes, not a statistically scheduled race or a claim that invalidation always wins. If start commits first, no automatic cancellation is implied.

External observation freshness, ordering or rollbacks, authority-feed outage, multi-node coordination, and real Issuer/processor behavior are **NOT_RUN** here. Missing, stale or unverifiable external state must be treated as unavailable by the Host, using source generation and original observation time rather than fetch time. See [Long Payment](LONG_PAYMENT.md#current-authority-and-atomic-state) and [Payment Acceptance](PAYMENT_ACCEPTANCE.md).

No runtime code, public API, seven-input Checkout contract, dependency, or protocol profile changes. No Gem release needed for this test-only change.

## Audit run record (2026-12-14 JST)

- Source-only Linux x86_64, Ruby 3.4.13 and 4.0.10; SQLite3 gem 2.10.2 (SQLite 3.54.1). Each run passed `payment_test` (138), `payment_acceptance_test` (93), `long_payment_test` (186), `long_payment_acceptance_test` (75), and `long_payment_process_oracle` (416 assertions). The same-period case used eight independent workers; one started and the oracle recorded one mock effect.
- Independent source review found that public status alone could not establish the durable state after denial. Added the read-only SQLite state assertion and separated start-grant from journal-count evidence; independent re-review cleared that finding.
- Test file SHA-256: `535a37af0e85d9e02d50b8f32f31d161fe1142b88d76a7765952321d1feffb79`. These checks are not a Docker/ARM64 result. No actual processor calls, production credentials or network calls by the test harness.

## AP2 Issue #346 follow-up (2026-12-17 JST)

[AP2 Issue #346](https://github.com/google-agentic-commerce/AP2/issues/346) discusses duplicate execution, not a new adopted requirement. The Direct acceptance regression verifies a newly signed Checkout JWT, Buyer proof and Payment Mandate for the same protected business operation while its first reservation exists. The refreshed input passes a separate call to the public verifier, but the coordinator returns the first wires and processor key, `pending` and no new Ticket. This is a normal Host-controlled refresh, not permission to use the same approval for a different purchase. Existing tests cover first-only execution, unknown outcomes, and original-bound Receipt reconciliation. The separate long-profile process oracle checks crash/restart and concurrent workers with a durable mock effect journal.

The existing five-suite run against main `11b05d5` passed 908 assertions on Linux Ruby 3.4.12 with sqlite3 2.10.2 / SQLite 3.54.1. In the same-period case eight workers yielded one start and one mock effect. This does not attest to the Rails demo or a real processor. A new local Ruby 4.0.10 run was not performed because the available JSON 2.19.9 native extension was built for Ruby 3.4. The focused test with the new regression passed 96 assertions in one local Ruby 3.4.12 run. This new case checks the reservation and its returned capability, not processor side effects; the separate process oracle is the evidence for the mock effect count. Older CI observations remain historical.

A Host must keep business IDs stable, hold unknown outcomes, stop on unavailable authoritative state, and reconcile against the first stored processor key and exact Receipt binding. The Gem does not coordinate external settlement or guarantee distributed exactly-once execution. No runtime, API, profile, fixture, dependency, or workflow change is part of this follow-up.

## AP2 PR #422: documentation sample consistency

[PR #422](https://github.com/google-agentic-commerce/AP2/pull/422) was open at review. Compared upstream main `e1ea56db72a6385bce3e5c1112b3a56ce60acb43` with proposal `efc207d955c6c7a574b925babf290be03d117ff5`. The six encoded blocks across the Checkout and Payment documents were unchanged. Independent decoding, including the nested Checkout JWT, and SHA-256 recomputation over each encoded disclosure found that zero of six displayed examples in main matched the encoded content, while all six matched in the proposal. The comparison included the P-256 points, Checkout line items, currency/unit labels, disclosure salts and digests. It did not establish issuer or merchant signature validity; suitable pinned verification keys for these examples were not established, so signature verification is **NOT_RUN**.

The relevant Ruby and Ruby/Python interop fixtures are independently generated synthetic cases. The pinned upstream source and schemas used by the interop tests are separate from the explanatory examples. No fixture or verifier change is required for this editorial proposal.

## Direct restart and synthetic Host status (2026-12-19 JST)

Source baseline: `2914afde80d327abbaecfb8ad7c1fc4ede3c4db0`. Test-only evidence with the public APIs, synthetic keys, protected business inputs and an injected clock. No runtime, profile, dependency, public API or seven-input Checkout change.

### Direct payment after a lost mock response

`test/payment_acceptance_restart_test.rb` verifies both original and freshly signed presentations through the public verifier. The first signed wires, Receipt reference and processor key survive reopening the same SQLite ledger in a separate process. The mock counts requests before deduplication and persists the effect and Receipt before a deterministic exit. This models an undelivered response, not a real network outage.

| Boundary | Start grants / dispatch requests / effects / queries | Durable outcome |
| --- | --- | --- |
| Worker exits after the mock effect but before the Host sees the reply | 1 / 1 / 1 / 1 | Original attempt stays processing without a Receipt until independently verified reconciliation. Re-signing and later retries do not mint another Ticket. |
| Worker exits after start but before dispatch | 1 / 0 / 0 / 1 | Original attempt stays processing, without Receipt or automatic dispatch. |

A valid, coherently re-signed price revision conflicts with the old Host approval and leaves the ledger and mock journal unchanged. Existing tests separately cover a valid Receipt for a different reference and corrupt or missing storage.

### Execution-time status observed by the Host

`test/payment_revocation_host_test.rb` exercises a synthetic Host policy inspired by [AP2 Issue #386](https://github.com/google-agentic-commerce/AP2/issues/386), not a standard or SDK-supplied status protocol. The policy verifies a pinned signer and enrolled subject, compares expiry and observation to a trusted clock, and keeps monotonic observations in a single process. Fetch time does not extend freshness. A valid AP2 payment is a precondition in each case.

The positive control reaches one start and one mock effect. Revocation, expiry (including equality), stale re-fetch, wrong issuer/key/subject, malformed input, feed failure/timeout, and regressions in generation or observation must produce zero start grants and zero effects. Host refusals stop before calling start. Committed local invalidation is a separate case: the Gem is called, returns no start grant, and does not cause a mock effect. The reservation and allowance debit remain in place. Feed recovery alone does not dispatch.

### Test evidence and remaining verification

The original isolated Linux MRI 3.4.12 run used sqlite3 2.10.2 / SQLite 3.54.1. Direct passed 42 parent checks (with worker checkpoints); the previous Host test revision passed 158 checks in 15 cases; the six related suites passed 1,361 checks. The first Host batch stopped on test setup, which was fixed before that passing run.

The original Direct source SHA-256 was `d999ec8c08bc1a898bb091550bbabf50f1fbe4e98a4470e8b230e20e4ba452c7`. The initial draft's reconstructed Direct source did not match that hash. Restoring the missing event helper makes the follow-up Direct source byte-for-byte identical to the 42-check local PASS; the final source matrix still needs to confirm it on all four runner combinations. Independent review also identified that the passing Host generation case tested generation and observation rollback at once. Its amended generation-only case and local Ruby 4.0 are **NOT_RUN**. The candidate adds both scripts to the existing source CI test list. The initial draft run [50428090843](https://github.com/cuichangquan/ap2-mandate-verifier/actions/runs/50428090843) stopped at the Direct test before running the Host test. All four source jobs passed the 96 pre-existing acceptance checks. The recovered Direct file had the event-assertion call sites but not the helper definition; the complete exception was not printed by the original runner. The follow-up restores the helper and keeps the original exit status while reporting the failing suite and redacted Ruby exception location/class. Check the final source job logs for both suites on Ruby 3.4 and 4.0; the workflow conclusion alone is not evidence.

With the pinned dependencies already present, run the following from the checkout on supported Linux MRI:

```sh
ruby test/payment_acceptance_restart_test.rb
ruby test/payment_revocation_host_test.rb
```

No real Issuer, processor network behavior, external settlement, shared persistence of authority observations, or distributed exactly-once guarantee is established.
