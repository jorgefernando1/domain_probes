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

  def test_capture_keeps_subscribers_registered_during_the_block
    late = ->(_e) {}
    DomainProbes::Testing.capture { DomainProbes.subscribe(late) }
    assert_includes DomainProbes.subscribers, late
  end

  def test_capture_ignores_emissions_from_unrelated_threads
    seen = []
    DomainProbes.subscribe(->(e) { seen << e.name })
    go, done = Queue.new, Queue.new
    worker = Thread.new { go.pop; P.new.go; done << true }

    events = DomainProbes::Testing.capture do
      P.new.go
      go << true
      done.pop
    end
    worker.join

    assert_equal 1, events.size, "only the capturing fiber's event is recorded"
    assert_equal ["t.go"], seen, "the unrelated thread's event reached the real subscriber"
  end

  def test_capture_records_threads_spawned_inside_the_block
    events = DomainProbes::Testing.capture { Thread.new { P.new.go }.join }
    assert_equal 1, events.size
  end

  def test_thread_that_outlives_capture_goes_back_to_real_subscribers
    seen = []
    DomainProbes.subscribe(->(e) { seen << e.name })
    go, done = Queue.new, Queue.new
    worker = nil
    events = DomainProbes::Testing.capture do
      worker = Thread.new { go.pop; P.new.go; done << true }
    end
    go << true
    done.pop
    worker.join
    assert_empty events
    assert_equal ["t.go"], seen
  end

  def test_nested_capture_restores_outer_recorder
    outer = DomainProbes::Testing.capture do
      inner = DomainProbes::Testing.capture { P.new.go }
      assert_equal 1, inner.size
      P.new.go
    end
    assert_equal 1, outer.size
  end

  def test_null_probe_rejects_what_the_real_probe_rejects
    n = DomainProbes::NullProbe.new
    assert_raises(ArgumentError) { n.with_context(a: [1]) { } }
    assert_raises(ArgumentError) { n.with_context(event: "x") { } }
    assert_raises(ArgumentError) { n.with_context(a: 1) }
  end

  def test_null_probe_does_not_pose_as_an_implicit_conversion
    n = DomainProbes::NullProbe.new
    refute_respond_to n, :to_str
    refute_respond_to n, :to_ary
    refute_respond_to n, :to_hash
    assert_raises(TypeError) { "a" + n }
    assert_equal [n], [n].flatten
    assert_equal({ a: 1 }, { a: 1 }.merge({}))
    assert_equal({ k: 1 }, (->(**kw) { kw }).call(k: 1))
  end
end
