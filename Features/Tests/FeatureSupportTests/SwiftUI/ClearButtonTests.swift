import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import SnapshotTesting
import SwiftUI
import SQLiteData
import Tagged
import Testing
import TestSupport

@testable import FeatureSupport

@Suite(
  .snapshots(record: .failed)
)
@MainActor
struct ClearButtonTests {

  @Test
  func preview() throws {
    TestSupport.assertSnapshot(matching: TextFieldClearButton_Previews.previews)
  }
}
