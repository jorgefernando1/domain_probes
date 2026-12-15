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

  class Timer < DomainProbes::Probe
    namespace "timer"
    def timed(&) = measure(:timed, &)
    def early = (timed { return 5 }; 9)
    def breaking = timed { break }
    def throwing = catch(:out) { timed { throw :out } }
  end

  def test_measure_emits_on_return_break_and_throw
    %i[early breaking throwing].each do |meth|
      events = DomainProbes::Testing.capture { Timer.new.public_send(meth) }
      assert_equal 1, events.size, "#{meth} should emit exactly one event"
      assert_kind_of Float, events.first.payload[:duration_ms]
      refute events.first.payload.key?(:error), "#{meth} is not an error"
    end
  end

  def test_measure_validates_level_before_running_block
    ran = false
    assert_raises(ArgumentError) { Timer.new.send(:measure, :x, level: :bogus) { ran = true } }
    refute ran
  end

  def test_measure_keeps_business_exception_when_subscriber_fails
    DomainProbes.subscribe(->(_e) { raise "sink down" })
    with_env("RACK_ENV" => "test") do
      error = assert_raises(ArgumentError) { Timer.new.timed { raise ArgumentError, "business" } }
      assert_equal "business", error.message
    end
  end

  def test_measure_rejects_reserved_payload_keys
    %i[duration_ms error].each do |key|
      ran = false
      assert_raises(ArgumentError) { Timer.new.send(:measure, :x, key => 1) { ran = true } }
      refute ran, "#{key} must be rejected before the block runs"
    end
  end

  def test_measure_reports_nearest_named_class_for_anonymous_exceptions
    anonymous = Class.new(ArgumentError)
    events = DomainProbes::Testing.capture do
      assert_raises(anonymous) { Timer.new.timed { raise anonymous, "boom" } }
    end
    assert_equal "ArgumentError", events.first.payload[:error]
  end

  def test_emit_rejects_reserved_event_key
    assert_raises(ArgumentError) { DomainProbes::Testing.capture { Timer.new.send(:emit, :x, event: "hijack") } }
  end

  class Base < DomainProbes::Probe; end
  class Payments < DomainProbes::Probe
    namespace "payment"
  end
  class Refunds < Payments; end
  class Disputes < Payments
    namespace "dispute"
  end
  class DerivedChildProbe < OrderProbe; end

  def test_explicit_namespace_is_inherited_by_subclasses
    assert_equal "payment", Refunds.namespace
    assert_equal "payment", Class.new(Payments).namespace
  end

  def test_subclass_can_override_an_inherited_namespace
    assert_equal "dispute", Disputes.namespace
    assert_equal "payment", Payments.namespace, "the parent is not affected"
  end

  def test_derived_namespace_is_not_inherited
    assert_equal "derived_child", DerivedChildProbe.namespace
    assert_equal "order", OrderProbe.namespace
    assert_equal "base", Base.namespace
  end

  def test_abstract_base_does_not_rename_subclasses
    assert_equal "order", Class.new(Base) { def self.name = "OrderProbe" }.namespace
  end
end
