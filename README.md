# domain_probes

Domain-Oriented Observability "Probes" for Ruby, with automatic context propagation.

Business code talks to **probes** named after what happens in the domain (`payment_declined`, `order_placed`),
not to loggers or metrics clients. Probes emit **events**, enriched with an ambient **context** (`order_id`,
`user_id`, ...) that you set once, in one place. **Subscribers** decide where events go.

Based on Martin Fowler's [Domain-Oriented Observability](https://martinfowler.com/articles/domain-oriented-observability.html).
Ruby >= 3.2, zero runtime dependencies. See `GLOSSARY.md` for the vocabulary.

- [Installation](#installation)
- [Quick start](#quick-start)
- [Writing probes](#writing-probes)
- [Context: why it exists and how to use it](#context)
- [Setting up subscribers](#setting-up-subscribers) (plain Ruby, Rails, custom)
- [Testing](#testing)
- [Fibers and threads in depth](#fibers-and-threads-in-depth)
- [Reference and limits](#reference-and-limits)

## Installation

Install the gem from [RubyGems](https://rubygems.org/gems/domain_probes). Add it to your Gemfile:

```ruby
gem "domain_probes"
```

Then run `bundle install`. Without Bundler, install it directly:

```
gem install domain_probes
```

To track unreleased changes, point your Gemfile at the repository:

```ruby
gem "domain_probes", git: "https://github.com/jorgefernando1/domain_probes.git"
```

Or, to work against a local checkout:

```ruby
gem "domain_probes", path: "../domain_probes"
```

## Quick start

```ruby
require "domain_probes"
require "logger"

# 1. Probes: domain-language methods that emit events.
class ChargeCardProbe < DomainProbes::Probe
  def charged(amount:)  = emit(:charged, amount: amount)
  def declined(reason:) = emit(:declined, level: :warn, reason: reason)
end

class PlaceOrderProbe < DomainProbes::Probe
  def placing(order_id:, user_id:, &block) = with_context(order_id: order_id, user_id: user_id, &block)
  def placed(total:) = emit(:placed, total: total)
end

# 2. Business classes receive their probe through the constructor, with a default.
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
    @probe.placing(order_id: order_id, user_id: user_id) do   # the orchestrator sets the context once
      @charge_card.call(total)                                # ChargeCardProbe never receives the ids
      @probe.placed(total: total)
    end
  end
end

# 3. Tell the library where events go (once, at boot).
DomainProbes.subscribe(DomainProbes::Subscribers::LoggerSubscriber.new(Logger.new($stdout)))

PlaceOrder.new.call(order_id: 1, user_id: 2, total: 150)
```

Output (the Logger's own prefix omitted). Both events carry `order_id` and `user_id`, although `ChargeCard`
never saw them:

```
{"event":"charge_card.declined","level":"warn","order_id":1,"user_id":2,"reason":"limit"}
{"event":"place_order.placed","level":"info","order_id":1,"user_id":2,"total":150}
```

## Writing probes

A probe is a plain class that inherits `DomainProbes::Probe`. `emit` and `measure` are private helpers for
subclasses, so the public interface of a probe is the domain vocabulary you define.

### `emit(name, level: :info, **payload)`

Emits one event. Levels are `:debug`, `:info` (default), `:warn` and `:error`. The payload is whatever
the event needs to say; it is kept separate from the context.

### `measure(name, level: :info, **payload) { ... }`

Emits exactly one event when the block ends, however it ends (normal return, exception, or a non-local
`return`/`break`/`throw`), with `duration_ms` (Float, monotonic clock). If the block raised, the event also has
`error` (the exception class name; an anonymous class reports its nearest named superclass) and the exception is
re-raised, never masked by a failing subscriber. It returns the block's value. The level is not changed
automatically on error. `duration_ms` and `error` are reserved payload keys.

```ruby
def gateway_call(&block) = measure(:gateway_call, &block)
```

There are no spans or parent/child ids: `measure` is a timing event, not a tracer.

### Event names and namespaces

Names are `"<namespace>.<name>"`. The namespace comes from the class name's last segment, without the
`Probe` suffix, underscored: `ChargeCardProbe` -> `charge_card`, `Billing::PaymentGatewayProbe` ->
`payment_gateway`. Override it in the class body:

```ruby
class CardGatewayProbe < DomainProbes::Probe
  namespace "payment"          # events are "payment.<name>"
end
```

An explicit namespace is inherited by subclasses; a derived one is not (each subclass derives from its own name),
so a shared base class such as `ApplicationProbe` never renames its children's events. To keep a variant under
its parent's name, or to nest it (`"order.refund"`), declare `namespace` on it. An anonymous class must declare one.

## Context

### Why it exists

Observability data is only useful when it can be correlated: "payment declined" means little without the
`order_id` and `user_id`. But those ids are usually known by the *orchestrator* (the service or use case that
starts the work), while the events are emitted several layers down, by steps that have no reason to know them.

The usual options are all bad:

- **Pass the ids to every step** just so they can hand them to a logger. Signatures fill up with observability
  arguments that have nothing to do with the step's job.
- **Global or thread-local variables you set and clear by hand.** Forget to clear one and the next request is
  logged with the previous request's ids.
- **Make every probe depend on every other** to ask "what am I working on?".

`domain_probes` keeps the context ambient but safe: you open a **context block** in one place, and every probe
that runs inside it, however deep, sees the same keys. When the block ends the previous context comes back, even if
it raised, so nothing can leak between requests, jobs or tests.

### Usage

`with_context(**attrs) { ... }` is the only way to add context. It is available on every probe, so any probe can
be a context owner:

```ruby
class PlaceOrderProbe < DomainProbes::Probe
  def placing(order_id:, user_id:, &block) = with_context(order_id: order_id, user_id: user_id, &block)
end

PlaceOrderProbe.new.placing(order_id: 1, user_id: 2) do
  DomainProbes::Probe.current_context   # => {order_id: 1, user_id: 2}
  ChargeCard.new.call(50)               # its events carry order_id and user_id
end
DomainProbes::Probe.current_context     # => {}  (restored)
```

Rules:

- Keys must be Symbols. Values must be scalars: String, Symbol, Integer, Float, `true`, `false` or `nil`.
  Anything else raises `ArgumentError` immediately, so records and hashes (mutable, may leak personal data,
  hard to serialize) never end up in the context. Put ids in, not objects.
- `:event` and `:level` are reserved for the event envelope and are rejected, as is an `:event` payload key in
  `emit`.
- A missing block raises `ArgumentError`.
- Blocks nest. Inner keys are merged shallowly over outer ones and win on conflict; the outer values are visible
  again after the inner block ends.
- `DomainProbes::Probe.current_context` (alias `DomainProbes::Context.current`) returns a frozen Hash. Every
  event carries a snapshot of it as `event.context`.
- String values are copied and frozen when they enter the context, so mutating the original string later cannot
  change recorded data.

## Setting up subscribers

A subscriber is anything that responds to `call(event)`. Register subscribers once, at boot:

```ruby
DomainProbes.subscribe(subscriber)    # returns the subscriber
DomainProbes.subscribers              # => [...]
DomainProbes.reset_subscribers!       # remove all (mostly useful in tests)
```

With no subscribers, events are built and dropped. The only subscriber shipped is `LoggerSubscriber`.

### `LoggerSubscriber`

Writes one JSON line per event to any `::Logger`: `{event, level, **context, **payload}`. Payload keys win over
context keys, and the event's level selects the Logger severity. Timestamps are left to the Logger's formatter.
Values JSON cannot represent are repaired instead of dropping the event: `NaN` and `Infinity` become the strings
`"NaN"` and `"Infinity"`, and invalid or binary strings are converted to UTF-8 with replacement characters.

### Plain Ruby app

Subscribe once, as early as possible (the entry point, or the file that boots your app):

```ruby
# config/boot.rb, app.rb, or the top of your script
require "domain_probes"
require "logger"

DomainProbes.subscribe(
  DomainProbes::Subscribers::LoggerSubscriber.new(Logger.new($stdout))
)
```

To keep probe output apart from other logs, give it its own logger and, if you want pure JSON lines, a formatter
that prints the message as is:

```ruby
probe_logger = Logger.new("log/probes.log", formatter: ->(_severity, _time, _progname, msg) { "#{msg}\n" })
DomainProbes.subscribe(DomainProbes::Subscribers::LoggerSubscriber.new(probe_logger))
```

Background workers need nothing special: the context is not carried across processes or job queues (see
[limits](#reference-and-limits)). The worker builds a fresh probe from the job arguments and opens its own
context block.

### Rails app

There is no Rails-specific code: the gem is plain Ruby and the context is block-scoped, so there is nothing to
reset per request.

**1. Subscribe in an initializer.** `Rails.logger` works as the destination:

```ruby
# config/initializers/domain_probes.rb
require "domain_probes"

DomainProbes.subscribe(DomainProbes::Subscribers::LoggerSubscriber.new(Rails.logger))
```

`Rails.logger` applies Rails' formatter, so each JSON line is wrapped in its usual prefix and tags. For
machine-readable output use a dedicated logger, as in the plain Ruby section, for example
`Logger.new(Rails.root.join("log", "probes.log"))`.

If a subscriber is a class from your app (reloadable code), register it in `to_prepare` and reset first, so
reloading in development does not stack up duplicates:

```ruby
Rails.application.config.to_prepare do
  DomainProbes.reset_subscribers!
  DomainProbes.subscribe(DomainProbes::Subscribers::LoggerSubscriber.new(Rails.logger))
  DomainProbes.subscribe(MyApp::MetricsSubscriber.new)
end
```

**2. Optionally set request-wide context in a controller.** A probe that opens a context block can be wrapped in
an `around_action`, so every probe used while handling the request carries the ids:

```ruby
class RequestProbe < DomainProbes::Probe
  def handling(request_id:, user_id:, &block) = with_context(request_id: request_id, user_id: user_id, &block)
end

class ApplicationController < ActionController::Base
  around_action :probe_context

  private

  def probe_context(&block)
    RequestProbe.new.handling(request_id: request.request_id, user_id: current_user&.id, &block)
  end
end
```

**3. Test environment.** The default failure hook re-raises when `RAILS_ENV` is `"test"`, so a broken subscriber
fails your suite instead of hiding. See [Failure isolation](#failure-isolation).

### Writing your own subscriber

```ruby
class MetricsSubscriber
  def call(event)
    StatsD.increment("probes.#{event.name}", tags: event.context.map { |k, v| "#{k}:#{v}" })
    StatsD.timing("probes.#{event.name}.duration", event.payload[:duration_ms]) if event.payload[:duration_ms]
  end
end

DomainProbes.subscribe(MetricsSubscriber.new)   # or just a lambda: ->(event) { ... }
```

An event is an immutable value with `name`, `level`, `payload`, `context` (frozen snapshot) and `timestamp`.
Payload and context are separate, so a subscriber decides how to combine them. String values are copied and
frozen when the event is built.

### Failure isolation

A subscriber raising `StandardError` never stops the other subscribers. The error goes to
`DomainProbes.on_error`, a callable taking `(error, event)`. The default re-raises when `ENV["RACK_ENV"]` or
`ENV["RAILS_ENV"]` is `"test"` (so a broken subscriber fails your suite), and otherwise `warn`s to stderr. If
`on_error` itself raises, the first such error propagates, but only after every subscriber has received the event.

```ruby
DomainProbes.on_error = ->(error, event) { Sentry.capture_exception(error) }
DomainProbes.on_error = nil   # back to the default
```

## Testing

```ruby
events = DomainProbes::Testing.capture { PlaceOrder.new.call(order_id: 1, user_id: 2, total: 50) }
events.map(&:name)      # => ["charge_card.charged", "place_order.placed"]
events.first.context    # => {order_id: 1, user_id: 2}

PlaceOrder.new(probe: DomainProbes::NullProbe.new)   # no-op probe for tests that don't care
```

- `capture` records the events emitted by the current fiber and by threads and fibers spawned inside the block.
  The real subscribers do not receive them. Other threads keep emitting to the real subscribers, and nested
  `capture` calls work. The previous state is restored even if the block raises.
- `NullProbe` accepts any call. `measure` just yields, and `with_context` yields after running the same
  validation as a real probe, so a test cannot pass with a context the real probe would refuse.

## Fibers and threads in depth

### Where the context lives

The context is a single frozen Hash stored in Ruby's fiber storage, under `Fiber[:domain_probes_context]`
(Ruby 3.2+). `with_context` never mutates it: it builds a new merged Hash, stores that, and puts the previous
value back in an `ensure`. Because the stored value is replaced rather than changed, copies held by other fibers
and threads can never be altered from outside.

This is why the gem needs no per-request reset and no dependencies. Compare the alternatives:

| Mechanism | Why it was not used |
|---|---|
| `Thread.current[:key]` | It is fiber-local despite the name, and is not inherited by child threads. Surprising under fibers |
| `ActiveSupport::CurrentAttributes` | Requires ActiveSupport and is tied to the Rails executor's reset |
| Explicit passing (`probe.with(...)` returning a child) | Works, but you have to pass the probe everywhere, which is what the gem avoids |
| OpenTelemetry Context/Baggage | Heavier, and designed for propagation across processes |

### What a new fiber or thread sees

These behaviours are verified in `test/context_test.rb`:

| Situation | Result |
|---|---|
| A fiber or thread is created inside a context block | It starts with a **copy** of the creator's context as it was at creation time |
| The child opens its own `with_context` | The change is visible in the child only and never leaks back to the parent |
| The parent opens a block after the child was created | The child does **not** see it |
| A fiber or thread is created outside any block | It sees an empty context, even if its creator opens a block later |
| `Fiber.new(storage: nil)` | Starts with an empty context |
| Sibling threads, each with its own block | Fully isolated from each other |
| A fiber yields while inside a block | The resumed or main fiber's context is not corrupted |

```ruby
probe = PlaceOrderProbe.new
probe.placing(order_id: 1, user_id: 2) do
  Thread.new { DomainProbes::Probe.current_context }.value   # => {order_id: 1, user_id: 2}
end
```

### Practical consequences

- **Thread pools created before the block** (for example a pool started at boot) do not inherit the context of a
  request that submits work to them, because their threads already exist. Pass the ids to the task and open a
  context block inside it.
- **Work started inside the block** (a `Thread.new` or `Fiber.new` in the block) does inherit it, as a snapshot.
  If the parent's context changes later, the child keeps seeing the old values.
- `Testing.capture` uses the same fiber storage to find its recorder, so threads you spawn inside a `capture` block are
  recorded too, and a thread that outlives the block goes back to the real subscribers.

## Reference and limits

- **Not carried across processes or job queues.** There is no Sidekiq or ActiveJob integration by design:
  the important ids already travel as job arguments, so a worker builds a new probe and opens its own context.
- **Scalar values only** in the context. Payload values are not validated.
- **No tracing.** `measure` records durations; there are no spans or trace ids.
- **One shipped subscriber**: the JSON `LoggerSubscriber`. Anything else is a `call(event)` away.
- **Hand-written probes**: there is no DSL for declaring events.

## Development

```
bundle install   # optional; only minitest and rake
rake             # or: ruby -w -Ilib -Itest -e 'Dir["test/**/*_test.rb"].each { require_relative _1 }'
```

## License

Released under the [MIT License](LICENSE.txt).
