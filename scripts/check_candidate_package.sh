#!/bin/sh
# Run in an isolated Linux container against the one verified candidate archive.
set -eu
# Candidate-only API assertions are mandatory here; published 1.6.0 runs keep the legacy suite.
export AP2_PAYMENT_DIAGNOSTICS_TESTS=1
# Candidate expectation is independent of the public 1.6.0 baseline jobs.
export AP2_GEM_VERSION=1.8.0
source_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
out_dir=${1:?output directory required}
artifact=${2:?absolute candidate Gem path required}
mkdir -p "$out_dir"
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT HUP INT TERM
cd "$source_dir"
# Dependencies were installed through ordinary RubyGems during container setup.
# --local disables acquisition; this does not replace dependency resolution.
dependency_path=$(ruby -e 'puts Gem.path.join(File::PATH_SEPARATOR)')
GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" \
  gem install --local --no-document "$artifact" > "$out_dir/install.log" 2>&1
ruby -r "$source_dir/test/runtime_dependencies.rb" test/package_contents_audit.rb "$artifact" "$work_dir/extracted" "$work_dir/installed/gems/ap2_mandate_verifier-$AP2_GEM_VERSION" > "$out_dir/package.json"
mkdir "$work_dir/detached"
cd "$work_dir/detached"
GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" \
  ruby "$source_dir/test/packaged_gem_test.rb" \
    "$source_dir/research/stage15/results/R3/INPUTS.json" \
    "$source_dir/research/stage15_linux/EXPECTED.json" \
    "$out_dir/package.json" "$source_dir" > "$out_dir/installed.json"
cat "$out_dir/install.log"

GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" AP2_INSTALLED=1 \
  ruby "$source_dir/test/diagnostic_test.rb" > "$out_dir/diagnostic.log"
for scenario in valid tampered expired missing_currency wrong_total_type unknown_order_field unsupported_saved_format; do
  GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" \
    ruby "$source_dir/examples/input_builder.rb" "$scenario" >> "$out_dir/examples.log"
done
GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" \
  ruby "$source_dir/test/merchant_installed_test.rb" "$source_dir/examples/input_builder/signed_wires.json" > "$out_dir/merchant-installed.json"
GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" \
  ruby "$source_dir/examples/multi_item_checkout.rb" > "$out_dir/multi-item-installed.log"
cat "$out_dir/multi-item-installed.log"
GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" \
  ruby "$source_dir/examples/direct_checkout.rb" > "$out_dir/direct-installed.log"
cat "$out_dir/direct-installed.log"
GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" \
  ruby "$work_dir/installed/gems/ap2_mandate_verifier-$AP2_GEM_VERSION/examples/conditional_checkout.rb" > "$out_dir/conditional-installed.log"
cat "$out_dir/conditional-installed.log"
GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" AP2_INSTALLED=1 \
  ruby -r "$source_dir/test/runtime_dependencies.rb" "$source_dir/test/conditional_checkout_test.rb" > "$out_dir/conditional-installed-tests.log"
cat "$out_dir/conditional-installed-tests.log"

GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" \
  ruby "$work_dir/installed/gems/ap2_mandate_verifier-$AP2_GEM_VERSION/examples/payment.rb" > "$out_dir/payment-installed.log"
cat "$out_dir/payment-installed.log"
GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" AP2_INSTALLED=1 \
  ruby -r "$source_dir/test/runtime_dependencies.rb" "$source_dir/test/payment_test.rb" > "$out_dir/payment-installed-tests.log"
cat "$out_dir/payment-installed-tests.log"

GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" \
  ruby "$work_dir/installed/gems/ap2_mandate_verifier-$AP2_GEM_VERSION/examples/selective_payment.rb" > "$out_dir/selective-payment-installed.log"
cat "$out_dir/selective-payment-installed.log"
GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" AP2_INSTALLED=1 \
  ruby -r "$source_dir/test/runtime_dependencies.rb" "$source_dir/test/selective_payment_test.rb" > "$out_dir/selective-payment-installed-tests.log"
cat "$out_dir/selective-payment-installed-tests.log"

for example in selective_checkout selective_checkout_payment; do
  GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" \
    ruby "$work_dir/installed/gems/ap2_mandate_verifier-$AP2_GEM_VERSION/examples/${example}.rb" > "$out_dir/${example}-installed.log"
  cat "$out_dir/${example}-installed.log"
done
GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" AP2_INSTALLED=1 \
  ruby -r "$source_dir/test/runtime_dependencies.rb" "$source_dir/test/selective_checkout_test.rb" > "$out_dir/selective-checkout-installed-tests.log"
cat "$out_dir/selective-checkout-installed-tests.log"

GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" \
  ruby "$work_dir/installed/gems/ap2_mandate_verifier-$AP2_GEM_VERSION/examples/payment_policy.rb" > "$out_dir/payment-policy-installed.log"
cat "$out_dir/payment-policy-installed.log"
GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" AP2_INSTALLED=1 \
  ruby -r "$source_dir/test/runtime_dependencies.rb" "$source_dir/test/payment_policy_test.rb" > "$out_dir/payment-policy-installed-tests.log"
cat "$out_dir/payment-policy-installed-tests.log"

GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" \
  ruby "$work_dir/installed/gems/ap2_mandate_verifier-$AP2_GEM_VERSION/examples/payment_acceptance.rb" > "$out_dir/payment-acceptance-installed.log"
cat "$out_dir/payment-acceptance-installed.log"
GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" AP2_INSTALLED=1 \
  ruby -r "$source_dir/test/runtime_dependencies.rb" "$source_dir/test/payment_acceptance_test.rb" > "$out_dir/payment-acceptance-installed-tests.log"
cat "$out_dir/payment-acceptance-installed-tests.log"
GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" AP2_INSTALLED=1 AP2_GEM_VERSION="$AP2_GEM_VERSION" \
  ruby "$source_dir/test/replay_process_oracle.rb" > "$out_dir/replay-process-installed.log"
cat "$out_dir/replay-process-installed.log"

GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" \
  ruby "$work_dir/installed/gems/ap2_mandate_verifier-$AP2_GEM_VERSION/examples/recurring_payment.rb" > "$out_dir/recurring-example.log"
cat "$out_dir/recurring-example.log"
for suite in recurring_payment recurring_acceptance; do
  GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" AP2_INSTALLED=1 \
    ruby -r "$source_dir/test/runtime_dependencies.rb" "$source_dir/test/${suite}_test.rb" > "$out_dir/${suite}-installed.log"
  cat "$out_dir/${suite}-installed.log"
done
GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" AP2_INSTALLED=1 AP2_GEM_VERSION="$AP2_GEM_VERSION" \
  ruby "$source_dir/test/recurring_process_oracle.rb" > "$out_dir/recurring-process-installed.log"
cat "$out_dir/recurring-process-installed.log"

for example in long_payment long_payment_acceptance; do
  GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" \
    ruby "$work_dir/installed/gems/ap2_mandate_verifier-$AP2_GEM_VERSION/examples/${example}.rb" > "$out_dir/${example}-example.log"
  cat "$out_dir/${example}-example.log"
done
for suite in long_payment long_payment_acceptance payment_constraint_regression; do
  GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" AP2_INSTALLED=1 \
    ruby -r "$source_dir/test/runtime_dependencies.rb" "$source_dir/test/${suite}_test.rb" > "$out_dir/${suite}-installed.log"
  cat "$out_dir/${suite}-installed.log"
done
GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" AP2_INSTALLED=1 AP2_GEM_VERSION="$AP2_GEM_VERSION" \
  ruby "$source_dir/test/long_payment_process_oracle.rb" > "$out_dir/long-process-installed.log"
cat "$out_dir/long-process-installed.log"

GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" AP2_INSTALLED=1 \
  AP2_EXAMPLES_ROOT="$work_dir/installed/gems/ap2_mandate_verifier-$AP2_GEM_VERSION/examples" \
  ruby "$source_dir/test/ruby_integration_test.rb" > "$out_dir/ruby-integration-installed.log"
cat "$out_dir/ruby-integration-installed.log"

for suite in payment_acceptance_restart payment_revocation_host; do
  GEM_HOME="$work_dir/installed" GEM_PATH="$work_dir/installed:$dependency_path" AP2_INSTALLED=1 \
    ruby -r "$source_dir/test/runtime_dependencies.rb" "$source_dir/test/${suite}_test.rb" > "$out_dir/${suite}-installed.log"
  cat "$out_dir/${suite}-installed.log"
done

# Normal offline Bundler install, with no source path or optional SQLite in
# the Gemfile. Cache the same archive and independently hash-pinned runtime
# dependency archives; Bundler resolves and installs into a fresh bundle path.
mkdir -p "$work_dir/bundle/vendor/cache"
cp "$artifact" "$work_dir/bundle/vendor/cache/ap2_mandate_verifier-$AP2_GEM_VERSION.gem"
ruby -r "$source_dir/test/runtime_dependencies.rb" -r digest -r fileutils -e '
  hashes = File.readlines(ARGV.fetch(0)).map(&:split).to_h.invert
  %w[json jwt base64 openssl digest].each do |name|
    cache = Gem.loaded_specs.fetch(name).cache_file
    expected = hashes.fetch(File.basename(cache))
    abort "Dependency cache hash mismatch: #{name}" unless Digest::SHA256.file(cache).hexdigest == expected
    FileUtils.cp(cache, ARGV.fetch(1))
  end
' "$source_dir/.github/native-gems.sha256" "$work_dir/bundle/vendor/cache"
cat > "$work_dir/bundle/Gemfile" <<'RUBY'
source "https://rubygems.org"
gem "ap2_mandate_verifier", "= 1.8.0"
RUBY
(
  cd "$work_dir/bundle"
  export BUNDLE_GEMFILE="$work_dir/bundle/Gemfile" BUNDLE_APP_CONFIG="$work_dir/bundle/.bundle"
  export BUNDLE_PATH="$work_dir/bundle/install" BUNDLE_DISABLE_SHARED_GEMS=true
  bundle _4.0.20_ install --local
  bundle _4.0.20_ exec ruby -e '
    require "ap2_mandate_verifier"
    abort "unexpected SQLite or Rails" unless Gem::Specification.find_all_by_name("sqlite3").empty? && !defined?(SQLite3) && !defined?(Rails)
  '
  bundle _4.0.20_ exec ruby "$source_dir/test/packaged_gem_test.rb" \
    "$source_dir/research/stage15/results/R3/INPUTS.json" \
    "$source_dir/research/stage15_linux/EXPECTED.json" \
    "$out_dir/package.json" "$source_dir"
) > "$out_dir/bundler-installed.log" 2>&1 || { cat "$out_dir/bundler-installed.log" >&2; exit 1; }
cat "$out_dir/bundler-installed.log"
echo 'PASS offline Bundler install of identical candidate without SQLite'
