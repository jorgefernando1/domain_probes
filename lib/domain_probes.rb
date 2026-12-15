# frozen_string_literal: true

require_relative "domain_probes/version"
require_relative "domain_probes/context"
require_relative "domain_probes/event"
require_relative "domain_probes/probe"
require_relative "domain_probes/null_probe"
require_relative "domain_probes/testing"
require_relative "domain_probes/subscribers/logger_subscriber"

module DomainProbes
  @subscribers = [].freeze
  @mutex = Mutex.new
  @on_error = nil

  class << self
    # Registers anything responding to #call(event).
    def subscribe(callable)
      raise ArgumentError, "subscriber must respond to #call" unless callable.respond_to?(:call)

      @mutex.synchronize { @subscribers = (@subscribers + [callable]).freeze }
      callable
    end

    def subscribers
      @subscribers
    end

    def reset_subscribers!
      @mutex.synchronize { @subscribers = [].freeze }
    end

    # Callable taking (error, event). Set to nil to restore the default.
    attr_writer :on_error

    def on_error
      @on_error || DEFAULT_ON_ERROR
    end

    # Delivers an event to every subscriber; a failing subscriber never
    # prevents others from running or breaks the caller (see on_error).
    def publish(event)
      @subscribers.each do |subscriber|
        subscriber.call(event)
      rescue StandardError => e
        on_error.call(e, event)
      end
      event
    end
  end

  DEFAULT_ON_ERROR = lambda do |error, event|
    if %w[RACK_ENV RAILS_ENV].any? { |k| ENV[k] == "test" }
      raise error
    else
      warn "[domain_probes] subscriber failed for #{event.name}: #{error.class}: #{error.message}"
    end
  end
end
