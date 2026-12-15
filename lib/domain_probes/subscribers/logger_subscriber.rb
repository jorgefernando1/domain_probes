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
        @logger.add(SEVERITIES.fetch(event.level, ::Logger::INFO), JSON.generate(line.transform_values { json_safe(_1) }))
      end

      private

      # JSON.generate raises on NaN/Infinity and on strings that are not valid
      # UTF-8, which would drop the whole event. Keep the event, repair the value.
      def json_safe(value)
        case value
        when Float then value.finite? ? value : value.to_s
        when String then utf8(value)
        else value
        end
      end

      def utf8(string)
        return string.scrub if string.encoding == Encoding::UTF_8

        string.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
      end
    end
  end
end
