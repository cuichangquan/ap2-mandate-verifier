# Ruby application integration and restart recovery

[日本語](RUBY_INTEGRATION.ja.md) · [Quick Start](https://github.com/cuichangquan/ap2-mandate-verifier/blob/main/docs/QUICK_START.md) · [Acceptance contract](PAYMENT_ACCEPTANCE.md)

Start here to connect application records, conditional Checkout, Payment, durable
acceptance and an original-bound Receipt. The runnable entry is
[`examples/ruby_integration.rb`](../examples/ruby_integration.rb), with application
input preparation in [`integration/inputs.rb`](../examples/integration/inputs.rb).
It uses synthetic actors and a SQLite mock processor, without Rails, A2A, external
accounts or real payments. It is an integration demonstrator, **not a production
authorization backend**.

## 1. Run with Docker (1.6.0 baseline) or the published 1.7.0 Gem

Published 1.8.0 supports the same packaged integration CLI on Ruby 4.1 using the exact optional `sqlite3 = 2.12.0` driver. Ruby 3.4/4.0 retain `2.10.2`. The Docker reference and historical outputs below remain pinned to their original versions; 1.8.0's CI evidence is separate. No ledger schema or migration is changed.

The latest stable release is [1.8.0](https://rubygems.org/gems/ap2_mandate_verifier/versions/1.8.0). For a new Gem-only installation, replace both the SDK install and exact-version lookup below with `1.8.0`; on Ruby 4.1 replace `sqlite3 2.10.2` with `2.12.0` in the install command. The detailed commands and observed output are retained as their 1.7.0 baseline. See [1.8.0 publication and verification](https://github.com/cuichangquan/ap2-mandate-verifier/releases/tag/v1.8.0).

Prerequisite: an existing Docker installation. No Ruby or SQLite installation on
the host is needed. From a fresh repository checkout:

```sh
git clone https://github.com/cuichangquan/ap2-mandate-verifier.git
cd ap2-mandate-verifier
docker build -f examples/integration/Dockerfile -t ap2-ruby-integration .
docker volume create ap2-ruby-integration-state
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration init /state/happy
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration run /state/happy success
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration inspect /state/happy
```

Build downloads Ruby/dependencies; the sample runs without networking. The image
uses Ruby 4.0.9, published `ap2_mandate_verifier = 1.6.0` and optional
`sqlite3 = 2.10.2`. The new example source comes from this checkout, **not from the
published 1.6.0 Gem archive**. Verify the installed SDK path/version independently:

```sh
docker run --rm --network none --entrypoint ruby ap2-ruby-integration -rap2_mandate_verifier -e 's = Gem.loaded_specs.fetch("ap2_mandate_verifier"); puts "gem=#{s.version}; path=#{s.full_gem_path}"'
```

The SDK path must be the installed Gem directory, not this repository's `lib`.
Do not add `-Ilib` or set `RUBYLIB` when claiming a published-Gem run. Existing
`conditional_checkout.rb`, `payment.rb` and `payment_acceptance.rb` are already
Gem-only examples. Follow the [Quick Start](https://github.com/cuichangquan/ap2-mandate-verifier/blob/main/docs/QUICK_START.md) to locate them.
The CLI and its helper files are now included in **published 1.7.0**. Installing
public 1.6.0 alone does not supply this CLI. The Docker route above intentionally
retains public 1.6.0 plus repository example source; it is not a Gem-only 1.7.0 run.
See the [original CLI publication record (1.6.1)](POST_RELEASE_161.md).

In an existing isolated Ruby environment (MRI 3.4.12 or 4.0.9), install the exact
public version and SQLite driver below. SQLite is optional for the SDK but required
by this durable sample. No repository is needed to run the packaged CLI:

```sh
gem install ap2_mandate_verifier --version 1.7.0 --no-document
gem install sqlite3 --version 2.10.2 --no-document
AP2_GEM_DIR="$(ruby -e 'puts Gem::Specification.find_by_name("ap2_mandate_verifier", "1.7.0").full_gem_path')"
test -f "$AP2_GEM_DIR/examples/ruby_integration.rb"
ruby "$AP2_GEM_DIR/examples/ruby_integration.rb" init /tmp/ap2-integration-new
ruby "$AP2_GEM_DIR/examples/ruby_integration.rb" run /tmp/ap2-integration-new success
```

The `test` is a packaging check, not a fallback to another source. Use a new
destination; do not remove an old state directory to make `init` succeed.
Do not add a repository source overlay. The commands below continue to show the
Docker/baseline route; for Gem-only 1.7.0, invoke the same subcommands using
`ruby "$AP2_GEM_DIR/examples/ruby_integration.rb"` and a persistent local state path.

All example time is virtual: the initial epoch is **1,800,000,000**, never the
wall clock. Mandate/challenge expiry is +60 seconds; the delayed Receipt uses
+120 seconds within a separately pinned Receipt window. Re-running in a later
calendar year does not unexpectedly expire the happy path. Production must use
an independent current trusted clock. Each command selects its scenario time
independently: `run`/`retry` use the initial epoch and `recover` uses +120.
Commands do not advance a persistent clock. Retries shown after recovery model
still-valid retransmission, not acceptance after expiry; use lookup/reconciliation
for an actually expired original Mandate. The new CLI is validated on Linux
Docker; broader SDK platform coverage does not certify this sample on native Windows.

Expected happy-path meaning: acceptance produces the first Ticket; fresh `start`
allows one mock dispatch; the authenticated Success Receipt finalizes
`receipt_success`. The persisted mock execution count is **1**. This is not proof
of real settlement. `inspect` exposes a safe summary, not raw signing material.

## 2. Actually terminate, then recover in another process

Use a different directory for each independent synthetic scenario. `init` refuses
an existing directory. All other commands require the existing `app.json`,
`acceptance.sqlite3` and `processor.sqlite3`; they never repair loss by bootstrap.

```sh
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration init /state/crash
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration run /state/crash crash-after-charge
# Expected exit status: 75. The original Ruby process has ended.
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration recover /state/crash
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration inspect /state/crash
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration retry /state/crash
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration retry /state/crash resigned
docker run --rm --network none -v ap2-ruby-integration-state:/state ap2-ruby-integration inspect /state/crash
```

Run the recovery command even though the crash command is deliberately nonzero;
do not join them with `&&`. Each `docker run` launches a separate Ruby process.
The named volume survives `--rm`. Before recovery the SDK record is `pending`
and the durable mock has one execution/result. Recovery looks up the original
processor key, verifies its signed original-bound Receipt, and reaches
`receipt_success` without dispatch. Both retries return the original record with
**no Ticket**; the durable mock count stays **1**. A re-signature is not a new
business occurrence and does not replace the first signed bytes.

The older [`payment_acceptance.rb`](../examples/payment_acceptance.rb) opens a
second Store in the **same Ruby process**, retaining an in-memory mock result.
It teaches the coordinator API but does not demonstrate process restart or a
persisted processor result. Read this CLI first for restart integration, then the
older example for the smaller API-focused comparison.

## 3. Where application inputs come from

Never derive trusted approval, order or keys from received Mandate assertions.
The synthetic bootstrap supplies both sides only to make this example standalone.

| Input | Application owner / independent source | What to retain and recheck |
| --- | --- | --- |
| Approval and purchase conditions | Authenticated buyer consent / protected approval backend | Approved candidates, quantities, amounts, currency, allowed payment instrument and exact grant; current active/revoked status |
| Canonical order | Merchant order DB | Tenant, buyer/account, order ID/version, merchant, audience, exact Checkout and expected totals; current order before start |
| Current trust | Protected issuer/Agent/merchant registry | Identity, purpose, key selector, public key, activity, validity and policy version; reload current registry, never trust a JWT header as authority |
| Challenge | Host challenge/nonce service | Saved `InputBuilder.prepare` record, bindings, nonce, audience and expiry; `restore` against fresh inputs, with atomic current consumption in production |
| Expected Payment | Approved order and payment choice | Amount, currency, payee, instrument and Checkout binding, independent of incoming Payment |
| Stable business scope | Authenticated application workflow | Tenant, merchant, operation, approval, occurrence and order IDs; preserve across every retry/restart |
| Original signed wires | First successfully reserved attempt | Exact Checkout/Open/Closed bytes and Receipt reference, never regenerated for recovery |
| Processor identity/result | Acceptance record and processor | Original processor key plus durable query/result data; never allocate a replacement key on timeout |
| Receipt context | Protected enrollment / processor contract | Pinned issuer, public key, expected payment ID, original Closed reference and independent time window |

`InputBuilder.prepare` creates the saved challenge. At verification/start the
example reloads the protected fixture records, selects trust, calls `restore`
and `inputs`, then passes complete raw verification inputs to the existing SDK.
`Payment.present` restores the saved Payment bytes before verification; it does
not authenticate them. Restoring a record or loading a stored Result/Evidence is **not current
verification**. The coordinator verifies again; the real application must also
recheck authoritative current authorization and consume nonce/order state atomically.

The private directory (0700) and `app.json` (0600) hold synthetic signing keys,
trusted application inputs, saved challenge and exact first wires. The two SQLite
files hold the acceptance ledger and mock processor results. Protect and retain
the entire state set; do not commit it, print it, or share it as logs. The example
prints no private keys, reusable signed wires, nonce or Ticket values. Production
needs secret storage, access control, retention, encryption and backup policy.

The CLI prints one JSON summary per completed command. For example, the happy
path includes these fields (runtime metadata is omitted here):

```json
{"event":"finished","sdk_state":"receipt_success","ticket":false,"mock_dispatches":1,"receipt_authentic":true,"reported_outcome":"Success"}
```

`ticket` is only a boolean, never the capability. `sdk_version`, `sdk_load`,
`ruby` and `fixture_clock` identify the runtime. The Docker/public route reports
`1.6.0`, `installed_gem`, `4.0.9` and `1800000000`; the published 1.7.0 bundled CLI
reports `sdk_version: 1.7.0` and the Ruby version actually used. Crash output carries
`simulated_process_exit: 75`. Missing query results report
`event: operator_reconciliation_required` and `result: unknown`; the SDK may
still say `pending`. That distinction does not authorize dispatch.

## 4. State transitions and recovery decisions

```text
protected approval + raw verification
  -> reserved (first caller receives opaque Ticket)
       -> fresh start + fenced CAS -> processing (lookup reports pending)
       |                               -> receipt_success
       |                               -> receipt_error
       |                               -> unknown -> verified reconciliation -> receipt_success/error
       -> invalid current inputs: no dispatch

retry / re-sign / process restart -> lookup original record; no new Ticket
missing/corrupt storage -> stop; never initialize a replacement ledger
```

`reserved` and `processing` are internal phases; a later lookup/retry reports
`pending` for an unfinished record. Only the original opaque Ticket can attempt
fresh `start`. Losing that capability in a process crash does not mint another.

For each row below, run `init /state/NAME`, then `run /state/NAME SCENARIO`, using
the same Docker command prefix above. Run `recover /state/NAME` and `inspect`
afterwards. A scenario directory is one protected synthetic occurrence, not a
way to allocate new authority for a retry.

| Scenario | Expected durable state / mock count | Safe next step |
| --- | --- | --- |
| `success` | `receipt_success` / 1 | Read final original outcome; no dispatch on retry |
| `error` | `receipt_error` / 1 | Authentic reported Error; not proof of no charge, no automatic retry |
| `pause-before-start` | Same-process reopen retains Ticket; completes / 1 | Fresh current inputs permit start; this is not a crash recovery |
| `expired-before-start` | No start / 0; reservation remains unfinished | Stop on expired challenge/Mandate; no replacement Ticket or automatic release |
| `crash-before-start` | Exit 75; `pending` / 0 | New process can inspect, but lost Ticket cannot be restored; operator reconciliation |
| `crash-after-start` | Exit 75; `pending` / 0 | No Receipt; preserve pending, even if mock count is zero |
| `crash-after-charge` | Exit 75; `pending` / 1, stored signed Receipt | `recover` reaches `receipt_success` / 1 without another dispatch |
| `unknown` | `unknown` / 1, no Receipt | Recovery preserves unknown; query original key and escalate unresolved outcome |
| `delayed` | `unknown` / 1 with later Receipt | `recover` at +120 verifies original Receipt window and reaches `receipt_success` / 1 |

Zero observed calls, missing Receipt, elapsed time, `pending`, `unknown`, or an
authentic Error Receipt never authorize a new payment or release the occurrence.
The mock records its effect and result in one local transaction; this **does not
prove distributed exactly-once behavior** for a real processor.

## 5. Replace the fixtures before production

1. Replace synthetic approval and keys with authenticated consent, protected
   issuance and a current trust registry. Replace JSON order records with the
   authoritative order service. Do not enroll a grant from an incoming flag.
2. Integrate current grant, order, nonce and occurrence checks with the same
   authoritative reservation/start CAS. A fixture snapshot and a check in one DB
   followed by a CAS in another do not prove production authorization atomicity.
3. Replace the mock with a PSP adapter whose idempotency/query contract is known.
   Retain the first processor key and original signed wires. Persist outcomes
   without logging reusable material. Use a trusted current clock, not this fixture.
4. Automate only read/query plus authenticated original-bound reconciliation when
   the result is available. Verify Receipt signature, issuer, payment ID, original
   reference and Receipt window. A valid signature with a different reference is
   rejected; never attach that Receipt to a re-signed replacement instruction.
5. Escalate lost Ticket, missing result, storage loss/corruption, rollback, trust
   rotation or conflicting evidence to the application operator. Stop dispatch,
   reconcile the original transaction with the PSP, and follow an explicit
   business recovery policy. Do not delete the ledger or manufacture a new ID.

Keep five questions separate: **Was the Mandate verified? Does the application
currently authorize execution? Did the processor execute? Is the Receipt
authentic? What result does it report?** A Success report alone is not settlement
proof. [Payment acceptance](PAYMENT_ACCEPTANCE.md) defines the API/storage
contract and remaining durability limits.

## 6. Receipts from another SDK: preserve the original transaction

The scoped 1.x verifier binds a Payment Receipt to the exact final Closed
SD-JWT wire (including its trailing `~` and any disclosures), not just the
compact JWT. The pinned AP2 v0.2.0 specification describes the `sd_hash`
calculation. The processor example in the official Python SDK instead hashes
`MandateClient.get_closed_mandate_jwt(chain)` without disclosures or `~`.
[Issue #405](https://github.com/google-agentic-commerce/AP2/issues/405) /
[PR #406](https://github.com/google-agentic-commerce/AP2/pull/406) discuss this;
the proposed change is not the adopted baseline. The Python A2A processor sample
returns an unsigned model in a DataPart; the signed MCP sample uses the same
reference calculation. Our tests use signed synthetic claims with a controlled
issuer, ID and time, not drop-in A2A/MCP sample execution. Error is an additional
helper test, not that sample's literal Success-only output. The checkout test already
covers the corresponding Checkout Receipt boundary.

| Same synthetic Receipt issuer/key/time/ID and outcome | Expected Ruby result |
| --- | --- |
| Reference = SHA-256/base64url of original final Closed SD-JWT | Verified; reported Success/Error preserved |
| Only reference changed to hash of the final compact JWT | Rejected, neither reported Success nor Error |
| Authentic Receipt for a separate signed Checkout/Payment and payment ID | Verified against its own context, rejected against the first |

`receipt_reference_mismatch` is not proof that the sender used the compact-JWT
method: issuer and payment-ID mismatches use the same reason. Compare the
saved exact wire, trusted issuer/key, expected payment ID and receipt window;
ask the issuer to confirm its reference construction. The Python generated
Receipt model's default serialization can also include null optional fields;
do not confuse a profile-shape failure with a reference failure. Keep verification
strict, do not normalize/re-sign the original or automatically try the other
hash. Query the **original saved processor key**, not a value supplied by the
Receipt, and preserve unresolved state if that authenticated query is unavailable.
Do not print raw signed wires, keys, IDs, hashes or processor responses into
application logs. See [Payment diagnostics](DIAGNOSTICS.md).

### Repeatable reference comparison

From the updated source checkout with the pinned dependencies (including the optional
sqlite3 2.10.2 test driver) and supported Ruby 3.4.12/3.4.13 or 4.0.9/4.0.10:

```sh
out=$(mktemp -d)
PAYMENT_EXPORT="$out/ruby.json" ruby -Ilib test/payment_test.rb
ruby -Ilib test/ruby_integration_test.rb
```

The Ruby test's signed compact-JWT comparison is a **local reproduction** of
the algorithm, not execution of the Python sample. For the real SDK helper
comparison, mount the official AP2 source at `/official`, pin it to
`b4587ac1d055888a73b4b21750973cffba961793` (v0.2.0), use an isolated Python
3.11+ environment with its declared dependencies and jsonschema installed,
and give both offline containers access to the temporary synthetic output:

```sh
# Python environment (repository mounted, SDK at /official)
PYTHONPATH=/official/code/sdk/python python test/payment_interop.py "$out/ruby.json" "$out/python.json"
# Ruby environment
ruby -Ilib test/payment_interop_driver.rb "$out/python.json"
```

The Python fixture computes the actual reference with the published SDK
helper, signs the paired claims with fresh synthetic ES256 keys and independently
checks signatures. The Ruby driver verifies the Direct, conditional and separate
transaction Mandates through their Checkout contexts, and checks all four
mode/outcome combinations for reference mismatch, model serialization (alone
and combined with the sample reference) and separate transaction rejection. This does not run the network processor sample
or perform settlement. Remove the temporary fixture output when done.
The runtime and reference algorithm are unchanged. Ordinary Payment compares
approved payment instruments as whole objects, including type, and rejects
unknown fields; the tests cover signed same-ID/different-type and extra-field
variants. No proposal-specific instrument extension is accepted by this change.

## 7. Success is not proof of the amount actually settled

The Payment Receipt schema contains no settled amount or currency. The new
source companion uses one approved 300 USD **minor-unit** Payment, one authentic
Success Receipt, and several independent mock read-only PSP query responses.
Run the script from the updated checkout using a clean Ruby 3.4/4.0
environment containing the public Gem 1.7.0:

```sh
gem install ap2_mandate_verifier -v 1.7.0
ruby examples/integration/payment_receipt_settlement.rb
# From the source checkout instead of the installed Gem:
ruby -Ilib examples/integration/payment_receipt_settlement.rb
```

The companion requires updated source (not shipped in the existing public
archive); the unmodified public Gem can verify the same fixture. The existing
published-guide CI lane remains pinned to 1.6.0; 1.7.0 is verified separately. JSON reports
`sdk_load` and `sdk_version` so the actual route is visible. In every row
`verified=true` and `payment_succeeded=true` report the **same authentic
Success Receipt**. The independent Host judgment `app_settlement` varies:

| Independent mock query response | Host judgment |
| --- | --- |
| Original payment settled, 300 USD minor units | `match` |
| Original payment settled, 350 USD minor units or 300 EUR minor units | `mismatch` |
| Unavailable, different payment ID, pending, or noninteger amount | `hold` |

The expected amount and currency are in the protected order, not taken from
a Receipt. The mock ledger literals are independent of those expectations.
Neither mismatch nor hold can complete a transaction or authorize payment
redispatch; requery the original protected key and escalate where necessary.
No real processor is contacted and there is no dispatch operation in this example.

### Local verification record (2026-12-26)

Base main `231057907902489d5a3b06ef96a066c4dc28b4e0` plus the tests and
example on this checkout; Linux arm64 Docker, runtime networking disabled.
The pinned official SDK source above was used with Python 3.11.2 and
cryptography 46.0.5, jwcrypto 1.5.6, pydantic 2.12.5, sd-jwt 0.10.4 and
jsonschema 4.26.0. The relevant upstream source files are unchanged at
AP2 main `e1ea56db72a6385bce3e5c1112b3a56ce60acb43` (source comparison).
The public 1.7.0 archive (208,384 bytes; SHA-256
`2a3da0706313fd6ef6bf05dd0aed2f05899a5690b42568b3ebd814b41ad17140`)
was installed separately in clean containers with the pinned Ruby dependencies.

| Ruby | Load route | Payment | Integration | Actual SDK interop driver | Settlement example |
| --- | --- | --- | --- | --- | --- | --- |
| 3.4.13 | Source | PASS 179 assertions | PASS 456 checks, 94 processes | PASS | PASS 7 rows |
| 4.0.10 | Source | PASS 179 assertions | PASS 456 checks, 94 processes | PASS | PASS 7 rows |
| 3.4.13 | Public 1.7.0 | PASS 179 assertions | PASS 537 checks, 94 processes | PASS | PASS 7 rows |
| 4.0.10 | Public 1.7.0 | PASS 179 assertions | PASS 537 checks, 94 processes | PASS | PASS 7 rows |

Each Python lane generated signed fixtures from the Ruby source export; both
source and installed-Gem drivers verified the same Python output for each
Ruby version. All four clean reference/outcome combinations were accepted,
all 20 distinct negative checks (five per mode/outcome) rejected with the
expected diagnostic category and no reported outcome, and the separate
transaction passed only in its own context. At the time of this record, the local test was separate from CI, which did
not yet invoke the Python interop script.
No actual PSP or real Issuer connection was attempted. The findings do not
require a Gem release or a compatibility fallback.


### Continuous official SDK regression

For relevant product PRs, the existing Merchant source and package workflow
runs the actual pinned AP2 SDK in each Linux amd64 Ruby 3.4.13 and 4.0.10
source job. Its test-only Docker image layers Python 3.11.18 (bookworm) onto
the existing Ruby CI image. The official source is detached at the exact AP2
v0.2.0 commit above; imported dependencies must match the fixed version and wheel hashes
in `.github/interop-python-requirements.lock`. The build accepts only public PyPI wheels matching those hashes. That file is a
runtime subset, not a recreation of the full upstream lock or its private registry.

`scripts/check_official_interop.sh` drives the existing merchant, buyer,
conditional, multi-item, selective Checkout/Payment, PISP/date policy, recurring,
long-payment and direct/conditional Payment tests. They exercise the real SDK,
including the explicit reference/model-shape disagreements and independent negative
controls described above. CI invokes them inside a resource-bounded Docker
container with networking disabled, source and SDK mounts read-only and no live
Issuer, PSP or payment. Assertion or dependency failures fail the job; there is
no acceptance fallback. This is a **source** interoperability lane; the normal
candidate-package and previously pinned published-Gem jobs remain separate.
The 2026-12-26 published 1.7.0 record above is a separate local result.

To reproduce the source interop lane with an already available Docker host
(use a fresh temporary SDK checkout):

```sh
set -eu
sdk=$(mktemp -d /tmp/ap2-official.XXXXXX)
pin=b4587ac1d055888a73b4b21750973cffba961793
git init "$sdk"
git -C "$sdk" fetch --depth=1 --no-tags https://github.com/google-agentic-commerce/AP2.git "$pin"
git -C "$sdk" checkout --detach FETCH_HEAD
test "$(git -C "$sdk" rev-parse HEAD)" = "$pin"
stamp=$(basename "$sdk" | tr '[:upper:]' '[:lower:]')
for ruby_version in 3.4.13 4.0.10; do
  ruby_image="ap2-merchant-ci:$stamp-$ruby_version"
  interop_image="ap2-official-interop:$stamp-$ruby_version"
  docker build --build-arg RUBY_VERSION="$ruby_version" -t "$ruby_image" \
    -f .github/merchant-ci.Dockerfile .github
  docker build --build-arg RUBY_IMAGE="$ruby_image" -t "$interop_image" \
    -f .github/interop-ci.Dockerfile .github
  docker run --rm --network=none --cpus=2 --memory=768m --pids-limit=128 \
    --cap-drop=ALL --security-opt=no-new-privileges --read-only \
    --tmpfs /tmp:rw,nosuid,nodev,size=64m -e HOME=/tmp \
    -v "$PWD:/src:ro" -v "$sdk:/official:ro" \
    "$interop_image" timeout 300 sh scripts/check_official_interop.sh
done
# Remove only this SDK checkout and the four test-owned image tags when done.
```

### Published 1.7.1: execution validity metadata

For conditional/selective Payment, the returned execution deadline also
includes the already verified Payment key-binding proof freshness end. Start
still re-verifies the full current context. Direct, Long, and receipt
reconciliation contracts remain unchanged; the historical published-Gem test
records above identify their own exact artifacts. The 1.7.1 archive was tested as the identical candidate on Ruby 3.4.13 and 4.0.10 before publication; downloading the published Gem confirmed its 217,600-byte size and SHA-256 `f38ae84d187ace432dacb2427f4d32e685230ad659070b2c7b8103b1808d6714`. See [CI](https://github.com/cuichangquan/ap2-mandate-verifier/actions/runs/52092025906/attempts/2) and [release](https://github.com/cuichangquan/ap2-mandate-verifier/releases/tag/v1.7.1). The native published-Gem lanes are still 1.6.0; real Issuer and processor integration are not claimed.
