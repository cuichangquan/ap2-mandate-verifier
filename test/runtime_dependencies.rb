# frozen_string_literal: true
# Test preflight only: use normal RubyGems activation, never source-path substitutes.
abort "unsupported test MRI" unless RUBY_ENGINE == "ruby" && %w[3.4.12 3.4.13 4.0.9 4.0.10 4.1.0].include?(RUBY_VERSION)
pins = {"openssl"=>"4.0.2", "digest"=>"3.2.1", "base64"=>"0.3.0",
        "json"=>"2.19.9", "jwt"=>"3.3.0"}
# Activate the full exact set before requiring any library: JWT may load
# the Ruby 4.1 default OpenSSL indirectly if its exact version is not active.
pins.each { |name, version| gem name, "= #{version}" }
pins.each do |name, version|
  require name
  raise "loaded dependency mismatch: #{name}" unless Gem.loaded_specs.fetch(name).version.to_s == version
end
