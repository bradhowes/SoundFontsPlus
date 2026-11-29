import AudioToolbox
import AVFAudio
import ComposableArchitecture
import Foundation
@testable import HostPresets
@testable import HostRoot
import HostSettings
import HostSupport
@testable import HostSynths
import Sharing
import Testing
import TypedFullState

@Suite("Host features")
@MainActor
struct AudioUnitHostTests {
  @Test("Four-character codes round-trip and reject invalid input", arguments: ["Sf2P", "BRay", "aumu", " ABC"])
  func fourCharacterCode(value: String) {
    #expect(FourCharCode(value).stringValue == value)
  }

  @Test("Invalid component codes are rejected", arguments: ["", "abc", "abcde", "éabc", "a\nbc"])
  func invalidFourCharacterCode(value: String) {
    #expect(FourCharCode(value).stringValue == "????")
  }

  @Test("Component description reads the current settings")
  func componentDescriptionUsesSettings() {
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      @Shared(.componentSubtype) var subtype
      @Shared(.componentManufacturer) var manufacturer
      $subtype.withLock { $0 = "samp" }
      $manufacturer.withLock { $0 = "appl" }
      let first = AudioComponentDescription.liveValue
      #expect(first.componentSubType.stringValue == "samp")
      #expect(first.componentManufacturer.stringValue == "appl")
      $subtype.withLock { $0 = "Sf2P" }
      $manufacturer.withLock { $0 = "BRay" }
      let second = AudioComponentDescription.liveValue
      #expect(second.componentSubType.stringValue == "Sf2P")
      #expect(second.componentManufacturer.stringValue == "BRay")
    }
  }

  @Test("Preset JSON preserves multiple instance states")
  func presetRoundTrip() throws {
    let preset = Preset(
      name: "Layered",
      id: UUID(),
      fullStateCollection: [["value": .int(value: 1)], nil, ["value": .int(value: 3)]]
    )
    let decoded = try JSONDecoder().decode(Preset.self, from: JSONEncoder().encode(preset))
    #expect(decoded == preset)
  }

  @Test("Preset list restores saved entries")
  func restorePresets() async throws {
    let preset = Preset(name: "Saved", id: UUID(), fullStateCollection: [])
    let data = try JSONEncoder().encode([preset])
    let store = TestStore(initialState: PresetsList.State()) {
      PresetsList()
    } withDependencies: {
      $0.presetsStore = PresetsStore(save: { _ in }, restore: { data }, clear: {})
    }
    await store.send(.initialize) {
      $0.rows = [.init(preset: preset)]
    }
  }

  @Test("Adding and deleting a preset updates the list")
  func editPresetList() async {
    let id = UUID(0)
    let preset = Preset(name: "New Preset", id: id, fullStateCollection: [])
    let store = TestStore(initialState: PresetsList.State()) {
      PresetsList()
    } withDependencies: {
      $0.uuid = .incrementing
    }
    await store.send(.addButtonTapped) {
      $0.rows.append(.init(preset: preset))
    }
    await store.send(.rows(.element(id: id, action: .deleteButtonTapped)))
    await store.receive(\.rows[id: id].delegate.delete) {
      $0.rows.remove(id: id)
    }
  }

  @Test("Preset editor returns the edited name")
  func presetEditorAccepts() async {
    let store = TestStore(initialState: PresetEditor.State(id: UUID(), name: "Piano")) {
      PresetEditor()
    } withDependencies: {
      $0.dismiss = DismissEffect {}
    }
    await store.send(.acceptButtonTapped)
    await store.receive(\.delegate.accepted, "Piano")
  }

  @Test("Settings cancellation preserves the current selection")
  func settingsCancel() async {
    let store = TestStore(initialState: Settings.State()) {
      Settings()
    } withDependencies: {
      $0.defaultAppStorage = .inMemory
      $0.dismiss = DismissEffect {}
    }
    await store.send(.cancelButtonTapped)
    await store.receive(\.delegate.cancelled)
  }

  @Test("A stale creation failure does not alter the current generation")
  func ignoresStaleCreationFailure() async {
    var state = SynthsList.State()
    let request = UUID()
    state.pendingRequests = [request]
    let store = TestStore(initialState: state) { SynthsList() }
    await store.send(.creationFailed(request: request, generation: UUID(), message: "stale"))
    #expect(store.state.pendingRequests == [request])
    #expect(store.state.creationError == nil)
  }

  @Test("A failed request is removed and reported")
  func creationFailure() async {
    var state = SynthsList.State()
    let request = UUID()
    state.pendingRequests = [request]
    let generation = state.generation
    let store = TestStore(initialState: state) { SynthsList() } withDependencies: {
      $0.defaultAppStorage = .inMemory
    }
    await store.send(.creationFailed(request: request, generation: generation, message: "unavailable")) {
      $0.pendingRequests.remove(request)
      $0.creationError = "unavailable"
    }
    await store.receive(\.delegate.creationSettled)
  }

  @Test("Selecting and deleting an instance updates selection")
  func selectAndDeleteInstance() async {
    await withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      let instance = SynthInstance(id: UUID(), audioUnit: AVAudioUnitSampler(), viewController: ViewController())
      let store = TestStore(initialState: SynthsList.State(rows: [.init(instance: instance)])) {
        SynthsList()
      }
      @Shared(.activeAUv3) var active
      await store.send(.rows(.element(id: instance.id, action: .activateButtonTapped)))
      #expect(active == instance.id)
      await store.send(.rows(.element(id: instance.id, action: .delegate(.deleteRequested(id: instance.id))))) {
        $0.rows.remove(id: instance.id)
        $0.slots = [nil]
      }
      await store.receive(\.delegate.removed)
      #expect(active == nil)
    }
  }

  @Test("Reinitialization removes existing instances and invalidates pending requests")
  func reinitializeRemovesInstances() async {
    await withDependencies {
      $0.defaultAppStorage = .inMemory
      $0.uuid = .incrementing
    } operation: {
      @Shared(.auv3InstanceCount) var count
      $count.withLock { $0 = 0 }
      let instance = SynthInstance(id: UUID(), audioUnit: AVAudioUnitSampler(), viewController: ViewController())
      var state = SynthsList.State(rows: [.init(instance: instance)])
      let previousGeneration = state.generation
      state.pendingRequests = [UUID()]
      let store = TestStore(initialState: state) { SynthsList() }
      store.exhaustivity = .off
      await store.send(.initialize)
      await store.receive(\.delegate.removed)
      await store.receive(\.delegate.creationSettled)
      #expect(store.state.rows.isEmpty)
      #expect(store.state.pendingRequests.isEmpty)
      #expect(store.state.generation != previousGeneration)
    }
  }

  @Test("Stale successful creation is ignored")
  func ignoresStaleCreationSuccess() async {
    let instance = SynthInstance(id: UUID(), audioUnit: AVAudioUnitSampler(), viewController: ViewController())
    var state = SynthsList.State()
    let request = UUID()
    state.pendingRequests = [request]
    let store = TestStore(initialState: state) { SynthsList() }
    await store.send(.created(request: request, generation: UUID(), instance: instance))
    #expect(store.state.rows.isEmpty)
    #expect(store.state.pendingRequests.contains(request))
  }

  @Test("Accepting changed settings updates the component description")
  func settingsAcceptChanges() async {
    await withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      var state = Settings.State()
      state.componentSubtype = "samp"
      state.componentManufacturer = "appl"
      let store = TestStore(initialState: state) { Settings() } withDependencies: {
        $0.dismiss = DismissEffect {}
      }
      await store.send(.acceptButtonTapped)
      await store.receive(\.delegate.configurationChanged)
      let component = AudioComponentDescription.liveValue
      #expect(component.componentSubType.stringValue == "samp")
      #expect(component.componentManufacturer.stringValue == "appl")
    }
  }

  @Test("Out-of-order creation preserves slot order and the selected instance")
  func creationOrderAndSelection() async {
    await withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      let first = SynthInstance(id: UUID(), audioUnit: AVAudioUnitSampler(), viewController: ViewController())
      let second = SynthInstance(id: UUID(), audioUnit: AVAudioUnitSampler(), viewController: ViewController())
      @Shared(.activeAUv3) var active
      $active.withLock { $0 = first.id }
      var state = SynthsList.State()
      state.slots = [first.id, second.id]
      state.pendingRequests = [first.id, second.id]
      let generation = state.generation
      let store = TestStore(initialState: state) { SynthsList() }
      store.exhaustivity = .off
      await store.send(.created(request: second.id, generation: generation, instance: second))
      await store.receive(\.delegate.added)
      await store.receive(\.delegate.creationSettled)
      #expect(active == first.id)
      await store.send(.created(request: first.id, generation: generation, instance: first))
      await store.receive(\.delegate.added)
      await store.receive(\.delegate.creationSettled)
      #expect(store.state.rows.map(\.id) == [first.id, second.id])
      #expect(active == first.id)
    }
  }

  @Test("Removing a middle instance preserves the other slot positions")
  func deletingMiddleSlot() async {
    await withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      let instances = (0..<3).map { _ in
        SynthInstance(id: UUID(), audioUnit: AVAudioUnitSampler(), viewController: ViewController())
      }
      let store = TestStore(initialState: SynthsList.State(rows: .init(uniqueElements: instances.map { .init(instance: $0) }))) {
        SynthsList()
      }
      store.exhaustivity = .off
      await store.send(.rows(.element(id: instances[1].id, action: .delegate(.deleteRequested(id: instances[1].id)))))
      await store.receive(\.delegate.removed)
      #expect(store.state.slots == [instances[0].id, nil, instances[2].id])
      @Shared(.auv3Slots) var saved
      let data = Data(saved.utf8)
      #expect((try? JSONDecoder().decode([UUID?].self, from: data)) == store.state.slots)
    }
  }

  @Test("A missing selection falls back after all instances finish loading")
  func selectionFallback() async {
    await withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      let instance = SynthInstance(id: UUID(), audioUnit: AVAudioUnitSampler(), viewController: ViewController())
      @Shared(.activeAUv3) var active
      $active.withLock { $0 = UUID() }
      var state = SynthsList.State()
      state.slots = [instance.id]
      state.pendingRequests = [instance.id]
      let store = TestStore(initialState: state) { SynthsList() }
      store.exhaustivity = .off
      await store.send(.created(request: instance.id, generation: state.generation, instance: instance))
      await store.receive(\.delegate.added)
      await store.receive(\.delegate.creationSettled)
      #expect(active == instance.id)
    }
  }

  @Test("Saving a preset keeps empty slots and writes updated states")
  func savePresetWithEmptySlot() async throws {
    try await withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      let first = SynthInstance(id: UUID(), audioUnit: AVAudioUnitSampler(), viewController: ViewController())
      let last = SynthInstance(id: UUID(), audioUnit: AVAudioUnitSampler(), viewController: ViewController())
      let preset = Preset(name: "Saved", id: UUID(), fullStateCollection: [])
      @Shared(.activePreset) var active
      $active.withLock { $0 = preset.id }
      let saved = LockIsolated<Data?>(nil)
      var synths = SynthsList.State(rows: [.init(instance: first), .init(instance: last)])
      synths.slots = [first.id, nil, last.id]
      let store = TestStore(initialState: HostRoot.State(instances: synths, presets: .init(rows: [.init(preset: preset)]))) {
        HostRoot()
      } withDependencies: {
        $0.presetsStore = PresetsStore(save: { data in saved.setValue(data) }, restore: { nil }, clear: {})
      }
      store.exhaustivity = .off
      await store.send(.presetsList(.delegate(.updateActivePresetRequested)))
      await store.receive(\.presetsList.updateActivePreset)
      let data = try #require(saved.value)
      let decoded = try JSONDecoder().decode([Preset].self, from: data)
      let states = try #require(decoded.first?.fullStateCollection)
      #expect(states.count == 3)
      #expect(states[1] == nil)
      #expect(states[0] == first.fullState)
      #expect(states[2] == last.fullState)
    }
  }

  @Test("AU view container replaces and detaches controllers")
  func viewContainerLifecycle() {
    let container = AUv3ContainerViewController()
    let first = ViewController()
    let second = ViewController()
    container.show(first)
    #expect(first.parent === container)
    container.show(first)
    #expect(container.children.count == 1)
    container.show(second)
    #expect(first.parent == nil)
    #expect(second.parent === container)
    container.show(nil)
    #expect(second.parent == nil)
    #expect(container.children.isEmpty)
  }

  @Test("AU view container does not steal an already hosted controller")
  func viewContainerRespectsOwnership() {
    let firstContainer = AUv3ContainerViewController()
    let secondContainer = AUv3ContainerViewController()
    let controller = ViewController()
    firstContainer.show(controller)
    secondContainer.show(controller)
    #expect(controller.parent === firstContainer)
    #expect(secondContainer.children.isEmpty)
    firstContainer.show(nil)
    secondContainer.show(controller)
    #expect(controller.parent === secondContainer)
    secondContainer.show(nil)
  }

  @Test("Single note sends a complete note-off after its duration")
  func midiNoteCompletes() async {
    let clock = TestClock()
    let messages = LockIsolated<[[UInt8]]>([])
    let playback = MIDIPlayback(send: { message in messages.withValue { $0.append(message) } }, clock: clock)
    let task = Task { await playback.playNote() }
    await clock.advance(by: .milliseconds(200))
    await task.value
    #expect(messages.value == [[0x90, 72, 127], [0x80, 72, 0]])
  }

  @Test("Cancelling a note releases it immediately")
  func midiNoteCancellation() async {
    let clock = TestClock()
    let messages = LockIsolated<[[UInt8]]>([])
    let playback = MIDIPlayback(send: { message in messages.withValue { $0.append(message) } }, clock: clock)
    let task = Task { await playback.playNote() }
    await clock.advance(by: .milliseconds(50))
    task.cancel()
    await task.value
    #expect(messages.value == [[0x90, 72, 127], [0x80, 72, 0]])
  }

  @Test("Loop sends complete note-offs, including on cancellation")
  func midiLoopCancellation() async {
    let clock = TestClock()
    let messages = LockIsolated<[[UInt8]]>([])
    let playback = MIDIPlayback(send: { message in messages.withValue { $0.append(message) } }, clock: clock)
    let task = Task { await playback.playLoop() }
    await clock.advance(by: .milliseconds(550))
    task.cancel()
    await task.value
    #expect(messages.value == [
      [0x90, 60, 127], [0x80, 60, 0],
      [0x90, 62, 127], [0x80, 62, 0]
    ])
  }

  @Test("Audio session failure stops the pending playback")
  func audioSessionFailure() async {
    struct Failure: LocalizedError {
      var errorDescription: String? { "Session unavailable" }
    }
    let store = TestStore(initialState: HostRoot.State()) { HostRoot() } withDependencies: {
      $0.uuid = .incrementing
      $0.hostSessionActivation.activate = { throw Failure() }
    }
    await store.send(.playButtonTapped) {
      $0.songPlaying = true
      $0.pendingPlayback = .loop(UUID(0))
    }
    await store.receive(\.audioSessionFailed) {
      $0.songPlaying = false
      $0.pendingPlayback = nil
      $0.audioSessionError = "Session unavailable"
    }
    #expect(!store.state.engine.isRunning)
  }

  @Test("Stopping during activation ignores a late completion")
  func cancelPendingAudioSession() async {
    let store = TestStore(initialState: HostRoot.State()) { HostRoot() } withDependencies: {
      $0.uuid = .incrementing
      $0.hostSessionActivation.activate = { try await Task.sleep(for: .seconds(3600)) }
    }
    await store.send(.playButtonTapped) {
      $0.songPlaying = true
      $0.pendingPlayback = .loop(UUID(0))
    }
    await store.send(.playButtonTapped) {
      $0.songPlaying = false
      $0.pendingPlayback = nil
    }
    await store.receive(\.synthsList.stopLoops)
    await store.send(.audioSessionActivated(UUID(0)))
    #expect(!store.state.engine.isRunning)
  }

  @Test("Interruption stops loops and allows an explicit restart")
  func interruptionStopsPlayback() async {
    var state = HostRoot.State()
    state.songPlaying = true
    let store = TestStore(initialState: state) { HostRoot() }
    await store.send(.audioInterruptionBegan(wasSuspended: false)) {
      $0.audioInterrupted = true
      $0.songPlaying = false
    }
    await store.receive(\.synthsList.stopLoops)
    await store.send(.playButtonTapped)
    await store.send(.audioInterruptionEnded) { $0.audioInterrupted = false }
  }

  @Test("A delayed suspension interruption does not prevent new playback")
  func suspensionInterruption() async {
    let store = TestStore(initialState: HostRoot.State()) { HostRoot() }
    await store.send(.audioInterruptionBegan(wasSuspended: true))
    await store.receive(\.synthsList.stopLoops)
    #expect(!store.state.audioInterrupted)
  }

  @Test("Host presents settings on request")
  func hostPresentsSettings() async {
    let store = TestStore(initialState: HostRoot.State()) { HostRoot() }
    await store.send(.synthsList(.delegate(.settingsButtonTapped))) {
      $0.destination = .settings(Settings.State())
    }
  }
}
