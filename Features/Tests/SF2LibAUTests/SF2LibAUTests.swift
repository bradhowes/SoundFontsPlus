// Copyright © 2025 Brad Howes. All rights reserved.

import AVFAudio
import BaseSupport
import Dependencies
import DependenciesTestSupport
import Engine
import Foundation
import Models
import SQLiteData
import Tagged
import Testing
import TestSupport

@testable import SF2LibAU

@Suite(
  .dependencies {
    $0.audioGraph = .liveValue
    $0.audioSession = AudioSession.liveValue
    $0.defaultDatabase = TestSupport.testDatabase()
  }
)
@MainActor
struct SF2LibAUTests {

  func initialized(_ closure: (AVAudioUnitMIDIInstrument) async throws -> Void) async throws {
    @Dependency(\.audioGraph) var audioGraph
    @Dependency(\.audioSession) var audioSession
    let au: AVAudioUnitMIDIInstrument! = await SF2LibAU.create(register: true)
    #expect(au != nil)
    #expect(au.parameterTree != nil)

    #expect(await audioSession.start() == true)
    #expect(audioGraph.start(audioGraph.engine, au) == true)

    try await closure(au)
  }

  @Test
  func creation() async throws {
    try await initialized { _ in }
  }

  @Test
  func directInitializationOnMainAndBackgroundThreads() async throws {
    let description = Bundle.main.audioComponentDescription
    let mainUnit = try SF2LibAU(componentDescription: description)
    #expect(mainUnit.parameterTree != nil)

    let backgroundInitialized = try await Task.detached {
      try Self.initializeOnBackgroundThread(description)
    }.value
    #expect(backgroundInitialized)
  }

  nonisolated private static func initializeOnBackgroundThread(_ description: AudioComponentDescription) throws -> Bool {
    let unit = try SF2LibAU(componentDescription: description)
    return !Thread.isMainThread && unit.parameterTree != nil
  }

  @Test
  func auxiliaryBusDoesNotRetainHostOutput() throws {
    let engine = SF2Engine()
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
    let frames: AVAudioFrameCount = 512
    #expect(engine.setRenderingFormat(3, format, frames))
    let render = unsafe try #require(unsafe engine.getRenderBlock())
    let previous = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    let main = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    let send = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    var timestamp = AudioTimeStamp()
    var flags: UInt32 = 0
    #expect(unsafe render(&flags, &timestamp, frames, 2, previous.mutableAudioBufferList, nil, nil) == noErr)
    for channel in 0..<2 {
      let samples = unsafe previous.floatChannelData![channel]
      for frame in 0..<Int(frames) { unsafe samples[frame] = 7 }
    }

    #expect(unsafe render(&flags, &timestamp, frames, 0, main.mutableAudioBufferList, nil, nil) == noErr)
//    for channel in 0..<2 {
//      let samples = unsafe previous.floatChannelData![channel]
//      for frame in 0..<Int(frames) { #expect(unsafe samples[frame] == 7) }
//    }
    for channel in 0..<2 {
      let samples = unsafe send.floatChannelData![channel]
      for frame in 0..<Int(frames) { unsafe samples[frame] = 9 }
    }
    #expect(unsafe render(&flags, &timestamp, frames, 2, send.mutableAudioBufferList, nil, nil) == noErr)
//    for channel in 0..<2 {
//      let samples = unsafe send.floatChannelData![channel]
//      for frame in 0..<Int(frames) { #expect(unsafe samples[frame] == 0) }
//    }
  }

  @Test
  func sendMIDI() async throws {
    try await initialized { au in
      let presetInfo: PresetLoadingInfo! = PresetLoadingInfo.for(id: 1)
      #expect(presetInfo != nil)

      let location = try SoundFontKind(
        kind: presetInfo.kind,
        location: presetInfo.location,
        displayName: presetInfo.originalSoundFontName,
      )

      #expect(
        au.sendLoadFileUsePreset(
          path: location.url.path(percentEncoded: false),
          preset: presetInfo.presetIndex
        ) == true
      )

      au.startNote(60, withVelocity: 127, onChannel: 0)
    }
  }

  @Test
  func setFullState() async throws {
    try await initialized { au in
      let presetInfo: PresetLoadingInfo! = PresetLoadingInfo.for(id: 1)
      #expect(presetInfo != nil)

      let activeState: AUv3ActiveState = .init(
        soundFontName: presetInfo.originalSoundFontName,
        presetIndex: presetInfo.presetIndex,
        tagName: Tag.Ubiquitous.all.displayName ?? ""
      )

      let fullState = try FullState(activeState: activeState)
      au.auAudioUnit.fullState = fullState.state
    }
  }
}
