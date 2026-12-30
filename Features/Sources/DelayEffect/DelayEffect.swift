// Copyright © 2025 Brad Howes. All rights reserved.

public import AUv3Controls
public import CasePaths
public import ComposableArchitecture
public import FeatureSupport
public import Models
import SQLiteData
public import SwiftUI
public import Tagged

@Reducer
public struct DelayEffect {
  public static let unsetPresetId: Preset.ID = State.unsetPresetId

  @ObservableState
  public struct State: Equatable, EffectConfigState {
    public var activePresetId: Preset.ID?
    public var config: DelayConfig.Draft
    public var enabled: ToggleFeature.State
    public var locked: ToggleFeature.State
    public var time: KnobFeature.State
    public var feedback: KnobFeature.State
    public var cutoff: KnobFeature.State
    public var wetDryMix: KnobFeature.State
    public var dirty: Bool

    public init(
      presetId: Preset.ID = DelayEffect.unsetPresetId,
      dirty: Bool = false,
      activePresetId: Preset.ID? = nil
    ) {
      @Shared(.delayLockEnabled) var locked

      let config = DelayConfig.draft(for: presetId)
      log.debug("config: \(config)")

      self.config = config
      self.locked = .init(isOn: locked, displayName: "Lock")
      self.enabled = .init(isOn: config.enabled, displayName: "On")
      self.time = .init(
        value: config.time,
        displayName: "Time",
        minimumValue: 0.0,
        maximumValue: 2.0,
        logarithmic: true
      )
      self.feedback = .init(
        value: config.feedback,
        displayName: "Feedback",
        minimumValue: -100.0,
        maximumValue: 100.0,
        logarithmic: false
      )
      self.cutoff = .init(
        value: config.cutoff,
        displayName: "Cutoff",
        minimumValue: 10.0,
        maximumValue: 20_000.0,
        logarithmic: true
      )
      self.wetDryMix = .init(
        value: config.wetDryMix,
        displayName: "Amount",
        minimumValue: 0.0,
        maximumValue: 100.0,
        logarithmic: false
      )
      self.dirty = dirty
      self.activePresetId = activePresetId

      @Dependency(\.delayDevice) var delayDevice
      delayDevice.setConfig(config)
    }
  }

  public enum Action {
    case activePresetIdChanged(Preset.ID?)
    case applyConfigForPreset(Preset.ID)
    case cutoff(KnobFeature.Action)
    case deinitialize
    case enabled(ToggleFeature.Action)
    case feedback(KnobFeature.Action)
    case locked(ToggleFeature.Action)
    case saveDebounced
    case time(KnobFeature.Action)
    case updateDebounced
    case wetDryMix(KnobFeature.Action)
  }

  public init() {}

  @Dependency(\.continuousClock) var clock
  @Dependency(\.mainQueue) private var mainQueue
  @Dependency(\.delayDevice) private var delayDevice
  @Dependency(\.debounceDurations) private var debounceDurations

  public var body: some ReducerOf<Self> {

    Scope(state: \.enabled, action: \.enabled) { ToggleFeature() }
    Scope(state: \.locked, action: \.locked) { ToggleFeature() }
    Scope(state: \.time, action: \.time) { KnobFeature() }
    Scope(state: \.feedback, action: \.feedback) { KnobFeature() }
    Scope(state: \.cutoff, action: \.cutoff) { KnobFeature() }
    Scope(state: \.wetDryMix, action: \.wetDryMix) { KnobFeature() }

    Reduce { state, action in
      log.action("DelayEffect", action)
      return switch action {
      case .activePresetIdChanged(let presetId): activePresetIdChanged(&state, presetId: presetId)
      case .applyConfigForPreset(let presetId): applyConfigForPreset(&state, presetId: presetId)
      case .cutoff(.delegate(.valueChanged)): updateAndSave(&state, path: \.cutoff, value: state.cutoff.value)
      case .cutoff: .none
      case .deinitialize: deinitialize(&state)
      case .enabled: updateAndSave(&state, path: \.enabled, value: state.enabled.isOn)
      case .feedback(.delegate(.valueChanged)): updateAndSave(&state, path: \.feedback, value: state.feedback.value)
      case .feedback: .none
      case .locked: updateLocked(&state)
      case .saveDebounced: saveDebounced(&state)
      case .time(.delegate(.valueChanged)): updateAndSave(&state, path: \.time, value: state.time.value)
      case .time: .none
      case .updateDebounced: updateDebounced(&state)
      case .wetDryMix(.delegate(.valueChanged)): updateAndSave(&state, path: \.wetDryMix, value: state.wetDryMix.value)
      case .wetDryMix: .none
      }
    }
  }

  private enum CancelId: String, CaseIterable {
    case delayEffectApplyConfigForPreset
    case delayEffectSaveDebouncer
    case delayEffectUpdateDebouncer
  }
}

extension DelayEffect {

  private func activePresetIdChanged(_ state: inout State, presetId: Preset.ID?) -> Effect<Action> {
    switch state.presetChange(to: presetId) {
    case nil:
      log.info("activePresetIdChanged - nothing to do")
      return .none

    case .apply(let presetId):
      log.info("activePresetIdChanged - nothing to save")
      return applyConfigForPreset(&state, presetId: presetId)

    case let .saveThenApply(toSave, presetId):
      log.info("activePresetIdChanged - saving")
      // Save current changes and then apply new config. Order is important here. We do not want the `save` to be cancelled or
      // else we could lose changes made by the user. We do allow cancelling the `applyConfigForPreset` since we only care about
      // the last call.
      return .concatenate(
        .run { _ in DelayConfig.Draft.save(toSave) },
        .run { send in await send(.applyConfigForPreset(presetId)) }
          .cancellable(id: CancelId.delayEffectApplyConfigForPreset, cancelInFlight: true)
      )
    }
  }

  private func applyConfigForPreset(_ state: inout State, presetId: Preset.ID) -> Effect<Action> {
    log.info("applyConfigForPreset BEGIN - \(presetId)")
    let now = state.config
    log.debug("applyConfigForPreset - now: \(now)")
    let new = DelayConfig.draft(for: presetId, cloning: now)
    log.debug("applyConfigForPreset - new: \(new)")

    guard let sync = state.install(new, for: presetId, setConfig: delayDevice.setConfig) else { return .none }

    return .merge(
      .send(.enabled(.setValue(new.enabled))),
      .send(.time(sync.knob(new.time))),
      .send(.feedback(sync.knob(new.feedback))),
      .send(.cutoff(sync.knob(new.cutoff))),
      .send(.wetDryMix(sync.knob(new.wetDryMix))),
    )
  }

  private func deinitialize(_ state: inout State) -> Effect<Action> {
    state.saveIfDirty()
    return .merge(CancelId.allCases.map { .cancel(id: $0) })
  }

  private func runDebouncers(_ state: inout State) -> Effect<Action> {
    state.dirty = true
    let debounceDurations = self.debounceDurations
    return .merge(
      .run { [clock] send in
        try await clock.sleep(for: debounceDurations.effectsDisplayUpdates)
        if Task.isCancelled { return }
        await send(.updateDebounced)
      }.cancellable(id: CancelId.delayEffectUpdateDebouncer, cancelInFlight: true),
      .run(priority: .utility) { [clock] send in
        try await clock.sleep(for: debounceDurations.effectsConfigurationSaves)
        if Task.isCancelled { return }
        await send(.saveDebounced)
      }.cancellable(id: CancelId.delayEffectSaveDebouncer, cancelInFlight: true)
    )
  }

  private func saveDebounced(_ state: inout State) -> Effect<Action> {
    state.saveIfDirty()
    return .none
  }

  private func updateAndSave<T: BinaryFloatingPoint>(
    _ state: inout State,
    path: WritableKeyPath<DelayConfig.Draft, T>,
    value: T
  ) -> Effect<Action> {
    state.update(path, to: value) ? configChanged(&state) : .none
  }

  private func updateAndSave<T: Equatable>(
    _ state: inout State,
    path: WritableKeyPath<DelayConfig.Draft, T>,
    value: T
  ) -> Effect<Action> {
    state.update(path, to: value) ? configChanged(&state) : .none
  }

  private func configChanged(_ state: inout State) -> Effect<Action> {
    let config = state.config
    log.info("updateAndSave - \(config, privacy: .public)")
    return runDebouncers(&state)
  }

  private func updateDebounced(_ state: inout State) -> Effect<Action> {
    delayDevice.setConfig(state.config)
    return .none
  }

  private func globalToLocalConfig(_ state: inout State) -> Effect<Action> {
    guard let presetId = state.activePresetId else { return .none }
    var localConfig = DelayConfig.draft(for: presetId)
    localConfig.time = state.config.time
    localConfig.feedback = state.config.feedback
    localConfig.cutoff = state.config.cutoff
    localConfig.wetDryMix = state.config.wetDryMix
    localConfig.enabled = state.config.enabled
    state.config = localConfig
    delayDevice.setConfig(state.config)
    // The preset now holds the global settings, so they must be persisted
    state.dirty = true
    return saveDebounced(&state)
  }

  private func updateLocked(_ state: inout State) -> Effect<Action> {
    @Shared(.delayLockEnabled) var locked
    $locked.withLock { $0 = state.locked.isOn }
    if !state.locked.isOn && state.config.enabled {
      return globalToLocalConfig(&state)
    }
    return .none
  }
}

public struct DelayEffectView: View {
  @Bindable private var store: StoreOf<DelayEffect>
  @Environment(\.controlSpacing) var controlSpacing

  public init(store: StoreOf<DelayEffect>) {
    self.store = store
  }

  public var body: some View {
    NamedKnobCollectionContainer(
      enabled: store.enabled.isOn,
      title: "Delay",
      onOff: OnOff(store: store),
      globalLock: GlobalLock(store: store)
    ) {
      HStack(alignment: .center, spacing: controlSpacing) {
        KnobView(store: store.scope(state: \.time, action: \.time))
          .helpInfoViewTag(.delayTime)
        KnobView(store: store.scope(state: \.feedback, action: \.feedback))
          .helpInfoViewTag(.delayFeedback)
        KnobView(store: store.scope(state: \.cutoff, action: \.cutoff))
          .helpInfoViewTag(.delayCutoff)
        KnobView(store: store.scope(state: \.wetDryMix, action: \.wetDryMix))
          .helpInfoViewTag(.delayAmount)
      }
    }
  }
}

private struct OnOff: View {
  @State var store: StoreOf<DelayEffect>

  var body: some View {
    ToggleView(store: store.scope(state: \.enabled, action: \.enabled))
      .helpInfoViewTag(.delayOn)
  }
}

private struct GlobalLock: View {
  @State var store: StoreOf<DelayEffect>

  var body: some View {
    ToggleView(store: store.scope(state: \.locked, action: \.locked)) {
      Image(systemName: .effectsLockButtonImageName)
    }
    .helpInfoViewTag(.delayLock)
  }
}

private let log: Logger = .init(category: "DelayEffect")

#if DEBUG

extension DelayEffectView {
  static func preview(presetId: Preset.ID) -> some View {
    installApplicationFont()

    var theme = Theme()
    theme.fonts.value = .effectsControl
    theme.knob.trackStrokeStyle = StrokeStyle(lineWidth: 5, lineCap: .round)
    theme.knob.valueStrokeStyle = StrokeStyle(lineWidth: 3, lineCap: .round)
    theme.toggle.onIndicatorSystemName = .effectsToggleOnButtonImageName
    theme.toggle.offIndicatorSystemName = .effectsToggleOffButtonImageName

    let store = Store(initialState: .init()) { DelayEffect() }

    return VStack {
      ScrollView(.horizontal) {
        DelayEffectView(store: store)
          .environment(\.auv3ControlsTheme, theme)
      }
      .padding()
      .border(theme.colors.controlBackground, width: 1)
      Button("Preset 1") {
        store.send(.activePresetIdChanged(1))
      }
      Button("Preset 2") {
        store.send(.activePresetIdChanged(2))
      }
      Button("Preset 3") {
        store.send(.activePresetIdChanged(3))
      }
    }
  }
}

#Preview {
  // swiftlint:disable:next redundant_discardable_let
  let _ = prepareDependencies {
    // swiftlint:disable:next force_try
    $0.defaultDatabase = try! appDatabase { db in
      try DelayConfig.insert {
        DelayConfig.Draft(
          time: 0.5,
          feedback: 80,
          cutoff: 8000.0,
          wetDryMix: 50.0,
          enabled: true,
          presetId: 1
        )
      }
      .execute(db)
      try DelayConfig.insert {
        DelayConfig.Draft(
          time: 1.0,
          feedback: -70,
          cutoff: 12000.0,
          wetDryMix: 100.0,
          enabled: true,
          presetId: 2
        )
      }
      .execute(db)
      try DelayConfig.insert {
        DelayConfig.Draft(
          time: 1.5,
          feedback: 0,
          cutoff: 3000.0,
          wetDryMix: 25.0,
          enabled: false,
          presetId: 3
        )
      }
      .execute(db)
    }

    $0.delayDevice = .init(effect: nil, setConfig: { print("DelayDevice.setConfig:", $1) })
  }

  DelayEffectView.preview(presetId: 2)
}

#endif // DEBUG
