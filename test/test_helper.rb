# frozen_string_literal: true

require "minitest/autorun"
require "domain_probes"

class ProbeTest < Minitest::Test
  def setup
    DomainProbes.reset_subscribers!
    DomainProbes.on_error = nil
  end

  def teardown
    DomainProbes.reset_subscribers!
    DomainProbes.on_error = nil
  end

  def with_env(vars)
    old = vars.keys.to_h { |k| [k, ENV[k]] }
    vars.each { |k, v| ENV[k] = v }
    yield
  ensure
    old.each { |k, v| ENV[k] = v }
  end
end
