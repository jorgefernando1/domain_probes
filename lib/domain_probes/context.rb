# frozen_string_literal: true

module DomainProbes
  # Ambient, block-scoped key/value data kept in Fiber storage (Fiber[]).
  # The stored value is always a frozen Hash that is replaced, never mutated,
  # so copies inherited by child fibers/threads cannot affect their parent.
  module Context
    KEY = :domain_probes_context
    EMPTY = {}.freeze
    # Keys of the event envelope. Letting data use them would let it overwrite
    # the real event name or level in a subscriber's output.
    RESERVED_KEYS = %i[event level].freeze
    SCALAR_CLASSES = [String, Symbol, Integer, Float, TrueClass, FalseClass, NilClass].freeze

    class << self
      def current
        Fiber[KEY] || EMPTY
      end

      def with(attributes)
        raise ArgumentError, "with_context requires a block" unless block_given?

        validate!(attributes)
        previous = Fiber[KEY]
        Fiber[KEY] = current.merge(frozen_copy(attributes)).freeze
        begin
          yield
        ensure
          Fiber[KEY] = previous
        end
      end

      # Copy of a hash whose unfrozen String values are replaced by frozen
      # copies, so later mutation by the caller cannot rewrite recorded data.
      def frozen_copy(hash)
        hash.transform_values { |v| v.is_a?(String) && !v.frozen? ? v.dup.freeze : v }
      end

      def validate_payload_keys!(payload)
        reserved = payload.keys & RESERVED_KEYS
        raise ArgumentError, "#{reserved.inspect} is reserved for the event envelope" unless reserved.empty?
      end

      # Raises ArgumentError unless every key is a Symbol (not a reserved
      # envelope key) and every value is a scalar.
      def validate!(attributes)
        attributes.each do |key, value|
          raise ArgumentError, "context keys must be Symbols, got #{key.inspect}" unless key.is_a?(Symbol)
          raise ArgumentError, "#{key.inspect} is reserved for the event envelope" if RESERVED_KEYS.include?(key)
          next if SCALAR_CLASSES.any? { |klass| value.is_a?(klass) }

          raise ArgumentError,
                "context value for #{key.inspect} must be a scalar " \
                "(String, Symbol, Integer, Float, true, false, nil), got #{value.class}"
        end
      end
    end
  end
end
