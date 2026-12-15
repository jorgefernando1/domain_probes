# frozen_string_literal: true

require_relative "lib/domain_probes/version"

Gem::Specification.new do |spec|
  spec.name = "domain_probes"
  spec.version = DomainProbes::VERSION
  spec.authors = ["Jorge Fernando Alves Feitoza"]
  spec.summary = "Domain-Oriented Observability probes with automatic context propagation"
  spec.description = "Hand-written domain probes that emit events enriched with an ambient, " \
                     "block-scoped context stored in Fiber storage. Zero runtime dependencies."
  spec.homepage = "https://github.com/jorgefernando1/domain_probes"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"
  spec.files = Dir["lib/**/*.rb"] + %w[README.md GLOSSARY.md LICENSE.txt]
  spec.require_paths = ["lib"]
end
