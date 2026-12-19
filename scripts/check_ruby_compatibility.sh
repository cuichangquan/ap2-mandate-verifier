#!/bin/sh
# Existing suites run separately and sequentially. Output directory must be outside source.
set -eu
# Candidate-only API assertions are mandatory here; published 1.6.0 runs keep the legacy suite.
export AP2_PAYMENT_DIAGNOSTICS_TESTS=1
source_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
out_dir=${1:?output directory required}
mkdir -p "$out_dir"
cd "$source_dir"
# Keep the full log in the local output directory. On failure, publish only the
# suite name, exit code, and safe Ruby source locations/exception classes.
run_logged() {
  label=$1
  log=$2
  shift 2
  # Every invocation ends with its known Ruby entry point.
  for entry do :; done
  if "$@" > "$log" 2>&1; then
    return 0
  else
    code=$?
  fi
  printf 'FAIL: %s (exit %s)\n' "$label" "$code" >&2
  if [ -r "$log" ]; then
    awk -v entry="$entry" -v root="$source_dir/" '
      {
        line = $0
        sub(/^[[:space:]]*from[[:space:]]+/, "", line)
        if (index(line, root) == 1) line = substr(line, length(root) + 1)
        file = line
        sub(/:.*/, "", file)
        if (file != entry && file != "test/runtime_dependencies.rb") next
        tail = substr(line, length(file) + 1)
        if (!match(tail, /^:[0-9]+:/) || RLENGTH > 8) next
        loc = file substr(tail, 1, RLENGTH - 1)
        kind = ""
        if (match(line, / \((ArgumentError|KeyError|LoadError|NameError|NoMethodError|RuntimeError|SyntaxError|TypeError|Timeout::Error)\)$/)) {
          kind = substr(line, RSTART, RLENGTH)
        }
        print loc kind
        if (++shown >= 12) exit
      }
    ' "$log" >&2 || :
  fi
  return "$code"
}

run_logged runtime "$out_dir/runtime.json" ruby scripts/check_runtime.rb
for suite in ruby_requirement input_boundary root_signature root_disclosures purchase_binding scoped_constraints integration_matrix trust_context verify_checkout input_builder diagnostic checkout_receipt multi_constraints multi_profile_context multi_item_integration buyer conditional_checkout payment selective_payment selective_checkout payment_policy payment_acceptance payment_acceptance_restart recurring_payment recurring_acceptance long_payment long_payment_acceptance payment_revocation_host payment_constraint_regression; do
  run_logged "$suite" "$out_dir/${suite}.log" ruby -r "$source_dir/test/runtime_dependencies.rb" "test/${suite}_test.rb"
  cat "$out_dir/${suite}.log"
done
# verify_checkout already executes Host and Evidence suites; never double-count them.

run_logged replay-process-oracle "$out_dir/replay-process-oracle.log" ruby -r "$source_dir/test/runtime_dependencies.rb" test/replay_process_oracle.rb
cat "$out_dir/replay-process-oracle.log"

run_logged recurring-process-oracle "$out_dir/recurring-process-oracle.log" ruby -r "$source_dir/test/runtime_dependencies.rb" test/recurring_process_oracle.rb
cat "$out_dir/recurring-process-oracle.log"

run_logged long-process-oracle "$out_dir/long-process-oracle.log" ruby -r "$source_dir/test/runtime_dependencies.rb" test/long_payment_process_oracle.rb
cat "$out_dir/long-process-oracle.log"

run_logged ruby-integration "$out_dir/ruby-integration.log" ruby -r "$source_dir/test/runtime_dependencies.rb" test/ruby_integration_test.rb
cat "$out_dir/ruby-integration.log"
