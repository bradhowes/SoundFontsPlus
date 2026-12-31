// Copyright © 2025 Brad Howes. All rights reserved.

import DependenciesTestSupport
import FeatureSupport
import SnapshotTesting
import SQLiteData
import Tagged
import Testing
import TestSupport

@testable import MIDIControllers

@Suite(
  .snapshots(record: .failed)
)
@MainActor
struct MIDIControllersTests {

  func store() -> TestStoreOf<MIDIControllers> {
    return TestStoreOf<MIDIControllers>(
      initialState: .init()
    ) {
      MIDIControllers()
    }
  }

  @Test
  func preview() async throws {
    withDependencies {
      $0.defaultDatabase = previewDatabase(fonts: [])
    } operation: {
      TestSupport.assertSnapshot(matching: MIDIControllersView.preview)
    }
  }
}
