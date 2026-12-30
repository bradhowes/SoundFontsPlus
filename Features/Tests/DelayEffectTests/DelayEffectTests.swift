// Copyright © 2025 Brad Howes. All rights reserved.

import AUv3Controls
import DependenciesTestSupport
import FeatureSupport
import Numerics
import SnapshotTesting
import SQLiteData
import Testing
import TestSupport

@testable import DelayEffect

@Suite(
  .serialized,
  .dependencies {
    $0.defaultDatabase = TestSupport.testDatabase(seeder: addDelayConfigs)
    $0.continuousClock = TestClock()
    $0.debounceDurations = .testValue
    $0.uuid = .incrementing
  },
  .snapshots(record: .failed)
)
@MainActor
struct DelayEffectTests {
  @Shared(.delayLockEnabled) var delayLockEnabled = false

  fileprivate let theme = Theme()
  fileprivate let device = MockDelayDevice()

  /**
   Create a test store. It is non-exhaustive so that tests only assert end results (config, dirty flag, database
   contents) and not the internal traffic of the knob and toggle features, which is covered by AUv3Controls tests.

   NOTE: `initialState` must stay an autoclosure so that the state is created inside the test store's dependency context
   (the state's initializer uses `delayDevice` and the knob formatters use dependencies).
   */
  func store(initialState: @autoclosure () -> DelayEffect.State = .init()) -> TestStoreOf<DelayEffect> {
    let store = TestStoreOf<DelayEffect>(initialState: initialState()) {
      DelayEffect()
    } withDependencies: {
      $0.delayDevice = .init(effect: nil, setConfig: { _, config in Task { await device.setConfig(config) } })
    }
    store.exhaustivity = .off
    return store
  }

  func initialized(_ closure: (_ store: TestStoreOf<DelayEffect>) async throws -> Void) async throws {
    let store = store()
    await store.send(\.activePresetIdChanged, 1) {
      $0.activePresetId = 1
      $0.config = DelayConfig.Draft(DelayConfig.with(presetId: 1)!)
    }
    await store.skipReceivedActions(strict: false)
    #expect(store.state.dirty == false)

    try await closure(store)
    await store.send(.deinitialize)
  }

  /// Exhaustive on purpose: documents the control traffic produced when the first preset config is applied.
  @Test
  func initialization() async throws {
    let store = store()
    store.exhaustivity = .on

    await store.send(\.activePresetIdChanged, 1) {
      $0.activePresetId = 1
      $0.config = DelayConfig.Draft(DelayConfig.with(presetId: 1)!)
    }
    await store.receive(\.enabled.setValue, true) { $0.enabled.isOn = true }
    await store.receive(\.time.setValueSilently, 0.5)
    await store.receive(\.feedback.setValueSilently, 80.0)
    await store.receive(\.cutoff.setValueSilently, 8000.0)
    await store.receive(\.wetDryMix.setValueSilently, 50.0)
    await store.receive(\.time.title.valueChanged) {
      $0.time.title.formattedValue = "0,5"
      $0.time.title.value = 0.5
    }
    await store.receive(\.time.track.valueChanged, 0.5)
    await store.receive(\.feedback.title.valueChanged) {
      $0.feedback.title.formattedValue = "80"
      $0.feedback.title.value = 80.0
    }
    await store.receive(\.feedback.track.valueChanged, 80.0) {
      $0.config.feedback = 80.0
      $0.feedback.track.norm = 0.9
    }
    await store.receive(\.cutoff.title.valueChanged) {
      $0.cutoff.title.formattedValue = "8 000"
      $0.cutoff.title.value = 8000.0
    }
    await store.receive(\.cutoff.track.valueChanged, 8000.0) {
      $0.config.cutoff = 8000.0
      $0.cutoff.track.norm = 0.6625027172679943
    }
    await store.receive(\.wetDryMix.title.valueChanged) {
      $0.wetDryMix.title.formattedValue = "50"
      $0.wetDryMix.title.value = 50.0
    }
    await store.receive(\.wetDryMix.track.valueChanged, 50.0)

    await store.receive(\.time.delegate.valueChanged)
    await store.receive(\.feedback.delegate.valueChanged)
    await store.receive(\.cutoff.delegate.valueChanged)
    await store.receive(\.wetDryMix.delegate.valueChanged)

    #expect(store.state.wetDryMix.value.isApproximatelyEqual(to: 50.0))

    if store.state.dirty {
      await store.send(.deinitialize) { $0.dirty = false }
    } else {
      await store.send(.deinitialize)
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
        $0.config.enabled = false
        $0.dirty = true
      }

      await testClock.advance(by: debounceDurations.effectsDisplayUpdates)
      await store.receive(\.updateDebounced)

      await testClock.advance(by: debounceDurations.effectsConfigurationSaves)
      await store.receive(\.saveDebounced) { $0.dirty = false }

      expectNoDifference(DelayConfig.with(presetId: 1).map(DelayConfig.Draft.init), store.state.config)
    }

    #expect(await device.getTimesChanged() == 3)
  }

  @Test
  func wetDryMix() async throws {
    @Dependency(\.continuousClock) var clock
    let testClock = clock as! TestClock<Duration>
    @Dependency(\.debounceDurations) var debounceDurations

    try await initialized { store in
      await store.send(.wetDryMix(.setValue(40)))

      await testClock.advance(by: debounceDurations.effectsDisplayUpdates)
      await store.receive(\.updateDebounced)
      #expect(store.state.config.wetDryMix.isApproximatelyEqual(to: 40.0))
      #expect(store.state.dirty == true)

      await testClock.advance(by: debounceDurations.effectsConfigurationSaves)
      await store.receive(\.saveDebounced) { $0.dirty = false }

      expectNoDifference(DelayConfig.with(presetId: 1).map(DelayConfig.Draft.init), store.state.config)
    }

    #expect(await device.getTimesChanged() == 3)
  }

  @Test
  func globalLockEnabled() async throws {
    $delayLockEnabled.withLock { $0 = true }

    let store = store()

    await store.send(\.activePresetIdChanged, 1)
    #expect(store.state.config.enabled == false)
    #expect(store.state.locked.isOn == true)

    // While locked, the toggle changes the display but not the per-preset config.
    await store.send(.enabled(.toggleTapped(true))) { $0.enabled.isOn = true }
    await store.send(.enabled(.toggleTapped(false))) { $0.enabled.isOn = false }
    #expect(store.state.config.enabled == false)
    #expect(store.state.dirty == false)

    await store.send(.locked(.toggleTapped(false))) { $0.locked.isOn = false }

    await store.send(.deinitialize)

    #expect(await device.getTimesChanged() == 1)
  }

  @Test
  func globalLockDisabledSavesGlobalConfigToActivePreset() async throws {
    $delayLockEnabled.withLock { $0 = true }

    // The global (locked) config comes from preset 1, but preset 2 is the active one.
    let store = store(initialState: .init(presetId: 1, activePresetId: 2))

    #expect(store.state.config.enabled == true)
    #expect(store.state.dirty == false)

    // The global settings carry over unchanged; only ownership moves to preset 2's existing record.
    await store.send(.locked(.toggleTapped(false))) {
      $0.locked.isOn = false
      $0.config.id = 2
      $0.config.presetId = 2
    }

    // Preset 2 must now hold the global settings in the database.
    let saved = try #require(DelayConfig.with(presetId: 2))
    expectNoDifference(DelayConfig.Draft(saved), store.state.config)

    await store.send(.deinitialize)
  }

  @Test
  func presetIdChangedWhileLocked() async throws {
    $delayLockEnabled.withLock { $0 = true }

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

  @Test
  func presetIdChanged() async throws {
    try await initialized { store in
      #expect(store.state.config.id == 1)

      await store.send(\.activePresetIdChanged, 2) {
        $0.activePresetId = 2
        $0.config = DelayConfig.Draft(DelayConfig.with(presetId: 2)!)
      }
      await store.skipReceivedActions(strict: false)

      // The controls now show preset 2's settings.
      #expect(store.state.enabled.isOn == true)
      #expect(store.state.time.value.isApproximatelyEqual(to: 1.0))
      #expect(store.state.feedback.value.isApproximatelyEqual(to: -70.0))
      #expect(store.state.cutoff.value.isApproximatelyEqual(to: 12_000.0))
      #expect(store.state.wetDryMix.value.isApproximatelyEqual(to: 100.0))
    }

    #expect(await device.getTimesChanged() == 3)
  }

  @Test
  func preview1() throws {
    withDependencies {
      $0.defaultDatabase = previewDatabase()
    } operation: {
      withSnapshotTesting(record: .failed) {
        TestSupport.assertSnapshot(matching: DelayEffectView.preview(presetId: 1), config: .landscape)
      }
    }
  }

  @Test
  func preview2() throws {
    withDependencies {
      $0.defaultDatabase = previewDatabase()
    } operation: {
      withSnapshotTesting(record: .failed) {
        TestSupport.assertSnapshot(matching: DelayEffectView.preview(presetId: 2), config: .landscape)
      }
    }
  }

  @Test
  func preview3() throws {
    withDependencies {
      $0.defaultDatabase = previewDatabase()
    } operation: {
      withSnapshotTesting(record: .failed) {
        TestSupport.assertSnapshot(matching: DelayEffectView.preview(presetId: 3), config: .landscape)
      }
    }
  }
}

private actor MockDelayDevice {
  private var config: DelayConfig.Draft = .init(presetId: -1)
  private var timesChanged: Int = 0

  func getTimesChanged() -> Int { timesChanged }

  func setConfig(_ config: DelayConfig.Draft) {
    self.config = config
    self.timesChanged += 1
  }
}

private func addDelayConfigs(_ db: Database) throws {
  try TestSupport.addMockPresets(db)
  try DelayConfig.insert {
    DelayConfig.Draft(
      time: 0.5,
      feedback: 80,
      cutoff: 8000.0,
      wetDryMix: 50.0,
      enabled: true,
      presetId: 1
    )
    DelayConfig.Draft(
      time: 1.0,
      feedback: -70,
      cutoff: 12000.0,
      wetDryMix: 100.0,
      enabled: true,
      presetId: 2
    )
    DelayConfig.Draft(
      time: 1.5,
      feedback: 80,
      cutoff: 8000.0,
      wetDryMix: 50.0,
      enabled: false,
      presetId: 3
    )
  }
  .execute(db)
}
