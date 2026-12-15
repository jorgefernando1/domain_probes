# frozen_string_literal: true

module DomainProbes
  class Probe
    LEVELS = %i[debug info warn error].freeze

    class << self
      # Sets (with an argument) or reads the event namespace.
      # Default: class name's last segment, "Probe" suffix stripped, underscored.
      def namespace(value = nil)
        @namespace = value.to_s.freeze unless value.nil?
        @namespace || derived_namespace
      end

      def current_context
        Context.current
      end

      private

      def derived_namespace
        base = name.to_s.split("::").last
        raise ArgumentError, "anonymous probe classes must declare `namespace`" if base.nil? || base.empty?

        base = base.delete_suffix("Probe") unless base == "Probe"
        base.gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2').gsub(/([a-z\d])([A-Z])/, '\1_\2').downcase
      end
    end

    # Opens a context block; every probe event inside carries these keys.
    def with_context(**attributes, &block)
      Context.with(attributes, &block)
    end

    private

    def emit(name, level: :info, **payload)
      unless LEVELS.include?(level)
        raise ArgumentError, "unknown level #{level.inspect}, expected one of #{LEVELS.inspect}"
      end

      event = Event.new(name: "#{self.class.namespace}.#{name}", level: level,
                        payload: payload, context: Context.current)
      DomainProbes.publish(event)
      event
    end

    # Emits ONE event after the block, with duration_ms and, if the block
    # raised, error (exception class name). Re-raises; returns the block value.
    def measure(name, level: :info, **payload)
      raise ArgumentError, "measure requires a block" unless block_given?

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      begin
        result = yield
      rescue Exception => e # rubocop:disable Lint/RescueException
        emit(name, level: level, **payload, duration_ms: elapsed_ms(started), error: e.class.name || e.class.to_s)
        raise
      end
      emit(name, level: level, **payload, duration_ms: elapsed_ms(started))
      result
    end

    def elapsed_ms(started)
      (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000.0
    end
  end
end
