# frozen_string_literal: true

require "test_helper"

class TestingHelpersTest < ProbeTest
  class P < DomainProbes::Probe
    namespace "t"
    def go = emit(:go)
  end

  def test_capture_returns_events_and_restores_subscribers
    seen = []
    sub = ->(e) { seen << e }
    DomainProbes.subscribe(sub)
    events = DomainProbes::Testing.capture { P.new.go; P.new.go }
    assert_equal %w[t.go t.go], events.map(&:name)
    assert_empty seen
    assert_equal [sub], DomainProbes.subscribers
    P.new.go
    assert_equal 1, seen.size
  end

  def test_capture_restores_on_exception
    sub = ->(_e) {}
    DomainProbes.subscribe(sub)
    assert_raises(RuntimeError) { DomainProbes::Testing.capture { raise "x" } }
    assert_equal [sub], DomainProbes.subscribers
  end

  def test_capture_requires_block
    assert_raises(ArgumentError) { DomainProbes::Testing.capture }
  end

  def test_null_probe
    n = DomainProbes::NullProbe.new
    assert_nil n.emit(:x, a: 1)
    assert_nil n.anything_at_all(1, k: 2)
    assert_equal 5, n.with_context(a: 1) { 5 }
    assert_equal 6, n.measure(:x) { 6 }
    assert_respond_to n, :whatever
    assert_empty DomainProbes::Testing.capture { n.emit(:x) }
  end
end
