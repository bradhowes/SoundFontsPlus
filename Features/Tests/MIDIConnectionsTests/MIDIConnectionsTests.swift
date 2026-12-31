// Copyright © 2025 Brad Howes. All rights reserved.

import DependenciesTestSupport
import FeatureSupport
import MorkAndMIDI
import SnapshotTesting
import SQLiteData
import Tagged
import Testing
import TestSupport

@testable import MIDIConnections

@Suite(
  .dependencies {
    $0.defaultDatabase = TestSupport.testDatabase()
  }
)
@MainActor
struct MIDIConnectionsTests {

  @Shared(.midiAutoConnect) var midiAutoConnect = false

  func store(rows: [MIDIConnectionRow]? = nil) -> TestStoreOf<MIDIConnections> {
    return TestStoreOf<MIDIConnections>(
      initialState: .init(
        rows: rows ?? [
          .init(id: 1, displayName: "Foo", channel: 0, fixedVolume: 128, autoConnect: false),
          .init(id: 2, displayName: "Bar", channel: 1, fixedVolume: 64, autoConnect: true),
          .init(id: 3, displayName: "Bar", channel: 255, fixedVolume: 127, autoConnect: true)
        ]
      )
    ) {
      MIDIConnections()
    }
  }

  @Test
  func autoConnectToggleTapped() async {
    let store = store()
    #expect(store.state.rows.count == 3)
    await store.send(.autoConnectToggleTapped(1)) {
      $0.rows[0].autoConnect = true
    }
    await store.send(.autoConnectToggleTapped(2)) {
      $0.rows[1].autoConnect = false
    }

    let rows = withDatabaseReader { db in
      try MIDIConfig.all.order(by: \.uniqueId).fetchAll(db)
    } ?? []

    #expect(rows.count == 2)
    #expect(rows[0].autoConnect == true)
    #expect(rows[1].autoConnect == false)
  }

  @Test
  func fixedVolumeDecrementTapped() async {
    let store = store()
    #expect(store.state.rows.count == 3)
    await store.send(.fixedVolumeDecrementTapped(1)) {
      $0.rows[0].fixedVolume = 127
    }
    await store.send(.fixedVolumeDecrementTapped(2)) {
      $0.rows[1].fixedVolume = 63
    }
    let rows = withDatabaseReader { db in
      try MIDIConfig.all.order(by: \.uniqueId).fetchAll(db)
    } ?? []

    #expect(rows.count == 2)
    #expect(rows[0].fixedVolume == 127)
    #expect(rows[1].fixedVolume == 63)
  }

  @Test
  func fixedVolumeIncrementTapped() async {
    let store = store()
    #expect(store.state.rows.count == 3)
    await store.send(.fixedVolumeIncrementTapped(1)) {
      $0.rows[0].fixedVolume = 129
    }
    await store.send(.fixedVolumeIncrementTapped(2)) {
      $0.rows[1].fixedVolume = 65
    }
    let rows = withDatabaseReader { db in
      try MIDIConfig.all.order(by: \.uniqueId).fetchAll(db)
    } ?? []

    #expect(rows.count == 2)
    #expect(rows[0].fixedVolume == 129)
    #expect(rows[1].fixedVolume == 65)
  }

  @Test
  func sawMIDITraffic() async {
    let store = store()
    #expect(store.state.rows.count == 3)

    let traffic = MIDITrafficStat(id: 1, channel: 8, accepted: true)
    await store.send(.sawMIDITraffic(traffic)) {
      $0.rows[0].channel = 8
      $0.midiChannelsCache[1] = 8
    }
  }

  @Test
  func updateMIDIConnections() async {
    let store = store()
    #expect(store.state.rows.count == 3)

    await store.send(.autoConnectToggleTapped(1)) {
      $0.rows[0].autoConnect = true
    }
    await store.send(.autoConnectToggleTapped(2)) {
      $0.rows[1].autoConnect = false
    }
    await store.send(.fixedVolumeDecrementTapped(1)) {
      $0.rows[0].fixedVolume = 127
    }
    await store.send(.fixedVolumeDecrementTapped(2)) {
      $0.rows[1].fixedVolume = 63
    }

    await store.send(.midiConnectionsChanged)
//      $0.rows[0] = .init(id: 1, displayName: "Foo", channel: 0, fixedVolume: 127, autoConnect: false)
//      $0.rows[1] = .init(id: 2, displayName: "Bar", channel: 1, fixedVolume: 63, autoConnect: false)
//      $0.rows[2] = .init(id: 3, displayName: "Bar", channel: 255, fixedVolume: 127, autoConnect: true)
//    }
  }

  @Test(arguments: [false, true]) func honorsMIDIAutoConnect(_ autoConnect: Bool) async {
    $midiAutoConnect.withLock { $0 = autoConnect }
    let store = store()
    #expect(store.state.rows.count == 3)

    await store.send(.midiConnectionsChanged)
//      $0.rows = [
//        .init(id: 4, displayName: "New 1", fixedVolume: 128, autoConnect: autoConnect),
//        .init(id: 5, displayName: "New 2", fixedVolume: 128, autoConnect: autoConnect)
//      ]
//    }
  }

  @Test
  func previewAutoConnect() async throws {
    withDependencies {
      $0.defaultDatabase = previewDatabase(fonts: [])
    } operation: {
      withSnapshotTesting(record: .failed) {
        TestSupport.assertSnapshot(matching: MIDIConnectionsView.preview)
      }
    }
  }

  @Test
  func previewNoAutoConnect() async throws {
    withDependencies {
      $0.defaultDatabase = previewDatabase(fonts: [])
    } operation: {
      withSnapshotTesting(record: .failed) {
        TestSupport.assertSnapshot(matching: MIDIConnectionsView.preview)
      }
    }
  }

  /// "Channel 1" row shows the accent color for traffic that passes the `midiChannel` filter.
  @Test
  func previewHighlightsAcceptedTraffic() async throws {
    withDependencies {
      $0.defaultDatabase = previewDatabase(fonts: [])
    } operation: {
      withSnapshotTesting(record: .failed) {
        TestSupport.assertSnapshot(
          matching: MIDIConnectionsView.preview(highlighting: .init(id: 2, channel: 0, accepted: true))
        )
      }
    }
  }

  /// "Channel 1" row shows orange for traffic on a channel that the `midiChannel` filter rejects.
  @Test
  func previewHighlightsRejectedTraffic() async throws {
    withDependencies {
      $0.defaultDatabase = previewDatabase(fonts: [])
    } operation: {
      withSnapshotTesting(record: .failed) {
        TestSupport.assertSnapshot(
          matching: MIDIConnectionsView.preview(highlighting: .init(id: 2, channel: 0, accepted: false))
        )
      }
    }
  }
}
