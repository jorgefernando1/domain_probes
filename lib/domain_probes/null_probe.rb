# frozen_string_literal: true

module DomainProbes
  # No-op probe for tests that don't care about observability. Accepts any
  # call; if a block is given it is yielded to and its value returned, so
  # with_context and measure behave transparently.
  class NullProbe
    def with_context(**)
      yield if block_given?
    end

    def method_missing(_name, *_args, **_kwargs)
      yield if block_given?
    end

    def respond_to_missing?(_name, _include_private = false)
      true
    end
  end
end
