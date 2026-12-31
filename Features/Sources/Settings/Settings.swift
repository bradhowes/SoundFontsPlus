// Copyright © 2025 Brad Howes. All rights reserved.

public import CasePaths
import Combine
public import ComposableArchitecture
public import FeatureSupport
import FileImporter
import Keyboard
public import MIDIAssignments
public import MIDIConnections
public import MIDIControllers
public import MIDITrafficIndicator
import MorkAndMIDI
public import Tuning

@Reducer
public struct Settings {

  public enum SectionId: Equatable, Hashable, Identifiable, CaseIterable, Sendable {
    public var id: Self { self }

    case presets
    case fonts
    case keys
    case midi
    case tuning
    case app
    case about

    static public func filteredAllCases(_ isAUv3: Bool) -> [Self] {
      Self.allCases.filter { isAUv3 == false || $0.availableOnAUv3 == isAUv3 }
    }

    public var availableOnAUv3: Bool {
      switch self {
      case .presets: return true
      case .fonts: return true
      case .tuning: return true
      case .about: return true
      default: return false
      }
    }

    public var label: String {
      switch self {
      case .presets: return "Presets"
      case .fonts: return "Fonts/Tags"
      case .keys: return "Keys"
      case .midi: return "MIDI"
      case .tuning: return "Tuning"
      case .app: return "App"
      case .about: return "About"
      }
    }
  }

  @Reducer
  public enum Path {
    case midiAssignments(MIDIAssignments)
    case midiConnections(MIDIConnections)
    case midiControllers(MIDIControllers)
  }

  @Reducer
  @frozen
  public enum Destination {
    case alert(AlertState<Alert>)

    @CasePathable
    @frozen
    public enum Alert {
      case disableCopyFileConfirmed
      case disableIdleTimerConfirmed
    }
  }

  @ObservableState
  public struct State: Equatable {
    public var path = StackState<Path.State>()
    @Presents public var destination: Destination.State?
    public var midiDevicesCount: Int = 0
    public var midiConnectedCount: Int = 0
    public var midiDevicesConnected: String = ""
    public var midiTrafficIndicator: MIDITrafficIndicator.State
    public var tuning: Tuning.State
    public var copyFileWhenInstalling: Bool
    public var disableIdleTimer: Bool
    public var keyWidth: Double
    public var currentSection: SectionId = .presets
    public var scrollTo: SectionId?
    public let hasMIDI: Bool

    @ObservationStateIgnored
    @Shared(.backgroundProcessing) public var backgroundProcessing
    @ObservationStateIgnored
    @Shared(.duckOtherApps) public var duckOtherApps
    @ObservationStateIgnored
    @Shared(.favoritesOnTop) public var favoritesOnTop
    @ObservationStateIgnored
    @Shared(.favoriteSymbolName) public var favoriteSymbolName
    @ObservationStateIgnored
    @Shared(.hideBuiltinFonts) public var hideBuiltinFonts
    @ObservationStateIgnored
    @Shared(.hideEmptyTags) public var hideEmptyTags
    @ObservationStateIgnored
    @Shared(.keyboardSlides) public var keyboardSlides
    @ObservationStateIgnored
    @Shared(.keyLabels) public var keyLabels
    @ObservationStateIgnored
    @Shared(.midiAutoConnect) public var midiAutoConnect
    @ObservationStateIgnored
    @Shared(.midiChannel) public var midiChannel
    @ObservationStateIgnored
    @Shared(.mixWithOtherApps) public var mixWithOtherApps
    @ObservationStateIgnored
    @Shared(.pitchBendRange) public var pitchBendRange
    @ObservationStateIgnored
    @Shared(.playSoundOnPresetChange) public var playSoundOnPresetChange
    @ObservationStateIgnored
    @Shared(.showActiveVoiceCount) public var showActiveVoiceCount
    @ObservationStateIgnored
    @Shared(.showKeyNotes) public var showKeyNotes
    @ObservationStateIgnored
    @Shared(.showMIDINotesOnKeyboard) public var showMIDINotesOnKeyboard
    @ObservationStateIgnored
    @Shared(.showMIDITrafficIndicator) public var showMIDITrafficIndicator
    @ObservationStateIgnored
    @Shared(.showOnlyFavorites) public var showOnlyFavorites
    @ObservationStateIgnored
    @Shared(.showPresetIndexView) public var showPresetIndexView
    @ObservationStateIgnored
    @Shared(.showSolfegeTags) public var showSolfegeTags
    @ObservationStateIgnored
    @Shared(.sortPresetsByName) public var sortPresetsByName
    @ObservationStateIgnored
    @Shared(.starFavoriteNames) public var starFavoriteNames

    public init(
      path: StackState<Path.State> = .init(),
      destination: Destination.State? = nil,
      midiDevicesCount: Int = 0,
      midiConnectedCount: Int = 0,
      midiTrafficIndicator: MIDITrafficIndicator.State = .init(tag: "Settings"),
      tuning: Tuning.State = Self.makeTuningState()
    ) {
      @Dependency(\.midiProvider) var midiProvider
      let midi = midiProvider.midi()

      self.path = path
      self.destination = destination
      self.midiDevicesCount = midi?.sourceConnections.count ?? midiDevicesCount
      self.midiConnectedCount = midi?.sourceConnections.filter { $0.connected }.count ?? midiConnectedCount
      self.midiTrafficIndicator = midiTrafficIndicator
      self.tuning = tuning
      @Shared(.keyWidth) var keyWidth
      self.keyWidth = keyWidth
      @Shared(.copyFileWhenInstalling) var copyFileWhenInstalling
      self.copyFileWhenInstalling = copyFileWhenInstalling
      @Shared(.disableIdleTimer) var disableIdleTimer
      self.disableIdleTimer = disableIdleTimer
      self.hasMIDI = midi != nil

      self.midiDevicesConnected = makeConnectedString()
    }

    public static func makeTuningState() -> Tuning.State {
      @Shared(.globalTuningEnabled) var globalTuningEnabled
      @Shared(.globalTuningFrequency) var globalTuningFrequency
      return .init(frequency: globalTuningFrequency, enabled: globalTuningEnabled)
    }

    public func makeConnectedString() -> String {
      let deviceUnit: String = midiDevicesCount == 1 ? "device" : "devices"
      return "\(midiDevicesCount) \(deviceUnit) / \(midiConnectedCount) connected"
    }
  }

  public enum Action: BindableAction {
    case binding(BindingAction<State>)
    case bluetoothMIDILocateButtonTapped
    case contactDeveloperTapped
    case currentSectionSelected(SectionId)
    case currentSectionVisible(SectionId)
    case delegate(Delegate)
    case destination(PresentationAction<Destination.Action>)
    case dismissButtonTapped
    case initialize
    case midiAssignmentsButtonTapped
    case midiConnectionsButtonTapped
    case midiConnectionsChanged
    case midiControllersButtonTapped
    case midiTrafficIndicator(MIDITrafficIndicator.Action)
    case path(StackActionOf<Path>)
    case reviewAppTapped
    case tuning(Tuning.Action)

    @CasePathable
    public enum Delegate {
      case reinitialize
      case showChanges
      case showTutorial
    }
  }

  public init() {}

  @Dependency(\.audioSession) private var audioSession
  @Dependency(\.dismiss) private var dismiss
  @Dependency(\.midiProvider) private var midiProvider

  public var body: some ReducerOf<Self> {
    BindingReducer()
      .onChange(of: \.mixWithOtherApps) { [audioSession] _, _ in
        return .run { _ in
          _ = await audioSession.restart()
        }
      }
      .onChange(of: \.duckOtherApps) { [audioSession] _, _ in
        return .run { _ in
          _ = await audioSession.restart()
        }
      }

    Scope(state: \.midiTrafficIndicator, action: \.midiTrafficIndicator) { MIDITrafficIndicator() }
    Scope(state: \.tuning, action: \.tuning) { Tuning() }

    Reduce { state, action in
      log.action("Settiings", action)
      return switch action {
      case .binding(\.copyFileWhenInstalling): copyFileWhenInstallingChanged(&state)
      case .binding(\.disableIdleTimer): disableIdleTimerChanged(&state)
      case .binding(\.keyWidth): updateKeyWidth(&state)
      case .binding: .none
      case .bluetoothMIDILocateButtonTapped: .none
      case .contactDeveloperTapped: .none
      case .currentSectionSelected(let sectionId): currentSectionSelected(&state, sectionId: sectionId)
      case .currentSectionVisible(let sectionId): currentSectionVisible(&state, sectionId: sectionId)
      case .delegate: .none
      case .destination(.dismiss): .none
      case .destination(.presented(.alert(.disableCopyFileConfirmed))): disableCopyFileConfirmed(&state)
      case .destination(.presented(.alert(.disableIdleTimerConfirmed))): disableIdleTimerConfirmed(&state)
      case .dismissButtonTapped: dismissButtonTapped(&state)
      case .initialize: initialize(&state)
      case .midiAssignmentsButtonTapped: midiAssignmentsButtonTapped(&state)
      case .midiConnectionsButtonTapped: midiConnectionsButtonTapped(&state)
      case .midiConnectionsChanged: midiConnectionsChanged(&state)
      case .midiControllersButtonTapped: midiControllersButtonTapped(&state)
      case .midiTrafficIndicator: .none
      case .path(.popFrom(let id)): pathPopFrom(&state, id: id)
      case .path: .none
      case .reviewAppTapped: .none
      case let .tuning(.delegate(.tuningChanged(enabled, frequency))): tuningChanged(&state, enabled: enabled, frequency: frequency)
      case .tuning: .none
      }
    }
    .forEach(\.path, action: \.path)
    .ifLet(\.destination, action: \.destination)
  }

  private enum CancelId: String {
    case settingsMonitorMIDIConnections
  }
}

extension Settings {

  private func copyFileWhenInstallingChanged(_ state: inout State) -> Effect<Action> {
    if !state.copyFileWhenInstalling {
      // Undo change until confirmed.
      state.copyFileWhenInstalling = true
      state.destination = .alert(.confirmDisableCopyFile(action: .disableCopyFileConfirmed))
    }
    return .none
  }

  private func currentSectionSelected(_ state: inout State, sectionId: SectionId) -> Effect<Action> {
    state.currentSection = sectionId
    state.scrollTo = sectionId
    return .none
  }

  private func currentSectionVisible(_ state: inout State, sectionId: SectionId) -> Effect<Action> {
    state.currentSection = sectionId
    return .none
  }

  private func disableCopyFileConfirmed(_ state: inout State) -> Effect<Action> {
    @Shared(.copyFileWhenInstalling) var copyFileWhenInstalling
    $copyFileWhenInstalling.withLock { $0 = false }
    state.copyFileWhenInstalling = false
    return .none
  }

  private func disableIdleTimerConfirmed(_ state: inout State) -> Effect<Action> {
    @Shared(.disableIdleTimer) var disableIdleTimer
    $disableIdleTimer.withLock { $0 = true }
    state.disableIdleTimer = true
    return .none
  }

  private func disableIdleTimerChanged(_ state: inout State) -> Effect<Action> {
    if state.disableIdleTimer {
      // Undo change until confirmed.
      state.disableIdleTimer = false
      state.destination = .alert(.confirmDisableIdleTimer(action: .disableIdleTimerConfirmed))
    }
    return .none
  }

  private func dismissButtonTapped(_ state: inout State) -> Effect<Action> {
    .run { [dismiss] _ in await dismiss() }
  }

  private func initialize(_ state: inout State) -> Effect<Action> {
    .merge(
      .send(.midiTrafficIndicator(.initialize)),
      monitorMIDIConnections(&state)
    )
  }

  private func midiAssignmentsButtonTapped(_ state: inout State) -> Effect<Action> {
    state.path.append(.midiAssignments(MIDIAssignments.State()))
    return .none
  }

  private func midiConnectionsButtonTapped(_ state: inout State) -> Effect<Action> {
    state.path.append(.midiConnections(MIDIConnections.State()))
    return .none
  }

  private func midiConnectionsChanged(_ state: inout State) -> Effect<Action> {
    if let midi = midiProvider.midi() {
      updateMIDIInfo(&state, midi: midi)
    }
    return .none
  }

  private func midiControllersButtonTapped(_ state: inout State) -> Effect<Action> {
    state.path.append(.midiControllers(MIDIControllers.State()))
    return .none
  }

  private func monitorMIDIConnections(_ state: inout State) -> Effect<Action> {
    @Shared(.midiMonitor) var midiMonitor
    guard let midiMonitor else { return .none }
    return .run { send in
      for await _ in midiMonitor.$connectivity.values {
        await send(.midiConnectionsChanged)
      }
    }.cancellable(id: CancelId.settingsMonitorMIDIConnections)
  }

  private func pathPopFrom(_ state: inout State, id: StackElementID) -> Effect<Action> {
    let midi = midiProvider.midi()
    if case .midiConnections = state.path[id: id],
       let midi {
      updateMIDIInfo(&state, midi: midi)
    }
    return .none
  }

  private func tuningChanged(_ state: inout State, enabled: Bool, frequency: Double) -> Effect<Action> {
    @Shared(.globalTuningEnabled) var globalTuningEnabled
    @Shared(.globalTuningFrequency) var globalTuningFrequency
    $globalTuningEnabled.withLock { $0 = enabled }
    $globalTuningFrequency.withLock { $0 = frequency }
    return .none
  }

  private func updateKeyWidth(_ state: inout State) -> Effect<Action> {
    var value = state.keyWidth
    for stop in [48.0, 64.0, 80.0] where Swift.abs(value - stop) < 3.0 {
      value = stop
      break
    }

    return updateShared(.keyWidth, value: value)
  }

  private func updateMIDIInfo(_ state: inout State, midi: MIDI) {
    state.midiDevicesCount = midi.sourceConnections.count
    state.midiConnectedCount = midi.sourceConnections.filter { $0.connected }.count
    state.midiDevicesConnected = state.makeConnectedString()
  }

  private func updateShared<T>(_ key: AppStorageKey<T>.Default, value: T) -> Effect<Action> {
    @Shared(key) var store
    $store.withLock { $0 = value }
    return .none
  }
}

extension Settings.Path.State: Equatable {}
extension Settings.Destination.State: Equatable {}
extension Settings.Destination.State: _EphemeralState {
  public typealias Action = Alert
}

public struct SettingsSectionPositionKey: PreferenceKey {
  static public var defaultValue: [Settings.SectionId: CGFloat] { [:] }

  static public func reduce(value: inout [Settings.SectionId: CGFloat], nextValue: () -> [Settings.SectionId: CGFloat]) {
    value.merge(nextValue(), uniquingKeysWith: { $1 })
  }
}

private let log: Logger = .init(category: "AppSettings")
