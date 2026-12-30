// Copyright © 2025 Brad Howes. All rights reserved.

import AUv3Controls
import AVFAudio
import DependenciesTestSupport
import FeatureSupport
import Numerics
import SnapshotTesting
import SQLiteData
import Testing
import TestSupport

@testable import ReverbEffect

@Suite(
  .serialized,
  .dependencies {
    $0.defaultDatabase = TestSupport.testDatabase(seeder: addReverbConfigs)
    $0.continuousClock = TestClock()
    $0.debounceDurations = .testValue
    $0.uuid = .incrementing
  },
  .snapshots(record: .failed)
)
@MainActor
struct ReverbEffectTests {
  @Shared(.reverbLockEnabled) var reverbLockEnabled = false

  fileprivate let theme = Theme()
  fileprivate let device = MockReverbDevice()

  fileprivate func store() -> TestStoreOf<ReverbEffect> {
    TestStoreOf<ReverbEffect>(initialState: .init()) {
      ReverbEffect()
    } withDependencies: {
      $0.reverbDevice = .init(effect: nil, setConfig: { _, config in Task { await device.setConfig(config) } })
    }
  }

  func initialized(_ closure: (_ store: TestStoreOf<ReverbEffect>) async throws -> Void) async throws {
    let store = store()
    await store.send(\.activePresetIdChanged, 1) {
      $0.activePresetId = 1
      $0.config = ReverbConfig.Draft(ReverbConfig.with(presetId: 1)!)
    }
    await store.receive(\.enabled.setValue, true) { $0.enabled.isOn = true }
    await store.receive(\.wetDryMix.setValueSilently, 50.0)
    await store.receive(\.wetDryMix.title.valueChanged) { $0.wetDryMix.title.formattedValue = "50" }
    await store.receive(\.wetDryMix.track.valueChanged, 50.0)
    await store.receive(\.wetDryMix.delegate.valueChanged)

    @Dependency(\.continuousClock) var clock
    let testClock = clock as! TestClock<Duration>
    @Dependency(\.debounceDurations) var debounceDurations
    await testClock.advance(by: debounceDurations.effectsDisplayUpdates)

    try await closure(store)
    await store.send(.deinitialize)
  }

  @Test
  func initialization() async throws {
    try await initialized { store in
      #expect(store.state.wetDryMix.value.isApproximatelyEqual(to: 50.0))
    }
    #expect(await device.getTimesChanged() == 2)
  }

  @Test
  func enabledToggled() async throws {
    @Dependency(\.continuousClock) var clock
    let testClock = clock as! TestClock<Duration>
    @Dependency(\.debounceDurations) var debounceDurations

    try await initialized { store in
      #expect(store.state.config.id == 1)
      #expect(store.state.config.enabled == true)

      await store.send(.enabled(.toggleTapped(false))) {
        $0.config.presetId = store.state.activePresetId!
        $0.config.enabled = false
        $0.enabled.isOn = false
        $0.dirty = true
      }

      await testClock.advance(by: debounceDurations.effectsDisplayUpdates)
      await store.receive(\.updateDebounced)

      var config = ReverbConfig.Draft(
        roomPreset: store.state.config.roomPreset,
        wetDryMix: store.state.config.wetDryMix,
        enabled: store.state.config.enabled,
        presetId: store.state.config.presetId
      )
      config.id = 1

      await testClock.advance(by: debounceDurations.effectsConfigurationSaves)
      await store.receive(\.saveDebounced) {
        $0.config = config
        $0.dirty = false
      }
    }

    #expect(await device.getTimesChanged() == 3)
  }

  @Test
  func roomPresetChanged() async throws {
    @Dependency(\.continuousClock) var clock
    let testClock = clock as! TestClock<Duration>
    @Dependency(\.debounceDurations) var debounceDurations

    try await initialized { store in
      #expect(store.state.config.id == 1)
      #expect(store.state.config.enabled == true)

      await store.send(.roomPresetChanged(.cathedral)) {
        $0.config.roomPreset = .cathedral
        $0.config.presetId = store.state.activePresetId!
        $0.dirty = true
      }

      await testClock.advance(by: debounceDurations.effectsDisplayUpdates)
      await store.receive(\.updateDebounced)

      var config = ReverbConfig.Draft(
        roomPreset: store.state.config.roomPreset,
        wetDryMix: store.state.config.wetDryMix,
        enabled: store.state.config.enabled,
        presetId: store.state.config.presetId
      )
      config.id = 1

      await testClock.advance(by: debounceDurations.effectsConfigurationSaves)
      await store.receive(\.saveDebounced) {
        $0.config = config
        $0.dirty = false
      }
    }

    #expect(await device.getTimesChanged() == 3)
  }

  @Test(.disabled("FIXME"))
  func wetDryMix() async throws {
    @Dependency(\.continuousClock) var clock
    let testClock = clock as! TestClock<Duration>
    @Dependency(\.debounceDurations) var debounceDurations

    try await initialized { store in

      await store.send(.wetDryMix(.setValue(40)))
      await store.receive(\.wetDryMix) {
        $0.wetDryMix.title.formattedValue = "40"
        $0.wetDryMix.title.value = 40.0
      }
      await store.receive(\.wetDryMix.track.valueChanged, 40.0) {
        $0.config.wetDryMix = 40.0
        $0.wetDryMix.track.norm = 0.4
        $0.dirty = true
      }

      await testClock.advance(by: debounceDurations.effectsDisplayUpdates)
      await store.receive(\.updateDebounced)

      var config2 = ReverbConfig.Draft(
        roomPreset: store.state.config.roomPreset,
        wetDryMix: store.state.config.wetDryMix,
        enabled: store.state.config.enabled,
        presetId: store.state.config.presetId
      )
      config2.id = 1

      await testClock.advance(by: debounceDurations.effectsConfigurationSaves)
      await store.receive(\.saveDebounced) {
        $0.config = config2
        $0.dirty = false
      }

      await testClock.advance(by: .milliseconds(theme.knob.showValueDuration))
      await store.receive(\.wetDryMix.title.valueDisplayTimerFired) { $0.wetDryMix.title.formattedValue = "" }
    }

    #expect(await device.getTimesChanged() == 3)
  }

  @Test
  func globalLockEnabled() async throws {
    $reverbLockEnabled.withLock { $0 = true }
    let store = store()

    await store.send(\.activePresetIdChanged, 1)
    #expect(store.state.config.enabled == false)
    #expect(store.state.locked.isOn == true)

    await store.send(.enabled(.toggleTapped(true))) {
      $0.config.enabled = false
      $0.enabled.isOn = true
      $0.dirty = false
    }

    await store.send(.enabled(.toggleTapped(false))) {
      $0.config.enabled = false
      $0.enabled.isOn = false
      $0.dirty = false
    }

    await store.send(.locked(.toggleTapped(false))) {
      $0.locked.isOn = false
    }

    #expect(await device.getTimesChanged() == 1)
  }

  @Test
  func globalLockDisabledSavesGlobalConfigToActivePreset() async throws {
    $reverbLockEnabled.withLock { $0 = true }

    // The global (locked) config comes from preset 1, but preset 2 is the active one.
    let store = TestStoreOf<ReverbEffect>(initialState: .init(presetId: 1, activePresetId: 2)) {
      ReverbEffect()
    } withDependencies: {
      $0.reverbDevice = .init(effect: nil, setConfig: { _, config in Task { await device.setConfig(config) } })
    }

    #expect(store.state.config.enabled == true)
    #expect(store.state.dirty == false)

    var expected = ReverbConfig.Draft(
      roomPreset: .plate,
      wetDryMix: 50.0,
      enabled: true,
      presetId: 2
    )
    expected.id = 2

    await store.send(.locked(.toggleTapped(false))) {
      $0.locked.isOn = false
      $0.config = expected
    }

    // Preset 2 must now hold the global settings in the database.
    let saved = try #require(ReverbConfig.with(presetId: 2))
    #expect(ReverbConfig.Draft(saved) == expected)
    #expect(store.state.dirty == false)

    await store.send(.deinitialize)
  }

  @Test
  func presetIdChangedWhileLocked() async throws {
    $reverbLockEnabled.withLock { $0 = true }
    let store = store()

    await store.send(\.activePresetIdChanged, 1)

    #expect(store.state.config.id == nil)
    #expect(store.state.locked.isOn == true)

    await store.send(\.activePresetIdChanged, 2)

    #expect(store.state.config.id == nil)
    #expect(store.state.locked.isOn == true)

    await store.send(.deinitialize)

    #expect(await device.getTimesChanged() == 1)
  }

  @Test(.disabled("FIXME"))
  func presetIdChanged() async throws {
    @Dependency(\.continuousClock) var clock
    let testClock = clock as! TestClock<Duration>
    @Dependency(\.debounceDurations) var debounceDurations

    try await initialized { store in

      #expect(store.state.config.id == 1)
      #expect(store.state.dirty == false)

      await store.send(\.activePresetIdChanged, 2) {
        $0.activePresetId = .init(2)
        $0.config =  .init(
          roomPreset: .cathedral,
          wetDryMix: 81.0,
          enabled: true,
          presetId: 2
        )
        $0.config.id = 2
      }

      #expect(store.state.dirty == false)

      await store.receive(\.enabled.setValue, true)
      await store.receive(\.wetDryMix.setValue, 81.0)
      await store.receive(\.wetDryMix.title.valueChanged) {
        $0.wetDryMix.title.formattedValue = "81"
        $0.wetDryMix.title.value = 81.0
      }
      await store.receive(\.wetDryMix.track.valueChanged, 81.0) {
        $0.config.wetDryMix = 81.0
        $0.wetDryMix.track.norm = 0.81
        $0.wetDryMix.title.formattedValue = "81"
      }

      await testClock.advance(by: debounceDurations.effectsDisplayUpdates)
      // await store.receive(\.updateDebounced)

      await testClock.advance(by: debounceDurations.effectsConfigurationSaves)
      // await store.receive(\.saveDebounced)

      await testClock.advance(by: .milliseconds(theme.knob.showValueDuration))
      await store.receive(\.wetDryMix.title.valueDisplayTimerFired) { $0.wetDryMix.title.formattedValue = "" }
    }

    #expect(await device.getTimesChanged() == 3)
  }

  @Test
  func preview() throws {
    withDependencies {
      $0.defaultDatabase = previewDatabase()
    } operation: {
      withSnapshotTesting(record: .failed) {
        TestSupport.assertSnapshot(matching: ReverbEffectView.preview)
      }
    }
  }
}

private actor MockReverbDevice {
  private var config: ReverbConfig.Draft = .init(roomPreset: .largeRoom, wetDryMix: 0.5, enabled: true, presetId: -1)
  private var timesChanged: Int = 0

  func getTimesChanged() -> Int { timesChanged }

  func setConfig(_ config: ReverbConfig.Draft) {
    self.config = config
    self.timesChanged += 1
  }
}

private func addReverbConfigs(_ db: Database) throws {
  try TestSupport.addMockPresets(db)
  try ReverbConfig.insert {
    ReverbConfig.Draft(
      roomPreset: .plate,
      wetDryMix: 50.0,
      enabled: true,
      presetId: 1
    )
    ReverbConfig.Draft(
      roomPreset: .cathedral,
      wetDryMix: 81.0,
      enabled: true,
      presetId: 2
    )
    ReverbConfig.Draft(
      roomPreset: .smallRoom,
      wetDryMix: 20.0,
      enabled: false,
      presetId: 3
    )
  }
  .execute(db)
}
