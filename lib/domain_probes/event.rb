# frozen_string_literal: true

module DomainProbes
  # Immutable record of something that happened. Payload (what the probe said)
  # and context (ambient data at emit time) are kept separate.
  Event = Data.define(:name, :level, :payload, :context, :timestamp) do
    def initialize(name:, level:, payload: {}, context: {}, timestamp: Time.now)
      super(name: name.to_s.dup.freeze, level: level, payload: Context.frozen_copy(payload).freeze,
            context: Context.frozen_copy(context).freeze, timestamp: timestamp)
    end
  end
end
