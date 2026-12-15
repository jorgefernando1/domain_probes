# frozen_string_literal: true

require "test_helper"
require "stringio"
require "json"

class SubscribersTest < ProbeTest
  class P < DomainProbes::Probe
    namespace "t"
    def go(**kw) = emit(:go, **kw)
    def level(l) = emit(:lv, level: l)
  end

  def test_subscribe_registry
    sub = ->(_e) {}
    DomainProbes.subscribe(sub)
    assert_equal [sub], DomainProbes.subscribers
    DomainProbes.reset_subscribers!
    assert_empty DomainProbes.subscribers
    assert_raises(ArgumentError) { DomainProbes.subscribe(Object.new) }
  end

  def test_logger_subscriber_json_line
    io = StringIO.new
    logger = Logger.new(io, formatter: ->(_s, _t, _p, msg) { "#{msg}\n" })
    DomainProbes.subscribe(DomainProbes::Subscribers::LoggerSubscriber.new(logger))
    P.new.with_context(order_id: 1, shared: "ctx") { P.new.go(amount: 5, shared: "payload") }
    line = JSON.parse(io.string, symbolize_names: true)
    assert_equal({ event: "t.go", level: "info", order_id: 1, shared: "payload", amount: 5 }, line)
  end

  def test_logger_subscriber_uses_event_level
    io = StringIO.new
    logger = Logger.new(io, level: Logger::DEBUG)
    DomainProbes.subscribe(DomainProbes::Subscribers::LoggerSubscriber.new(logger))
    %i[debug info warn error].each { |l| P.new.level(l) }
    assert_equal %w[D I W E], io.string.scan(/^([A-Z]),/).flatten
  end

  def test_logger_level_filtering_respected
    io = StringIO.new
    logger = Logger.new(io, level: Logger::WARN)
    DomainProbes.subscribe(DomainProbes::Subscribers::LoggerSubscriber.new(logger))
    P.new.level(:info)
    P.new.level(:warn)
    assert_equal 1, io.string.lines.count { |l| l.include?("t.lv") }
  end

  def test_failing_subscriber_swallowed_outside_test_env
    seen = []
    DomainProbes.subscribe(->(_e) { raise "bad sink" })
    DomainProbes.subscribe(->(e) { seen << e.name })
    with_env("RACK_ENV" => nil, "RAILS_ENV" => nil) do
      _, err = capture_io { P.new.go }
      assert_match(/bad sink/, err)
    end
    assert_equal ["t.go"], seen
  end

  def test_failing_subscriber_reraises_in_test_env
    DomainProbes.subscribe(->(_e) { raise "bad sink" })
    with_env("RACK_ENV" => "test", "RAILS_ENV" => nil) do
      assert_raises(RuntimeError) { P.new.go }
    end
    with_env("RACK_ENV" => nil, "RAILS_ENV" => "test") do
      assert_raises(RuntimeError) { P.new.go }
    end
  end

  def test_custom_on_error
    calls = []
    DomainProbes.on_error = ->(e, ev) { calls << [e.message, ev.name] }
    DomainProbes.subscribe(->(_e) { raise "x" })
    with_env("RACK_ENV" => "test") { P.new.go }
    assert_equal [["x", "t.go"]], calls
  end

  def test_non_standard_errors_are_not_rescued
    DomainProbes.subscribe(->(_e) { raise Exception, "fatal" })
    assert_raises(Exception) { P.new.go }
  end
end
