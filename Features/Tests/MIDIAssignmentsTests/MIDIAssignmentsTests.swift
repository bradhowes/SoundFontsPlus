// Copyright © 2025 Brad Howes. All rights reserved.

import DependenciesTestSupport
import FeatureSupport
import SnapshotTesting
import SQLiteData
import Tagged
import Testing
import TestSupport

@testable import MIDIAssignments

@Suite(
  .snapshots(record: .failed)
)
@MainActor
struct MIDIAssignmentsTests {

  func store() -> TestStoreOf<MIDIAssignments> {
    return TestStoreOf<MIDIAssignments>(
      initialState: .init()
    ) {
      MIDIAssignments()
    }
  }

  @Test
  func preview() async throws {
    withDependencies {
      $0.defaultDatabase = TestSupport.previewDatabase()
    } operation: {
      TestSupport.assertSnapshot(matching: MIDIAssignmentsView.preview)
    }
  }
}
