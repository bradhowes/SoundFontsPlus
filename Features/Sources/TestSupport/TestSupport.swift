// Copyright © 2025 Brad Howes. All rights reserved.

import FeatureSupport
import Foundation
import Models
import SF2Resources
public import SQLiteData
import SnapshotTesting
public import SwiftUI
public import Testing

#if canImport(UIKit)
import UIKit
#endif

public enum TestSupport {
  static let log: Logger = .init(category: "TestSupport")

  public static func testDatabase(seeder: ((Database) throws -> Void)? = addMockPresets) -> any DatabaseWriter {
    log.info("creating test database")
    // swiftlint:disable:next force_try
    return try! appDatabase(fonts: [], loadAllPresets: false, seeder: seeder)
  }

  /**
   Obtain a database holding the FluidR3 sound font with all of its presets. Parsing the SF2 file and inserting every
   preset is expensive, so it is done once per test process; each call returns an independent in-memory copy so tests
   remain isolated from each other's writes.
   */
  public static func fluidFontDatabase() throws -> any DatabaseWriter {
    let copy = try DatabaseQueue()
    try fluidFontTemplate.get().backup(to: copy)
    return copy
  }

  /// Built lazily on first use, which happens inside a test's dependency context (`context == .test`), so it is an
  /// in-memory database.
  private static let fluidFontTemplate: Result<any DatabaseWriter, any Error> = Result {
    try appDatabase(fonts: [.fluidFont], loadAllPresets: true)
  }

  /**
   Cached equivalent of `Models.previewDatabase()` (FluidR3 and Roland Nice Piano, limited preset loading) for snapshot
   tests. The SF2 files are parsed once per test process; each call returns an independent in-memory copy.
   */
  public static func previewDatabase() -> any DatabaseWriter {
    // swiftlint:disable:next force_try
    let copy = try! DatabaseQueue()
    // swiftlint:disable:next force_try
    try! previewTemplate.get().backup(to: copy)
    return copy
  }

  /// Built lazily on first use inside a test's dependency context, so it is an in-memory database.
  private static let previewTemplate: Result<any DatabaseWriter, any Error> = Result {
    try appDatabase(fonts: [.fluidFont, .rolandNicePiano], loadAllPresets: false)
  }
}

extension TestSupport {

  // swiftlint:disable:next function_body_length
  public static func addMockPresets(_ db: Database) throws {
    let fonts = [
      try SoundFontKind.builtin(tag: SF2ResourceTag.fluidFont).data(),
      try SoundFontKind.builtin(tag: SF2ResourceTag.freeFont).data(),
      try SoundFontKind.installed(filename: SF2ResourceTag.museScore.url.lastPathComponent).data(),
      try SoundFontKind.external(bookmark: Bookmark(url: SF2ResourceTag.rolandNicePiano.url, name: "Font4")).data()
    ]

    try SoundFont.insert {
      for (index, font) in fonts.enumerated() {
        SoundFont.Draft(
          displayName: "Font \(index + 1)",
          kind: font.0,
          location: font.1,
          originalName: index == 0 ? "Original" : "",
          embeddedName: index == 1 ? "Embedded" : "",
          embeddedComment: index == 2 ? "Comment" : "",
          embeddedAuthor: index == 3 ? "Author" : "",
          embeddedCopyright: (index == 0 || index == 2) ? "Copyright" : "",
          notes: (index == 1 || index == 3)  ? "Notes" : ""
        )
      }
    }.execute(db)

    let kinds: [Preset.Kind] = [.preset, .preset, .hidden]

    for fontIndex in fonts.indices {
      try Preset.insert {
        for (presetIndex, kind) in kinds.enumerated() {
          Preset.Draft(
            index: presetIndex,
            bank: 0,
            program: presetIndex,
            originalName: "Original Preset \(presetIndex + 1)",
            soundFontId: .init(Int64(fontIndex + 1)),
            displayName: "Font \(fontIndex + 1) Preset \(presetIndex + 1)",
            notes: "Notes Font-\(fontIndex + 1)/Preset-\(presetIndex + 1)",
            kind: kind
          )
        }
      }.execute(db)
    }

    try TaggedSoundFont.insert {
      for fontId in 1...4 {
        TaggedSoundFont(
          soundFontId: .init(Int64(fontId)),
          tagId: Tag.Ubiquitous.all.id
        )
      }
      for fontId in 1...2 {
        TaggedSoundFont(
          soundFontId: .init(Int64(fontId)),
          tagId: Tag.Ubiquitous.builtIn.id
        )
      }
      for fontId in 3...4 {
        TaggedSoundFont(
          soundFontId: .init(Int64(fontId)),
          tagId: Tag.Ubiquitous.added.id
        )
      }
      TaggedSoundFont(
        soundFontId: 3,
        tagId: Tag.Ubiquitous.device.id
      )
      TaggedSoundFont(
        soundFontId: 4,
        tagId: Tag.Ubiquitous.external.id
      )
    }.execute(db)
  }
}

extension Trait where Self == ConditionTrait {

  /// Skip a test or suite that needs a live audio engine / SF2LibAU, which is not available when running on GitHub CI.
  /// Unlike an early `return`, this reports the test as skipped instead of passed.
  public static var requiresAudioHardware: Self {
    .disabled(if: ProcessInfo.processInfo.isOnGithub, "Requires live audio, which is unavailable on GitHub CI")
  }
}

extension TestSupport {

  public enum SnapshotConfig {
    case portrait
    case landscape
    case tablet
  }

  @MainActor
  public static func assertSnapshot<V: SwiftUI.View>(
    matching: V,
    size: CGSize? = nil,
    config: SnapshotConfig = .portrait,
    colorScheme: ColorScheme = .dark,
    background: Color = .black,
    fileID: StaticString = #fileID,
    file: StaticString = #filePath,
    testName: StaticString = #function,
    line: Int = #line,
    col: Int = #column,
    tag: String = ""
  ) {
    installApplicationFont()
    let uniqueTestName = makeUniqueSnapshotName(testName, tag: tag)
    log.info("assertSnapshot - \(uniqueTestName)")
    //    for (key, value) in ProcessInfo.processInfo.environment {
    //      log.info("environment[\(key)]: \(value)")
    //    }

    let width = size?.width ?? config.size.width
    let height = size?.height ?? config.size.height
    let layout: SwiftUISnapshotLayout = .fixed(width: width, height: height)

    let view = SnapshotTestViewWrapper(
      size: .init(width: width, height: height),
      colorScheme: colorScheme,
      background: background
    ) {
      matching
    }

#if os(iOS)

    if let result = SnapshotTesting.verifySnapshot(
      of: view,
      as: .image(
        drawHierarchyInKeyWindow: false,
        layout: layout,
        traits: config.traits
      ),
      named: uniqueTestName,
      record: nil,
      snapshotDirectory: nil,
      fileID: fileID,
      file: file,
      testName: "\(testName)",
      line: UInt(line),
      column: UInt(col)
    ) {
      // Only record failures when not runnng in CI pipeline on Github
      if ProcessInfo.processInfo.isOnGithub {
        log.info("*** \(result)")
      } else {
        Issue.record(
          Comment(rawValue: result),
          sourceLocation: .init(fileID: "\(fileID)", filePath: "\(file)", line: line, column: col)
        )
      }
    }

#endif

  }
}

extension TestSupport {

  @inlinable
  static func makeUniqueSnapshotName(_ funcName: StaticString, tag: String) -> String {
#if os(iOS)
    "\(funcName)\(tag)-iOS"
#endif // os(iOS)
#if os(macOS)
    "\(funcName)\(tag)-macOS"
#endif // os(macOS)
  }

  private struct SnapshotTestViewWrapper<Content: View>: View {
    let size: CGSize
    let content: Content
    let colorScheme: ColorScheme
    let background: Color

    public init(size: CGSize, colorScheme: ColorScheme, background: Color?, @ViewBuilder _ content: () -> Content) {
      self.size = size
      self.content = content()
      self.colorScheme = colorScheme
      self.background = background ?? (colorScheme == .dark ? .black : .white)
    }

    public var body: some View {
      Group {
        content
      }
      .frame(width: size.width, height: size.height)
      .background(background)
      .environment(\.colorScheme, colorScheme)
    }
  }
}

extension TestSupport.SnapshotConfig {

  public var size: CGSize {
    switch self {
    case .landscape: return .init(width: 800, height: 400)
    case .portrait: return .init(width: 400, height: 800)
    case .tablet: return .init(width: 800, height: 800)
    }
  }

#if os(iOS)

  private func sharedTraits(_ mutations: inout any UIMutableTraits) {
    mutations.layoutDirection = .leftToRight
    mutations.preferredContentSizeCategory = .medium
    mutations.userInterfaceIdiom = .phone
  }

  public var traits: UITraitCollection {
    switch self {
    case .landscape: return .init(
      mutations: {
        sharedTraits(&$0)
        $0.horizontalSizeClass = .regular
        $0.verticalSizeClass = .compact
      }
    )

    case .portrait: return .init(
      mutations: {
        sharedTraits(&$0)
        $0.horizontalSizeClass = .compact
        $0.verticalSizeClass = .regular
      }
    )

    case .tablet: return .init(
      mutations: {
        sharedTraits(&$0)
        $0.horizontalSizeClass = .regular
        $0.verticalSizeClass = .regular
      }
    )
    }
  }

#endif

}
