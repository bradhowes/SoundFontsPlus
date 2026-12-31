// Copyright © 2025 Brad Howes. All rights reserved.

import DependenciesTestSupport
import SQLiteData
import Testing
import TestSupport

/**
 Base suite for database-backed model tests. Suites declared in `extension BaseSuite` inherit its traits, so each test
 gets a fresh in-memory database seeded with `TestSupport.addMockPresets`.

 NOTE: global actors such as `@MainActor` are not inherited and must be applied to each nested suite.
 */
@Suite(
  .dependencies {
    $0.defaultDatabase = TestSupport.testDatabase()
  }
)
struct BaseSuite {}
