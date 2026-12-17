require_relative "lib/stampa/client/version"

Gem::Specification.new do |spec|
  spec.name        = "stampa-client"
  spec.version     = Stampa::Client::VERSION
  spec.authors     = [ "xkraty" ]
  spec.summary     = "Render PDFs with Stampa: Stampa.pdf(:invoice, data)."
  spec.description = "The Ruby client for Stampa, transactional PDFs from templates. Plain Ruby, no Rails required, no dependencies."
  spec.homepage    = "https://github.com/xkraty/stampa-client"
  spec.license     = "MIT"
  spec.required_ruby_version = ">= 3.2"

  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir["lib/**/*", "README.md", "LICENSE", "CHANGELOG.md"]
end
