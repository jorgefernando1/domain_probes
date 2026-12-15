# Domain Probes

A small Ruby library implementing Fowler's Domain-Oriented Observability: business code talks to domain-named probes, and probes emit observability data enriched with an ambient context.

## Language

**Probe**:
A hand-written class that exposes domain-language methods (e.g. `payment_declined`) and turns them into events. Business code depends on probes, never on loggers or metrics.
_Avoid_: Logger, tracker, instrumenter

**Event**:
A named occurrence with a payload, emitted by a probe and delivered to subscribers together with the current context.
_Avoid_: Log line, metric, notification

**Context**:
The ambient key/value data (e.g. `order_id`, `user_id`) visible to every probe running inside a context block, without being passed explicitly.
_Avoid_: Current, state, metadata, baggage

**Context block**:
The only way to add to the context. Additions are visible inside the block and nested blocks, are restored on exit (even on exceptions), and child keys override parent keys.
_Avoid_: Setter, global context

**Orchestrator probe**:
A probe belonging to a coordinating class that opens the outer context block so the probes of each step inherit its keys.
_Avoid_: Root probe, parent probe

**Subscriber**:
A pluggable sink that receives each event with its merged context (log, metrics, traces).
_Avoid_: Handler, adapter, listener
