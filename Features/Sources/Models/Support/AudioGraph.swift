// Copyright © 2025 Brad Howes. All rights reserved.

public import AVFAudio.AVAudioEngine
import BaseSupport
public import Dependencies
public import DependenciesMacros
import Sharing

/**
 An audio graph is a collection of audio units that are connected in an audio engine to generate audio output.

 There are two operations on a graph:

 - start -- create a graph in the engine and then start the engine
 - stop -- stop the engine and tear down the graph

 Currently, there is no mocking of an AVAudioEngine; the preview and test values default to a nil engine, and the action closures
 do not do anything.
 */
@DependencyClient
public struct AudioGraph: Sendable {
  public let engine: AVAudioEngine?
  public let start: @Sendable (AVAudioEngine?, AVAudioUnitMIDIInstrument?) -> Bool
  public let stop: @Sendable (AVAudioEngine?, AVAudioUnitMIDIInstrument?) -> Void

  public init(
    engine: AVAudioEngine?,
    start: @Sendable @escaping (AVAudioEngine?, AVAudioUnitMIDIInstrument?) -> Bool,
    stop: @Sendable @escaping (AVAudioEngine?, AVAudioUnitMIDIInstrument?) -> Void
  ) {
    self.engine = engine
    self.start = start
    self.stop = stop
  }
}

extension AudioGraph: DependencyKey {
  public static var liveValue: AudioGraph {
    .init(
      engine: AVAudioEngine(),
      start: { startGraph($0, synth: $1) },
      stop: { stopGraph($0, synth: $1) }
    )
  }

  public static var previewValue: AudioGraph {
    .init(
      engine: nil,
      start: { _, _ in true },
      stop: { _, _ in }
    )
  }
}

private func startGraph(_ engine: AVAudioEngine?, synth: AVAudioUnitMIDIInstrument?) -> Bool {
  log.info("startGraph BEGIN")
  guard
    let engine,
    let synth
  else {
    log.info("startGraph END - nil synth")
    return false
  }

  guard !engine.isRunning else {
    log.info("startGraph END - already running")
    return true
  }

  @Dependency(\.delayDevice) var delayDevice
  @Dependency(\.reverbDevice) var reverbDevice

  // Terminate the effects chain at the main mixer so that it can perform any sample rate / channel conversion between our
  // fixed rendering format and whatever the current output hardware uses (e.g. Bluetooth devices often run at 44.1 kHz or
  // lower). Explicitly (re)connect the mixer to the output using the current hardware format, since that may have changed
  // since the last time the graph was built.
  let mixer = engine.mainMixerNode
  engine.connect(mixer, to: engine.outputNode, format: engine.outputNode.outputFormat(forBus: 0))

  let reverb = reverbDevice.effect
  if let reverb {
    engine.attach(reverb)
    engine.connect(reverb, to: mixer, format: AudioSession.audioFormat)
  }

  let delay = delayDevice.effect
  if let delay {
    engine.attach(delay)
    engine.connect(delay, to: reverb ?? mixer, format: AudioSession.audioFormat)
  }

  engine.attach(synth)
  engine.connect(synth, to: delay ?? reverb ?? mixer, format: AudioSession.audioFormat)

  let started: Bool
  do {
    log.info("startGraph - starting")
    try engine.start()
    started = true
  } catch {
    log.error("startGraph - failed to start - \(error.localizedDescription)")
    started = false
  }

  log.info("startGraph END - \(started)")
  return started
}

private func stopGraph(_ engine: AVAudioEngine?, synth: AVAudioUnitMIDIInstrument?) {
  log.info("stopGraph BEGIN")

  guard
    let engine,
    let synth
  else {
    log.info("stopGraph END - nil synth")
    return
  }

  synth.reset()

  @Dependency(\.delayDevice) var delayDevice
  @Dependency(\.reverbDevice) var reverbDevice

  if engine.isRunning {
    log.info("stopGraph - stopping engine")
    engine.stop()
  }

  // NOTE: always detach, even if the engine was not running (it could have been stopped by the system). Only detach
  // nodes that are attached to this engine, since detaching a node owned by another engine is an error.
  if let delay = delayDevice.effect, delay.engine === engine {
    log.info("stopGraph - detaching delay")
    engine.detach(delay)
  }

  if let reverb = reverbDevice.effect, reverb.engine === engine {
    log.info("stopGraph - detaching reverb")
    engine.detach(reverb)
  }

  if synth.engine === engine {
    log.info("stopGraph - detaching synth")
    engine.detach(synth)
  }

  log.info("stopGraph END")
}

private let log: Logger = .init(category: "AudioGraph")
