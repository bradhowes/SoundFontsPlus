// Copyright © 2025 Brad Howes. All rights reserved.

import AUv3Controls
import AVFoundation
import AudioUnit.AUParameters
public import BRHSplitView
public import CasePaths
public import ComposableArchitecture
import Engine
import FeatureSupport
public import Foundation
public import Presets
public import SF2LibAU
import SQLiteData
public import Settings
public import SoundFonts
import Synth
public import Tags
public import ToolBar

/**
 The top-level feature of the AUv3 interface.
 */
@Reducer
public struct AUv3Root {

  /**
   The various editors and presenters that appear when created and presented.
   */
  @Reducer
  @frozen
  public enum Destination {
    /// Panel that shows the preset editor.
    case presetEditor(PresetEditor)
    /// Panel that edits the settings for the app.
    case settings(Settings)
    /// Panel that shows the soundfont metadata editor.
    case soundFontEditor(SoundFontEditor)
    /// Panel that shows the tags editor
    case tagsEditor(TagsEditor)
  }

  @ObservableState
  public struct State: Equatable, Identifiable {
    /// Unique identifier for this AUv3 instance. Used by ``AUv3Instance`` to scope effect cancellation IDs to this instance.
    public let id: UUID
    public let audioUnit: SF2LibAU
    @Presents public var destination: Destination.State?
    public var fontsAndPresetsSplit: SplitViewFeature.State
    public var fontsAndTagsSplit: SplitViewFeature.State
    public var presetsList: PresetsList.State
    public var soundFontsList: SoundFontsList.State
    public var tagsList: TagsList.State
    public var toolBar: ToolBar.State

    /**
     Constructor for AUv3 component state.
     */
    public init(
      audioUnit: SF2LibAU,
      destination: Destination.State? = nil,
      fontsAndPresetsSplit: SplitViewFeature.State? = nil,
      fontsAndTagsSplit: SplitViewFeature.State? = nil,
      presetsList: PresetsList.State? = nil,
      soundFontsList: SoundFontsList.State? = nil,
      tagsList: TagsList.State? = nil,
      toolBar: ToolBar.State? = nil,
    ) {
      log.info("State.init BEGIN")
      @Dependency(\.uuid) var uuid
      self.id = uuid()
      self.audioUnit = audioUnit
      self.fontsAndPresetsSplit = fontsAndPresetsSplit ?? Self.makeFontsAndPresetsSplitState()
      self.fontsAndTagsSplit = fontsAndTagsSplit ?? Self.makeFontsAndTagsSplitState()
      self.presetsList = presetsList ?? .init()
      self.soundFontsList = soundFontsList ?? .init()
      self.tagsList = tagsList ?? .init()
      self.toolBar = toolBar ?? .init()

      log.info("State.init END")
    }

    static public func makeFontsAndPresetsSplitState() -> SplitViewFeature.State {
      @Shared(.auv3FontsAndPresetsSplitPosition) var auv3FontsAndPresetsSplitPosition
      return .init(
        panesVisible: .both,
        initialPosition: auv3FontsAndPresetsSplitPosition
      )
    }

    static public func makeFontsAndTagsSplitState() -> SplitViewFeature.State {
      @Shared(.auv3FontsAndTagsSplitPosition) var auv3FontsAndTagsSplitPosition
      @Shared(.auv3TagsListVisible) var auv3TagsListVisible
      return .init(
        panesVisible: auv3TagsListVisible ? .both : .primary,
        initialPosition: auv3FontsAndTagsSplitPosition
      )
    }
  }

  @frozen
  public enum Action: BindableAction {
    case binding(BindingAction<State>)
    case cancelEffects
    case destination(PresentationAction<Destination.Action>)
    case fontsAndPresetsSplit(SplitViewFeature.Action)
    case fontsAndTagsSplit(SplitViewFeature.Action)
    case fullStateChanged
    case lastPresetLoadFinished
    case onAppear
    case presetsList(PresetsList.Action)
    case soundFontsList(SoundFontsList.Action)
    case tagsList(TagsList.Action)
    case toolBar(ToolBar.Action)
  }

  public init() {}

  @Dependency(\.fileManager) private var fileManager

  @Shared(.auv3FontsAndPresetsSplitPosition) private var auv3FontsAndPresetsSplitPosition
  @Shared(.auv3FontsAndTagsSplitPosition) private var auv3FontsAndTagsSplitPosition
  @Shared(.auv3TagsListVisible) private var auv3TagsListVisible

  public var body: some ReducerOf<Self> {
    BindingReducer()

    Scope(state: \.fontsAndPresetsSplit, action: \.fontsAndPresetsSplit) { SplitViewFeature() }
    Scope(state: \.fontsAndTagsSplit, action: \.fontsAndTagsSplit) { SplitViewFeature() }
    Scope(state: \.presetsList, action: \.presetsList) { PresetsList() }
    Scope(state: \.soundFontsList, action: \.soundFontsList) { SoundFontsList() }
    Scope(state: \.tagsList, action: \.tagsList) { TagsList() }
    Scope(state: \.toolBar, action: \.toolBar) { ToolBar() }

    Reduce { state, action in
      log.action("AUv3Root", action)
      return switch action {
      case .binding: .none
      case .cancelEffects: cancelEffects(&state)
      case .destination(.presented(.settings(.delegate(let action)))): processSettingsAction(&state, action: action)
      case .destination(.dismiss): destinationDismissed(&state)
      case .destination: .none
      case .fontsAndPresetsSplit(.delegate(let action)): processFontsAndPresetsSplitAction(&state, action: action)
      case .fontsAndPresetsSplit: .none
      case .fontsAndTagsSplit(.delegate(let action)): processFontsAndTagsSplitAction(&state, action: action)
      case .fontsAndTagsSplit: .none
      case .fullStateChanged: fullStateChanged(&state)
      case .onAppear: onAppear(&state)
      case .lastPresetLoadFinished: .none
      case .presetsList(.delegate(.activePresetIdChanged(let presetId))): activePresetIdChanged(&state, presetId: presetId)
      case .presetsList(.delegate(.edit(let sectionId, let preset))): editPreset(&state, sectionId: sectionId, preset: preset)
      case .presetsList(.delegate(.missingSoundFontDetected(let soundFontId))):
          .send(.soundFontsList(.missingSoundFontDetected(soundFontId)))
      case .presetsList: .none
      case .soundFontsList(.delegate(.presetSourceChanged(let presetSource, deleted: let soundFontId))):
        presetSourceChanged(&state, presetSource: presetSource, deleted: soundFontId)
      case .soundFontsList(.delegate(.edit(let soundFont))): showSoundFontEditor(&state, soundFont: soundFont)
      case .soundFontsList: .none
      case .tagsList(.delegate(.activeTagIdChanged(let tagId))): .send(.soundFontsList(.activeTagIdChanged(tagId)))
      case .tagsList(.delegate(.edit(focus: let ordering))): showTagEditor(&state, focus: ordering)
      case .tagsList: .none
      case .toolBar(.delegate(let action)): processToolBarAction(&state, action: action)
      case .toolBar: .none
      }
    }
    .ifLet(\.$destination, action: \.destination)
  }

  private enum CancelId: String, CaseIterable {
    case auv3RootCreateCloudDocumentsDirectory
    case auv3RootMonitorFullState
    case auv3RootMonitorLastLoadFinished
    case auv3RootPlayNote
  }
}

extension AUv3Root {

  /**
   Create and return new instance of AUv3Root store after first establishing runtime dependencies.

   The `AUv3Root` reducer is hosted inside an ``AUv3Instance`` so that its effects are cancelled independently of those
   of any other AUv3 instance running in the same process. The returned store is scoped to the `AUv3Root` domain. It
   holds a strong reference to the core of the wrapper store, so the wrapper does not need to be retained separately.

   The store is also created with its own `InMemoryStorage` so that `.inMemory` shared keys such as
   `auv3FontsAndPresetsSplitPosition`, `auv3FontsAndTagsSplitPosition`, and `auv3TagsListVisible` hold values that are
   unique to this instance. The store captures the dependencies in effect when it is created, so every reducer, effect,
   and state initializer within it resolves `.inMemory` keys against this storage.

   - returns: new `AppRoot` store ready to use in ``AUv3RootView``
   */
  @MainActor
  public static func make(audioUnit: SF2LibAU) -> StoreOf<AUv3Root> {
    log.info("make BEGIN")
    return withDependencies {
      $0.defaultInMemoryStorage = InMemoryStorage()
    } operation: {
      @Shared(.isAUv3) var isAUv3
      $isAUv3.withLock { $0 = true }

      let instanceStore = StoreOf<AUv3Instance>(initialState: .init(root: AUv3Root.State(audioUnit: audioUnit))) {
        AUv3Instance()
      }
      guard let store = instanceStore.scope(\.root, action: \.root) else {
        fatalError("make - unexpected nil AUv3Root state")
      }
      return store
    }
  }

  private func activePresetIdChanged(_ state: inout State, presetId: Preset.ID?) -> Effect<Action> {
    log.info("activePresetIdChanged BEGIN - presetId: \(presetId ?? -1)")
    refreshFullState(state)
    return .merge(
      .send(.soundFontsList(.selectedIsNowActivated)),
      .send(.toolBar(.activePresetIdChanged(presetId)))
    )
  }

  private func createCloudDocumentsDirectory() -> Effect<Action> {
    .run(priority: .utility, name: "createCloudDocumentsDirectory") { [fileManager] _ in
      if let url = fileManager.cloudDocumentsDirectory() {
        log.info("iCloud documents directory: \(url)")
      } else {
        log.error("iCloud documents directory is not available")
      }
    }.cancellable(id: CancelId.auv3RootCreateCloudDocumentsDirectory, cancelInFlight: true)
  }

  private func cancelEffects(_ state: inout State) -> Effect<Action> {
    .merge(
      .merge(CancelId.allCases.map { .cancel(id: $0) }),
      .send(.presetsList(.cancelEffects)),
      .send(.soundFontsList(.cancelEffects)),
      .send(.tagsList(.cancelEffects)),
      .send(.toolBar(.cancelEffects))
    )
  }

  private func destinationDismissed(_ state: inout State) -> Effect<Action> {
    switch state.destination {
    case .presetEditor(let editor): presetEditorDismissed(&state, editor: editor)
    case .settings: .send(.presetsList(.fetchAllQueryChanged))
    case .soundFontEditor(let editor): soundFontEditorDismissed(&state, editor: editor)
    default: .none
    }
  }

  private func editPreset(_ state: inout State, sectionId: PresetsListSection.State.ID, preset: Preset) -> Effect<Action> {
    state.destination = .presetEditor(
      .init(
        sectionId: sectionId,
        preset: preset,
        isActive: preset.id == state.presetsList.activePresetId,
        audioUnit: state.audioUnit
      )
    )
    return .none
  }

  private func fullStateChanged(_ state: inout State) -> Effect<Action> {
    log.info("fullStateChanged BEGIN")
    guard let activeState = state.audioUnit.auv3ActiveState,
          let presetLoadingInfo = activeState.presetLoadingInfo else {
      return .none
    }

    let tagId = activeState.tagId

    var effects: [Effect<Action>] = [
      .send(.tagsList(.fullStateChanged(tagId))),
      .send(.soundFontsList(.fullStateChanged(tagId, presetLoadingInfo.soundFontId))),
      .send(.presetsList(.fullStateChanged(presetLoadingInfo.soundFontId, presetLoadingInfo.presetId))),
      .send(.toolBar(.activePresetIdChanged(presetLoadingInfo.presetId)))
    ]

    state.fontsAndTagsSplit.position = activeState.fontsAndTagsSplitPosition
    $auv3FontsAndTagsSplitPosition.withLock { $0 = activeState.fontsAndTagsSplitPosition }

    state.fontsAndPresetsSplit.position = activeState.fontsAndPresetsSplitPosition
    $auv3FontsAndPresetsSplitPosition.withLock { $0 = activeState.fontsAndPresetsSplitPosition }

    if auv3TagsListVisible != activeState.tagsListVisible {
      $auv3TagsListVisible.withLock { $0 = activeState.tagsListVisible }
      let panes: SplitViewVisiblePanes = activeState.tagsListVisible ? .both : .primary
      effects.append(.run { send in
        await send(.fontsAndTagsSplit(.updatePanesVisibility(panes)))
      })
    }

    return .merge(effects)
  }

  private func onAppear(_ state: inout State) -> Effect<Action> {
    .merge(
      createCloudDocumentsDirectory(),
      monitorLastLoadFinished(&state),
      monitorFullState(&state),
      .send(.toolBar(.clearTemporaryStatus))
    )
  }

  private func monitorFullState(_ state: inout State) -> Effect<Action> {
    let (stream, continuation) = AsyncStream<Bool>.makeStream()
    let observerToken = state.audioUnit.observe(\.fullState, options: [.initial, .new]) { _, _ in continuation.yield(false) }
    let silenceWarning: (NSKeyValueObservation) -> Void = { _ in }
    silenceWarning(observerToken)
    return .run { send in
      for await value in stream {
        log.info("monitorFullState detected - \(value, privacy: .public)")
        if Task.isCancelled { break }
        await send(.fullStateChanged)
      }
    }.cancellable(id: CancelId.auv3RootMonitorFullState, cancelInFlight: true)
  }

  private func monitorLastLoadFinished(_ state: inout State) -> Effect<Action> {
    log.info("monitorLastLoadFinished BEGIN")
    guard let parameterTree = state.audioUnit.parameterTree else {
      fatalError("monitorLastLoadFinished - unexpected nil parameterTree chain")
    }

    guard
      let parameter = parameterTree.parameter(withAddress: SF2.Render.Engine.ParameterAddress.lastLoadFinished.rawValue)
    else {
      fatalError("monitorLastLoadFinished - did not find lastLoadFinished parameter")
    }

    return .run(priority: .utility, name: "monitorLastLoadFinished") { send in
      let stream: AsyncStream<AUValue>
      let observerToken: AUParameterObserverToken
      unsafe (observerToken, stream) = parameter.startObserving()

      defer {
        unsafe parameter.removeParameterObserver(observerToken)
        log.debug("monitorLastLoadFinished - stopped task")
      }
      if Task.isCancelled { return }
      for await _ in stream {
        log.info("monitorLastLoadFinished - detected")
        if Task.isCancelled { break }
        await send(.lastPresetLoadFinished)
      }
    }.cancellable(id: CancelId.auv3RootMonitorLastLoadFinished, cancelInFlight: true)
  }

  private func presetEditorDismissed(_ state: inout State, editor: PresetEditor.State) -> Effect<Action> {
    if editor.preset.id == state.presetsList.activePresetId {
      refreshFullState(state)
    }
    return .send(.presetsList(.fetchAllQueryChanged))
  }

  private func presetSourceChanged(_ state: inout State, presetSource: PresetSource?, deleted: SoundFont.ID?) -> Effect<Action> {
    return .send(.presetsList(.presetSourceChanged(presetSource)))
  }

  private func processFontsAndPresetsSplitAction(_ state: inout State, action: SplitViewFeature.Action.Delegate) -> Effect<Action> {
    if case .stateChanged(_, let position) = action {
      if position != auv3FontsAndPresetsSplitPosition {
        log.info("processFontsAndPresetsSplitAction - position: \(position, privacy: .public)")
        $auv3FontsAndPresetsSplitPosition.withLock { $0 = position }
        refreshLayoutState(state)
      }
    }
    return .none
  }

  private func processFontsAndTagsSplitAction(_ state: inout State, action: SplitViewFeature.Action.Delegate) -> Effect<Action> {
    if case .stateChanged(let panesVisible, let position) = action {
      let visible = panesVisible.contains(.bottom)
      if visible != auv3TagsListVisible {
        $auv3TagsListVisible.withLock { $0 = visible }
      }
      if position != auv3FontsAndTagsSplitPosition {
        $auv3FontsAndTagsSplitPosition.withLock { $0 = position }
        log.info("processFontsAndTagsSplitAction - position: \(position, privacy: .public)")
      }
      refreshLayoutState(state)
    }
    return .none
  }

  private func processSettingsAction(_ state: inout State, action: Settings.Action.Delegate) -> Effect<Action> {
    return .none
  }

  private func processToolBarAction(_ state: inout State, action: ToolBar.Action.Delegate) -> Effect<Action> {
    switch action {

    case .editingPresetVisibilityChanged(let active):
      return .send(.presetsList(.editingVisibilityChanged(active)))

    case .presetNameTapped:
      return .send(.soundFontsList(.showActiveSoundFont))

    case .settingsButtonTapped:
      state.destination = .settings(Settings.State())
      return .none

    case .tagsListVisibilityChanged(let visible):
      $auv3TagsListVisible.withLock { $0 = visible }
      refreshLayoutState(state)
      let panes: SplitViewVisiblePanes = visible ? .both : .primary
      return .send(.fontsAndTagsSplit(.updatePanesVisibility(panes)))

    default:
      return .none
    }
  }

  private func makeActiveState(_ state: State) -> AUv3ActiveState? {
    guard
      let presetId = state.presetsList.activePresetId,
      let preset = Preset.with(id: presetId)
    else {
      return nil
    }

    return .init(
      soundFontName: preset.soundFontName,
      presetIndex: preset.index,
      tagName: state.tagsList.activeTagName ?? "",
    )
  }

  /**
   Record a change in the UI layout attributes held in `AUv3ActiveState` so that the host saves them with the next preset.
   Unlike `refreshFullState`, this does not set `fullState` and so does not reload the active preset.
   */
  private func refreshLayoutState(_ state: State) {
    guard let newActiveState = makeActiveState(state),
          newActiveState != state.audioUnit.auv3ActiveState else {
      return
    }
    state.audioUnit.updateActiveState(newActiveState)
  }

  private func refreshFullState(_ state: State) {
    log.info("refreshFullState BEGIN")
    guard let newActiveState = makeActiveState(state) else {
      log.info("refreshFullState END - no active preset")
      return
    }

    guard newActiveState != state.audioUnit.auv3ActiveState else {
      log.info("refreshFullState END - unchanged")
      return
    }

    log.info("refreshFullState - setting fullState with \(newActiveState, privacy: .public)")
    do {
      state.audioUnit.fullState = try FullState(activeState: newActiveState).state
    } catch {
      log.error("refreshFullState - failed to make fullState: \(error.localizedDescription, privacy: .public)")
    }
    log.info("refreshFullState END")
  }

  private func soundFontEditorDismissed(_ state: inout State, editor: SoundFontEditor.State) -> Effect<Action> {
    if editor.soundFont.id == state.presetsList.presetSource?.id {
      refreshFullState(state)
    }
    return .none
  }

  public static var playNoteDurationMilliseconds: Duration { Synth.playNoteDurationMilliseconds }

  private func showSoundFontEditor(_ state: inout State, soundFont: SoundFont) -> Effect<Action> {
    state.destination = .soundFontEditor(SoundFontEditor.State(soundFont: soundFont))
    return .none
  }

  private func showTagEditor(_ state: inout State, focus: Int?) -> Effect<Action> {
    state.destination = .tagsEditor(TagsEditor.State(focused: focus))
    return .none
  }
}

extension SF2LibAU: @unchecked Sendable {}
extension AUv3Root.Destination.State: Equatable {}

private let log: Logger = .init(category: "AUv3Root", loggingSubsystemValue: .loggingSubsystemAUv3Value)
