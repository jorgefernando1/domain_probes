# frozen_string_literal: true

require "test_helper"

class EventTest < ProbeTest
  def test_immutable_value
    payload = { a: 1 }
    ctx = { b: 2 }
    e = DomainProbes::Event.new(name: "x.y", level: :info, payload: payload, context: ctx)
    payload[:z] = 1
    ctx[:z] = 1
    assert_equal({ a: 1 }, e.payload)
    assert_equal({ b: 2 }, e.context)
    assert_predicate e.payload, :frozen?
    assert_predicate e.context, :frozen?
    assert_predicate e, :frozen?
    assert_kind_of Time, e.timestamp
    assert_raises(FrozenError) { e.payload[:q] = 1 }
  end
end
