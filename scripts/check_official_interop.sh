#!/bin/sh
# Run inside the offline interop image, source and official SDK mounted read-only.
# Synthetic fixtures only; no real Issuer, authorization service or PSP.
set -eu
cd /src
pin=b4587ac1d055888a73b4b21750973cffba961793
test "$(git -c safe.directory=/official -C /official rev-parse HEAD)" = "$pin"
printf 'Official AP2 source: %s\n' "$pin"
export PYTHONPATH=/official/code/sdk/python PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1
export AP2_OFFICIAL_ROOT=/official RUBYLIB=/src/lib AP2_PAYMENT_DIAGNOSTICS_TESTS=1
unset PYTHONOPTIMIZE AP2_INSTALLED AP2_GEM_VERSION
python3.11 - <<'PY'
from pathlib import Path
import sys
from ap2.sdk.sdjwt import sd_jwt
from importlib.metadata import version

assert sys.version_info[:3] == (3, 11, 18)
assert sys.flags.optimize == 0
assert Path(sd_jwt.__file__).resolve().is_relative_to(Path("/official/code/sdk/python"))
for name in ("cryptography", "jwcrypto", "pydantic", "sd-jwt", "jsonschema"):
    print(f"{name}=={version(name)}")
print("Python", sys.version)
PY
ruby -r /src/test/runtime_dependencies.rb -r ap2_mandate_verifier -e '
  actual = File.realpath($LOADED_FEATURES.find { |f| f.end_with?("/ap2_mandate_verifier.rb") })
  abort "expected source route" unless actual == "/src/lib/ap2_mandate_verifier.rb"
  puts "Ruby #{RUBY_VERSION} source route"
'

# The source and SDK tests already exercise real bidirectional signatures,
# hash/schema/constraint checks, and intentionally different rejection policies.
for suite in merchant buyer conditional multi_item selective_checkout selective_payment payment_policy recurring long_payment; do
  printf 'Official SDK interop: %s\n' "$suite"
  python3.11 "test/${suite}_interop.py"
done

# Separate-stage direct/conditional Payment export, actual SDK reference helper
# and full signed Receipt controls. Keep all temporary synthetic wires in /tmp.
out=$(mktemp -d /tmp/ap2-interop.XXXXXX)
trap 'rm -rf "$out"' EXIT
PAYMENT_EXPORT="$out/ruby.json" ruby -Ilib test/payment_test.rb
test -s "$out/ruby.json"
python3.11 test/payment_interop.py "$out/ruby.json" "$out/python.json"
test -s "$out/python.json"
ruby -Ilib test/payment_interop_driver.rb "$out/python.json"
printf '%s\n' 'PASS pinned official AP2 Checkout and Payment interop (Ruby source)'
