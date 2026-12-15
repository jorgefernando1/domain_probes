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
      validate_level!(level)

      event = Event.new(name: "#{self.class.namespace}.#{name}", level: level,
                        payload: payload, context: Context.current)
      DomainProbes.publish(event)
      event
    end

    # Emits ONE event when the block ends, with duration_ms and, if the block
    # raised, error (exception class name). The event is emitted on every exit:
    # normal return, exception, and non-local exits (return, break, throw).
    # Re-raises; returns the block value.
    def measure(name, level: :info, **payload)
      raise ArgumentError, "measure requires a block" unless block_given?

      validate_level!(level)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      error = nil
      begin
        yield
      rescue Exception => e # rubocop:disable Lint/RescueException
        error = e.class.name || e.class.to_s
        raise
      ensure
        fields = { duration_ms: elapsed_ms(started) }
        fields[:error] = error if error
        if error
          # The business exception must win over any subscriber failure.
          begin
            emit(name, level: level, **payload, **fields)
          rescue StandardError
            nil
          end
        else
          emit(name, level: level, **payload, **fields)
        end
      end
    end

    def validate_level!(level)
      return if LEVELS.include?(level)

      raise ArgumentError, "unknown level #{level.inspect}, expected one of #{LEVELS.inspect}"
    end

    def elapsed_ms(started)
      (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000.0
    end
  end
end
