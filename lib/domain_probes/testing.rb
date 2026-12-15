# frozen_string_literal: true

module DomainProbes
  module Testing
    class Recorder
      attr_reader :events

      def initialize
        @events = []
        @mutex = Mutex.new
        @active = true
      end

      # False once its capture block has ended; threads and fibers that
      # inherited the recorder then fall back to the real subscribers.
      def active? = @active

      def close = @active = false

      def call(event)
        @mutex.synchronize { @events << event }
      end
    end

    # Returns the Events emitted during the block by the current fiber and
    # the threads and fibers it spawns. Real subscribers do not receive these
    # events, and emissions from unrelated threads are left alone. Nests, and
    # restores the previous recorder even on exceptions.
    def self.capture
      raise ArgumentError, "capture requires a block" unless block_given?

      recorder = Recorder.new
      previous = Fiber[DomainProbes::CAPTURE_KEY]
      Fiber[DomainProbes::CAPTURE_KEY] = recorder
      begin
        yield
      ensure
        recorder.close
        Fiber[DomainProbes::CAPTURE_KEY] = previous
      end
      recorder.events.dup
    end
  end
end
