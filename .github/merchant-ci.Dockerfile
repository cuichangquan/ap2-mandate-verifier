ARG RUBY_VERSION=3.4.13
FROM ruby:${RUBY_VERSION}-bookworm
RUN gem install --no-document json:2.19.9 jwt:3.3.0 base64:0.3.0 openssl:4.0.2 digest:3.2.1 bundler:4.0.20
# Optional reference persistence driver: retain 2.10.2 for Ruby 3.4/4.0,
# adopt the exact 4.1-compatible 2.12.0 release for Ruby 4.1 only.
RUN set -eu; \
    case "$(ruby -e 'print RUBY_VERSION')" in \
      3.4.*|4.0.*) version=2.10.2 ;; \
      4.1.*) version=2.12.0 ;; \
      *) exit 1 ;; \
    esac; \
    case "$version/$(uname -m)" in \
      2.10.2/aarch64) platform=aarch64-linux-gnu; expected=e9aea2c2b3476fc875dd8a89313a9a2862818519c0186bfb5b56d6f57bb08d98 ;; \
      2.10.2/x86_64) platform=x86_64-linux-gnu; expected=ca92731ab464df9cae503fa1a439a549e2724f6953c8c05a7769b59366e38f15 ;; \
      2.12.0/aarch64) platform=aarch64-linux-gnu; expected=15f7856beb54b7783e4d601e965531a4bfa3c09b7c21d8e6d42110865bed25e6 ;; \
      2.12.0/x86_64) platform=x86_64-linux-gnu; expected=95c728187866c98ac05ecf1883fac013a9804b6809bc89f34267a3425510515b ;; \
      *) exit 1 ;; \
    esac; \
    curl --fail --silent --show-error --proto '=https' --max-time 60 "https://rubygems.org/downloads/sqlite3-${version}-${platform}.gem" -o /tmp/sqlite3.gem; \
    printf '%s  %s\n' "$expected" /tmp/sqlite3.gem | sha256sum -c -; \
    gem install --local --no-document /tmp/sqlite3.gem; \
    rm /tmp/sqlite3.gem; \
    EXPECTED_SQLITE="$version" ruby -e 'gem "sqlite3", "= #{ENV.fetch("EXPECTED_SQLITE")}"; require "sqlite3"; abort unless SQLite3::VERSION == ENV.fetch("EXPECTED_SQLITE")'
WORKDIR /src
