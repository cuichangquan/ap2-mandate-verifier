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
