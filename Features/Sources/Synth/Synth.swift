// Copyright © 2025 Brad Howes. All rights reserved.

import AudioToolbox
import AUv3Controls
import BaseSupport
public import CasePaths
public import ComposableArchitecture
import CoreAudioKit
import Dependencies
public import Engine
public import Models
import os
import SF2LibAU
import Sharing
import SQLiteData
import SwiftUI
public import Tagged

private let log: Logger = .init(category: "Synth")

#if canImport(UIKit)
public import UIKit
public typealias ViewController = UIViewController
#else
public import AppKit
public typealias ViewController = NSViewController
#endif

/**
 Manages the audio session and synth creation for the app. Not used by the AUv3 extension, which instead relies on the AUv3
 factory mechanism to create the component and inject it into a UIKit view controller.

 There is only ever one instance of `Synth` and it lives for the duration of the application. There is logic to tear down the
 instance, but this is more for testing where `TestStore` expects features to clean up after themselves before the test ends.

 The feature will run the following tasks, some long-running:

 - synthCreateAudioUnit -- creates a new SF2LibAU audio component off the main thread (only invoked once)
 - synthMonitorEngineConfigurationChange - monitor for AVAudioEngine notifications about configuration changes (long-running)
 - synthMonitorInterruption -- monitor for AudioSesion interruption notifications (long-running)
 - synthMonitorLastLoadFinished -- monitor SF2LibAU for signs that a sound font loading / preset change is done (long-running)
 - synthMonitorMediaServices -- monitor AudioSession for mediaServicesWereReset notifications (long-running)
 - synthMonitorRouteChanged -- monitor AudioSession route changed notifications (long-running)
 - synthPlayNote -- sends MIDI note on and MIDI note off after a preset change
 - synthStartAudioSession -- start a new audio session including a audio graph that includes the synth and effecs
 - synthStopAudioSession -- stop any existing audio session due to change in application state

 NOTE: there is too much AVAudioSession management here -- should be in its own reducer. May also be true for preset changes.
 */
@Reducer
public struct Synth {

  @ObservableState
  public struct State: Equatable {
    public var loadedSoundFontId: SoundFont.ID?
    public var loadedPresetIndex: Int?
    public var activePresetId: Preset.ID?

    /// We do not want the Synth emitting a sound when the app first starts up.
    public var firstTimeLoadingPreset = true

    /// The phases of activating the app's audio session.
    public enum SessionPhase: Equatable, Sendable {
      /// There is no active audio session and no attempt to obtain one is in progress.
      case inactive
      /// An attempt to activate the audio session is in progress.
      case activating
      /// The app has a valid audio session up and running.
      case active
    }

    /// The current state of the app's audio session. Note that `wantsAudioSession` and `audioInterrupted` are independent
    /// inputs that determine whether the session may become `.active` (see `canRunAudio`).
    @ObservationStateIgnored
    public var sessionPhase: SessionPhase
    /// Set to `true` when the app's audio output has been interrupted due to an external event such as a phone call.
    @ObservationStateIgnored
    public var audioInterrupted = false
    /// Set to `true` when the app wants an audio session (e.g. it is in the foreground or background processing is enabled).
    @ObservationStateIgnored
    public var wantsAudioSession = true

    /// `true` when the app wants audio and nothing external prevents it from having it.
    var canRunAudio: Bool { wantsAudioSession && !audioInterrupted }
    /// The synth audio unit that has been created for use in the app.
    @ObservationStateIgnored
    public var avAudioUnit: AVAudioUnitMIDIInstrument?
    /// The view controller of the audio unit to use
    @ObservationStateIgnored
    public var viewController: ViewController?

    public init(
      loadedSoundFontId: SoundFont.ID? = nil,
      loadedPresetIndex: Int? = nil,
      sessionPhase: SessionPhase = .inactive
    ) {
      self.loadedSoundFontId = loadedSoundFontId
      self.loadedPresetIndex = loadedPresetIndex
      self.sessionPhase = sessionPhase
    }
  }

  public enum Action {
    // Sent by AppRoot when app enters foreground mode
    case acquireAudioSession
    case activePresetIdChanged(Preset.ID?)
    // Sent by monitorEngineConfigurationChange due to AVAudioEngineConfigurationChange
    case audioEngineConfigurationChanged
    // Sent by monitorRouteChanged due to AVAudioSession.routeChangeNotification
    case audioSessionRouteChanged
    case audioInterruptionBegan(wasSuspended: Bool)
    case audioInterruptionEnded(shouldResume: Bool)
    case deinitialize
    case delegate(Delegate)
    case initialize
    case lastPresetLoadFinished
    // Sent by monitorMediaServices due to AVAudioSession.mediaServicesWereResetNotification
    case mediaServicesWereReset
    case playNote
    // Sent by AppRoot when app enters background mode
    case releaseAudioSession
    case startAudioSessionFinished(Bool)
    case synthAudioUnitCreated(AVAudioUnitMIDIInstrument, ViewController)
    case synthAudioUnitCreationFailed

    @CasePathable
    public enum Delegate: Equatable {
      case changedPresetInfo(Preset.ID)
      case missingPresetInfo(Preset.ID?)
      case running(AVAudioUnitMIDIInstrument)
    }
  }

  public init() {}

  public static var playNoteDurationMilliseconds: Duration { .milliseconds(500) }

  @Dependency(\.audioGraph) private var audioGraph
  @Dependency(\.audioSession) private var audioSession
  @Dependency(\.continuousClock) var clock
  @Dependency(\.defaultDatabase) private var database

  @Shared(.backgroundProcessing) private var backgroundProcessing
  @Shared(.playSoundOnPresetChange) private var playSoundOnPresetChange

  public var body: some ReducerOf<Self> {

    Reduce { state, action in
      log.action("Synth", action)
      return switch action {
      case .acquireAudioSession: acquireAudioSession(&state)
      case .activePresetIdChanged(let presetId): activePresetIdChanged(&state, presetId: presetId)
      case .audioEngineConfigurationChanged: audioEngineConfigurationChanged(&state)
      case .audioSessionRouteChanged: audioSessionRouteChanged(&state)
      case .audioInterruptionBegan(let wasSuspended): interruptionBegan(&state, wasSuspended: wasSuspended)
      case .audioInterruptionEnded(let shouldResume): interruptionEnded(&state, shouldResume: shouldResume)
      case .deinitialize: deinitialize(&state)
      case .delegate: .none
      case .initialize: synthAudioUnitCreate(&state)
      case .lastPresetLoadFinished: lastPresetLoadFinished(&state)
      case .mediaServicesWereReset: restartAudioSession(&state)
      case .playNote: sendNoteOnOffSequence(state)
      case .releaseAudioSession: releaseAudioSession(&state)
      case .startAudioSessionFinished(let result): startAudioSessionFinished(&state, result: result)
      case let .synthAudioUnitCreated(avAudioUnit, viewController):
        synthAudioUnitCreated(&state, avAudioUnit: avAudioUnit, viewController: viewController)
      case .synthAudioUnitCreationFailed: synthAudioUnitCreationFailed()
      }
    }
  }

  private enum CancelId: String, CaseIterable {
    case synthCreateAudioUnit
    case synthMonitorEngineConfigurationChange
    case synthMonitorInterruption
    case synthMonitorLastLoadFinished
    case synthMonitorMediaServices
    case synthMonitorRouteChanged
    case synthPlayNote
    case synthStartAudioSession
    case synthStopAudioSession
  }
}

extension Synth {

  private func acquireAudioSession(_ state: inout State) -> Effect<Action> {
    state.wantsAudioSession = true
    guard !state.audioInterrupted else { return .none }
    guard state.avAudioUnit != nil else {
      log.info("acquireAudioSession END - no synth yet")
      return .none
    }
    log.info("acquireAudioSession BEGIN")
    let effect = startAudioSession(&state)
    log.info("acquireAudioSession END")
    return effect
  }

  private func activePresetIdChanged(_ state: inout State, presetId: Preset.ID?) -> Effect<Action> {
    log.info("activePresetIdChanged BEGIN - presetId: \(presetId ?? -1)")

    state.activePresetId = presetId
    state.loadedPresetIndex = nil
    state.loadedSoundFontId = nil

    guard let avAudioUnit = state.avAudioUnit else {
      log.info("activePresetIdChanged END - nil audioUnit")
      return .none
    }

    guard let presetId = presetId else {
      log.info("activePresetIdChanged END - nil presetId")
      return .send(.delegate(.missingPresetInfo(presetId)))
    }

    guard let presetInfo = PresetLoadingInfo.for(id: presetId) else {
      log.info("loadActivePreset END - no presetInfo")
      return .send(.delegate(.missingPresetInfo(presetId)))
    }

    // Act like an AUv3 host and change the active state settings to reflect the new preset. The SF2LibAU code will see these
    // changes and send itself a custom SysEx message that safely communicates the sound font to load and the preset to use.
    let activeState = AUv3ActiveState(
      soundFontName: presetInfo.originalSoundFontName,
      presetIndex: presetInfo.presetIndex,
      tagName: "All"
    )

    guard let fullState = try? FullState(activeState: activeState) else {
      log.info("loadActivePreset END - failed to generate FullState from activeState")
      return .send(.delegate(.missingPresetInfo(presetId)))
    }

    if state.loadedPresetIndex != presetInfo.presetIndex || state.loadedSoundFontId != presetInfo.soundFontId {
      log.info("soundFontId: \(presetInfo.soundFontId, privacy: .public) presetIndex: \(presetInfo.presetIndex, privacy: .public)")
      avAudioUnit.auAudioUnit.fullState = fullState.state
      state.loadedPresetIndex = presetInfo.presetIndex
      state.loadedSoundFontId = presetInfo.soundFontId
    }

    log.info("activePresetIdChanged END")
    return .send(.delegate(.changedPresetInfo(presetId)))
  }

  private func audioEngineConfigurationChanged(_ state: inout State) -> Effect<Action> {
    log.info("audioEngineConfigurationChanged BEGIN")

    // The engine has stopped itself due to a change in the output hardware (sample rate, channel count, or device). Tear
    // down the graph and rebuild it so that the connections pick up the new hardware format.
    destroyAudioGraph(&state)

    // Usually we will still have an active audio session. If not, do nothing more until we do.
    guard state.sessionPhase == .active, state.canRunAudio else {
      log.info("audioEngineConfigurationChanged END - audio session not active")
      return .none
    }

    startEngine(&state)
    log.info("audioEngineConfigurationChanged END")
    return .none
  }

  private func audioSessionRouteChanged(_ state: inout State) -> Effect<Action> {
    log.info("audioSessionRouteChanged BEGIN")

    // The route change notification can arrive before the engine has stopped due to the configuration change. Stop and tear
    // down the graph now so that `startEngine` always rebuilds it instead of seeing a running engine and doing nothing.
    destroyAudioGraph(&state)

    return restartAudioSession(&state)
  }

  private func beginMonitoring(_ state: inout State) -> Effect<Action> {
    log.info("beginMonitoring BEGIN")
    var actions = [
      monitorLastLoadFinished(&state),
      monitorEngineConfigurationChange()
    ]

#if os(iOS)
    actions.append(contentsOf: [
      monitorInterruption(),
      monitorMediaServices(&state),
      monitorRouteChanged(&state)
    ])
#endif // os(iOS)

    // Start up the monitors now that we have a synth and signal Root that it is running
    return .merge(actions)
  }

  private func deinitialize(_ state: inout State) -> Effect<Action> {
    log.info("deinitialize BEGIN")
    // Stop the engine and detach all nodes so that nothing remains attached to the engine after we are done.
    destroyAudioGraph(&state)
    log.info("deinitialize END")
    return .merge(CancelId.allCases.map { .cancel(id: $0) })
  }

  private func destroyAudioGraph(_ state: inout State) {
    log.info("destroyAudioGraph BEGIN")
    if let avAudioUnit = state.avAudioUnit {
      audioGraph.stop(audioGraph.engine, avAudioUnit)
    }
    log.info("destroyAudioGraph END")
  }

  private func lastPresetLoadFinished(_ state: inout State) -> Effect<Action> {
    var firstTimeLoadingPreset = state.firstTimeLoadingPreset
    log.info("lastPresetLoadFinished BEGIN - \(firstTimeLoadingPreset, privacy: .public)")

    guard
      let parameterTree = state.avAudioUnit?.parameterTree,
      let presetId = state.activePresetId
    else {
      log.info("lastPresetLoadFinished END - nil parameterTree or presetId")
      return .none
    }

    if let audioConfig = AudioConfig.with(presetId: presetId) {
      if let gainParameter = parameterTree[SF2.Entity.Generator.Index.initialAttenuation] {
        unsafe gainParameter.setValue(audioConfig.gain.gainGeneratorValue, originator: nil)
      }

      if let panParameter = parameterTree[SF2.Entity.Generator.Index.pan] {
        unsafe panParameter.setValue(audioConfig.pan.panGeneratorValue, originator: nil)
      }
    }

    let result: Effect<Action>
    if firstTimeLoadingPreset {
      firstTimeLoadingPreset = false
      state.firstTimeLoadingPreset = firstTimeLoadingPreset
      result = .none
    } else {
      result = sendNoteOnOffSequence(state)
    }

    log.info("lastPresetLoadFinished END - \(firstTimeLoadingPreset, privacy: .public)")
    return result
  }

  private func monitorLastLoadFinished(_ state: inout State) -> Effect<Action> {
    log.info("monitorLastLoadFinished BEGIN")
    guard let parameterTree = state.avAudioUnit?.parameterTree else {
      fatalError("monitorLastLoadFinished - unexpected nil parameterTree chain")
    }

    guard
      let parameter = parameterTree.parameter(withAddress: SF2.Render.Engine.ParameterAddress.lastLoadFinished.rawValue)
    else {
      fatalError("monitorLastLoadFinished - did not find lastLoadFinished parameter")
    }

    guard
      let avAudioUnit = state.avAudioUnit
    else {
      fatalError("monitorLastLoadFinished - unexpected nil avAudioUnit")
    }

    return .run(priority: .utility, name: "monitorLastLoadFinished") { send in
      let stream: AsyncStream<AUValue>
      let observerToken: AUParameterObserverToken
      unsafe (observerToken, stream) = parameter.startObserving()
      defer { unsafe parameter.removeParameterObserver(observerToken) }

      // NOTE: putting this here on purpose so that we receive a notification when the initial preset loading is done.
      // Otherwise, there is a race and the code in `lastPresetLoadFinished` is not run at app start.
      await send(.delegate(.running(avAudioUnit)))

      for await value in stream {
        if Task.isCancelled { break }
        log.info("monitorLastLoadFinished - detected \(value, privacy: .public)")
        await send(.lastPresetLoadFinished)
      }

      log.info("monitorLastLoadFinished END - canceled")
    }.cancellable(id: CancelId.synthMonitorLastLoadFinished, cancelInFlight: true)
  }

  private func monitorEngineConfigurationChange() -> Effect<Action> {
    log.info("monitorEngineConfigurationChange BEGIN")
    guard let engine = audioGraph.engine else { return .none }
    let notifications = NotificationCenter.default.notifications(named: .AVAudioEngineConfigurationChange, object: engine)
    return .run { send in
      for await _ in notifications {
        log.debug("monitorEngineConfigurationChange - AVAudioEngineConfigurationChange fired")
        await send(.audioEngineConfigurationChanged)
      }
    }.cancellable(id: CancelId.synthMonitorEngineConfigurationChange, cancelInFlight: true)
  }

#if os(iOS)

  private func monitorInterruption() -> Effect<Action> {
    .run { send in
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
          let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
          let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
          await send(.audioInterruptionEnded(shouldResume: options.contains(.shouldResume)))
        @unknown default: break
        }
      }
    }.cancellable(id: CancelId.synthMonitorInterruption, cancelInFlight: true)
  }

  private func monitorMediaServices(_ state: inout State) -> Effect<Action> {
    log.info("monitorMediaServices BEGIN")
    return .run { send in
      for await _ in NotificationCenter.default.notifications(named: AVAudioSession.mediaServicesWereResetNotification) {
        log.debug("monitorMediaServices - mediaServicesWereResetNotification fired")
        await send(.mediaServicesWereReset)
      }
    }.cancellable(id: CancelId.synthMonitorMediaServices, cancelInFlight: true)
  }

  private func monitorRouteChanged(_ state: inout State) -> Effect<Action> {
    log.info("monitorRouteChanged BEGIN")
    return .run { send in
      for await notification in NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification) {
        // Ignore category changes -- these are caused by our own `setCategory` call when (re)starting the audio session,
        // and reacting to them would cause another restart.
        if let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
           AVAudioSession.RouteChangeReason(rawValue: raw) == .categoryChange {
          log.debug("monitorRouteChanged - ignoring categoryChange")
          continue
        }
        log.debug("monitorRouteChanged - routeChangeNotification fired")
        await send(.audioSessionRouteChanged)
      }
    }.cancellable(id: CancelId.synthMonitorRouteChanged, cancelInFlight: true)
  }

#endif // os(iOS)

  private func interruptionBegan(_ state: inout State, wasSuspended: Bool) -> Effect<Action> {
    state.audioInterrupted = !wasSuspended
    state.sessionPhase = .inactive
    destroyAudioGraph(&state)
    return .cancel(id: CancelId.synthStartAudioSession)
  }

  private func interruptionEnded(_ state: inout State, shouldResume: Bool) -> Effect<Action> {
    guard state.audioInterrupted else { return .none }
    state.audioInterrupted = false
    guard shouldResume, state.canRunAudio else { return .none }
    return startAudioSession(&state)
  }

  private func releaseAudioSession(_ state: inout State) -> Effect<Action> {
    log.info("releaseAudioSession - BEGIN")
    // App is moving to background state -- only release audio session if background processing is not enabled.
    if !backgroundProcessing {
      state.wantsAudioSession = false
      state.sessionPhase = .inactive
      let session = audioSession
      return .run { _ in
        await session.stop()
      }.cancellable(id: CancelId.synthStopAudioSession, cancelInFlight: true)
    }
    log.info("releaseAudioSession - END")
    return .none
  }

  private func restartAudioSession(_ state: inout State) -> Effect<Action> {
    log.info("restartAudioSession - BEGIN")
    state.sessionPhase = .inactive
    guard state.canRunAudio else { return .none }
    log.info("restartAudioSession - END")
    return startAudioSession(&state)
  }

  private func sendNoteOnOffSequence(_ state: State) -> Effect<Action> {
    log.debug("sendNoteOnOffSequence BEGIN - \(playSoundOnPresetChange) ")

    guard let avAudioUnit = state.avAudioUnit else {
      log.debug("sendNoteOnOffSequence END - !avAudioUnit")
      return .none
    }

    guard playSoundOnPresetChange else {
      log.debug("sendNoteOnOffSequence END - !playSoundOnPresetChange")
      return .none
    }

    return .run(priority: .utility, name: "playNote") { [clock] _ in
      log.debug("sending note on")
      avAudioUnit.startNote(60, withVelocity: 127, onChannel: 0)
      try? await clock.sleep(for: Self.playNoteDurationMilliseconds)
      log.debug("sending note off")
      avAudioUnit.stopNote(60, onChannel: 0)
    }.cancellable(id: CancelId.synthPlayNote, cancelInFlight: true)
  }

  private func startAudioSession(_ state: inout State) -> Effect<Action> {
    // Only begin activation from the inactive phase -- if already activating, the in-flight request will finish the job.
    guard state.sessionPhase == .inactive else { return .none }
    log.info("startAudioSession BEGIN")
    state.sessionPhase = .activating
    let session = audioSession
    return .run { send in
      let result = await session.start()
      log.info("startAudioSession END - \(result)")
      await send(.startAudioSessionFinished(result))
    }.cancellable(id: CancelId.synthStartAudioSession, cancelInFlight: true)
  }

  private func startAudioSessionFinished(_ state: inout State, result: Bool) -> Effect<Action> {
    log.info("startAudioSessionFinished BEGIN - \(result)")
    guard state.canRunAudio else {
      state.sessionPhase = .inactive
      return .none
    }
    state.sessionPhase = result ? .active : .inactive
    if result {
      startEngine(&state)
      return beginMonitoring(&state)
    }
    return .none
  }

  private func startEngine(_ state: inout State) {
    log.info("startEngine BEGIN")
    guard let avAudioUnit = state.avAudioUnit else {
      log.info("startEngine END - no midi instrument")
      return
    }

    let started = audioGraph.start(audioGraph.engine, avAudioUnit)
    log.info("startEngine END - \(started)")
  }

  private func synthAudioUnitCreate(_ state: inout State) -> Effect<Action> {
    log.info("synthAudioUnitCreate BEGIN")
    return .run { send in
      log.info("synthAudioUnitCreate - instantiating audio unit")
      @Dependency(\.avAudioUnitMIDIInstrumentGenerator) var avAudioUnitGen
      guard let avAudioUnit = await avAudioUnitGen.generate() else {
        log.error("synthAudioUnitCreate - failed to create SF2LibAU instance")
        await send(.synthAudioUnitCreationFailed)
        return
      }

      log.debug("synthAudioUnitCreate - synth: \(avAudioUnit.description)")
      guard let viewController = await avAudioUnit.auAudioUnit.requestViewController() else {
        log.error("synthAudioUnitCreate - failed to get AVAudioUnit view controller")
        await send(.synthAudioUnitCreationFailed)
        return
      }

      await send(.synthAudioUnitCreated(avAudioUnit, viewController))
    }.cancellable(id: CancelId.synthCreateAudioUnit, cancelInFlight: true)
  }

  private func synthAudioUnitCreated(
    _ state: inout State,
    avAudioUnit: AVAudioUnitMIDIInstrument,
    viewController: ViewController
  ) -> Effect<Action> {
    log.info("synthAudioUnitCreated BEGIN")

    state.avAudioUnit = avAudioUnit
    state.viewController = viewController

    if state.sessionPhase == .active {
      return startAudioSessionFinished(&state, result: true)
    } else {
      return startAudioSession(&state)
    }
  }

  private func synthAudioUnitCreationFailed() -> Effect<Action> {
    log.error("Failed to create AVAudioUnit")
    return .none
  }
}
