// Copyright © 2025 Brad Howes. All rights reserved.

import AVFAudio
import Dependencies
import HostSupport

/// Generates test notes using MIDI 1.0 messages on channel one.
struct MIDIPlayback {
  let send: @Sendable ([UInt8]) -> Void
  let clock: any Clock<Duration>

  func playNote() async {
    guard !Task.isCancelled else { return }
    send([0x90, 72, 127])
    defer { send([0x80, 72, 0]) }
    try? await clock.sleep(for: .milliseconds(200))
  }

  func playLoop() async {
    let steps = [2, 2, 1, 2, 2, 2, 1]
    var note = 0
    var step = 0

    while !Task.isCancelled {
      let pitch = UInt8(60 + note)
      send([0x90, pitch, 127])
      do {
        try await clock.sleep(for: .milliseconds(400))
      } catch {
        send([0x80, pitch, 0])
        return
      }
      send([0x80, pitch, 0])
      do {
        try await clock.sleep(for: .milliseconds(100))
      } catch {
        return
      }
      note += steps[step]
      step = (step + 1) % steps.count
      if note >= 24 { note = 0 }
    }
  }
}

// Audio units provide this scheduling block for use from the host's event threads.
private struct MIDIScheduler: @unchecked Sendable {
  let schedule: AUScheduleMIDIEventBlock

  func send(_ bytes: [UInt8]) {
    bytes.withUnsafeBufferPointer { buffer in
      guard let baseAddress = buffer.baseAddress else { return }
      schedule(AUEventSampleTimeImmediate, 0, buffer.count, baseAddress)
    }
  }
}

extension AUAudioUnit {
  public func stopAllNotes() {
    guard let schedule = scheduleMIDIEventBlock else { return }
    MIDIScheduler(schedule: schedule).send([0xB0, 0x7B, 0])
  }

  private func midiPlayback(clock: any Clock<Duration>) -> MIDIPlayback? {
    guard let schedule = scheduleMIDIEventBlock else { return nil }
    let scheduler = MIDIScheduler(schedule: schedule)
    return MIDIPlayback(send: { scheduler.send($0) }, clock: clock)
  }

  func playNote(clock: any Clock<Duration>) async {
    await midiPlayback(clock: clock)?.playNote()
  }

  func playLoop(clock: any Clock<Duration>) async {
    await midiPlayback(clock: clock)?.playLoop()
  }
}
