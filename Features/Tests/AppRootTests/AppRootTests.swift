// Copyright © 2025 Brad Howes. All rights reserved.

import AppReview
import AUv3Controls
import AVFAudio
import BRHSplitView
import DelayEffect
import DependenciesTestSupport
import FeatureSupport
import Keyboard
import MIDITrafficIndicator
import Models
import MorkAndMIDI
import ReverbEffect
import Settings
import SF2LibAU
import SF2Resources
import SnapshotTesting
import SoundFonts
import SQLiteData
import Tagged
import Tags
import Testing
import TestSupport
import ToolBar
import Tutorial
import VolumeMonitor

@testable import Presets
@testable import AppRoot

@Suite(
  .serialized,
  .dependencies {
    let mockVolume = OutputVolumeFlipFlop()
    $0.audioGraph = .testValue
    $0.audioSession = .testValue
    // NOTE: this closure runs for the suite scope and again for every test, so do not create an SF2LibAU here. The
    // live generator only creates one when the synth initializes.
    $0.avAudioUnitMIDIInstrumentGenerator = .liveValue
    // $0.continuousClock = TestClock<Duration>()
    $0.date = .constant(.now)
    $0.defaultDatabase = try appDatabase(fonts: [SF2ResourceTag.fluidFont], loadAllPresets: false)
    $0.delayDevice = .liveValue
    $0.fileManager = .liveValue
    $0.outputVolume = mockVolume.makeOutputVolume()
    $0.reverbDevice = .liveValue
    $0.uuid = .incrementing
  }
)
@MainActor
struct AppRootTests {

  @Shared(.disableIdleTimer) var disableIdleTimer = false
  @Shared(.effectsPanelVisible) var effectsPanelVisible = false
  @Shared(.fontsAndPresetsSplitPosition) var fontsAndPresetsSplitPosition
  @Shared(.fontsAndTagsSplitPosition) var fontsAndTagsSplitPosition
  @Shared(.lastShowedChangesVersion) var lastShowedChangesVersion = ""
  @Shared(.showedTutorial) var showedTutorial
  @Shared(.tagsListVisible) var tagsListVisible = false

  func store(showedTutorial: Bool = true, clock: (any Clock<Duration>)? = nil) -> TestStoreOf<AppRoot> {
    $showedTutorial.withLock { $0 = showedTutorial }
    return .init(initialState: .init()) {
      AppRoot()
    } withDependencies: {
      if let clock { $0.continuousClock = clock }
    }
  }

  func initialized(
    exhaustivity: Exhaustivity = .on,
    showedTutorial: Bool = true,
    clock: (any Clock<Duration>)? = nil,
    _ closure: (TestStoreOf<AppRoot>) async throws -> Void
  ) async throws {
    let store = store(showedTutorial: showedTutorial, clock: clock)

    await store.send(.onAppear)
    await store.receive(\.synth.onAppear)

    let avAudioUnit = await store.withExhaustivity(.off(showSkippedAssertions: false)) {
      await store.receive(\.synth.synthAudioUnitCreated, timeout: .seconds(15))
      return store.state.synth.avAudioUnit
    }

    #expect(avAudioUnit != nil )
    let instrument = avAudioUnit! as AVAudioUnitMIDIInstrument

    await store.receive(\.synth.startAudioSessionFinished, true) {
      $0.synth.sessionPhase = .active
    }

    await store.receive(\.synth.delegate.running, instrument) {
      $0.toolBar.temporaryStatus = .startup
      $0.toastState = nil
      $0.readyForUse = true
    }

    await store.receive(\.toolBar.audioUnitCreated, instrument) {
      $0.toolBar.temporaryStatus = nil
    }
    await store.receive(\.keyboard.midiInstrumentCreated, instrument) { $0.keyboard.midiInstrument = instrument }

    await store.receive(\.synth.activePresetIdChanged, 1) { $0.synth.activePresetId = 1 }
    await store.receive(\.toolBar.midiTrafficIndicator.onAppear)
    await store.receive(\.synth.delegate.changedPresetInfo, 1)
    await store.receive(\.delayEffect.activePresetIdChanged, 1) {
      $0.delayEffect.activePresetId = 1
      $0.delayEffect.config.presetId = 1
    }
    await store.receive(\.keyboard.activePresetIdChanged, 1)
    await store.receive(\.reverbEffect.activePresetIdChanged, 1) {
      $0.reverbEffect.activePresetId = 1
      $0.reverbEffect.config.presetId = 1
    }
    await store.receive(\.soundFontsList.selectedIsNowActivated)
    await store.receive(\.toolBar.activePresetIdChanged, 1) { $0.toolBar.displayName = "Yamaha Grand Piano" }
    await store.receive(\.volumeMonitor.activePresetIdChanged, 1) {
      $0.volumeMonitor.reason = nil
      $0.volumeMonitor.activePresetId = 1
    }
    // The effects' knobs and toggles exchange many actions while syncing to the active preset's config. That traffic
    // is covered by the effect and AUv3Controls tests, so only AppRoot's own coordination is asserted here.
    await skipEffectControlTraffic(store) {
      await store.receive(\.soundFontsList.delegate.presetSourceChanged)
      await store.receive(\.presetsList.presetSourceChanged, .active(1)) { $0.presetsList.scrollToTarget = .preset(1) }
      await store.receive(\.synth.lastPresetLoadFinished) { $0.synth.firstTimeLoadingPreset = false }
    }

    try await store.withExhaustivity(exhaustivity) {
      try await closure(store)
    }

    await store.send(.cancelEffects)
    await store.receive(\.delayEffect.cancelEffects)
    await store.receive(\.keyboard.cancelEffects)
    await store.receive(\.presetsList.cancelEffects)
    await store.receive(\.reverbEffect.cancelEffects)
    await store.receive(\.soundFontsList.cancelEffects)
    await store.receive(\.synth.cancelEffects)
    await store.receive(\.tagsList.cancelEffects)
    await store.receive(\.toolBar.cancelEffects)
    await store.receive(\.volumeMonitor.stop)
    await store.receive(\.toolBar.midiTrafficIndicator.cancelEffects)

    await store.finish()
  }

  /**
   Run `operation` non-exhaustively and then drop any remaining received actions. The receives in `operation` act as
   sync points: each one skips past the effects' knob and toggle actions that arrive before it. Exhaustive assertions
   resume afterwards.
   */
  func skipEffectControlTraffic(_ store: TestStoreOf<AppRoot>, _ operation: () async -> Void) async {
    await store.withExhaustivity(.off) {
      await operation()
      await store.skipReceivedActions(strict: false)
    }
  }

  @Test(.requiresAudioHardware)
  func onAppear() async throws {
    try await initialized { _ in }
  }

  @Test(
    .requiresAudioHardware,
    .dependencies {
      let midi = MIDIProvider.makeMIDI(clientName: "BlahBlah")
      $0.midiProvider = .init(midiProvider: { midi })
    }
  )
  func initializeWithMIDI() async throws {
    try await initialized { _ in }
  }

  @Test(.requiresAudioHardware)
  func activePresetIdChangedDuplicate() async throws {
    try await initialized { store in
      #expect(store.state.readyForUse == true)
      // Ignore duplicate same preset ID.
      await store.send(\.activePresetIdChanged, 1)
    }
  }

  @Test(.requiresAudioHardware)
  func activePresetIdChangedDifferent() async throws {
    let clock = TestClock<Duration>()
    try await initialized(clock: clock) { store in
      #expect(store.state.readyForUse == true)
      await store.send(\.activePresetIdChanged, 2)
      await store.receive(\.synth.activePresetIdChanged, 2) { $0.synth.activePresetId = 2 }
      await store.receive(\.synth.delegate.changedPresetInfo, 2)
      await store.receive(\.delayEffect.activePresetIdChanged, 2) {
        $0.delayEffect.activePresetId = 2
        $0.delayEffect.config.presetId = 2
      }
      await store.receive(\.keyboard.activePresetIdChanged, 2)
      await store.receive(\.reverbEffect.activePresetIdChanged, 2) {
        $0.reverbEffect.activePresetId = 2
        $0.reverbEffect.config.presetId = 2
      }
      await store.receive(\.soundFontsList.selectedIsNowActivated)
      let preset = Preset.with(id: 2)
      await store.receive(\.toolBar.activePresetIdChanged, 2) {
        $0.toolBar.temporaryStatus = nil
        $0.toolBar.displayName = preset?.displayName ?? ""
        $0.toolBar.isFavorite = preset?.isFavorite ?? false
      }
      await store.receive(\.volumeMonitor.activePresetIdChanged, 2) { $0.volumeMonitor.activePresetId = 2 }
      // Skip the effects' control traffic; only AppRoot's coordination of the preset change is asserted here.
      await skipEffectControlTraffic(store) {
        await store.receive(\.soundFontsList.delegate.presetSourceChanged)
        await store.receive(\.presetsList.presetSourceChanged, .active(1))
        await store.receive(\.synth.lastPresetLoadFinished)

        // Let the knobs' value-display timers run out so that no effects remain in flight.
        await clock.advance(by: .milliseconds(Theme().knob.showValueDuration))
        await store.receive(\.reverbEffect.wetDryMix.title.valueDisplayTimerFired)
      }
    }
  }

  @Test
  func idleTimerCanBeDisabled() throws {
    #expect(!UIKit.UIApplication.shared.isIdleTimerDisabled)

    AppRoot.disableIdleTimer()
    #expect(!UIKit.UIApplication.shared.isIdleTimerDisabled)

    $disableIdleTimer.withLock { $0 = true }
    AppRoot.disableIdleTimer()
  }

  @Test(.requiresAudioHardware)
  func processKeyboardAction() async throws {
    let clock = TestClock<Duration>()
    try await initialized(clock: clock) { store in
      await store.send(\.keyboard.delegate.noteOn, .C4)
      await store.receive(\.toolBar.lastPlayedKeyChanged, .C4) {
        $0.toolBar.temporaryStatus = .lastPlayedKey("C4")
      }
      await clock.run()
      await store.receive(\.toolBar.clearTemporaryStatus) {
        $0.synth.firstTimeLoadingPreset = false
        $0.toolBar.temporaryStatus = nil
      }
    }
  }

  @Test(.requiresAudioHardware)
  func processPresetsSplitAction() async throws {
    try await initialized { store in
      #expect(fontsAndPresetsSplitPosition == 0.5)
      await store.send(\.fontsAndPresetsSplit.delegate, .stateChanged(panesVisible: .both, position: 0.3))
      #expect(fontsAndPresetsSplitPosition == 0.3)
    }
  }

  @Test(.requiresAudioHardware)
  func processTagsSplitAction() async throws {
    try await initialized { store in
      #expect(tagsListVisible == false)
      #expect(fontsAndTagsSplitPosition == 0.4)
      await store.send(\.fontsAndTagsSplit.delegate, .stateChanged(panesVisible: .both, position: 0.5)) {
        $0.toolBar.tagsListVisibleToggle()
      }
      #expect(tagsListVisible == true)
      #expect(fontsAndTagsSplitPosition == 0.5)
    }
  }

  @Test(.requiresAudioHardware)
  func refreshPresets() async throws {
    try await initialized { store in
      let soundFont = SoundFont.with(id: 1)!

      await store.send(\.soundFontsList.delegate, .edit(soundFont)) {
        $0.destination = .soundFontEditor(SoundFontEditor.State(soundFont: soundFont))
      }
      _ = await store.withExhaustivity(.off(showSkippedAssertions: false)) {
        await store.send(\.destination.presented.soundFontEditor.delegate, .refreshPresets)
      }
    }
  }

  @Test(.requiresAudioHardware)
  func showChanges() async throws {
    try await initialized(exhaustivity: .off(showSkippedAssertions: false)) { store in
      await store.send(\.toolBar.delegate, .settingsButtonTapped)
      #expect(store.state.destination != nil)
      let settings = store.state.destination
      #expect(lastShowedChangesVersion == "27.3")
      await store.send(\.destination.settings.delegate, .showChanges)
      #expect(store.state.destination != settings)
      #expect(lastShowedChangesVersion != "")
    }
  }

  @Test(.requiresAudioHardware)
  func showSoundFontEditor() async throws {
    try await initialized { store in
      let soundFont = SoundFont.with(id: 1)!
      await store.send(\.soundFontsList.delegate, .edit(soundFont)) {
        $0.destination = .soundFontEditor(SoundFontEditor.State(soundFont: soundFont))
      }
    }
  }

  @Test(.requiresAudioHardware)
  func showTagsEditor() async throws {
    try await initialized { store in
      _ = await store.withExhaustivity(.off(showSkippedAssertions: false)) {
        await store.send(\.tagsList.delegate, .edit(focus: 1))
        #expect(store.state.destination != nil)
      }
    }
  }

  @Test(.requiresAudioHardware)
  func showTutorial() async throws {
    try await initialized(exhaustivity: .off(showSkippedAssertions: false)) { store in
      await store.send(\.toolBar.delegate, .settingsButtonTapped)
      #expect(store.state.destination != nil)
      let settings = store.state.destination
      $showedTutorial.withLock { $0 = false }
      await store.send(\.destination.settings.delegate, .showTutorial)
      #expect(store.state.destination != settings)
      #expect(showedTutorial == true)
    }
  }

  @Test(.requiresAudioHardware)
  func audioUnitCrashed() async throws {
    try await initialized { store in
      await store.send(\.audioUnitCrashed)
    }
  }

  @Test(.requiresAudioHardware)
  func scenePhaseChanged() async throws {
    try await initialized { store in
      await store.send(\.scenePhaseChanged, .active)
      await store.receive(\.synth.acquireAudioSession)
      await store.send(\.scenePhaseChanged, .inactive)
      await store.receive(\.synth.releaseAudioSession)
      await store.send(\.scenePhaseChanged, .background)
      await store.receive(\.synth.releaseAudioSession)
    }
  }

  @Test(.requiresAudioHardware)
  func volumeMonitorChanged() async throws {
    try await initialized { store in
      await store.send(\.volumeMonitor.delegate.reasonChanged, .volumeLevelIsZero) {
        $0.toastState = .volumeLevelIsZero
      }

      await store.receive(\.keyboard.outputVolumeStateChanged, .muted) { $0.keyboard.muted = true }
      await store.send(\.volumeMonitor.delegate.reasonChanged, .noActivePreset)
      await store.receive(\.keyboard.outputVolumeStateChanged, .muted)
      await store.send(\.volumeMonitor.delegate.reasonChanged, .none) { $0.toastState = nil }
      await store.receive(\.keyboard.outputVolumeStateChanged, .unmuted) { $0.keyboard.muted = false }
    }
  }

  @Test(.requiresAudioHardware)
  func showEditPreset() async throws {
    try await initialized { store in
      #expect(store.state.presetsList.sections.isEmpty == false)
      let section = store.state.presetsList.sections.first!
      let preset = Preset.with(id: 1)! // section.rows.first!.preset
      await store.send(
        \.presetsList.delegate,
         .edit(
          sectionId: section.id,
          preset: preset
         )
      ) {
        $0.destination = .presetEditor(
          .init(
            sectionId: section.id,
            preset: preset,
            isActive: true,
            audioUnit: $0.synth.avAudioUnit?.auAudioUnit
          )
        )
      }

      await store.send(\.destination.dismiss) {
        $0.destination = nil
      }

      await store.receive(\.appReview.ask)
      await store.receive(\.presetsList.fetchAllQueryChanged)
      await store.receive(\.toolBar.activePresetIdChanged, 1)
      await store.receive(\.presetsList.rowsSourceUpdated, .init(presets: PresetInfo.visible(for: 1), showActive: false))
    }
  }

  @Test(.requiresAudioHardware)
  func showSettings() async throws {
    try await initialized { store in
      // TODO: use MIDI mocks to enable exhaustivity
      _ = await store.withExhaustivity(.off(showSkippedAssertions: false)) {
        await store.send(\.toolBar.delegate.settingsButtonTapped)
      }
      await store.send(\.destination.dismiss) {
        $0.destination = nil
      }
      await store.receive(\.appReview.ask)
      // await store.receive(\.presetsList.fetchAllQueryChanged)
      // await store.receive(\.presetsList, .rowsUpdated(presets: Preset.visible(for: 1), showActive: false))
    }
  }

  @Test(.requiresAudioHardware)
  func editingPresetVisibilityChanged() async throws {
    try await initialized { store in
      await store.send(\.toolBar.delegate.editingPresetVisibilityChanged, true)
      await store.receive(\.presetsList.editingVisibilityChanged, true) { $0.presetsList.editingVisibility = true }
      await store.receive(\.presetsList.rowsSourceUpdated)
      await store.send(\.toolBar.delegate.editingPresetVisibilityChanged, false)
      await store.receive(\.presetsList.editingVisibilityChanged, false) { $0.presetsList.editingVisibility = false }
      await store.receive(\.presetsList.rowsSourceUpdated)
    }
  }

  @Test(.requiresAudioHardware)
  func effectsVisibilityChanged() async throws {
    try await initialized { store in
      await store.send(\.toolBar.delegate.effectsVisibilityChanged, true) {
        $0.toolBar.$effectsPanelVisible.withLock { $0 = true }
      }
      #expect(effectsPanelVisible == true)
      await store.send(\.toolBar.delegate.effectsVisibilityChanged, false) {
        $0.toolBar.$effectsPanelVisible.withLock { $0 = false }
      }
      #expect(effectsPanelVisible == false)
    }
  }

  @Test(.requiresAudioHardware)
  func presetNameTapped() async throws {
    try await initialized { store in
      await store.send(\.toolBar.delegate.presetNameTapped)
      await store.receive(\.appReview.ask)
      await store.receive(\.soundFontsList.showActiveSoundFont)
      await store.receive(\.soundFontsList.delegate.presetSourceChanged)
      await store.receive(\.presetsList.presetSourceChanged, .active(1))
    }
  }

  @Test(.requiresAudioHardware)
  func panic() async throws {
    try await initialized { store in
      await store.send(\.keyboard.visualizeMIDINote, .on(.C4)) { $0.keyboard.noteCounters[60] = 1 }
      await store.send(\.toolBar.delegate.panic)
      await store.receive(\.keyboard.allOff) { $0.keyboard.noteCounters[60] = 0 }
    }
  }

  @Test(.requiresAudioHardware)
  func tagsListVisibilityChanged() async throws {
    try await initialized { store in
      await store.send(\.toolBar.delegate.tagsListVisibilityChanged, true) {
        $0.toolBar.tagsListVisibleToggle()
      }
      await store.receive(\.fontsAndTagsSplit.updatePanesVisibility, .init(rawValue: 3)) {
        $0.fontsAndTagsSplit.panesVisible = .init(rawValue: 3)
      }
      await store.receive(\.fontsAndTagsSplit.delegate, .stateChanged(panesVisible: .init(rawValue: 3), position: 0.4))
      await store.send(\.toolBar.delegate.tagsListVisibilityChanged, false) {
        $0.toolBar.tagsListVisibleToggle()
      }
      await store.receive(\.fontsAndTagsSplit.updatePanesVisibility, .init(rawValue: 1)) {
        $0.fontsAndTagsSplit.panesVisible = .init(rawValue: 1)
      }
      await store.receive(\.fontsAndTagsSplit.delegate, .stateChanged(panesVisible: .init(rawValue: 1), position: 0.4))
    }
  }

  @Test(.requiresAudioHardware)
  func visibleKeyRangeChanged() async throws {
    try await initialized { store in
      await store.send(\.toolBar.delegate, .visibleKeyRangeChanged(lowest: .A1, highest: .G3))
      await store.receive(\.keyboard.scrollTo, .init(midiNoteValue: 33)) {
        $0.keyboard.scrollTo = .init(midiNoteValue: 33)
      }
    }
  }

  @Test(.requiresAudioHardware)
  func reinitializeShowPromptCancel() async throws {
    try await initialized(exhaustivity: .off(showSkippedAssertions: false)) { store in
      await store.send(\.toolBar.delegate, .settingsButtonTapped)
      #expect(store.state.destination != nil)
      await store.send(\.destination.presented.settings.delegate, .reinitialize) {
        $0.destination = .alert(.confirmReinitialize(action: .reinitializeConfirmed))
      }
      await store.send(\.destination.dismiss) {
        $0.destination = nil
      }
      await store.receive(\.appReview.ask)
    }
  }

  @Test(.requiresAudioHardware)
  func reinitializeShowPromptOK() async throws {
    try await initialized(exhaustivity: .off(showSkippedAssertions: false)) { store in
      await store.send(\.toolBar.delegate, .settingsButtonTapped)
      #expect(store.state.destination != nil)
      await store.send(\.destination.presented.settings.delegate, .reinitialize) {
        $0.destination = .alert(.confirmReinitialize(action: .reinitializeConfirmed))
      }
      await store.send(\.destination.presented.alert.reinitializeConfirmed)
    }
  }

  @Test
  func makeWithDependencies() {
    let store = AppRoot.makeWithDependencies()
    #expect(store.state.readyForUse == false)
    @Shared(.isAUv3) var isAUv3
    #expect(isAUv3 == false)
  }

  @Test(
    .requiresAudioHardware,
    .dependencies {
      $0.continuousClock = .immediate
    }
  )
  func helpInfoButtonTapped() async throws {
    try await initialized { store in
      await store.send(\.toolBar.helpInfoButtonTapped) {
        $0.toolBar.helpInfoRestoration = .init(effectsPanelVisible: false, tagsListVisible: false, moreButtonsVisible: false)
      }
      await store.receive(\.toolBar.effectsVisibilityButtonTapped)
      await store.receive(\.toolBar.delegate.effectsVisibilityChanged, true)
      await store.receive(\.toolBar.tagsListVisibilityButtonTapped)
      await store.receive(\.toolBar.delegate.tagsListVisibilityChanged, true)
      let visiblePanes = SplitViewVisiblePanes(rawValue: 3)
      await store.receive(\.fontsAndTagsSplit.updatePanesVisibility, visiblePanes) {
        $0.fontsAndTagsSplit.panesVisible = visiblePanes
      }
      await store.receive(\.fontsAndTagsSplit.delegate, .stateChanged(panesVisible: visiblePanes, position: 0.4))
      await store.receive(\.toolBar.delegate.helpInfoButtonTapped) {
        $0.helpInfoSelection = .fontsList
      }
    }
  }

  @Test(.requiresAudioHardware)
  func importFinished() async throws {
    try await initialized { store in
      await store.send(\.toolBar.delegate.importFinished)
      await store.receive(\.tagsList.importFinished)
      await store.receive(\.soundFontsList.importFinished)
      @FetchAll var soundFontInfos: [SoundFontInfo]
      try await $soundFontInfos.load(SoundFontInfo.query(for: Tag.Ubiquitous.all.id))
      #expect(soundFontInfos.count == 1)
      await store.receive(\.soundFontsList.rowsSourceUpdated, soundFontInfos)
    }
  }

  @Test(
    .requiresAudioHardware,
    .dependencies {
      $0.continuousClock = .immediate
    }
  )
  func helpInfoSelectionChanged() async throws {
    try await initialized { store in
      // Begin showing help info
      await store.send(\.toolBar.helpInfoButtonTapped) {
        $0.toolBar.helpInfoRestoration = .init(effectsPanelVisible: false, tagsListVisible: false, moreButtonsVisible: false)
      }
      await store.receive(\.toolBar.effectsVisibilityButtonTapped)
      await store.receive(\.toolBar.delegate.effectsVisibilityChanged, true)
      await store.receive(\.toolBar.tagsListVisibilityButtonTapped)
      await store.receive(\.toolBar.delegate.tagsListVisibilityChanged, true)
      var visiblePanes = SplitViewVisiblePanes(rawValue: 3)
      await store.receive(\.fontsAndTagsSplit.updatePanesVisibility, visiblePanes) {
        $0.fontsAndTagsSplit.panesVisible = visiblePanes
      }
      await store.receive(\.fontsAndTagsSplit.delegate, .stateChanged(panesVisible: visiblePanes, position: 0.4))
      await store.receive(\.toolBar.delegate.helpInfoButtonTapped) {
        $0.helpInfoSelection = .fontsList
      }
      // Change help info focus
      await store.send(\.binding.helpInfoSelection.some, .addButton) {
        $0.helpInfoSelection = .addButton
      }
      // Stop showing help info
      await store.send(\.binding.helpInfoSelection.none) {
        $0.helpInfoSelection = nil
      }
      await store.receive(\.toolBar.helpInfoFinished) {
        $0.toolBar.helpInfoRestoration = nil
      }
      await store.receive(\.toolBar.effectsVisibilityButtonTapped)
      await store.receive(\.toolBar.delegate.effectsVisibilityChanged, false)
      await store.receive(\.toolBar.tagsListVisibilityButtonTapped)
      await store.receive(\.toolBar.delegate.tagsListVisibilityChanged, false)
      visiblePanes = SplitViewVisiblePanes(rawValue: 1)
      await store.receive(\.fontsAndTagsSplit.updatePanesVisibility, visiblePanes) {
        $0.fontsAndTagsSplit.panesVisible = visiblePanes
      }
      await store.receive(\.fontsAndTagsSplit.delegate, .stateChanged(panesVisible: visiblePanes, position: 0.4))
    }
  }

  @Test(.requiresAudioHardware)
  func missingSoundFontInfo() async throws {
    try await initialized { store in
      await store.send(\.synth.delegate.missingPresetInfo, 2) { $0.destination = .alert(.failedToLoadPreset()) }
      await store.receive(\.delayEffect.activePresetIdChanged, nil)
      await store.receive(\.keyboard.activePresetIdChanged, nil)
      await store.receive(\.reverbEffect.activePresetIdChanged, nil)
      await store.receive(\.toolBar.activePresetIdChanged, nil) { $0.toolBar.displayName = "-" }
      await store.receive(\.volumeMonitor.activePresetIdChanged, nil) {
        $0.volumeMonitor.reason = .noActivePreset
        $0.volumeMonitor.activePresetId = nil
      }
      await store.receive(\.volumeMonitor.delegate.reasonChanged, .noActivePreset) { $0.toastState = .noActivePreset }
      await store.receive(\.keyboard.outputVolumeStateChanged, .muted) { $0.keyboard.muted = true }
    }
  }

  @Test(.requiresAudioHardware)
  func noActivePreset() async throws {
    try await initialized { store in
      await store.send(\.synth.delegate.noActivePreset)
      await store.receive(\.delayEffect.activePresetIdChanged, nil)
      await store.receive(\.keyboard.activePresetIdChanged, nil)
      await store.receive(\.presetsList.presetSourceChanged, nil) { $0.presetsList.presetSource = nil }
      await store.receive(\.reverbEffect.activePresetIdChanged, nil)
      await store.receive(\.toolBar.activePresetIdChanged, nil) { $0.toolBar.displayName = "-" }
      await store.receive(\.volumeMonitor.activePresetIdChanged, nil) {
        $0.volumeMonitor.reason = .noActivePreset
        $0.volumeMonitor.activePresetId = nil
      }
      await store.receive(\.volumeMonitor.delegate.reasonChanged, .noActivePreset) { $0.toastState = .noActivePreset }
      await store.receive(\.keyboard.outputVolumeStateChanged, .muted) { $0.keyboard.muted = true }
      await store.receive(\.presetsList.rowsSourceUpdated, .init(presets: [], showActive: true)) {
        $0.presetsList.presets = []
        $0.presetsList.sections = [
          PresetsListSection.State(id: 0, title: "Presets", indexKey: "", presets: [])
        ]
      }
    }
  }
  // MARK: - snapshots

  @Test(.snapshots(record: .failed))
  func showNoVolumeToast() async throws {
    withDependencies {
      $0.mainQueue = .immediate
    } operation: {
      let state: AppRoot.State = .init(toastState: .volumeLevelIsZero)
      let store: StoreOf<AppRoot> = .init(initialState: state) { AppRoot() }
      let view: some View = ZStack {
        Color.black
          .ignoresSafeArea(edges: .all)
        AppRootView(store: store)
        // .preferredColorScheme(.dark)
          .environment(\.colorScheme, .dark)
      }

      return TestSupport.assertSnapshot(matching: view)
    }
  }

  @Test(.snapshots(record: .failed))
  func showNoPresetToast() async throws {
    withDependencies {
      $0.mainQueue = .immediate
    } operation: {
      let state: AppRoot.State = .init(toastState: .noActivePreset)
      let store: StoreOf<AppRoot> = .init(initialState: state) { AppRoot() }
      let view: some View = ZStack {
        Color.black
          .ignoresSafeArea(edges: .all)
        AppRootView(store: store)
        // .preferredColorScheme(.dark)
          .environment(\.colorScheme, .dark)
      }
      TestSupport.assertSnapshot(matching: view)
    }
  }

  @Test(.snapshots(record: .failed))
  func appRootViewPreview() async throws {
    withDependencies {
      $0.mainQueue = .immediate
    } operation: {
      TestSupport.assertSnapshot(matching: AppRootView.preview)
    }
  }
}
