# frozen_string_literal: true

require "json"
require "logger"

module DomainProbes
  module Subscribers
    # Writes one JSON line per event: {event, level, **context, **payload}.
    # Payload wins over context. Timestamp is left to the Logger formatter.
    class LoggerSubscriber
      SEVERITIES = {
        debug: ::Logger::DEBUG, info: ::Logger::INFO,
        warn: ::Logger::WARN, error: ::Logger::ERROR
      }.freeze

      def initialize(logger)
        @logger = logger
      end

      def call(event)
        line = { event: event.name, level: event.level }.merge(event.context).merge(event.payload)
        @logger.add(SEVERITIES.fetch(event.level, ::Logger::INFO), JSON.generate(line))
      end
    end
  end
end
