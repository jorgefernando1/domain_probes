# frozen_string_literal: true

module DomainProbes
  module Testing
    class Recorder
      attr_reader :events

      def initialize
        @events = []
        @mutex = Mutex.new
      end

      def call(event)
        @mutex.synchronize { @events << event }
      end
    end

    # Returns the Events emitted during the block. Subscribers are replaced by
    # a recorder for the duration and restored afterwards, even on exceptions.
    def self.capture
      raise ArgumentError, "capture requires a block" unless block_given?

      saved = DomainProbes.subscribers
      recorder = Recorder.new
      DomainProbes.reset_subscribers!
      DomainProbes.subscribe(recorder)
      begin
        yield
      ensure
        DomainProbes.reset_subscribers!
        saved.each { |s| DomainProbes.subscribe(s) }
      end
      recorder.events.dup
    end
  end
end
