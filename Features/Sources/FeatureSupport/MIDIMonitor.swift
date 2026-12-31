// Copyright © 2025 Brad Howes. All rights reserved.

public import AVFAudio.AVAudioUnitMIDIInstrument
import BaseSupport
public import CoreMIDI
import Models
public import MorkAndMIDI
import os
import Sharing
import SQLiteData

public struct MIDITrafficStat: Equatable, Sendable {
  public let id: MIDIUniqueID
  public let channel: UInt8
  public let accepted: Bool

  public init(id: MIDIUniqueID, channel: UInt8, accepted: Bool) {
    self.id = id
    self.channel = channel
    self.accepted = accepted
  }
}

public enum MIDINote: Equatable, Sendable {
  case on(Note)
  case off(Note)
}

public struct MIDITrafficStreamProvider: Sendable {
  public let create: @Sendable () -> AsyncStream<MIDITrafficStat>

  public init(create: @escaping @Sendable () -> AsyncStream<MIDITrafficStat>) {
    self.create = create
  }
}

/**
 Receives MIDI events from a `MIDI` instance and forwards them to a MIDI instrument (SF2LibAU). Also decides which
 MIDI sources to connect to, and publishes connection state, traffic, and note activity for the UI.

 We want all traffic to appear in the `traffic` tap, regardless of channel, so the `MIDI` instance is not configured
 with a channel filter. Instead, we filter traffic ourselves in `acceptsTraffic` using the `midiChannel` shared value
 to determine if we forward the traffic to the synth.
 */
public final class MIDIMonitor: @unchecked Sendable {

  let midiInstrument: AVAudioUnitMIDIInstrument

  /// State of the current connections established between the app and external MIDI devices. New streams start with
  /// the current value.
  private let connectivityBroadcast = AsyncBroadcast<[MIDI.SourceConnectionState]>([], replaysLatest: true)
  /// Traffic info received from the MIDI system
  private let trafficBroadcast = AsyncBroadcast<MIDITrafficStat>(replaysLatest: false)
  /// Note ON/OFF commands that were sent to the synth
  private let notesBroadcast = AsyncBroadcast<MIDINote>(replaysLatest: false)

  /// The current state of the connections established between the app and external MIDI devices.
  public var connectivity: [MIDI.SourceConnectionState] { connectivityBroadcast.value ?? [] }
  /// The most recent traffic info received from the MIDI system
  public var traffic: MIDITrafficStat? { trafficBroadcast.value }
  /// The most recent note ON/OFF command sent to the synth
  public var notes: MIDINote? { notesBroadcast.value }

  /**
   Obtain a stream of connection state changes. The stream starts with the current connection state.

   - returns: new `AsyncStream` of connection states
   */
  public func connectivityChanges() -> AsyncStream<[MIDI.SourceConnectionState]> { connectivityBroadcast.stream() }

  /**
   Obtain a stream of MIDI traffic info.

   - returns: new `AsyncStream` of traffic info
   */
  public func trafficEvents() -> AsyncStream<MIDITrafficStat> { trafficBroadcast.stream() }

  /**
   Obtain a stream of note ON/OFF commands sent to the synth. All values are buffered so that no note is lost.

   - returns: new `AsyncStream` of note events
   */
  public func noteEvents() -> AsyncStream<MIDINote> { notesBroadcast.stream() }

  /// Task that watches for connection changes in the attached `MIDI` instance
  private var connectionEventsTask: Task<Void, Never>?

  /**
   Create new instance that sends MIDI traffic to the given MIDI instrument (SF2LibAU).

   - parameter instrument: the SF2LibAU audio unit to communicate with
   */
  public init(instrument: AVAudioUnitMIDIInstrument) {
    self.midiInstrument = instrument
  }

  deinit {
    connectionEventsTask?.cancel()
  }

  /**
   Install this instance as the event handler and connection filter of the given `MIDI` instance, and start watching
   for connection changes.

   - parameter midi: the `MIDI` instance to receive from
   */
  public func attach(to midi: MIDI) {
    midi.connectionFilter = { [weak self] uniqueId in self?.shouldConnect(to: uniqueId) ?? false }
    midi.onEvent = { [weak self] event in self?.receive(event) }

    // Obtain the stream now so that no connection events are missed before the task starts iterating.
    let connectionEvents = midi.connectionEvents()
    connectivityBroadcast.send(midi.sourceConnections)
    connectionEventsTask?.cancel()
    connectionEventsTask = Task { [weak self] in
      for await event in connectionEvents {
        guard let self else { return }
        switch event {
        case .connected, .disconnected:
          log.debug("connection event: \(String(describing: event), privacy: .public)")
          self.connectivityBroadcast.send(midi.sourceConnections)
        case .activity:
          break
        }
      }
    }
  }

  /**
   Remove this instance from the given `MIDI` instance so that it no longer receives events or decides connections.

   - parameter midi: the `MIDI` instance to detach from
   */
  public func detach(from midi: MIDI) {
    midi.onEvent = nil
    midi.connectionFilter = nil
    connectionEventsTask?.cancel()
    connectionEventsTask = nil
  }
}

extension MIDIMonitor {

  /**
   Determine if the remote device should be connected to.

   - parameter uniqueId: the ID of the remote endpoint that has appeared.
   - returns: true if connection should be established
   */
  public func shouldConnect(to uniqueId: MIDIUniqueID) -> Bool {
    @Dependency(\.defaultDatabase) var database
    let midiConfig = withErrorReporting {
      try database.read {
        try MIDIConfig.all.find(uniqueId).fetchOne($0)
      } ?? nil
    }

    if let midiConfig {
      log.debug("shouldConnect - uniqueId: \(uniqueId.asHex) result: \(midiConfig.autoConnect)")
      return midiConfig.autoConnect
    }

    @Shared(.midiAutoConnect) var midiAutoConnect
    log.debug("shouldConnect - uniqueId: \(uniqueId.asHex) result: \(midiAutoConnect)")
    return midiAutoConnect
  }
}

extension MIDIMonitor {

  /**
   Process a MIDI event. MIDI 1.0 and MIDI 2.0 messages arrive as the same `MIDIMessage` cases; values are converted to
   their MIDI 1.0 resolution before being sent to the instrument.

   - parameter event: the event to process
   */
  public func receive(_ event: MIDIEvent) {
    let source = event.source.uniqueID
    switch event.message {
    case let .noteOff(channel, note, velocity, _):
      noteOff(source: source, note: note.value, velocity: velocity.midi1.value, channel: channel.value)
    case let .noteOn(channel, note, velocity, _):
      noteOn(source: source, note: note.value, velocity: velocity.midi1NoteOn.value, channel: channel.value)
    case let .polyphonicKeyPressure(channel, note, pressure):
      polyphonicKeyPressure(source: source, note: note.value, pressure: pressure.midi1.value, channel: channel.value)
    case let .controlChange(channel, controller, value):
      controlChange(source: source, controller: controller.value, value: value.midi1.value, channel: channel.value)
    case let .programChange(channel, program, _):
      programChange(source: source, program: program.value, channel: channel.value)
    case let .channelPressure(channel, pressure):
      channelPressure(source: source, pressure: pressure.midi1.value, channel: channel.value)
    case let .pitchBend(channel, value):
      pitchBendChange(source: source, value: value.midi1.value, channel: channel.value)
    case .systemReset:
      systemReset(source: source)
    default:
      break
    }
  }

  private func acceptsTraffic(source: MIDIUniqueID, channel: UInt8, notify: Bool = false) -> Bool {
    @Shared(.midiChannel) var midiChannel
    let accepted = midiChannel == -1 || midiChannel == Int(channel)
    if notify {
      trafficBroadcast.send(.init(id: source, channel: channel, accepted: accepted))
    }
    return accepted
  }

  func noteOff(source: MIDIUniqueID, note: UInt8, velocity: UInt8, channel: UInt8) {
    if acceptsTraffic(source: source, channel: channel) {
      midiInstrument.stopNote(note, onChannel: channel)
      notesBroadcast.send(.off(Note(midi: note)))
    }
  }

  func noteOn(source: MIDIUniqueID, note: UInt8, velocity: UInt8, channel: UInt8) {
    if acceptsTraffic(source: source, channel: channel, notify: true) {
      midiInstrument.startNote(note, withVelocity: velocity, onChannel: channel)
      notesBroadcast.send(.on(Note(midi: note)))
    }
    // (note, velocity: connectionState.fixedVelocity ?? velocity)
    // keyboard.noteIsOn(note: note)
  }

  func polyphonicKeyPressure(source: MIDIUniqueID, note: UInt8, pressure: UInt8, channel: UInt8) {
    if acceptsTraffic(source: source, channel: channel) {
      midiInstrument.sendPressure(forKey: note, withValue: pressure, onChannel: channel)
    }
  }

  func controlChange(source: MIDIUniqueID, controller: UInt8, value: UInt8, channel: UInt8) {
    log.debug("controlCHange: \(controller) - \(value)")
    //
    //    let midiControllerIndex = Int(controller)
    //    let controllerState = midiControllerState[midiControllerIndex]
    //
    //    // Update with last value for display in the MIDI Controllers view
    //    controllerState.lastValue = Int(value)
    //    Self.controllerActivityNotifier.post(source: source, controller: controller, value: value)
    //
    //    // If not enabled, stop processing
    //    guard controllerState.allowed else { return }
    //
    //    // If assigned to an action, notify action handlers
    //    if let actions = midiControllerActionStateManager.lookup[Int(controller)] {
    //      for actionIndex in actions {
    //        let action = midiControllerActionStateManager.actions[actionIndex]
    //        guard let kind = action.kind else { fatalError() }
    //        Self.actionNotifier.post(action: action.action, kind: kind, value: value)
    //      }
    //    }
    //
    // Hand the controller value change to the synth
    if acceptsTraffic(source: source, channel: channel, notify: true) {
      log.debug("controlChange - \(source.asHex) - controller: \(controller) value: \(value)")
      midiInstrument.sendController(controller, withValue: value, onChannel: channel)
    }
  }

  func programChange(source: MIDIUniqueID, program: UInt8, channel: UInt8) {
    if acceptsTraffic(source: source, channel: channel) {
      log.debug("programChange - \(source.asHex) - program: \(program)")
      midiInstrument.sendProgramChange(program, onChannel: channel)
    }
  }

  func channelPressure(source: MIDIUniqueID, pressure: UInt8, channel: UInt8) {
    if acceptsTraffic(source: source, channel: channel) {
      log.debug("channelPressure - \(source.asHex) - pressure: \(pressure)")
      midiInstrument.sendPressure(pressure, onChannel: channel)
    }
  }

  func pitchBendChange(source: MIDIUniqueID, value: UInt16, channel: UInt8) {
    if acceptsTraffic(source: source, channel: channel, notify: true) {
      log.debug("pitchBendChange - \(source.asHex) - value: \(value)")
      midiInstrument.sendPitchBend(value, onChannel: channel)
    }
  }

  func systemReset(source: MIDIUniqueID) {
    midiInstrument.reset()
  }
}

extension MIDIUniqueID {
  /// Hex representation of the unique ID for logging (no longer public in MorkAndMIDI)
  fileprivate var asHex: String { unsafe String(format: "0x%08X", UInt32(bitPattern: self)) }
}

private let log: Logger = .init(category: "MIDIMonitor")
