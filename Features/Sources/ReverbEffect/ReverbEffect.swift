// Copyright © 2025 Brad Howes. All rights reserved.

public import AVFAudio.AVAudioUnitReverb
public import AUv3Controls
public import CasePaths
public import ComposableArchitecture
import FeatureSupport
public import Models
import SQLiteData
public import SwiftUI
public import Tagged

@Reducer
public struct ReverbEffect {
  public static let unsetPresetId: Preset.ID = -1

  @ObservableState
  public struct State: Equatable {
    public var activePresetId: Preset.ID?
    public var config: ReverbConfig.Draft
    public var enabled: ToggleFeature.State
    public var locked: ToggleFeature.State
    public var wetDryMix: KnobFeature.State
    public var dirty: Bool {
      didSet {
        let value = self.dirty
        log.debug("dirty was changed - \(value)")
      }
    }

    public init(
      presetId: Preset.ID = ReverbEffect.unsetPresetId,
      dirty: Bool = false,
      activePresetId: Preset.ID? = nil
    ) {
      @Shared(.reverbLockEnabled) var locked

      let config = ReverbConfig.draft(for: presetId)
      log.debug("config: \(config)")

      self.config = config
      self.locked = .init(isOn: locked, displayName: "Lock")
      self.enabled = .init(isOn: config.enabled, displayName: "On")
      self.wetDryMix = .init(
        value: config.wetDryMix,
        displayName: "Amount",
        minimumValue: 0.0,
        maximumValue: 100.0,
        logarithmic: false
      )
      self.dirty = dirty
      self.activePresetId = activePresetId

      @Dependency(\.reverbDevice) var reverbDevice
      reverbDevice.setConfig(config)
    }
  }

  public enum Action {
    case activePresetIdChanged(Preset.ID?)
    case applyConfigForPreset(Preset.ID)
    case deinitialize
    case enabled(ToggleFeature.Action)
    case locked(ToggleFeature.Action)
    case roomPresetChanged(AVAudioUnitReverbPreset)
    case saveDebounced
    case updateDebounced
    case wetDryMix(KnobFeature.Action)
  }

  public init() {}

  @Dependency(\.continuousClock) var clock
  @Dependency(\.mainQueue) private var mainQueue
  @Dependency(\.reverbDevice) private var reverbDevice
  @Dependency(\.debounceDurations) private var debounceDurations

  public var body: some ReducerOf<Self> {

    Scope(state: \.enabled, action: \.enabled) { ToggleFeature() }
    Scope(state: \.locked, action: \.locked) { ToggleFeature() }
    Scope(state: \.wetDryMix, action: \.wetDryMix) { KnobFeature() }

    Reduce { state, action in
      log.action("ReverbEffect", action)
      return switch action {
      case .activePresetIdChanged(let presetId): activePresetIdChanged(&state, presetId: presetId)
      case .applyConfigForPreset(let presetId): applyConfigForPreset(&state, presetId: presetId)
      case .deinitialize: deinitialize(&state)
      case .enabled: updateAndSave(&state, path: \.enabled, value: state.enabled.isOn)
      case .locked: updateLocked(&state)
      case .roomPresetChanged(let value): updateAndSave(&state, path: \.roomPreset, value: value)
      case .saveDebounced: saveDebounced(&state)
      case .updateDebounced: updateDebounced(&state)
      case .wetDryMix(.track(.valueChanged(let value))): updateAndSave(&state, path: \.wetDryMix, value: value)
      case .wetDryMix: .none
      }
    }
  }

  private enum CancelId: String, CaseIterable {
    case reverbEffectApplyConfigForPreset
    case reverbEffectSaveDebouncer
    case reverbEffectUpdateDebouncer
  }
}

extension ReverbEffect {

  private func activePresetIdChanged(_ state: inout State, presetId: Preset.ID?) -> Effect<Action> {
    log.info("activePresetIdChanged BEGIN")

    // Nothing to do?
    guard
      !state.locked.isOn,
      let presetId,
      state.config.presetId != presetId
    else {
      log.info("activePresetIdChanged END - nothing to do")
      return .none
    }

    // Nothing to save?
    guard
      state.config.presetId != Self.unsetPresetId,
      state.dirty
    else {
      log.info("activePresetIdChanged END - nothing to save")
      return applyConfigForPreset(&state, presetId: presetId)
    }

    log.info("activePresetIdChanged END - saving")
    // Save current changes and then apply new config. Order is important here.
    return .concatenate(
      .run { [toSave = state.config] _ in ReverbConfig.save(config: toSave) },
      .run { send in await send(.applyConfigForPreset(presetId)) }
        .cancellable(id: CancelId.reverbEffectApplyConfigForPreset, cancelInFlight: true)
    )
  }

  private func applyConfigForPreset(_ state: inout State, presetId: Preset.ID) -> Effect<Action> {
    log.info("applyConfigForPreset - \(presetId)")
    let now = state.config
    log.debug("applyConfigForPreset - now: \(now)")
    let new = ReverbConfig.draft(for: presetId, cloning: now)
    log.debug("applyConfigForPreset - new: \(new)")

    state.dirty = false

    let changed = now != new
    if changed {
      state.config = new
      reverbDevice.setConfig(new)
    }

    defer { state.activePresetId = presetId }

    if state.activePresetId == nil {
      return .merge(
        .send(.enabled(.setValue(new.enabled))),
        .send(.wetDryMix(.setValueSilently(new.wetDryMix)))
      )
    } else if changed {
      return .merge(
        .send(.enabled(.setValue(new.enabled))),
        .send(.wetDryMix(.setValue(new.wetDryMix)))
      )
    }

    return .none
  }

  private func deinitialize(_ state: inout State) -> Effect<Action> {
    if state.dirty { saveDebounced(&state) }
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
      }.cancellable(id: CancelId.reverbEffectUpdateDebouncer, cancelInFlight: true),
      .run(priority: .utility) { [clock] send in
        try await clock.sleep(for: debounceDurations.effectsConfigurationSaves)
        if Task.isCancelled { return }
        await send(.saveDebounced)
      }.cancellable(id: CancelId.reverbEffectSaveDebouncer, cancelInFlight: true)
    )
  }

  @discardableResult
  private func saveDebounced(_ state: inout State) -> Effect<Action> {
    state.dirty = false
    if let presetId = state.activePresetId,
       state.config.presetId == presetId,
       let found = ReverbConfig.save(config: state.config) {
      state.config = .init(found)
    }
    return .none
  }

  private func updateAndSave<T: BinaryFloatingPoint>(
    _ state: inout State,
    path: WritableKeyPath<ReverbConfig.Draft, T>,
    value: T
  ) -> Effect<Action> {
    guard
      let presetId = state.activePresetId,
      abs(state.config[keyPath: path] - value) > 1e-8
    else {
      return .none
    }
    state.config.presetId = presetId
    state.config[keyPath: path] = value
    let config = state.config
    log.info("updateAndSave - \(config, privacy: .public)")
    return runDebouncers(&state)
  }

  private func updateAndSave<T: Equatable>(
    _ state: inout State,
    path: WritableKeyPath<ReverbConfig.Draft, T>,
    value: T
  ) -> Effect<Action> {
    guard
      let presetId = state.activePresetId,
      state.config[keyPath: path] != value
    else {
      return .none
    }
    state.config.presetId = presetId
    state.config[keyPath: path] = value
    let config = state.config
    log.info("updateAndSave - \(config, privacy: .public)")
    return runDebouncers(&state)
  }

  private func updateDebounced(_ state: inout State) -> Effect<Action> {
    reverbDevice.setConfig(state.config)
    return .none
  }

  private func globalToLocalConfig(_ state: inout State) -> Effect<Action> {
    guard let presetId = state.activePresetId else { return .none }
    var localConfig = ReverbConfig.draft(for: presetId)
    localConfig.roomPreset = state.config.roomPreset
    localConfig.wetDryMix = state.config.wetDryMix
    localConfig.enabled = state.config.enabled
    state.config = localConfig
    reverbDevice.setConfig(state.config)
    return saveDebounced(&state)
  }

  private func updateLocked(_ state: inout State) -> Effect<Action> {
    @Shared(.reverbLockEnabled) var locked
    $locked.withLock { $0 = state.locked.isOn }
    if !state.locked.isOn && state.config.enabled {
      return globalToLocalConfig(&state)
    }
    return .none
  }
}

public struct ReverbEffectView: View {
  @Bindable private var store: StoreOf<ReverbEffect>
  @Environment(\.auv3ControlsTheme) private var theme
  @Environment(\.controlSpacing) var controlSpacing
  private let pickerWidth = 140.0

  public init(store: StoreOf<ReverbEffect>) {
    self.store = store
  }

  public var body: some View {
    NamedKnobCollectionContainer(
      enabled: store.enabled.isOn,
      title: "Reverb",
      onOff: OnOff(store: store),
      globalLock: GlobalLock(store: store)
    ) {
      HStack(alignment: .center, spacing: controlSpacing) {
        VStack {
          Picker("Room", selection: $store.config.roomPreset.sending(\.roomPresetChanged)) {
            ForEach(AVAudioUnitReverbPreset.allCases, id: \.self) { room in
              Text(room.name)
                .tag(room)
                .font(theme.fonts.value)
                .fontWeight(theme.fonts.valueWeight)
                // .foregroundStyle(theme.controlForegroundColor)
                .fixedSize()
            }
          }
          .fixedSize()
          .helpInfoViewTag(.reverbRoom)
#if os(iOS)
          .pickerStyle(.menu)
          // .tint(.alternateAccentColor)
          .frame(width: pickerWidth)
#endif
          Text("Environment")
            .foregroundStyle(theme.colors.controlForeground)
            .font(theme.fonts.label)
        }
        KnobView(store: store.scope(state: \.wetDryMix, action: \.wetDryMix))
          .helpInfoViewTag(.reverbAmount)
      }
    }
  }
}

private struct OnOff: View {
  @State var store: StoreOf<ReverbEffect>

  var body: some View {
    ToggleView(store: store.scope(state: \.enabled, action: \.enabled))
      .helpInfoViewTag(.reverbOn)
  }
}

private struct GlobalLock: View {
  @State var store: StoreOf<ReverbEffect>

  var body: some View {
    ToggleView(store: store.scope(state: \.locked, action: \.locked)) {
      Image(systemName: .effectsLockButtonImageName)
    }
    .helpInfoViewTag(.reverbLock)
  }
}

private let log: Logger = .init(category: "ReverbEffect")

#if DEBUG

extension ReverbEffectView {
  static var preview: some View {

    installApplicationFont()

    var theme = Theme()
    theme.fonts.value = .effectsControl
    theme.knob.trackStrokeStyle = StrokeStyle(lineWidth: 5, lineCap: .round)
    theme.knob.valueStrokeStyle = StrokeStyle(lineWidth: 3, lineCap: .round)
    theme.toggle.onIndicatorSystemName = .effectsToggleOnButtonImageName
    theme.toggle.offIndicatorSystemName = .effectsToggleOffButtonImageName

    let store = Store(initialState: .init()) { ReverbEffect() }

    return VStack {
      ScrollView(.horizontal) {
        ReverbEffectView(store: store)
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
    }
  }
}

#Preview {
  // swiftlint:disable:next redundant_discardable_let
  let _ = prepareDependencies {
    installApplicationFont()
    $0.defaultDatabase = previewDatabase()
    $0.reverbDevice = ReverbDevice.testValue
  }

  ReverbEffectView.preview
    .environment(\.font, Font.body)
}

#endif // DEBUG
