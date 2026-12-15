# frozen_string_literal: true

require "test_helper"

class OrderProbe < DomainProbes::Probe
  def placed(total:) = emit(:placed, total: total)
  def slow_thing(&) = measure(:slow, kind: "x", &)
  def loud = emit(:loud, level: :error, reason: "bad")
end

module Billing
  class PaymentGatewayProbe < DomainProbes::Probe
    def hit = emit(:hit)
  end
end

class HTTPClientProbe < DomainProbes::Probe; end

class CustomProbe < DomainProbes::Probe
  namespace "payment"
  def declined = emit(:declined)
end

class ProbeBehaviourTest < ProbeTest
  def test_namespace_derivation
    assert_equal "order", OrderProbe.namespace
    assert_equal "payment_gateway", Billing::PaymentGatewayProbe.namespace
    assert_equal "http_client", HTTPClientProbe.namespace
  end

  def test_namespace_override
    assert_equal "payment", CustomProbe.namespace
    assert_equal "payment.declined", DomainProbes::Testing.capture { CustomProbe.new.declined }.first.name
  end

  def test_anonymous_class_needs_namespace
    klass = Class.new(DomainProbes::Probe)
    assert_raises(ArgumentError) { klass.namespace }
    klass.namespace "anon"
    assert_equal "anon", klass.namespace
  end

  def test_emit_builds_event_with_context_and_payload
    events = DomainProbes::Testing.capture do
      OrderProbe.new.with_context(order_id: 7) { OrderProbe.new.placed(total: 10) }
    end
    e = events.first
    assert_equal "order.placed", e.name
    assert_equal :info, e.level
    assert_equal({ total: 10 }, e.payload)
    assert_equal({ order_id: 7 }, e.context)
    assert_predicate e, :frozen?
  end

  def test_emit_level_and_validation
    assert_equal :error, DomainProbes::Testing.capture { OrderProbe.new.loud }.first.level
    bad = Class.new(DomainProbes::Probe) { namespace "x"; def go = emit(:a, level: :fatal) }
    assert_raises(ArgumentError) { bad.new.go }
  end

  def test_emit_is_private
    assert_raises(NoMethodError) { OrderProbe.new.emit(:x) }
  end

  def test_measure_success
    result = nil
    events = DomainProbes::Testing.capture { result = OrderProbe.new.slow_thing { :value } }
    assert_equal :value, result
    assert_equal 1, events.size
    e = events.first
    assert_equal "order.slow", e.name
    assert_equal "x", e.payload[:kind]
    assert_kind_of Float, e.payload[:duration_ms]
    assert_operator e.payload[:duration_ms], :>=, 0
    refute e.payload.key?(:error)
  end

  def test_measure_error_reraises_and_records_class
    events = DomainProbes::Testing.capture do
      assert_raises(ArgumentError) { OrderProbe.new.slow_thing { raise ArgumentError, "no" } }
    end
    assert_equal 1, events.size
    assert_equal "ArgumentError", events.first.payload[:error]
    assert_kind_of Float, events.first.payload[:duration_ms]
  end

  def test_measure_requires_block
    assert_raises(ArgumentError) { OrderProbe.new.send(:measure, :x) }
  end
end
