# domain_probes

Domain-Oriented Observability "Probes" for Ruby, with automatic context propagation.
Business code talks to domain-named probes; probes emit events enriched with ambient context;
subscribers decide where events go. Ruby >= 3.2, zero runtime dependencies. See `GLOSSARY.md` for terms.

## Writing a probe

Probes are plain classes. `emit` and `measure` are private helpers for subclasses.

```ruby
class ChargeCardProbe < DomainProbes::Probe
  def charged(amount:)        = emit(:charged, amount: amount)
  def declined(reason:)       = emit(:declined, level: :warn, reason: reason)
  def gateway_call(&block)    = measure(:gateway_call, &block)   # emits duration_ms (and error on exception)
end
```

Event names are `"<namespace>.<name>"`. The namespace comes from the class name's last segment,
without the `Probe` suffix, underscored: `ChargeCardProbe` -> `charge_card`,
`Billing::PaymentGatewayProbe` -> `payment_gateway`. Override with `namespace "payment"` in the class body.
An explicit namespace is inherited by subclasses; a derived one is not (each subclass derives from its own name),
so a shared base class such as `ApplicationProbe` never renames its children's events. To keep a variant under its
parent's name, or to nest it (`"order.refund"`), declare `namespace` on it.

Levels: `:debug`, `:info` (default), `:warn`, `:error`.

`measure(name, **payload) { ... }` emits exactly one event when the block ends, however it ends (normal return,
exception, or a non-local `return`/`break`/`throw`), with `duration_ms` (Float, monotonic clock) and, if the block
raised, `error` (exception class name); the exception is re-raised and never masked by a failing subscriber.
It returns the block's value. The level is not changed automatically on error.

## Context

```ruby
class PlaceOrderProbe < DomainProbes::Probe
  def placing(order_id:, user_id:, &block) = with_context(order_id: order_id, user_id: user_id, &block)
  def placed(total:) = emit(:placed, total: total)
end
```

`with_context(**attrs) { ... }` is the only way to add context.

- Keys must be Symbols; values must be String, Symbol, Integer, Float, true, false or nil. Anything else raises `ArgumentError` immediately. A missing block also raises `ArgumentError`.
  The keys `:event` and `:level` are reserved for the event envelope and are rejected, as is an `:event` payload key
  in `emit`. `measure` likewise reserves the payload keys `:duration_ms` and `:error`.
- Nested blocks merge shallowly; child keys override parent keys. The previous value is restored in `ensure`, even on exceptions.
- `DomainProbes::Probe.current_context` (alias: `DomainProbes::Context.current`) returns a frozen Hash.
- Storage is `Fiber[:domain_probes_context]`, always holding a frozen Hash that is replaced, never mutated.

### Fibers and threads (verified in `test/context_test.rb`)

- A new Fiber or Thread inherits a copy of the creator's context as it was at creation time.
- Changes made inside the child (including nested `with_context`) never leak back to the parent.
- A fiber/thread created outside a block never sees context opened later in its creator.
- A fiber created with `Fiber.new(storage: nil)` starts with an empty context.
- Sibling threads are fully isolated from each other.
- Context is not propagated to background job systems (out of scope).

## Subscribers

```ruby
DomainProbes.subscribe(DomainProbes::Subscribers::LoggerSubscriber.new(Logger.new($stdout)))
DomainProbes.subscribe(->(event) { MyMetrics.count(event.name) })   # anything responding to #call(event)
DomainProbes.subscribers         # => [...]
DomainProbes.reset_subscribers!
```

`LoggerSubscriber` writes one JSON line per event: `{event, level, **context, **payload}` (payload wins over
context), at the event's level. Timestamps are left to the Logger's formatter. Values JSON cannot represent are
repaired rather than dropping the event: `NaN`/`Infinity` become the strings `"NaN"`/`"Infinity"`, and invalid or
binary strings are converted to UTF-8 with replacement characters.

An `Event` is an immutable value with `name`, `level`, `payload`, `context` (frozen snapshot) and `timestamp`.
String values are copied and frozen, so mutating a string after emitting does not change recorded events.

### Failure isolation

A subscriber raising `StandardError` never stops the other subscribers. The error goes to
`DomainProbes.on_error`, a callable taking `(error, event)`. The default re-raises when `ENV["RACK_ENV"]` or
`ENV["RAILS_ENV"]` is `"test"` (so broken subscribers fail your suite), otherwise `warn`s to stderr. If `on_error`
itself raises, the first such error propagates, but only after every subscriber has received the event.

```ruby
DomainProbes.on_error = ->(error, event) { Sentry.capture_exception(error) }
DomainProbes.on_error = nil   # back to the default
```

## Example: orchestrator and steps

Probes are injected through the constructor with a default.

```ruby
class ChargeCard
  def initialize(probe: ChargeCardProbe.new) = @probe = probe

  def call(amount)
    return @probe.declined(reason: "limit") if amount > 100
    @probe.charged(amount: amount)
  end
end

class PlaceOrder
  def initialize(probe: PlaceOrderProbe.new, charge_card: ChargeCard.new)
    @probe, @charge_card = probe, charge_card
  end

  def call(order_id:, user_id:, total:)
    @probe.placing(order_id: order_id, user_id: user_id) do
      @charge_card.call(total)          # ChargeCardProbe knows nothing about order_id/user_id
      @probe.placed(total: total)
    end
  end
end

DomainProbes.subscribe(DomainProbes::Subscribers::LoggerSubscriber.new(Logger.new($stdout)))
PlaceOrder.new.call(order_id: 1, user_id: 2, total: 150)
```

Log lines (Logger prefix omitted):

```
{"event":"charge_card.declined","level":"warn","order_id":1,"user_id":2,"reason":"limit"}
{"event":"place_order.placed","level":"info","order_id":1,"user_id":2,"total":150}
```

## Testing

```ruby
events = DomainProbes::Testing.capture { PlaceOrder.new.call(order_id: 1, user_id: 2, total: 50) }
events.map(&:name)      # => ["charge_card.charged", "place_order.placed"]
events.first.context    # => {order_id: 1, user_id: 2}

PlaceOrder.new(probe: DomainProbes::NullProbe.new)   # no-op probe for tests that don't care
```

`capture` records the events emitted by the current fiber and by threads/fibers spawned inside the block; the real
subscribers do not receive them. Other threads keep emitting to the real subscribers, and nested `capture` calls work.
`NullProbe` accepts any call; `measure` just yields, and `with_context` yields after running the same validation
as a real probe, so tests cannot pass with a context the real probe would refuse.

## Development

```
bundle install   # optional; only minitest and rake
rake             # or: ruby -w -Ilib -Itest -e 'Dir["test/**/*_test.rb"].each { require_relative _1 }'
```
