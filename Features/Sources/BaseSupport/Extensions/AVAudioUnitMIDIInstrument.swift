// Copyright © 2025 Brad Howes. All rights reserved.

public import AVFAudio.AVAudioUnitMIDIInstrument
import Foundation
import Engine

extension AVAudioUnitMIDIInstrument {

  /**
   Create a MIDI commands to turn off all notes and to perform a reset. Send it to the SF2LibAU autio unit.

   - returns: `true` if successfully sent messages
   */
  public func sendReset() -> Bool {
    [
      sendMIDI(bytes: Array(SF2Engine.createAllNotesOffPayload())),
      sendMIDI(bytes: Array(SF2Engine.createResetCommandPayload()))
    ].allSatisfy { $0 }
  }

  public func sendMIDI(bytes: [UInt8], when: AUEventSampleTime = 0, cable: UInt8 = 0) -> Bool {
    guard let block = unsafe auAudioUnit.scheduleMIDIEventBlock else {
      return false
    }
    unsafe block(when, cable, bytes.count, bytes)
    return true
  }
}
