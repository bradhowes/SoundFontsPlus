// Copyright © 2025 Brad Howes. All rights reserved.

import DependenciesTestSupport
@testable import FeatureSupport
import MIDIConnections
import MIDITrafficIndicator
import MorkAndMIDI
import SnapshotTesting
import SQLiteData
import Tagged
 import Testing
import TestSupport

@testable import Settings

@Suite(
  .dependencies {
    $0.defaultDatabase = TestSupport.testDatabase()
  },
  .snapshots(record: .failed)
)
@MainActor
struct SettingsTests {

  func initialized(_ closure: (_ store: TestStoreOf<Settings>) async throws -> Void) async throws {
    let store = TestStore(initialState: Settings.State()) { Settings() }
    await store.send(.onAppear)
    await store.receive(\.midiTrafficIndicator.onAppear)
    try await closure(store)
  }

  @Test
  func sectionIds() async throws {
    #expect(Settings.SectionId.allCases == Settings.SectionId.filteredAllCases(false))
    #expect(Settings.SectionId.allCases != Settings.SectionId.filteredAllCases(true))
    #expect(Settings.SectionId.filteredAllCases(true) == [.presets, .fonts, .tuning, .about])
  }

  @Test
  func initializeNoMidi() async throws {
    try await initialized { store in
      await store.send(.dismissButtonTapped)
    }
  }

  @Test(
    .dependencies {
      let midi = MIDIProvider.makeMIDI(clientName: "Test")
      $0.midiProvider = .init(midiProvider: { midi })
      $0.date.now = Date(timeIntervalSince1970: 1_234_567_890)
    }
  )
  func initializeWithMidi() async throws {
    @Dependency(\.midiProvider) var midiProvider
    let midi = midiProvider.midi()
    @Shared(.midiMonitor) var midiMonitor = MIDIMonitor(instrument: MockAudioUnit())
    if let midi, let midiMonitor {
      midiMonitor.attach(to: midi)
    }

    try await initialized { store in
      await store.withExhaustivity(.off(showSkippedAssertions: false)) {
        await store.receive(\.midiConnectionsChanged)
        midiMonitor?.noteOn(source: 123, note: 60, velocity: 64, channel: 0)
        let traffic = MIDITrafficStat(id: 123, channel: 0, accepted: true)
        await store.receive(\.midiTrafficIndicator.midiTrafficReceived, traffic)
        await store.send(.dismissButtonTapped)
      }
    }
  }

  @Test
  func updateKeyWidth() async throws {
    try await initialized { store in
      await store.send(\.binding.keyWidth, 21.2) {
        $0.keyWidth = 21.2
      }
      @Shared(.keyWidth) var keyWidth
      #expect(keyWidth == 21.2)
      await store.send(.dismissButtonTapped)
    }
  }

  @Test
  func copyFileWhenInstalling() async throws {
    try await initialized { store in
      await store.send(\.binding.copyFileWhenInstalling, false) {
        $0.copyFileWhenInstalling = true
        $0.destination = .alert(
          AlertState.confirmDisableCopyFile(action: .disableCopyFileConfirmed)
        )
      }

      await store.send(.destination(.presented(.alert(.disableCopyFileConfirmed)))) {
        $0.copyFileWhenInstalling = false
        $0.destination = nil
      }

      @Shared(.copyFileWhenInstalling) var copyFileWhenInstalling
      #expect(copyFileWhenInstalling == false)
      await store.send(.dismissButtonTapped)
    }
  }

  @Test
  func disableIdleTimer() async throws {
    try await initialized { store in
      await store.send(\.binding.disableIdleTimer, true) {
        $0.disableIdleTimer = false
        $0.destination = .alert(
          AlertState.confirmDisableIdleTimer(action: .disableIdleTimerConfirmed)
        )
      }

      await store.send(.destination(.presented(.alert(.disableIdleTimerConfirmed)))) {
        $0.disableIdleTimer = true
        $0.destination = nil
      }

      @Shared(.disableIdleTimer) var disableIdleTimer
      #expect(disableIdleTimer == true)
      await store.send(.dismissButtonTapped)
    }
  }

  @Test
  func midiAssignmentsButtonTapped() async throws {
    try await initialized { store in
      _ = await store.withExhaustivity(.off(showSkippedAssertions: false)) {
        await store.send(\.midiAssignmentsButtonTapped)
      }
      #expect(store.state.path.count == 1)
      await store.send(.dismissButtonTapped)
    }
  }

  @Test
  func midiConnectionsButtonTapped() async throws {
    try await initialized { store in
      _ = await store.withExhaustivity(.off(showSkippedAssertions: false)) {
        await store.send(\.midiConnectionsButtonTapped)
      }
      #expect(store.state.path.count == 1)
      await store.send(.dismissButtonTapped)
    }
  }

  @Test
  func midiControllersButtonTapped() async throws {
    try await initialized { store in
      _ = await store.withExhaustivity(.off(showSkippedAssertions: false)) {
        await store.send(\.midiControllersButtonTapped)
      }
      #expect(store.state.path.count == 1)
      await store.send(.dismissButtonTapped)
    }
  }

  @Test
  func viewChangesTapped() async throws {
    try await initialized { store in
      await store.send(.delegate(.showChanges))
      await store.send(.dismissButtonTapped)
    }
  }

  @Test
  func viewTutorialTapped() async throws {
    try await initialized { store in
      await store.send(.delegate(.showTutorial))
      await store.send(.dismissButtonTapped)
    }
  }

  @Test
  func settingsViewPreview() async throws {
    withDependencies {
      $0.defaultDatabase = previewDatabase()
      $0.fileManager.cloudDocumentsDirectory = { nil }
    } operation: {
      withSnapshotTesting(record: .failed) {
        TestSupport.assertSnapshot(matching: SettingsView.preview)
      }
    }
  }
}
