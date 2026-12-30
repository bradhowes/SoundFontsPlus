// Copyright © 2025 Brad Howes. All rights reserved.

public import AUv3Controls
public import Models

/**
 How the controls of an effect should pick up the values of a newly-applied configuration.
 */
public enum ControlSync: Equatable, Sendable {
  /// First application of a configuration -- controls jump to their values without animating
  case silently
  /// The configuration changed -- controls animate to their new values
  case animated

  /**
   Obtain the knob action to send for the given value.

   - parameter value: the value to show in the knob
   - returns: the action to send to a `KnobFeature`
   */
  public func knob(_ value: Double) -> KnobFeature.Action {
    self == .silently ? .setValueSilently(value) : .setValue(value)
  }
}

/**
 A per-preset effect configuration draft that can be persisted.
 */
public protocol EffectConfigDraft: Equatable, Sendable {
  /// The ID of the preset that owns the configuration
  var presetId: Preset.ID { get set }

  /**
   Save a configuration to the database.

   - parameter draft: the configuration to save
   - returns: the saved configuration or nil if the save failed
   */
  @discardableResult
  static func save(_ draft: Self) -> Self?
}

extension DelayConfig.Draft: EffectConfigDraft {
  @discardableResult
  public static func save(_ draft: Self) -> Self? { DelayConfig.save(config: draft).map(Self.init) }
}

extension ReverbConfig.Draft: EffectConfigDraft {
  @discardableResult
  public static func save(_ draft: Self) -> Self? { ReverbConfig.save(config: draft).map(Self.init) }
}

/**
 What an effect should do when the active preset changes.
 */
public enum PresetChange<Config: EffectConfigDraft> {
  /// Apply the configuration of the given preset now
  case apply(Preset.ID)
  /// Save the given (dirty) configuration and then apply the configuration of the given preset
  case saveThenApply(Config, Preset.ID)
}

/**
 State shared by effect reducers that maintain a per-preset configuration.
 */
public protocol EffectConfigState {
  associatedtype Config: EffectConfigDraft

  /// The ID of the preset whose configuration is active, or nil if no configuration has been applied yet
  var activePresetId: Preset.ID? { get set }
  /// The active configuration
  var config: Config { get set }
  /// True if the configuration has changes that have not been saved
  var dirty: Bool { get set }
  /// When on, the configuration is global and does not follow the active preset
  var locked: ToggleFeature.State { get }
}

extension EffectConfigState {

  /// Preset ID of a configuration that does not belong to any preset
  public static var unsetPresetId: Preset.ID { -1 }

  /**
   Determine what to do when the active preset changes.

   - parameter presetId: the ID of the new active preset
   - returns: the action to take, or nil if there is nothing to do
   */
  public func presetChange(to presetId: Preset.ID?) -> PresetChange<Config>? {
    guard
      !locked.isOn,
      let presetId,
      config.presetId != presetId
    else {
      return nil
    }

    guard
      config.presetId != Self.unsetPresetId,
      dirty
    else {
      return .apply(presetId)
    }

    return .saveThenApply(config, presetId)
  }

  /**
   Install a configuration as the active one for a preset. If the configuration differs from the current one, it is
   stored and given to `setConfig` to update the audio device.

   - parameter new: the configuration to install
   - parameter presetId: the ID of the preset that owns the configuration
   - parameter setConfig: closure that applies a configuration to the audio device
   - returns: how the effect's controls should be updated, or nil if they do not need updating
   */
  public mutating func install(
    _ new: Config,
    for presetId: Preset.ID,
    setConfig: (Config) -> Void
  ) -> ControlSync? {
    dirty = false

    let changed = config != new
    if changed {
      config = new
      setConfig(new)
    }

    defer { activePresetId = presetId }

    if activePresetId == nil {
      return .silently
    }

    return changed ? .animated : nil
  }

  /**
   Update a configuration value for the active preset. Does nothing if there is no active preset or if the value is
   unchanged.

   - parameter path: the configuration value to update
   - parameter value: the new value
   - returns: true if the configuration changed
   */
  public mutating func update<T: Equatable>(_ path: WritableKeyPath<Config, T>, to value: T) -> Bool {
    guard
      let presetId = activePresetId,
      config[keyPath: path] != value
    else {
      return false
    }
    config.presetId = presetId
    config[keyPath: path] = value
    return true
  }

  /**
   Update a floating-point configuration value for the active preset. Does nothing if there is no active preset or if
   the value is not meaningfully different.

   - parameter path: the configuration value to update
   - parameter value: the new value
   - returns: true if the configuration changed
   */
  public mutating func update<T: BinaryFloatingPoint>(_ path: WritableKeyPath<Config, T>, to value: T) -> Bool {
    guard
      let presetId = activePresetId,
      abs(config[keyPath: path] - value) > 1e-8
    else {
      return false
    }
    config.presetId = presetId
    config[keyPath: path] = value
    return true
  }

  /**
   Save the configuration if it is dirty and belongs to the active preset. The `dirty` flag is only cleared when the
   save succeeds.

   - returns: true if the configuration was saved
   */
  @discardableResult
  public mutating func saveIfDirty() -> Bool {
    guard
      dirty,
      let presetId = activePresetId,
      config.presetId == presetId,
      let saved = Config.save(config)
    else {
      return false
    }
    dirty = false
    config = saved
    return true
  }
}
