// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import Foundation
import PackageDescription

let useLocalHelpInfoSpotlightOverlay = false
let useLocalMorkAndMIDI = false
let useLocalSF2Lib = false

extension Package.Dependency {

  static var morkAndMIDI: PackageDescription.Package.Dependency {
    useLocalMorkAndMIDI ?
      .package(name: "MorkAndMIDI", path: myLocal("morkandmidi")) :
      .package(url: myRepo("morkandmidi"), from: "7.0.0")
  }

  static var sf2Lib: PackageDescription.Package.Dependency {
    useLocalSF2Lib ?
      .package(name: "SF2Lib", path: myLocal("SF2Lib")) :
      .package(url: myRepo("SF2Lib"), from : "12.2.0")
  }

  static var helpInfoSpotlightOverlay: PackageDescription.Package.Dependency {
    useLocalHelpInfoSpotlightOverlay ?
      .package(name: "HelpInfoSpotlightOverlay", path: myLocal("HelpInfoSpotlightOverlay")) :
      .package(url: myRepo("HelpInfoSpotlightOverlay"), from: "1.5.8")
  }
}

let package = Package(
  name: "Features",
  platforms: [.iOS(.v18), .macOS(.v15)],
  products: [
    .lib("AppReview"),
    .lib("AppRoot"),
    .lib("AUv3Root"),
    .lib("BaseSupport"),
    .lib("Changes"),
    .lib("DelayEffect"),
    .lib("FeatureSupport"),
    .lib("FileImporter"),
    .lib("Keyboard"),
    .lib("MIDIAssignments"),
    .lib("MIDIConnections"),
    .lib("MIDIControllers"),
    .lib("MIDITrafficIndicator"),
    .lib("Models"),
    .lib("Presets"),
    .lib("ReverbEffect"),
    .lib("Settings"),
    .lib("SF2LibAU"),
    .lib("SF2Resources"),
    .lib("SoundFonts"),
    .lib("Synth"),
    .lib("Tags"),
    .lib("ToolBar"),
    .lib("Tuning"),
    .lib("Tutorial"),
    .lib("VolumeMonitor"),
  ],

  dependencies: [
    .package(url: myRepo("AUv3Controls"), from: "2.0.0"),
    .package(url: myRepo("brh-splitview"), from: "1.1.2"),
    //
    .helpInfoSpotlightOverlay,
    //
    .package(url: myRepo("typedfullstate"), from: "1.1.1"),
    //
    .morkAndMIDI,
    .sf2Lib,
    //
    .package(url: "https://github.com/apple/swift-algorithms", from: "1.2.1"),
    // NOTE: only used to gain access to `isApproximatelyEqual` in unit tests
    .package(url: "https://github.com/apple/swift-numerics", from: "1.1.1"),
    .package(url: "https://github.com/athankefalas/swift-toasts", from: "0.9.3"),
    //
    .package(url: "https://github.com/pointfreeco/sqlite-data", from: "1.6.2"),
    .package(url: "https://github.com/pointfreeco/swift-structured-queries", from: "0.33.0"),
    .package(url: "https://github.com/pointfreeco/swift-case-paths", from: "1.7.3"),
    .package(url: "https://github.com/pointfreeco/swift-composable-architecture", from: "1.25.5"),
    .package(url: "https://github.com/pointfreeco/swift-dependencies", from: "1.12.0"),
    .package(url: "https://github.com/pointfreeco/swift-sharing", from: "2.8.0"),
    .package(url: "https://github.com/pointfreeco/swift-snapshot-testing", from: "1.19.2"),
    .package(url: "https://github.com/pointfreeco/swift-tagged", from: "0.10.0")
  ],

  targets: [
    .executableTarget(name: "BuildFluidFontCmd"),
    .plugin(name: "BuildFluidFont", capability: .buildTool, dependencies: ["BuildFluidFontCmd"]),

    // MARK: Feature Targets - features have "FeatureSupport" as a dependency

    .feature("AppReview"),
    .feature(
      "AppRoot",
      dependencies: [
        "AppReview",
        "Changes",
        "DelayEffect",
        "Keyboard",
        "Presets",
        "ReverbEffect",
        "Settings",
        "SoundFonts",
        "Synth",
        "Tags",
        "ToolBar",
        "Tutorial",
        "VolumeMonitor",
        .product(name: "BRHSplitView", package: "brh-splitview"),
      ]
    ),
    .feature(
      "AUv3Root",
      dependencies: [
        "Presets",
        "Settings",
        "SoundFonts",
        "Tags",
        "ToolBar",
        .product(name: "BRHSplitView", package: "brh-splitview"),
      ]
    ),
    .feature("Changes"),
    .feature("DelayEffect"),
    .feature("FileImporter", dependencies: ["SF2Resources"]),
    .feature("Keyboard"),
    .feature("MIDIAssignments"),
    .feature("MIDIConnections", dependencies: ["MIDITrafficIndicator"]),
    .feature("MIDIControllers"),
    .feature("MIDITrafficIndicator"),
    .feature("Presets", dependencies: ["Tuning"]),
    .feature("ReverbEffect"),
    .feature(
      "Settings",
      dependencies: [
        "Keyboard",
        "FileImporter",
        "MIDIAssignments",
        "MIDIConnections",
        "MIDIControllers",
        "MIDITrafficIndicator",
        "Tuning",
      ]
    ),
    .feature("SoundFonts", dependencies: ["Tags"]),
    .feature("Tags"),
    .feature(
      "ToolBar",
      dependencies: [
        "FileImporter",
        "Keyboard", // Only for preview
        "MIDITrafficIndicator",
        "Settings"
      ],
    ),
    .feature("Tuning"),
    .feature("Tutorial", resources: [.process("Resources")]),
    .feature(
      "VolumeMonitor",
      dependencies: [
        .product(name: "SwiftToasts", package: "swift-toasts")
      ]
    ),

    // MARK: Library Targets

    .target(
        name: "BaseSupport",
        dependencies: [
          "SF2Resources",
          .product(name: "Engine", package: "SF2Lib"),
          .product(name: "Numerics", package: "swift-numerics"),
          .product(name: "SQLiteData", package: "sqlite-data"),
        ]
      ),
    .target(
      name: "FeatureSupport",
      dependencies: [
        "BaseSupport",
        "Models",
        "Synth",
        .product(name: "AUv3Controls", package: "AUv3Controls"),
        .product(name: "HelpInfoSpotlightOverlay", package: "HelpInfoSpotlightOverlay"),
        .product(name: "CasePaths", package: "swift-case-paths"),
        .product(name: "MorkAndMIDI", package: "morkandmidi"),
        .product(name: "Sharing", package: "swift-sharing")
      ],
      resources: [.process("Resources")]
    ),
    .target(
      name: "Models",
      dependencies: [
        "BaseSupport",
        "SF2Resources",
        .product(name: "Tagged", package: "swift-tagged"),
        .product(name: "TypedFullState", package: "TypedFullState")
      ]
    ),
    .target(
      name: "SF2LibAU",
      dependencies: [
        "Models",
        .product(name: "Engine", package: "SF2Lib")
      ]
    ),
    .target(
      name: "SF2Resources",
      dependencies: [
        .product(name: "Engine", package: "SF2Lib"),
      ],
      resources: [.process("Resources")],
      plugins: ["BuildFluidFont"]
    ),
    .target(
      name: "Synth",
      dependencies: [
        "Models",
        "SF2LibAU",
        .product(name: "AUv3Controls", package: "AUv3Controls")
      ]
    ),

    // Library only used for tests
    .target(
      name: "TestSupport",
      dependencies: [
        "FeatureSupport",
        .product(name: "SnapshotTesting", package: "swift-snapshot-testing")
      ]
    ),

    // MARK: - Feature Test Targets - name is the feature name from above, and the test name will be that + "Tests"

    .testFeature("AppReview"),
    .testFeature("AppRoot"),
    .testFeature("AUv3Root"),
    .testFeature("Changes"),
    .testFeature("DelayEffect"),
    .testFeature("FileImporter"),
    .testFeature("Keyboard"),
    .testFeature("MIDIAssignments"),
    .testFeature("MIDIConnections"),
    .testFeature("MIDIControllers"),
    .testFeature("Models"),
    .testFeature("Presets"),
    .testFeature("ReverbEffect"),
    .testFeature("Settings"),
    .testFeature("SoundFonts"),
    .testFeature("Tags"),
    .testFeature("ToolBar"),
    .testFeature("Tuning"),
    .testFeature("Tutorial"),
    .testFeature("VolumeMonitor"),

    // MARK: Library Test Targets

    .testTarget(name: "BaseSupportTests", dependencies: ["BaseSupport"]),
    .testTarget(name: "FeatureSupportTests", dependencies: ["FeatureSupport"]),
    .testTarget(name: "MIDITrafficIndicatorTests", dependencies: ["MIDITrafficIndicator"]),
    .testTarget(name: "SF2LibAUTests", dependencies: ["SF2LibAU"]),
    .testTarget(name: "SF2ResourcesTests", dependencies: ["BaseSupport"]),
    .testTarget(
      name: "SynthTests",
      dependencies: [
        "BaseSupport",
        "DelayEffect",
        "ReverbEffect",
        "Synth"
      ]
    ),
  ],
  cxxLanguageStandard: .cxx2b
)

setSwiftSettings()

extension PackageDescription.Product {

  public static func lib(_ name: String) -> PackageDescription.Product {
    .library(name: name, targets: [name])
  }
}

extension PackageDescription.Target {

  public static func feature(
    _ name: String,
    dependencies: [PackageDescription.Target.Dependency] = [],
    resources: [PackageDescription.Resource] = []
  ) -> PackageDescription.Target {
    .target(name: name, dependencies: dependencies + ["FeatureSupport"], resources: resources)
  }

  public static func testFeature(
    _ name: String,
    dependencies: [PackageDescription.Target.Dependency] = [],
    resources: [PackageDescription.Resource] = []
  ) -> PackageDescription.Target {
    // NOTE: do not link products that the tested target already provides (e.g. Numerics via BaseSupport) -- doing so
    // creates duplicate class definitions at runtime.
    .testTarget(name: name + "Tests", dependencies: dependencies + [.init(stringLiteral: name)], resources: resources)
  }
}

func myRepo(_ package: String) -> String { "https://github.com/bradhowes/\(package)" }
func myLocal(_ package: String) -> String { "/Users/howes/src/Mine/\(package)" }

@MainActor
func setSwiftSettings() {

  let globalSwiftSettings: [SwiftSetting] = [
    .defaultIsolation(nil),
    .enableExperimentalFeature("StrictConcurrency"),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("ImmutableWeakCaptures"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .interoperabilityMode(.Cxx),
    .strictMemorySafety(),
    .swiftLanguageMode(.v6)
  ]
  for target in package.targets {
    switch target.type {
      // normal targets
    case .regular:
      let settings = globalSwiftSettings + (target.swiftSettings ?? [])
      target.swiftSettings = settings
      target.dependencies += [
        .product(name: "Algorithms", package: "swift-algorithms"),
        .product(name: "ComposableArchitecture", package: "swift-composable-architecture")
      ]

      // test targets
    case .test:
      target.swiftSettings = globalSwiftSettings + (target.swiftSettings ?? [])
      // SnapshotTesting is provided by TestSupport, so it must not be linked here as well.
      target.dependencies += [
        "TestSupport",
        .product(name: "DependenciesTestSupport", package: "swift-dependencies"),
      ]

    default:
      continue
    }
  }
}
