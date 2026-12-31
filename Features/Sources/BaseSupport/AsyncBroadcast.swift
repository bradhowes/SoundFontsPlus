// Copyright © 2026 Brad Howes. All rights reserved.

import ConcurrencyExtras

/**
 Multicasts values to any number of `AsyncStream` subscribers. This is the async replacement for a Combine `@Published`
 property: each call to ``stream(bufferingPolicy:)`` returns an independent stream that receives every value sent after it
 was created. The most recent value is always available via ``value``.

 When created with `replaysLatest: true` a new stream immediately receives the current value (like `@Published.values`).
 This is appropriate for state such as connection lists. For one-shot events such as MIDI notes it should be `false` so a new
 subscriber does not see a stale event.

 Values are yielded while holding the lock so that every subscriber sees values in the order they were sent, and so a
 subscriber that is created concurrently with a `send` either receives the value as its replayed value or as a subsequent
 element, never both and never neither.
 */
public final class AsyncBroadcast<Element: Sendable>: Sendable {

  private struct Storage {
    var value: Element?
    var nextId = 0
    var continuations: [Int: AsyncStream<Element>.Continuation] = [:]
  }

  private let storage: LockIsolated<Storage>
  private let replaysLatest: Bool

  /**
   Create a new broadcaster.

   - parameter initialValue: the value to hold before anything is sent
   - parameter replaysLatest: when true, new streams start with the current value (if any)
   */
  public init(_ initialValue: Element? = nil, replaysLatest: Bool) {
    self.storage = .init(.init(value: initialValue))
    self.replaysLatest = replaysLatest
  }

  /// The most recently sent value (or the initial value if nothing has been sent).
  public var value: Element? { storage.value.value }

  /**
   Send a value to all current subscribers and remember it as the latest value.

   - parameter value: the value to broadcast
   */
  public func send(_ value: Element) {
    storage.withValue { storage in
      storage.value = value
      for continuation in storage.continuations.values {
        continuation.yield(value)
      }
    }
  }

  /**
   Obtain a new stream of values. The stream unsubscribes itself when the consuming task is cancelled or the stream
   is otherwise terminated.

   - parameter bufferingPolicy: how to buffer values that arrive faster than the consumer processes them
   - returns: new `AsyncStream` of values
   */
  public func stream(
    bufferingPolicy: AsyncStream<Element>.Continuation.BufferingPolicy = .unbounded
  ) -> AsyncStream<Element> {
    let (stream, continuation) = AsyncStream.makeStream(of: Element.self, bufferingPolicy: bufferingPolicy)
    storage.withValue { storage in
      let id = storage.nextId
      storage.nextId += 1
      // Install the termination handler before registering so that a stream ending early never leaves a stale entry.
      continuation.onTermination = { [weak self] _ in
        self?.storage.withValue { _ = $0.continuations.removeValue(forKey: id) }
      }
      storage.continuations[id] = continuation
      if replaysLatest, let value = storage.value {
        continuation.yield(value)
      }
    }
    return stream
  }
}
