// Copyright © 2025 Brad Howes. All rights reserved.

import AVFAudio
import ComposableArchitecture
import HostPresets
import HostSettings
import HostSupport
import HostSynths
import OSLog
import SwiftUI
import TypedFullState

@Reducer
public struct HostRoot {

  @MainActor
  public static func makeWithDependencies() -> StoreOf<HostRoot> {
    Dependencies.prepareDependencies {
      $0.presetsStore = .liveValue
    }

    return .init(initialState: .init()) {
      HostRoot()
    }
  }

  @Reducer
  public enum Destination {
    case settings(HostSettings.Settings)
  }

  @ObservableState
  public struct State: Equatable {
    @Presents public var destination: Destination.State?

    public var synthsList: SynthsList.State
    public var presetsList: PresetsList.State
    public var songPlaying: Bool
    public var pendingPlayback: PlaybackRequest?
    public var audioSessionError: String?
    public var audioInterrupted = false
    public let engine = AVAudioEngine()

    public init(instances: SynthsList.State? = nil, presets: PresetsList.State? = nil) {
      self.synthsList = instances ?? .init()
      self.presetsList = presets ?? .init()
      self.songPlaying = false
    }
  }

  public enum PlaybackRequest: Equatable, Sendable {
    case note(UUID)
    case loop(UUID)

    var id: UUID {
      switch self {
      case .note(let id), .loop(let id): return id
      }
    }
  }

  public enum Action: BindableAction {
    case binding(BindingAction<State>)
    case destination(PresentationAction<Destination.Action>)
    case initialize
    case synthsList(SynthsList.Action)
    case noteButtonTapped
    case audioSessionActivated(UUID)
    case audioSessionFailed(UUID, String)
    case audioInterruptionBegan(wasSuspended: Bool)
    case audioInterruptionEnded
    case playButtonTapped
    case presetsList(PresetsList.Action)
  }

  public init() {}

  @Dependency(\.uuid) var uuid
  @Dependency(\.hostSessionActivation) var activateAudioSession

  public var body: some ReducerOf<Self> {
    BindingReducer()
    Scope(state: \.synthsList, action: \.synthsList) { SynthsList() }
    Scope(state: \.presetsList, action: \.presetsList) { PresetsList() }

    Reduce { state, action in
      switch action {

      case .binding: return .none
      case .destination(.presented(.settings(.delegate(.configurationChanged)))): return .send(.synthsList(.initialize))
      case .destination: return .none
      case .initialize: return initialize(&state)
      case .synthsList(.delegate(.settingsButtonTapped)): return settingsButtonTapped(&state)
      case .synthsList(.delegate(.added(instance: let instance))): return instanceCreated(&state, instance: instance)
      case .synthsList(.delegate(.removed(instance: let instance))): return instanceRemoved(&state, instance: instance)
      case .synthsList(.delegate(.creationSettled)):
        guard state.synthsList.pendingRequests.isEmpty, state.synthsList.shouldRestorePreset else { return .none }
        state.synthsList.shouldRestorePreset = false
        return restoreActivePreset(&state)
      case .synthsList: return .none
      case .noteButtonTapped: return playNote(&state)
      case .audioSessionActivated(let id): return audioSessionActivated(&state, id: id)
      case .audioSessionFailed(let id, let message):
        guard let request = state.pendingPlayback, request.id == id else { return .none }
        state.pendingPlayback = nil
        if case .loop = request { state.songPlaying = false }
        state.audioSessionError = message
        return .none
      case .audioInterruptionBegan(let wasSuspended):
        state.audioInterrupted = !wasSuspended
        return stopPlaying(&state)
      case .audioInterruptionEnded:
        state.audioInterrupted = false
        return .none
      case .playButtonTapped: return playButtonTapped(&state)
      case .presetsList(.delegate(.presetActivated(let fullStates))): return presetActivated(&state, fullStates: fullStates)
      case .presetsList(.delegate(.updateActivePresetRequested)): return updateActivePresetRequested(&state)
      case .presetsList: return .none
      }
    }
    .ifLet(\.$destination, action: \.destination)
  }

  private enum CancelId {
    case sessionActivation
    case interruptionMonitor
  }
}

extension HostRoot {

  private func instanceCreated(_ state: inout State, instance: SynthInstance) -> Effect<Action> {
    log.info("instanceCreated BEGIN")
    let stopEffect = stopPlaying(&state)
    state.engine.attach(instance.audioUnit)
    state.engine.connect(instance.audioUnit, to: state.engine.mainMixerNode, format: AudioSession.audioFormat)
    log.info("instanceCreated END")
    return stopEffect
  }

  private func initialize(_ state: inout State) -> Effect<Action> {
    state.engine.connect(state.engine.mainMixerNode, to: state.engine.outputNode, format: AudioSession.audioFormat)
    return .merge(
      .send(.synthsList(.initialize)),
      .send(.presetsList(.initialize)),
      monitorInterruptions()
    )
  }

  private func monitorInterruptions() -> Effect<Action> {
#if os(iOS)
    return .run { send in
      for await notification in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { continue }
        switch type {
        case .began:
          let suspended: Bool
          if #available(iOS 16.0, *) {
            suspended = false
          } else {
            let reason = notification.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt
            suspended = reason == AVAudioSession.InterruptionReason.appWasSuspended.rawValue
          }
          await send(.audioInterruptionBegan(wasSuspended: suspended))
        case .ended:
          await send(.audioInterruptionEnded)
        @unknown default: break
        }
      }
    }.cancellable(id: CancelId.interruptionMonitor, cancelInFlight: true)
#else
    return .none
#endif
  }

  private func instanceRemoved(_ state: inout State, instance: SynthInstance) -> Effect<Action> {
    let stopEffect = stopPlaying(&state)
    instance.audioUnit.auAudioUnit.reset()
    state.engine.disconnectNodeOutput(instance.audioUnit)
    state.engine.detach(instance.audioUnit)
    return stopEffect
  }

  private func playButtonTapped(_ state: inout State) -> Effect<Action> {
    state.songPlaying ? stopPlaying(&state) : startPlaying(&state)
  }

  private func playNote(_ state: inout State) -> Effect<Action> {
    guard !state.audioInterrupted, state.pendingPlayback == nil else { return .none }
    return activateSession(&state, request: .note(uuid()))
  }

  private func presetActivated(_ state: inout State, fullStates: TypedFullStateCollection) -> Effect<Action> {
    log.info("presetActivated BEGIN - fullStates count: \(fullStates.count)")
    guard state.synthsList.pendingRequests.isEmpty else {
      log.info("presetActivated END - pending instances")
      return .none
    }

    for (index, slot) in state.synthsList.slots.enumerated() where index < fullStates.count {
      guard let slot, let row = state.synthsList.rows[id: slot] else { continue }
      log.info("presetActivate - updating instance \(index)")
      let audioUnit = row.instance.audioUnit.auAudioUnit
      let typedFullState = index < fullStates.count ? fullStates[index] : nil
      log.info("presetActivated - before setting fullState - \(String(describing: typedFullState))")
      audioUnit.fullState = FullState.make(from: typedFullState)
      log.info("presetActivated - after setting fullState - audioUnitShortName: \(String(describing: audioUnit.audioUnitShortName))")
    }

    log.info("presetActivated END")
    return .none
  }

  private func restoreActivePreset(_ state: inout State) -> Effect<Action> {
    log.info("restoreActivePreset BEGIN")
    @Shared(.activePreset) var activePreset
    guard
      let activePreset,
      let index = state.presetsList.rows.index(id: activePreset)
    else {
      log.info("restoreActivePreset END - cannot restore active preset")
      return .none
    }

    let fullStates = state.presetsList.rows[index].preset.fullStateCollection
    return presetActivated(&state, fullStates: fullStates)
  }

  private func settingsButtonTapped(_ state: inout State) -> Effect<Action> {
    state.destination = .settings(.init())
    return .none
  }

  @discardableResult
  private func startEngine(_ state: inout State) -> Effect<Action> {
    guard !state.engine.isRunning else { return .none }
    for row in state.synthsList.rows {
      row.instance.audioUnit.auAudioUnit.reset()
    }
    do {
      try state.engine.start()
      // Flush notes whose note-off could not be rendered before the graph stopped.
      for row in state.synthsList.rows {
        row.instance.audioUnit.auAudioUnit.stopAllNotes()
      }
      log.info("engine started")
    } catch {
      fatalError("Failed to start engine - \(error)")
    }
    return .none
  }

  private func startPlaying(_ state: inout State) -> Effect<Action> {
    guard !state.audioInterrupted, state.pendingPlayback == nil else { return .none }
    state.songPlaying = true
    return activateSession(&state, request: .loop(uuid()))
  }

  @discardableResult
  private func stopPlaying(_ state: inout State) -> Effect<Action> {
    state.pendingPlayback = nil
    if state.songPlaying == true {
      state.songPlaying = false
    }
    if state.engine.isRunning {
      state.engine.stop()
    }
    for row in state.synthsList.rows {
      row.instance.audioUnit.auAudioUnit.reset()
    }
    return .merge(.cancel(id: CancelId.sessionActivation), .send(.synthsList(.stopLoops)))
  }

  private func updateActivePresetRequested(_ state: inout State) -> Effect<Action> {
    log.info("updateActivePresetRequested BEGIN")
    do {
      let fullStates: TypedFullStateCollection = try state.synthsList.slots.map { slot in
        guard let slot, let row = state.synthsList.rows[id: slot] else { return nil }
        return try row.instance.audioUnit.auAudioUnit.fullState?.asTypedAny()
      }
      log.info("updateActivePresetRequested END - \(fullStates)")
      return .send(.presetsList(.updateActivePreset(fullStates: fullStates)))
    } catch {
      log.error("updateActivePresetRequested - failed: \(error.localizedDescription)")
    }

    log.info("updateActivePresetRequested END")
    return .none
  }

  private func activateSession(_ state: inout State, request: PlaybackRequest) -> Effect<Action> {
    state.pendingPlayback = request
    state.audioSessionError = nil
    return .run { [activateAudioSession] send in
      do {
        try await activateAudioSession.activate()
        await send(.audioSessionActivated(request.id))
      } catch is CancellationError {
        return
      } catch {
        await send(.audioSessionFailed(request.id, error.localizedDescription))
      }
    }.cancellable(id: CancelId.sessionActivation, cancelInFlight: true)
  }

  private func audioSessionActivated(_ state: inout State, id: UUID) -> Effect<Action> {
    guard let request = state.pendingPlayback, request.id == id else { return .none }
    state.pendingPlayback = nil
    startEngine(&state)
    switch request {
    case .note: return .send(.synthsList(.playNote))
    case .loop: return .send(.synthsList(.startLoops))
    }
  }
}

extension HostRoot.Destination.State: Equatable {}

public struct HostRootView: View {
  @Bindable private var store: StoreOf<HostRoot>
  @Shared(.activeAUv3) var activeAUv3

  public init(store: StoreOf<HostRoot>) {
    self.store = store
  }

  public var body: some View {
    VStack(spacing: 16) {
      HStack(spacing: 16) {
        AUv3sListView(store: store.scope(state: \.synthsList, action: \.synthsList))
        PresetsListView(store: store.scope(state: \.presetsList, action: \.presetsList))
      }
      .frame(maxHeight: 400)
      HStack(spacing: 32) {
        Text("AUv3 View")
          .bold()
        HStack(spacing: 16) {
          Button {
            store.send(.playButtonTapped)
          } label: {
            Text(store.songPlaying ? "Stop Notes" : "Play Notes")
          }
          .disabled(store.synthsList.rows.isEmpty || (store.pendingPlayback != nil && !store.songPlaying))
          Button {
            store.send(.noteButtonTapped)
          } label: {
            Text("Instance Note")
          }
          .disabled(store.pendingPlayback != nil || activeAUv3.flatMap { store.synthsList.rows[id: $0] } == nil)
        }
        .buttonStyle(.bordered)
      }

      if let error = store.audioSessionError {
        Text("Could not activate audio: \(error)")
          .foregroundStyle(.red)
      }

      Group {
        if let activeAUv3,
           let index = store.synthsList.rows.index(id: activeAUv3) {
          let instance = store.synthsList.rows[index].instance
          AUv3View(instance: instance)
        } else {
          Text("No AUv3 instance selected")
            .frame(maxHeight: .infinity)
        }
      }
    }
    .task {
      await store.send(.initialize).finish()
    }
    .sheet(item: $store.scope(state: \.destination?.settings, action: \.destination.settings)) {
      SettingsView(store: $0)
    }
  }
}

#if DEBUG

extension HostRootView {

  static var preview: some View {
    HostRootView(
      store: Store(initialState: .init(instances: SynthsList.State(), presets: PresetsList.State())) {
        HostRoot()
      }
    ).safeAreaPadding(16)
  }
}

#Preview {
  // swiftlint:disable:next
  let _ = prepareDependencies {
    $0.uuid = .incrementing
    $0.presetsStore = .previewValue
  }
  HostRootView.preview
}

#endif // DEBUG

struct HostSessionActivation: Sendable {
  var activate: @Sendable () async throws -> Void
}

extension HostSessionActivation: DependencyKey {
  static let liveValue = Self {
    try await Task.detached(priority: .userInitiated) {
#if os(iOS)
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .default)
      try session.setActive(true)
#endif
    }.value
  }

  static let testValue = Self(activate: {})
}

extension DependencyValues {
  var hostSessionActivation: HostSessionActivation {
    get { self[HostSessionActivation.self] }
    set { self[HostSessionActivation.self] = newValue }
  }
}

private let log = Logger(category: "HostRoot")
