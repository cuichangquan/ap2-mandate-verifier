# frozen_string_literal: true
# Native candidate validation: same archive and source manifest as Linux.
# Keep the old published-1.6.0 checks in their original separate script.
raise "Ruby load path injection" unless ENV.fetch("RUBYLIB", "").empty? && ENV.fetch("RUBYOPT", "").empty?
require_relative "../test/runtime_dependencies"
require "rubygems/package"
require "tmpdir"
require "rbconfig"
require "open3"
require "ap2_mandate_verifier"

module NativeCandidateAudit
  AUDIT_FILE = File.realpath(__FILE__).freeze
  ROOT = File.realpath(File.expand_path("..", __dir__)).tr("\\", "/")
  RECORD = JSON.parse(File.read(ENV.fetch("AP2_CANDIDATE_RECORD")))
  SPEC = Gem.loaded_specs.fetch("ap2_mandate_verifier")
  INSTALLED = File.realpath(SPEC.full_gem_path).tr("\\", "/")
  EXPECTED = RECORD.fetch("files_sha256")

  def self.loaded!
    paths = $LOADED_FEATURES.select { |p| p.tr("\\", "/").match?(%r{(?:\A|/)ap2_mandate_verifier(?:/|\.rb\z)}) }
    raise "SDK entrypoint absent" unless paths.any? { |p| File.basename(p) == "ap2_mandate_verifier.rb" }
    paths.each do |path|
      actual = File.realpath(path).tr("\\", "/")
      raise "loaded source overlay" unless actual.start_with?(INSTALLED + "/lib/")
      raise "loaded SDK hash" unless Digest::SHA256.file(actual).hexdigest == EXPECTED.fetch(actual.delete_prefix(INSTALLED + "/"))
    end
    raise "Rails loaded" if defined?(Rails) || Gem.loaded_specs.keys.any? { |n| %w[rails railties activerecord].include?(n) }
    paths.size
  end

  def self.run(path, *args)
    output, error, status = Open3.capture3({"AP2_NATIVE_CHILD" => "1", "AP2_INSTALLED" => "1",
      "AP2_GEM_VERSION" => "1.8.0", "AP2_PAYMENT_DIAGNOSTICS_TESTS" => "1"},
      Gem.ruby, "-r", AUDIT_FILE, path, *args)
    puts output
    warn error unless error.empty?
    raise "native candidate check failed: #{File.basename(path)}" unless status.success?
  end
end
A = NativeCandidateAudit
expected_os = ENV.fetch("AP2_NATIVE_OS")
raise "unsupported native target" unless %w[macos windows].include?(expected_os)
raise "wrong exact MRI" unless RUBY_VERSION == ENV.fetch("AP2_NATIVE_RUBY")
raise "Ruby OS mismatch" unless expected_os == "macos" ? RUBY_PLATFORM.include?("darwin") : RUBY_PLATFORM.include?("mingw-ucrt")
expected_cpu = ENV.fetch("AP2_NATIVE_CPU")
actual_cpu = RbConfig::CONFIG.fetch("host_cpu")
raise "Ruby CPU mismatch" unless {"ARM64" => %w[arm64 aarch64], "X64" => %w[x64 x86_64]}.fetch(expected_cpu).include?(actual_cpu)
raise "runner CPU mismatch" unless ENV.fetch("RUNNER_ARCH") == expected_cpu
raise "candidate version" unless A::SPEC.version.to_s == "1.8.0" && A::RECORD.fetch("version") == "1.8.0"
raise "source installation" if A::INSTALLED.start_with?(A::ROOT + "/")
raise "unexpected installed path" unless A::INSTALLED.start_with?(File.realpath(ENV.fetch("GEM_HOME")).tr("\\", "/") + "/")
raise "Rails/SQLite runtime dependency" if A::SPEC.runtime_dependencies.any? { |d| %w[rails railties activerecord sqlite3].include?(d.name) }
raise "candidate payload audit" unless A::RECORD.fetch("source_archive_installed_all_files_match") == true &&
  A::RECORD.fetch("packaged_readme_relative_links_match") == true
A.loaded!
at_exit { A.loaded! }
if ENV["AP2_NATIVE_CHILD"] != "1"
  artifact = ENV.fetch("AP2_CANDIDATE_GEM")
  sha = ENV.fetch("AP2_CANDIDATE_SHA")
  raise "candidate SHA" unless Digest::SHA256.file(artifact).hexdigest == sha && A::RECORD.fetch("artifact_sha256") == sha
  raise "candidate bytes" unless File.size(artifact) == A::RECORD.fetch("artifact_bytes")
  pkg = Gem::Package.new(artifact)
  pkg.verify
  raise "candidate package name/version" unless pkg.spec.name == A::SPEC.name && pkg.spec.version == A::SPEC.version &&
    pkg.contents.sort == A::EXPECTED.keys.sort
  # Recheck all installed files in each phase (not merely the initially loaded
  # closure). The existing package auditor also compared them to the source.
  A::EXPECTED.each do |name, hash|
    raise "candidate payload mismatch: #{name}" unless Digest::SHA256.file(File.join(A::INSTALLED, name)).hexdigest == hash
  end
  extensions = $LOADED_FEATURES.select { |p| p.match?(%r{/(?:openssl|digest|sha2|parser)\.(?:so|bundle|dll)\z}) }
  puts JSON.pretty_generate(artifact_kind: "candidate", version: A::SPEC.version.to_s,
    sha256: sha, payload_files_verified: A::EXPECTED.size, loaded_sdk_files_verified: A.loaded!,
    ruby: RUBY_DESCRIPTION, platform: RUBY_PLATFORM, runner_os: ENV.fetch("RUNNER_OS"), runner_arch: ENV.fetch("RUNNER_ARCH"),
    dependencies: %w[json jwt base64 openssl digest].to_h { |n| [n, Gem.loaded_specs.fetch(n).version.to_s] },
    compiled_openssl: OpenSSL::OPENSSL_VERSION, loaded_openssl: OpenSSL::OPENSSL_LIBRARY_VERSION,
    native_extensions_sha256: extensions.to_h { |p| [p, Digest::SHA256.file(p).hexdigest] },
    rails_loaded: false, source_overlay: false)
  Dir.mktmpdir("ap2-native-candidate") do |dir|
    Dir.chdir(dir) do
      case ARGV.fetch(0)
      when "core"
        raise "SQLite unexpectedly installed" unless Gem::Specification.find_all_by_name("sqlite3").empty?
        raise "SQLite loaded" if defined?(SQLite3)
        %w[conditional_checkout payment selective_payment selective_checkout selective_checkout_payment payment_policy long_payment].each do |name|
          A.run(File.join(A::INSTALLED, "examples", "#{name}.rb"))
        end
        A.run(File.join(A::ROOT, "test", "merchant_installed_test.rb"),
          File.join(A::ROOT, "examples", "input_builder", "signed_wires.json"))
        %w[payment selective_payment selective_checkout payment_policy long_payment payment_constraint_regression].each do |name|
          A.run(File.join(A::ROOT, "test", "#{name}_test.rb"))
        end
        puts "PASS native candidate core, installed examples and regression; no Rails/SQLite"
      when "persistence"
        wanted = ENV.fetch("AP2_CANDIDATE_SQLITE_VERSION")
        gem "sqlite3", "= #{wanted}"
        require "sqlite3"
        sqlite = Gem.loaded_specs.fetch("sqlite3")
        raise "SQLite version/platform" unless SQLite3::VERSION == wanted && sqlite.platform.to_s == ENV.fetch("AP2_SQLITE_PLATFORM") &&
          A::SPEC.runtime_dependencies.none? { |d| d.name == "sqlite3" }
        puts JSON.pretty_generate(sqlite_version: SQLite3::VERSION, sqlite_platform: sqlite.platform.to_s,
          sqlite_library_version: SQLite3::SQLITE_VERSION)
        %w[payment_acceptance recurring_acceptance long_payment_acceptance payment_revocation_host].each do |name|
          A.run(File.join(A::ROOT, "test", "#{name}_test.rb"))
        end
        if expected_os == "macos"
          A.run(File.join(A::ROOT, "test", "payment_acceptance_restart_test.rb"))
        else
          puts "NOT_RUN native fork-only restart test (platform has no fork); Linux candidate gate runs it"
        end
        puts "PASS native candidate optional SQLite acceptance, state and revocation regression"
      else
        raise "unknown candidate check mode"
      end
    end
  end
end
