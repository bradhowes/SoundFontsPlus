// Copyright © 2025 Brad Howes. All rights reserved.

public import Foundation
public import SQLiteData
public import Tagged

/**
 Attributes from Preset and SoundFont columns used to load the preset into the synth.
 */
@Selection
nonisolated public struct PresetLoadingInfo {
  public let soundFontId: SoundFont.ID
  public let presetId: Preset.ID
  public let presetIndex: Int
  public let kind: SoundFont.Kind
  public let location: Data
  public let presetName: String
  public let originalSoundFontName: String
  public let soundFontName: String
}

extension PresetLoadingInfo {

  /**
   Obtain the loading info for a given sound font and preset index.
   NOTE: this is *only* used by the AUv3 component when it unpacks a fullState payload to set a preset.

   - parameter soundFontId: the unique ID of the sound font to query for
   - parameter soundFontName: the name of the sound font to query for
   - parameter presetIndex: the index of the preset to query for in the named sound font
   - returns: the optional `PresetLoadingInfo` for the preset
   */
  public static func `for`(soundFontName: String, presetIndex: Int) -> PresetLoadingInfo? {
    withDatabaseReader {
      try PresetLoadingInfo.query(for: soundFontName, presetIndex: presetIndex).fetchOne($0)
    } ?? nil
  }

  /**
   Obtain the loading info for a given preset ID.

   - parameter id: the preset to query for
   - returns: the optional `PresetLoadingInfo` for the preset
   */
  public static func `for`(id: Preset.ID) -> PresetLoadingInfo? {
    withDatabaseReader {
      try PresetLoadingInfo.query(for: id).fetchOne($0)
    } ?? nil
  }

  static func query(
    for soundFontId: SoundFont.ID,
    presetIndex: Int
  ) -> Select<Self.Columns.QueryValue, SoundFont, Preset> {
    SoundFont
      .where {
        $0.id.eq(soundFontId)
      }
      .join(Preset.all) {
        $1.index.eq(presetIndex) &&
        $0.id.eq(soundFontId)
      }
      .select {
        Columns(
          soundFontId: $0.id,
          presetId: $1.id,
          presetIndex: $1.index,
          kind: $0.kind,
          location: $0.location,
          presetName: $1.displayName,
          originalSoundFontName: $0.originalName,
          soundFontName: $0.displayName
        )
      }
  }

  static func query(
    for originalSoundFontName: String,
    presetIndex: Int
  ) -> Select<Self.Columns.QueryValue, SoundFont, Preset> {
    SoundFont
      .where {
        // NOTE: this column should match the one that is used when creating the index on SoundFont to lookup by name.
        // Can we ensure that this is the case at compile time?
        $0.originalName.eq(originalSoundFontName)
      }
      .join(Preset.all) {
        $1.index.eq(presetIndex) &&
        $0.id.eq($1.soundFontId)
      }
      .select {
        Columns(
          soundFontId: $0.id,
          presetId: $1.id,
          presetIndex: $1.index,
          kind: $0.kind,
          location: $0.location,
          presetName: $1.displayName,
          originalSoundFontName: $0.originalName,
          soundFontName: $0.displayName
        )
      }
  }

  static func query(for id: Preset.ID) -> Select<Self.Columns.QueryValue, Preset, SoundFont> {
    Preset
      .where {
        $0.id.eq(id)
      }
      .join(SoundFont.all) {
        $0.soundFontId.eq($1.id)
      }
      .select {
        Columns(
          soundFontId: $1.id,
          presetId: $0.id,
          presetIndex: $0.index,
          kind: $1.kind,
          location: $1.location,
          presetName: $0.displayName,
          originalSoundFontName: $1.originalName,
          soundFontName: $1.displayName
        )
      }
  }
}

extension PresetLoadingInfo: CustomStringConvertible {
  public var description: String {
    """
    <PresetLoadingInfo
      id=\(soundFontId)
      presetIndex=\(presetIndex)
      kind="\(kind)"
      presetName="\(presetName)"
      originalSoundFontName="\(originalSoundFontName)"
    />
    """
  }
}

extension PresetLoadingInfo: Equatable, Sendable {}
