// Copyright © 2025 Brad Howes. All rights reserved.

import AudioToolbox
import ComposableArchitecture
import Sharing
import HostSupport
import OSLog
import SwiftUI
import TypedFullState

@Reducer
public struct SynthsList {

  @ObservableState
  public struct State: Equatable {
    public var rows: IdentifiedArrayOf<SynthButton.State>
    public var pendingRequests: Set<UUID> = []
    // Empty slots preserve the positions used by existing saved presets.
    public var slots: [UUID?]
    public var generation: UUID = UUID()
    public var shouldRestorePreset = false
    public var creationError: String?

    public init(rows: IdentifiedArrayOf<SynthButton.State> = []) {
      self.rows = rows
      self.slots = rows.map(\.id)
    }
  }

  public enum Action {
    case addButtonTapped
    case created(request: UUID, generation: UUID, instance: SynthInstance)
    case creationFailed(request: UUID, generation: UUID, message: String)
    case delegate(Delegate)
    case initialize
    case makeInstance
    case rows(IdentifiedActionOf<SynthButton>)
    case playNote
    case startLoops
    case stopLoops

    @CasePathable
    public enum Delegate {
      case added(instance: SynthInstance)
      case removed(instance: SynthInstance)
      case settingsButtonTapped
      case creationSettled
    }
  }

  public init() {}

  @Dependency(\.uuid) var uuid

  private enum CancelID { case creation }

  public var body: some ReducerOf<Self> {

    Reduce { state, action in
      log.action("SynthsList", action)
      switch action {

      case .addButtonTapped: return addButtonTapped(&state)
      case .created(let request, let generation, let instance): return created(&state, request: request, generation: generation, instance: instance)
      case .creationFailed(let request, let generation, let message): return creationFailed(&state, request: request, generation: generation, message: message)
      case .delegate: return .none
      case .initialize: return initialize(&state)
      case .makeInstance: return addButtonTapped(&state)
      case .playNote: return playNote(&state)
      case .rows(.element(id: let id, action: .delegate(let action))): return processRowAction(&state, id: id, action: action)
      case .rows: return .none
      case .startLoops: return startLoops(&state)
      case .stopLoops: return stopLoops(&state)
      }
    }
    .forEach(\.rows, action: \.rows) {
      SynthButton()
    }
  }
}

extension SynthsList {

  private func addButtonTapped(_ state: inout State) -> Effect<Action> {
    log.info("addButtonTapped BEGIN")
    let slot = uuid()
    state.slots.append(slot)
    persistSlots(state.slots)
    return makeInstance(&state, slot: slot)
  }

  private func created(_ state: inout State, request: UUID, generation: UUID, instance: SynthInstance) -> Effect<Action> {
    guard generation == state.generation, request == instance.id,
          state.pendingRequests.remove(request) != nil, let slotIndex = state.slots.firstIndex(of: request) else { return .none }
    let insertionIndex = state.rows.filter { row in
      guard let index = state.slots.firstIndex(of: row.id) else { return false }
      return index < slotIndex
    }.count
    state.rows.insert(.init(instance: instance), at: insertionIndex)
    selectAvailableInstanceIfSettled(&state)
    @Shared(.auv3InstanceCount) var count
    $count.withLock { $0 = state.rows.count + state.pendingRequests.count }
    return .concatenate(.send(.delegate(.added(instance: instance))), .send(.delegate(.creationSettled)))
  }

  private func creationFailed(_ state: inout State, request: UUID, generation: UUID, message: String) -> Effect<Action> {
    guard generation == state.generation, state.pendingRequests.remove(request) != nil else { return .none }
    log.error("Failed to create audio unit: \(message)")
    state.creationError = message
    if let index = state.slots.firstIndex(of: request) { state.slots[index] = nil }
    persistSlots(state.slots)
    selectAvailableInstanceIfSettled(&state)
    @Shared(.auv3InstanceCount) var count
    $count.withLock { $0 = state.rows.count + state.pendingRequests.count }
    return .send(.delegate(.creationSettled))
  }

  private func initialize(_ state: inout State) -> Effect<Action> {
    @Shared(.auv3InstanceCount) var auv3InstanceCount
    log.info("initialize BEGIIN - \(auv3InstanceCount)")
    let existing = state.rows.elements.map(\.instance)
    state.rows.removeAll()
    state.pendingRequests.removeAll()
    state.generation = uuid()
    state.shouldRestorePreset = true
    state.creationError = nil
    @Shared(.auv3Slots) var storedSlots
    if let data = storedSlots.data(using: .utf8), !storedSlots.isEmpty,
       let slots = try? JSONDecoder().decode([UUID?].self, from: data) {
      state.slots = slots
    } else {
      // Migrate the previous count-only layout in its existing preset order.
      state.slots = (0..<max(0, auv3InstanceCount)).map { _ in uuid() }
      persistSlots(state.slots)
    }
    let creations = state.slots.compactMap { $0 }.map { makeInstance(&state, slot: $0) }
    selectAvailableInstanceIfSettled(&state)
    return .concatenate(
      [.cancel(id: CancelID.creation)] +
      existing.map { .send(.delegate(.removed(instance: $0))) } +
      [.merge(creations), .send(.delegate(.creationSettled))]
    )
  }

  private func makeInstance(_ state: inout State, slot: UUID) -> Effect<Action> {
    log.info("makeInstance BEGIN")
    state.creationError = nil
    let request = slot
    let generation = state.generation
    state.pendingRequests.insert(request)
    let componentDescription = AudioComponentDescription.liveValue
    return .run { [componentDescription] send in
      do {
        let instance = try await SynthInstance.make(component: componentDescription, id: slot)
        await send(.created(request: request, generation: generation, instance: instance))
      } catch is CancellationError {
        return
      } catch {
        await send(.creationFailed(request: request, generation: generation, message: error.localizedDescription))
      }
    }.cancellable(id: CancelID.creation)
  }

  private func persistSlots(_ slots: [UUID?]) {
    guard let data = try? JSONEncoder().encode(slots), let value = String(data: data, encoding: .utf8) else { return }
    @Shared(.auv3Slots) var storedSlots
    $storedSlots.withLock { $0 = value }
  }

  private func selectAvailableInstanceIfSettled(_ state: inout State) {
    guard state.pendingRequests.isEmpty else { return }
    @Shared(.activeAUv3) var activeAUv3
    if let activeAUv3, state.rows[id: activeAUv3] != nil { return }
    $activeAUv3.withLock { $0 = state.rows.first?.id }
  }

  private func playNote(_ state: inout State) -> Effect<Action> {
    @Shared(.activeAUv3) var activeAUv3
    guard let activeAUv3 else { return .none }
    guard let button = state.rows[id: activeAUv3] else { return .none }
    button.instance.audioUnit.auAudioUnit.playNote()
    return .none
  }

  private func startLoops(_ state: inout State) -> Effect<Action> {
    log.info("startLoops BEGIN")
    defer { log.info("startLoops END") }
    return .merge(state.rows.map {
      .send(.rows(.element(id: $0.id, action: .startLoop)))
    })
  }

  private func stopLoops(_ state: inout State) -> Effect<Action> {
    log.info("stopLoops BEGIN")
    defer { log.info("stoptLoops END") }
    return .merge(state.rows.map {
      .send(.rows(.element(id: $0.id, action: .stopLoop)))
    })
  }

  private func processRowAction(
    _ state: inout State,
    id: SynthButton.State.ID,
    action: SynthButton.Action.Delegate
  ) -> Effect<Action> {
    log.action("processRowAction", action)
    switch action {

    case .deleteRequested(id: let id):
      guard let removed = state.rows.remove(id: id) else { return .none }
      if let index = state.slots.firstIndex(of: id) { state.slots[index] = nil }
      persistSlots(state.slots)
      @Shared(.activeAUv3) var activeAUv3
      if id == activeAUv3 {
        $activeAUv3.withLock { $0 = state.rows.last?.id }
      }

      @Shared(.auv3InstanceCount) var auv3InstanceCount
      $auv3InstanceCount.withLock { $0 = state.rows.count + state.pendingRequests.count }

      log.info("processRowAction END - \(auv3InstanceCount)")
      return .send(.delegate(.removed(instance: removed.instance)))
    }
  }
}

// MARK: - View

public struct AUv3sListView: View {
  @State private var store: StoreOf<SynthsList>

  public init(store: StoreOf<SynthsList>) {
    self.store = store
  }

  public var body: some View {
    VStack {
      HStack(spacing: 32) {
        Text("AUv3 Instances")
          .bold()
        HStack(spacing: 16) {
          Button {
            store.send(.delegate(.settingsButtonTapped))
          } label: {
            Image(systemName: "gear")
          }
          Button {
            store.send(.addButtonTapped)
          } label: {
            Image(systemName: "plus")
          }
        }
        .buttonStyle(.bordered)
        .imageScale(.large)
      }
      if let creationError = store.creationError {
        Text("Could not create audio unit: \(creationError)")
          .foregroundStyle(.red)
      }
      List {
        ForEach(store.scope(state: \.rows, action: \.rows)) {
          AUv3ButtonView(store: $0)
        }
      }
    }
    .padding()
  }
}

#if DEBUG

extension AUv3sListView {

  static var preview: some View {
    prepareDependencies {
      $0.uuid = .incrementing

      @Shared(.auv3InstanceCount) var auv3InstanceCount
      $auv3InstanceCount.withLock { $0 = 3 }

      return AUv3sListView(store: Store(initialState: .init()) { SynthsList() })
    }
  }
}

#Preview {
  AUv3sListView.preview
}

#endif // DEBUG

private let log = Logger(category: "AUv3sList")
