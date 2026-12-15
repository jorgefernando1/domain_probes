# frozen_string_literal: true

require "test_helper"

class ContextTest < ProbeTest
  def probe = DomainProbes::Probe.new

  def test_empty_by_default_and_frozen
    assert_equal({}, DomainProbes::Probe.current_context)
    assert_predicate DomainProbes::Probe.current_context, :frozen?
  end

  def test_with_context_sets_and_restores
    probe.with_context(order_id: 1, user_id: 2) do
      assert_equal({ order_id: 1, user_id: 2 }, DomainProbes::Context.current)
    end
    assert_equal({}, DomainProbes::Context.current)
  end

  def test_returns_block_value
    assert_equal :done, probe.with_context(a: 1) { :done }
  end

  def test_nested_merge_and_override
    probe.with_context(a: 1, b: 2) do
      probe.with_context(b: 20, c: 3) do
        assert_equal({ a: 1, b: 20, c: 3 }, DomainProbes::Probe.current_context)
      end
      assert_equal({ a: 1, b: 2 }, DomainProbes::Probe.current_context)
    end
  end

  def test_restored_on_exception
    probe.with_context(a: 1) do
      assert_raises(RuntimeError) { probe.with_context(b: 2) { raise "boom" } }
      assert_equal({ a: 1 }, DomainProbes::Context.current)
    end
    assert_equal({}, DomainProbes::Context.current)
  end

  def test_current_is_frozen_and_snapshots_are_not_mutated_later
    probe.with_context(a: 1) do
      snap = DomainProbes::Context.current
      assert_predicate snap, :frozen?
      assert_raises(FrozenError) { snap[:x] = 1 }
      probe.with_context(b: 2) { nil }
      assert_equal({ a: 1 }, snap)
    end
  end

  def test_all_scalar_types_accepted
    vals = { s: "x", sym: :y, i: 1, f: 1.5, t: true, fa: false, n: nil }
    probe.with_context(**vals) { assert_equal vals, DomainProbes::Context.current }
  end

  def test_non_symbol_key_rejected
    err = assert_raises(ArgumentError) { DomainProbes::Context.with({ "order_id" => 1 }) { } }
    assert_match(/Symbols/, err.message)
    assert_equal({}, DomainProbes::Context.current)
  end

  def test_non_scalar_values_rejected
    [[1], { a: 1 }, Object.new, 1..2, Time.now, Rational(1, 3)].each do |bad|
      assert_raises(ArgumentError) { probe.with_context(k: bad) { flunk "block must not run" } }
    end
    assert_equal({}, DomainProbes::Context.current)
  end

  def test_invalid_nested_does_not_disturb_outer
    probe.with_context(a: 1) do
      assert_raises(ArgumentError) { probe.with_context(b: []) { } }
      assert_equal({ a: 1 }, DomainProbes::Context.current)
    end
  end

  def test_missing_block_raises
    assert_raises(ArgumentError) { probe.with_context(a: 1) }
    assert_equal({}, DomainProbes::Context.current)
  end

  # --- Fiber / Thread behaviour (verified, not assumed) ---

  def test_child_fiber_inherits_a_copy_and_changes_do_not_leak_to_parent
    probe.with_context(a: 1) do
      seen = nil
      Fiber.new do
        seen = DomainProbes::Context.current
        probe.with_context(b: 2) { seen = DomainProbes::Context.current }
      end.resume
      assert_equal({ a: 1, b: 2 }, seen)
      assert_equal({ a: 1 }, DomainProbes::Context.current)
    end
  end

  def test_fiber_created_inside_block_sees_parent_context_at_creation
    inherited = nil
    probe.with_context(a: 1) do
      f = Fiber.new { inherited = DomainProbes::Context.current }
      f.resume
    end
    assert_equal({ a: 1 }, inherited)
  end

  def test_fiber_created_outside_block_does_not_see_context
    seen = :unset
    f = Fiber.new do
      Fiber.yield
      seen = DomainProbes::Context.current
    end
    f.resume
    probe.with_context(a: 1) { f.resume }
    assert_equal({}, seen)
  end

  def test_fiber_with_blocked_storage_inheritance_starts_empty
    seen = nil
    probe.with_context(a: 1) do
      Fiber.new(storage: nil) { seen = DomainProbes::Context.current }.resume
    end
    assert_equal({}, seen)
  end

  def test_thread_inherits_a_copy_and_changes_do_not_leak
    probe.with_context(a: 1) do
      inner = nil
      t = Thread.new do
        inner = [DomainProbes::Context.current]
        probe.with_context(b: 2) { inner << DomainProbes::Context.current }
      end
      t.join
      assert_equal [{ a: 1 }, { a: 1, b: 2 }], inner
      assert_equal({ a: 1 }, DomainProbes::Context.current)
    end
  end

  def test_thread_started_outside_block_is_isolated_from_later_blocks
    q = Queue.new
    go = Queue.new
    t = Thread.new { go.pop; q << DomainProbes::Context.current }
    probe.with_context(a: 1) { go << true; t.join }
    assert_equal({}, q.pop)
  end

  def test_threads_do_not_see_each_others_context
    results = Queue.new
    barrier = Queue.new
    threads = [1, 2].map do |n|
      Thread.new do
        probe.with_context(n: n) do
          barrier << n
          Thread.pass until barrier.size >= 2
          results << DomainProbes::Context.current
        end
      end
    end
    threads.each(&:join)
    assert_equal [{ n: 1 }, { n: 2 }], 2.times.map { results.pop }.sort_by { _1[:n] }
  end

  def test_context_strings_are_copied_and_frozen
    s = +"a"
    captured = nil
    DomainProbes::Probe.new.with_context(k: s) do
      captured = DomainProbes::Context.current
      s << "ZZ"
    end
    assert_equal({ k: "a" }, captured)
    assert_predicate captured[:k], :frozen?
  end

  def test_reserved_envelope_keys_are_rejected
    %i[event level].each do |key|
      assert_raises(ArgumentError) { DomainProbes::Probe.new.with_context(key => "x") { } }
    end
  end
end
