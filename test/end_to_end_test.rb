# frozen_string_literal: true

require "test_helper"
require "stringio"
require "json"

class E2EOrderProbe < DomainProbes::Probe
  namespace "order"
  def placing(order_id:, user_id:, &) = with_context(order_id: order_id, user_id: user_id, &)
  def placed(total:) = emit(:placed, total: total)
end

class E2EChargeCardProbe < DomainProbes::Probe
  namespace "charge_card"
  def charged(amount:) = emit(:charged, amount: amount)
  def declined(reason:) = emit(:declined, level: :warn, reason: reason)
end

class E2EChargeCard
  def initialize(probe: E2EChargeCardProbe.new) = @probe = probe

  def call(amount)
    return @probe.declined(reason: "limit") if amount > 100
    @probe.charged(amount: amount)
  end
end

class E2EPlaceOrder
  def initialize(probe: E2EOrderProbe.new, charge_card: E2EChargeCard.new)
    @probe = probe
    @charge_card = charge_card
  end

  def call(order_id:, user_id:, total:)
    @probe.placing(order_id: order_id, user_id: user_id) do
      @charge_card.call(total)
      @probe.placed(total: total)
    end
  end
end

class EndToEndTest < ProbeTest
  def test_step_events_carry_orchestrator_context
    events = DomainProbes::Testing.capture { E2EPlaceOrder.new.call(order_id: 1, user_id: 2, total: 50) }
    assert_equal %w[charge_card.charged order.placed], events.map(&:name)
    events.each { |e| assert_equal({ order_id: 1, user_id: 2 }, e.context) }
    assert_equal({ amount: 50 }, events.first.payload)
    assert_equal({}, DomainProbes::Context.current)
  end

  def test_json_log_lines
    io = StringIO.new
    logger = Logger.new(io, formatter: ->(_s, _t, _p, m) { "#{m}\n" })
    DomainProbes.subscribe(DomainProbes::Subscribers::LoggerSubscriber.new(logger))
    E2EPlaceOrder.new.call(order_id: 1, user_id: 2, total: 150)
    assert_equal [
      '{"event":"charge_card.declined","level":"warn","order_id":1,"user_id":2,"reason":"limit"}',
      '{"event":"order.placed","level":"info","order_id":1,"user_id":2,"total":150}'
    ], io.string.lines.map(&:chomp)
  end

  def test_null_probe_injection
    n = DomainProbes::NullProbe.new
    assert_nil E2EPlaceOrder.new(probe: n, charge_card: E2EChargeCard.new(probe: n)).call(order_id: 1, user_id: 2, total: 1)
  end
end
