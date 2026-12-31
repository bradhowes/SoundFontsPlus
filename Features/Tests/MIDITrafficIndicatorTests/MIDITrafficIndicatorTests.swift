// Copyright © 2025 Brad Howes. All rights reserved.

import ComposableArchitecture
import DependenciesTestSupport
import FeatureSupport
import Foundation
import SnapshotTesting
import Testing
import TestSupport

@testable import MIDITrafficIndicator

@MainActor
@Suite
struct MIDITrafficIndicatorTests {

  @Test(.dependencies { $0.date.now = Date(timeIntervalSince1970: 0) })
  func trafficIsThrottledToBlinkDuration() async {
    let store = TestStore(initialState: MIDITrafficIndicator.State(tag: "test")) {
      MIDITrafficIndicator()
    }

    let first = MIDITrafficStat(id: 1, channel: 0, accepted: true)
    await store.send(.midiTrafficReceived(first)) {
      $0.lastBlinkDate = Date(timeIntervalSince1970: 0)
      $0.traffic = .init(stat: first, sequence: 1)
    }

    // Still within the blink -- ignored
    store.dependencies.date.now = Date(timeIntervalSince1970: 0.25)
    await store.send(.midiTrafficReceived(.init(id: 2, channel: 1, accepted: false)))

    // Blink is over -- shown
    store.dependencies.date.now = Date(timeIntervalSince1970: 0.5)
    let third = MIDITrafficStat(id: 3, channel: 2, accepted: false)
    await store.send(.midiTrafficReceived(third)) {
      $0.lastBlinkDate = Date(timeIntervalSince1970: 0.5)
      $0.traffic = .init(stat: third, sequence: 2)
    }
  }

  @Test(.dependencies { $0.date.now = Date(timeIntervalSince1970: 0) })
  func identicalTrafficStillBlinks() async {
    let store = TestStore(initialState: MIDITrafficIndicator.State(tag: "test")) {
      MIDITrafficIndicator()
    }

    let stat = MIDITrafficStat(id: 1, channel: 0, accepted: true)
    await store.send(.midiTrafficReceived(stat)) {
      $0.lastBlinkDate = Date(timeIntervalSince1970: 0)
      $0.traffic = .init(stat: stat, sequence: 1)
    }

    // Same stat after the blink still changes `traffic` so the view animates again.
    store.dependencies.date.now = Date(timeIntervalSince1970: 1)
    await store.send(.midiTrafficReceived(stat)) {
      $0.lastBlinkDate = Date(timeIntervalSince1970: 1)
      $0.traffic = .init(stat: stat, sequence: 2)
    }
  }

  @Test
  func onAppearWithoutMonitorDoesNothing() async {
    @Shared(.midiMonitor) var midiMonitor = nil
    let store = TestStore(initialState: MIDITrafficIndicator.State(tag: "test")) {
      MIDITrafficIndicator()
    }
    await store.send(.onAppear)
  }
}
