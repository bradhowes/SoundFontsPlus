// Copyright © 2025 Brad Howes. All rights reserved.

import AVFAudio.AVAudioUnit
import DependenciesTestSupport
import MorkAndMIDI
import SnapshotTesting
import SQLiteData
import Tagged
import Testing
import TestSupport

@testable import FeatureSupport

@Suite(
  .dependencies {
    $0.defaultDatabase = TestSupport.testDatabase()
  }
)
@MainActor
struct MIDIMonitorTests {

  @Shared(.midiAutoConnect) var midiAutoConnect = false
  @Shared(.midiChannel) var midiChannel = -1

  @Test
  func autoConnectDisabled() {
    let mau = MockAudioUnit()
    $midiChannel.withLock { $0 = 1 }
    let monitor = MIDIMonitor(instrument: mau)
    #expect(!monitor.shouldConnect(to: MIDIUniqueID(123123)))
  }

  @Test
  func autoConnectEnabled() {
    let mau = MockAudioUnit()
    $midiAutoConnect.withLock { $0 = true }
    $midiChannel.withLock { $0 = 1 }
    let monitor = MIDIMonitor(instrument: mau)
    #expect(monitor.shouldConnect(to: MIDIUniqueID(123123)))
  }

  @Test
  func connectByUniqueIdFalse() {
    let mau = MockAudioUnit()
    $midiAutoConnect.withLock { $0 = true }
    $midiChannel.withLock { $0 = 1 }
    let monitor = MIDIMonitor(instrument: mau)
    @Dependency(\.defaultDatabase) var database
    withDatabaseWriter { db in
      try MIDIConfig.upsert {
        .init(uniqueId: 123123, autoConnect: false, fixedVolume: MIDIConfig.disabledFixedVolume)
      }
      .execute(db)
    }
    #expect(!monitor.shouldConnect(to: MIDIUniqueID(123123)))
  }

  @Test
  func connectByUniqueIdTrue() {
    let mau = MockAudioUnit()
    $midiChannel.withLock { $0 = 1 }
    let monitor = MIDIMonitor(instrument: mau)
    @Dependency(\.defaultDatabase) var database
    withDatabaseWriter { db in
      try MIDIConfig.upsert {
        .init(uniqueId: 123123, autoConnect: true, fixedVolume: MIDIConfig.disabledFixedVolume)
      }
      .execute(db)
    }
    #expect(monitor.shouldConnect(to: MIDIUniqueID(123123)))
  }

  @Test
  func monitorWithSynth() {
    let mau = MockAudioUnit()

    let monitor = MIDIMonitor(instrument: mau)
    monitor.noteOn(source: 123, note: 60, velocity: 64, channel: 0)
    monitor.noteOff(source: 123, note: 60, velocity: 64, channel: 0)
    #expect(mau.events.count == 2)

    $midiChannel.withLock { $0 = 2}
    monitor.noteOn(source: 123, note: 60, velocity: 64, channel: 1)
    monitor.noteOff(source: 123, note: 60, velocity: 64, channel: 1)
    #expect(mau.events.count == 2)
  }

  @Test
  func forwarding() {
    let mau = MockAudioUnit()
    let monitor = MIDIMonitor(instrument: mau)
    monitor.noteOn(source: 123, note: 60, velocity: 64, channel: 0)
    #expect(mau.events.last! == (.noteOn, 60, 64, 0))
    monitor.noteOff(source: 123, note: 60, velocity: 64, channel: 0)
    #expect(mau.events.last! == (.noteOff, 60, 0, 0))
    monitor.noteOn(source: 123, note: 72, velocity: 32, channel: 1)
    #expect(mau.events.last! == (.noteOn, 72, 32, 1))
    monitor.polyphonicKeyPressure(source: 123, note: 72, pressure: 69, channel: 2)
    #expect(mau.events.last! == (.keyPressure, 72, 69, 2))
    monitor.controlChange(source: 123, controller: 31, value: 15, channel: 3)
    #expect(mau.events.last! == (.controlChange, 31, 15, 3))
    monitor.programChange(source: 123, program: 91, channel: 4)
    #expect(mau.events.last! == (.programChange, 91, 0, 4))
    monitor.channelPressure(source: 123, pressure: 38, channel: 5)
    #expect(mau.events.last! == (.channelPressure, 38, 0, 5))
    monitor.pitchBendChange(source: 123, value: 77, channel: 6)
    #expect(mau.events.last! == (.pitchBend, 77, 0, 6))
    monitor.pitchBendChange(source: 123, value: 128, channel: 6)
    #expect(mau.events.last! == (.pitchBend, 0, 1, 6))
    monitor.systemReset(source: 123)
    #expect(mau.events.last! == (.reset, 0, 0, 0))
  }

  @Test
  func trafficOmni() {
    let mau = MockAudioUnit()
    let monitor = MIDIMonitor(instrument: mau)
    monitor.noteOn(source: 123, note: 60, velocity: 64, channel: 0)
    #expect(monitor.traffic != nil)
    #expect(monitor.traffic! == MIDITrafficStat(id: 123, channel: 0, accepted: true))
    // Ignore note OFF
    monitor.noteOff(source: 124, note: 60, velocity: 64, channel: 1)
    #expect(monitor.traffic! == MIDITrafficStat(id: 123, channel: 0, accepted: true))
  }

  @Test
  func trafficOneChannel() {
    let mau = MockAudioUnit()
    $midiChannel.withLock { $0 = 1 }
    let monitor = MIDIMonitor(instrument: mau)
    monitor.noteOn(source: 123, note: 60, velocity: 64, channel: 0)
    #expect(monitor.traffic != nil)
    #expect(monitor.traffic! == MIDITrafficStat(id: 123, channel: 0, accepted: false))
    monitor.noteOff(source: 124, note: 60, velocity: 64, channel: 0)
    #expect(monitor.traffic! == MIDITrafficStat(id: 123, channel: 0, accepted: false))
  }

  @Test
  func notesOmni() {
    let mau = MockAudioUnit()
    let monitor = MIDIMonitor(instrument: mau)
    monitor.noteOn(source: 123, note: 60, velocity: 64, channel: 0)
    #expect(monitor.notes != nil)
    #expect(monitor.notes! == .on(Note(midi: 60)))
    monitor.noteOff(source: 124, note: 60, velocity: 64, channel: 1)
    #expect(monitor.notes! == .off(Note(midi: 60)))
  }

  @Test
  func notesOneChannel() {
    let mau = MockAudioUnit()
    $midiChannel.withLock { $0 = 1 }
    let monitor = MIDIMonitor(instrument: mau)
    monitor.noteOn(source: 123, note: 60, velocity: 64, channel: 0)
    #expect(monitor.notes == nil)
    monitor.noteOff(source: 124, note: 60, velocity: 64, channel: 0)
    #expect(monitor.notes == nil)
    monitor.noteOn(source: 123, note: 60, velocity: 64, channel: 1)
    #expect(monitor.notes! == .on(.init(midi: 60)))
    monitor.noteOff(source: 124, note: 60, velocity: 64, channel: 1)
    #expect(monitor.notes! == .off(.init(midi: 60)))
  }

  @Test(
    .dependencies {
      let midi = MIDIProvider.makeMIDI(clientName: "MIDIMonitorTests")
      $0.midiProvider = .init(midiProvider: { midi })
    }
  )
  func attachAndDetach() throws {
    let mau = MockAudioUnit()
    let monitor = MIDIMonitor(instrument: mau)

    @Dependency(\.midiProvider) var midiProvider
    let midi = try #require(midiProvider.midi())
    monitor.attach(to: midi)
    #expect(midi.onEvent != nil)
    #expect(midi.connectionFilter != nil)

    midi.onEvent?(event(.noteOn(channel: 0, note: 60, velocity: .init(midi1: 64), attribute: nil)))
    #expect(mau.events.last! == (.noteOn, 60, 64, 0))

    monitor.detach(from: midi)
    #expect(midi.onEvent == nil)
    #expect(midi.connectionFilter == nil)
  }

  @Test
  func receiveMIDI1Values() {
    let mau = MockAudioUnit()
    let monitor = MIDIMonitor(instrument: mau)
    monitor.receive(event(.noteOn(channel: 0, note: 60, velocity: .init(midi1: 64), attribute: nil)))
    #expect(mau.events.last! == (.noteOn, 60, 64, 0))
    monitor.receive(event(.noteOff(channel: 0, note: 60, velocity: .init(midi1: 64), attribute: nil)))
    #expect(mau.events.last! == (.noteOff, 60, 0, 0))
    monitor.receive(event(.polyphonicKeyPressure(channel: 2, note: 72, pressure: .init(midi1: 69))))
    #expect(mau.events.last! == (.keyPressure, 72, 69, 2))
    monitor.receive(event(.controlChange(channel: 3, controller: 31, value: .init(midi1: 15))))
    #expect(mau.events.last! == (.controlChange, 31, 15, 3))
    monitor.receive(event(.programChange(channel: 4, program: 91, bank: nil)))
    #expect(mau.events.last! == (.programChange, 91, 0, 4))
    monitor.receive(event(.channelPressure(channel: 5, pressure: .init(midi1: 38))))
    #expect(mau.events.last! == (.channelPressure, 38, 0, 5))
    monitor.receive(event(.pitchBend(channel: 6, value: .init(midi1: 128))))
    #expect(mau.events.last! == (.pitchBend, 0, 1, 6))
    monitor.receive(event(.systemReset))
    #expect(mau.events.last! == (.reset, 0, 0, 0))
  }

  @Test
  func receiveMIDI2Values() {
    let mau = MockAudioUnit()
    let monitor = MIDIMonitor(instrument: mau)
    monitor.receive(event(.noteOn(channel: 1, note: 84, velocity: .init(midi2: 0x8000), attribute: nil)))
    #expect(mau.events.last! == (.noteOn, 84, 64, 1))
    // A MIDI 2.0 velocity that is 0 in MIDI 1.0 must still start the note
    monitor.receive(event(.noteOn(channel: 1, note: 84, velocity: .init(midi2: 1), attribute: nil)))
    #expect(mau.events.last! == (.noteOn, 84, 1, 1))
    monitor.receive(event(.controlChange(channel: 2, controller: 7, value: .init(midi2: UInt32.max))))
    #expect(mau.events.last! == (.controlChange, 7, 127, 2))
    monitor.receive(event(.pitchBend(channel: 3, value: .center)))
    #expect(mau.events.last! == (.pitchBend, 0, 64, 3))
  }

  @Test
  func receiveIgnoredMessages() {
    let mau = MockAudioUnit()
    let monitor = MIDIMonitor(instrument: mau)
    let messages: [MIDIMessage] = [
      .perNotePitchBend(channel: 1, note: 1, value: .center),
      .timeCodeQuarterFrame(value: 2),
      .songPositionPointer(beats: 3),
      .songSelect(song: 4),
      .tuneRequest,
      .timingClock,
      .start,
      .continue,
      .stop,
      .activeSensing,
      .perNoteManagement(channel: 1, note: 32, detach: false, reset: true),
      .systemExclusive(data: [1, 2, 3])
    ]
    for message in messages {
      monitor.receive(event(message))
    }
    #expect(mau.events.isEmpty)
    #expect(monitor.traffic == nil)
    #expect(monitor.notes == nil)
  }

  private func event(_ message: MIDIMessage, source: MIDIUniqueID = 123) -> MIDIEvent {
    .init(source: .init(uniqueID: source), timestamp: 0, group: 0, message: message)
  }
}
