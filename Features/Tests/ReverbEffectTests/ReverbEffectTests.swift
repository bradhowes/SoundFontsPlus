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

  /**
   Create a test store. It is non-exhaustive so that tests only assert end results (config, dirty flag, database
   contents) and not the internal traffic of the knob and toggle features, which is covered by AUv3Controls tests.

   NOTE: `initialState` must stay an autoclosure so that the state is created inside the test store's dependency context
   (the state's initializer uses `reverbDevice` and the knob formatters use dependencies).
   */
  fileprivate func store(initialState: @autoclosure () -> ReverbEffect.State = .init()) -> TestStoreOf<ReverbEffect> {
    let store = TestStoreOf<ReverbEffect>(initialState: initialState()) {
      ReverbEffect()
    } withDependencies: {
      $0.reverbDevice = .init(effect: nil, setConfig: { _, config in Task { await device.setConfig(config) } })
    }
    store.exhaustivity = .off
    return store
  }

  func initialized(_ closure: (_ store: TestStoreOf<ReverbEffect>) async throws -> Void) async throws {
    let store = store()
    await store.send(\.activePresetIdChanged, 1) {
      $0.activePresetId = 1
      $0.config = ReverbConfig.Draft(ReverbConfig.with(presetId: 1)!)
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
      $0.config = ReverbConfig.Draft(ReverbConfig.with(presetId: 1)!)
    }
    await store.receive(\.enabled.setValue, true) { $0.enabled.isOn = true }
    await store.receive(\.wetDryMix.setValueSilently, 50.0)
    await store.receive(\.wetDryMix.title.valueChanged) { $0.wetDryMix.title.formattedValue = "50" }
    await store.receive(\.wetDryMix.track.valueChanged, 50.0)
    await store.receive(\.wetDryMix.delegate.valueChanged)

    #expect(store.state.wetDryMix.value.isApproximatelyEqual(to: 50.0))

    await store.send(.deinitialize)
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

      expectNoDifference(ReverbConfig.with(presetId: 1).map(ReverbConfig.Draft.init), store.state.config)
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

      await store.send(.roomPresetChanged(.cathedral)) {
        $0.config.roomPreset = .cathedral
        $0.dirty = true
      }

      await testClock.advance(by: debounceDurations.effectsDisplayUpdates)
      await store.receive(\.updateDebounced)

      await testClock.advance(by: debounceDurations.effectsConfigurationSaves)
      await store.receive(\.saveDebounced) { $0.dirty = false }

      expectNoDifference(ReverbConfig.with(presetId: 1).map(ReverbConfig.Draft.init), store.state.config)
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

      expectNoDifference(ReverbConfig.with(presetId: 1).map(ReverbConfig.Draft.init), store.state.config)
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

    // While locked, the toggle changes the display but not the per-preset config.
    await store.send(.enabled(.toggleTapped(true))) { $0.enabled.isOn = true }
    await store.send(.enabled(.toggleTapped(false))) { $0.enabled.isOn = false }
    #expect(store.state.config.enabled == false)
    #expect(store.state.dirty == false)

    await store.send(.locked(.toggleTapped(false))) { $0.locked.isOn = false }

    #expect(await device.getTimesChanged() == 1)
  }

  @Test
  func globalLockDisabledSavesGlobalConfigToActivePreset() async throws {
    $reverbLockEnabled.withLock { $0 = true }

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
    let saved = try #require(ReverbConfig.with(presetId: 2))
    expectNoDifference(ReverbConfig.Draft(saved), store.state.config)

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

  @Test
  func presetIdChanged() async throws {
    try await initialized { store in
      #expect(store.state.config.id == 1)

      await store.send(\.activePresetIdChanged, 2) {
        $0.activePresetId = 2
        $0.config = ReverbConfig.Draft(ReverbConfig.with(presetId: 2)!)
      }
      await store.skipReceivedActions(strict: false)

      // The controls now show preset 2's settings.
      #expect(store.state.enabled.isOn == true)
      #expect(store.state.wetDryMix.value.isApproximatelyEqual(to: 81.0))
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
