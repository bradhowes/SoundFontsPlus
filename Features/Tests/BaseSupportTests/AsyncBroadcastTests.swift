// Copyright © 2025 Brad Howes. All rights reserved.

import Testing

@testable import BaseSupport

struct AsyncBroadcastTests {

  @Test
  func valueTracksLatestSend() {
    let broadcast = AsyncBroadcast<Int>(replaysLatest: false)
    #expect(broadcast.value == nil)
    broadcast.send(1)
    broadcast.send(2)
    #expect(broadcast.value == 2)
  }

  @Test
  func everySubscriberReceivesEveryValue() async {
    let broadcast = AsyncBroadcast<Int>(replaysLatest: false)
    var first = broadcast.stream().makeAsyncIterator()
    var second = broadcast.stream().makeAsyncIterator()
    broadcast.send(1)
    broadcast.send(2)
    #expect(await first.next() == 1)
    #expect(await first.next() == 2)
    #expect(await second.next() == 1)
    #expect(await second.next() == 2)
  }

  @Test
  func replaysLatestToNewSubscriber() async {
    let broadcast = AsyncBroadcast<Int>(0, replaysLatest: true)
    broadcast.send(5)
    var iterator = broadcast.stream().makeAsyncIterator()
    broadcast.send(6)
    #expect(await iterator.next() == 5)
    #expect(await iterator.next() == 6)
  }

  @Test
  func doesNotReplayWhenDisabled() async {
    let broadcast = AsyncBroadcast<Int>(replaysLatest: false)
    broadcast.send(5)
    var iterator = broadcast.stream().makeAsyncIterator()
    broadcast.send(6)
    #expect(await iterator.next() == 6)
  }
}
