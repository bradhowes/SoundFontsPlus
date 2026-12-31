// Copyright © 2025 Brad Howes. All rights reserved.

public import AVFAudio
import BaseSupport
public import Dependencies
import DependenciesMacros

/**
 A ReverbDevice provides a dependency interface for the reverb effect. The only requirement of the interface is
 that it support a `setConfig` method which must call the `setConfig` method defined on the `AVAudioUnitReverb`.
 */
public struct ReverbDevice: Sendable {
  public let effect: AVAudioUnitReverb?
  @usableFromInline
  let setConfig: @Sendable (AVAudioUnitReverb?, ReverbConfig.Draft) -> Void

  public init(
    effect: AVAudioUnitReverb?,
    setConfig: @Sendable @escaping (AVAudioUnitReverb?, ReverbConfig.Draft) -> Void,
  ) {
    self.effect = effect
    self.setConfig = setConfig
  }

  @inlinable
  public func setConfig(_ config: ReverbConfig.Draft) {
    setConfig(effect, config)
  }
}

extension ReverbDevice: DependencyKey {

  // NOTE: computed so that each access creates a new AVAudioUnitReverb. An AVAudioNode can only be attached to one
  // AVAudioEngine at a time, and AudioGraph.liveValue creates a new engine on each access. The dependency system caches
  // the live value, so the app still sees just one instance.
  public static var liveValue: Self {
    .init(
      effect: AVAudioUnitReverb(),
      setConfig: {
        log.info("setConfig - \($1, privacy: .public)")
        $0?.setConfig($1)
      }
    )
  }

  public static var previewValue: Self { .init(effect: nil) { _, _ in } }
  public static var testValue: Self { .init(effect: nil) { _, _ in } }
}

private let log: Logger = .init(category: "ReverbDevice")
