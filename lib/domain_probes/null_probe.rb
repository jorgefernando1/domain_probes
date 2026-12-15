# frozen_string_literal: true

module DomainProbes
  # No-op probe for tests that don't care about observability. Accepts any
  # call; if a block is given it is yielded to and its value returned, so
  # with_context and measure behave transparently.
  #
  # It stays honest about the two things a real probe rejects: with_context
  # validates its attributes and requires a block, so a test cannot pass with
  # a context the real probe would refuse.
  class NullProbe
    # Ruby probes these to decide whether an object can stand in for a
    # String, Array, Hash, etc. A catch-all must not claim them, or it breaks
    # string concatenation, splatting and the like.
    IMPLICIT_CONVERSIONS = %i[
      to_str to_ary to_hash to_proc to_io to_int to_sym to_path to_regexp to_open
    ].freeze

    def with_context(**attributes)
      raise ArgumentError, "with_context requires a block" unless block_given?

      Context.validate!(attributes)
      yield
    end

    def method_missing(name, *_args, **_kwargs)
      return super if IMPLICIT_CONVERSIONS.include?(name)

      yield if block_given?
    end

    def respond_to_missing?(name, _include_private = false)
      !IMPLICIT_CONVERSIONS.include?(name)
    end
  end
end
