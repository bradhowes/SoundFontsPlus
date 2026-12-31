// Copyright © 2025 Brad Howes. All rights reserved.

import DependenciesTestSupport
import FeatureSupport
import SnapshotTesting
import SQLiteData
import Tagged
import Testing
import TestSupport

@testable import Presets

@Suite(
  .dependencies {
    $0.defaultDatabase = TestSupport.testDatabase()
    $0.continuousClock = TestClock()
  },
  //  .snapshots(record: .failed)
)
@MainActor
struct PresetsListTests {

  @Shared(.showOnlyFavorites) var showOnlyFavorites = false
  @Shared(.favoritesOnTop) var favoritesOnTop = false
  @Shared(.sortPresetsByName) var sortPresetsByName = false
  @Shared(.confirmPresetHiding) var confirmPresetHiding = true

  init() {
    $showOnlyFavorites.withLock { $0 = false }
    $favoritesOnTop.withLock { $0 = false }
    $sortPresetsByName.withLock { $0 = false }
  }

  func setup(
    activeSoundFontId: SoundFont.ID? = 1,
    selectedSoundFontId: SoundFont.ID? = 2,
    searchText: String? = nil,
    editingVisibility: Bool = false
  ) throws -> TestStoreOf<PresetsList> {
    let store = TestStore(
      initialState: PresetsList.State(
        presetSource: activeSoundFontId.flatMap { .active($0) } ?? selectedSoundFontId.flatMap { .selected($0) },
        searchText: searchText,
        editingVisibility: editingVisibility
      )
    ) {
      PresetsList()
    }

    return store
  }

  func initialized(
    activeSoundFontId: SoundFont.ID? = 1,
    selectedSoundFontId: SoundFont.ID? = 2,
    searchText: String? = nil,
    editingVisibility: Bool = false,
    _ closure: (TestStoreOf<PresetsList>, [PresetInfo]) async throws -> Void
  ) async throws {
    let store = try setup(
      activeSoundFontId: activeSoundFontId,
      selectedSoundFontId: selectedSoundFontId,
      searchText: searchText,
      editingVisibility: editingVisibility
    )
    await store.send(.onAppear)
    let presets = PresetInfo.visible(for: 1)
    #expect(!presets.isEmpty)
    await store.receive(\.rowsSourceUpdated, .init(presets: presets, showActive: false))

    try await closure(store, presets)

    await store.send(.cancelEffects)
    await store.finish()
  }

  @Test
  func initializeWithNoSoundFontId() async throws {
    let store = try setup(activeSoundFontId: nil, selectedSoundFontId: nil)
    await store.send(.onAppear)
    await store.receive(\.rowsSourceUpdated, .init(presets: [], showActive: false))
    #expect(store.state.sections.count == 1)
    await store.send(.cancelEffects)
    await store.finish()
  }

  @Test
  func initializeWithSoundFontId() async throws {
    try await initialized { _, _ in }
  }

  @Test
  func presetSourceChangedFetches() async throws {
    try await initialized { store, presets in
      await store.send(.presetSourceChanged(.active(2))) {
        $0.presetSource = .active(2)
      }
      let presets = PresetInfo.visible(for: 2)
      await store.receive(\.rowsSourceUpdated, .init(presets: presets, showActive: true)) {
        $0.presets = presets
        $0.sections = [
          .init(
            id: 0,
            title: "Presets",
            indexKey: "0",
            presets: presets[...]
          )
        ]
      }
    }
  }

  @Test(
    .dependencies {
      $0.defaultDatabase = try! appDatabase(fonts: [.fluidFont], loadAllPresets: true)
      $0.fileManager.fileExists = { _ in true }
    }
  )
  func clearScrollTo() async throws {
//    try await initialized { store, _ in
//      await store.send(.presetSourceChanged(.selected(2))) {
//        $0.presetSource = .selected(2)
//      }
////      await store.send(\.sections, .element(id: 0, action: .delegate(.selectPreset(store.state.presets[1])))) {
////        $0.activePresetId = 2
////      }
//      let presets = Preset.visible(for: 2)
//      await store.receive(\.delegate, .activePresetIdChanged(2)) {
//      await store.receive(.rowsSourceUpdated(source: [], showActive: true))
//      await store.send(\.clearScrollToTarget)
//    }
  }

  @Test(
    .dependencies {
      $0.defaultDatabase = try! appDatabase(fonts: [.fluidFont], loadAllPresets: true)
    }
  )
  func searchPresets() async throws {
    @Dependency(\.continuousClock) var clock
    try await initialized { store, presets in
      await store.send(\.sections, .element(id: 0, action: .delegate(.searchButtonTapped))) {
        $0.scrollToTarget = nil
        $0.sections = [
          .init(
            id: 0,
            title: "Found 0",
            indexKey: "",
            presets: []
          )
        ]
        $0.isSearchFieldPresented = true
        $0.focusedField = .searchText
      }

      await store.send(.searchTextChanged("arp")) {
        $0.searchText = "arp"
        $0.sections = [
          .init(
            id: 0,
            title: "Found 3",
            indexKey: "0",
            presets: presets.filter({$0.displayName.contains("arp")})[...]
          )
        ]
      }

      await store.send(.clearSearchTextFieldTapped) {
        $0.searchText = ""
        $0.sections = [
          .init(
            id: 0,
            title: "Found 0",
            indexKey: "",
            presets: []
          )
        ]
      }

      await store.send(.cancelSearchButtonTapped) {
        $0.isSearchFieldPresented = false
        $0.focusedField = nil
        $0.presets = PresetInfo.visible(for: 1)
        $0.sections = group(PresetInfo.visible(for: 1), searching: false)
      }
    }
  }

  @Test(
    .dependencies {
      $0.defaultDatabase = try! appDatabase(fonts: [.fluidFont], loadAllPresets: true)
      $0.fileManager = .liveValue
    }
  )
  func selectFromSearch() async throws {
    @Dependency(\.continuousClock) var clock
    try await initialized { store, presets in
      await store.send(\.sections, .element(id: 0, action: .delegate(.searchButtonTapped))) {
        $0.scrollToTarget = nil
        $0.sections = [
          .init(
            id: 0,
            title: "Found 0",
            indexKey: "",
            presets: []
          )
        ]
        $0.isSearchFieldPresented = true
        $0.focusedField = .searchText
      }

      await store.send(.searchTextChanged("arp")) {
        $0.searchText = "arp"
        $0.sections = [
          .init(
            id: 0,
            title: "Found 3",
            indexKey: "0",
            presets: presets.filter({$0.displayName.contains("arp")})[...]
          )
        ]
      }

      let presetId = store.state.sections[0].rows[0].id

      await store.send(
        \.sections,
         .element(
          id: 0,
          action: .rows(.element(id: presetId, action: .delegate(.presetButtonTapped(presetId))))
         )
      )

      await store.receive(\.sections[id: 0].delegate.presetButtonTapped) {
        $0.activePresetId = 7
      }

      await store.receive(\.delegate.activePresetIdChanged, 7)
    }
  }

  @Test
  func detectSoundFontIdChange() async throws {
    try await initialized { store, presets in

      await store.send(.presetSourceChanged(.selected(2))) {
        $0.presetSource = .selected(2)
      }

      let presets = PresetInfo.visible(for: 2)
      await store.receive(\.rowsSourceUpdated, .init(presets: presets, showActive: true)) {
        $0.presets = presets
        $0.sections = [
          .init(
            id: 0,
            title: "Presets",
            indexKey: "0",
            presets: presets[...]
          )
        ]
      }
    }
  }

  @Test(
    .dependencies {
      $0.fileManager.fileExists = { _ in true }
    }
  )
  func buttonTapped() async throws {
    try await initialized { store, presets in
      await store.send(
        \.sections,
         .element(
          id: store.state.sections[0].id,
          action: .rows(.element(id: presets[1].id, action: .delegate(.presetButtonTapped(presets[1].id))))
         )
      )
      await store.receive(\.sections[id: store.state.sections[0].id].delegate.presetButtonTapped, presets[1].id) {
        $0.activePresetId = 2
      }
      await store.receive(\.delegate.activePresetIdChanged, 2)
    }
  }

  @Test(
    .dependencies {
      $0.fileManager.fileExists = { _ in false }
    }
  )
  func buttonTappedMissingFile() async throws {
    try await initialized { store, presets in
      await store.send(
        \.sections,
         .element(
          id: store.state.sections[0].id,
          action: .rows(.element(id: presets[1].id, action: .delegate(.presetButtonTapped(presets[1].id))))
         )
      )
      await store.receive(\.sections[id: store.state.sections[0].id].delegate.presetButtonTapped, presets[1].id)
      await store.receive(\.delegate.missingSoundFontDetected, Tagged(rawValue: 1))
    }
  }

  @Test
  func deleteFavoriteCancel() async throws {
    @Dependency(\.continuousClock) var clock
    let testClock = clock as! TestClock<Duration>

    try await initialized { store, presets in
      await store.send(
        \.sections,
         .element(
          id: store.state.sections[0].id,
          action: .rows(.element(id: presets[0].id, action: .delegate(.createFavoriteTapped(presets[0].id))))
         )
      )

      await store.receive(\.sections[id: store.state.sections[0].id].delegate.createFavoriteTapped, presets[0].id)
      await store.receive(\.showPresetDelayed, 13)

      let presets = PresetInfo.visible(for: 1)
      await store.receive(\.rowsSourceUpdated, .init(presets: presets, showActive: false)) {
        $0.presets = presets
        $0.sections = [
          .init(
            id: 0,
            title: "Presets",
            indexKey: "0",
            presets: presets[...]
          )
        ]
      }

      let favoriteIndex = 1
      var updated = PresetInfo.visible(for: 1)
      #expect(updated[favoriteIndex].kind == .favorite)

      await testClock.advance(by: PresetsList.delayBeforeShowingActivePreset)
      await store.receive(\.showPresetNow, 13) { $0.scrollToTarget = .preset(13) }

      await store.send(
        \.sections,
         .element(
          id: store.state.sections[0].id,
          action: .rows(.element(id: updated[favoriteIndex].id, action: .delegate(.deleteFavoriteTapped(updated[favoriteIndex].id))))
         )
      )

      await store.receive(\.sections[id: store.state.sections[0].id].delegate.deleteFavoriteTapped, updated[favoriteIndex].id) {
        $0.destination = .alert(
          AlertState.confirmDeleteFavorite(
            action: .deleteFavoriteConfirmed(updated[1].id),
            displayName: updated[1].displayName
          )
        )
      }

      await store.send(.destination(.dismiss)) { $0.destination = nil }

      updated = PresetInfo.visible(for: 1)
      #expect(updated[favoriteIndex].kind == .favorite)
    }
  }

  @Test
  func deleteFavoriteConfirm() async throws {
    @Dependency(\.continuousClock) var clock
    let testClock = clock as! TestClock<Duration>

    try await initialized { store, presetInfos in

      await store.send(
        \.sections,
         .element(
          id: store.state.sections[0].id,
          action: .rows(.element(id: presetInfos[0].id, action: .delegate(.createFavoriteTapped(presetInfos[0].id))))
         )
      )

      await store.receive(\.sections[id: store.state.sections[0].id].delegate.createFavoriteTapped, presetInfos[0].id)

      await store.receive(\.showPresetDelayed, 13)

      let presetInfos = PresetInfo.visible(for: 1)
      for p in presetInfos {
        print("--", p)
      }

      await store.receive(\.rowsSourceUpdated, .init(presets: presetInfos, showActive: false)) {
        $0.presets = presetInfos
        $0.sections = [
          .init(
            id: 0,
            title: "Presets",
            indexKey: "0",
            presets: presetInfos[...]
          )
        ]
      }

      let favoriteIndex = 1
      var updated = PresetInfo.visible(for: 1)
      for p in presetInfos {
        print("--", p)
      }

      #expect(updated[favoriteIndex].kind == .favorite)

      await testClock.advance(by: PresetsList.delayBeforeShowingActivePreset)

      await store.receive(\.showPresetNow, 13) {
        $0.scrollToTarget = .preset(13)
      }

      await store.send(
        \.sections,
         .element(
          id: store.state.sections[0].id,
          action: .rows(.element(id: updated[favoriteIndex].id, action: .delegate(.deleteFavoriteTapped(updated[favoriteIndex].id))))
         )
      )

      await store.receive(\.sections[id: store.state.sections[0].id].delegate.deleteFavoriteTapped, updated[favoriteIndex].id) {
        $0.destination = .alert(
          AlertState.confirmDeleteFavorite(
            action: .deleteFavoriteConfirmed(updated[1].id),
            displayName: updated[1].displayName
          )
        )
      }

      await store.send(\.destination.presented.alert.deleteFavoriteConfirmed, updated[favoriteIndex].id) {
        $0.destination = nil
      }

      updated = PresetInfo.visible(for: 1)
      #expect(updated[favoriteIndex].kind == .preset)

      await store.receive(\.rowsSourceUpdated, .init(presets: updated, showActive: false)) {
        $0.presets = updated
        $0.sections = [
          .init(
            id: 0,
            title: "Presets",
            indexKey: "0",
            presets: updated[...]
          )
        ]
      }
    }
  }

  @Test
  func editButtonTapped() async throws {
    try await initialized { store, presetInfos in
      let sectionId = store.state.sections[0].id
      let presetInfo = presetInfos[0]

      await store.send(
        \.sections,
         .element(
          id: sectionId,
          action: .rows(.element(id: presetInfo.id, action: .delegate(.editPresetTapped(presetInfo.id))))
         )
      )

      await store.receive(\.sections[id: sectionId].delegate.editPresetTapped, presetInfo.id)
      let preset = Preset.with(id: presetInfos[0].id)!
      await store.receive(\.delegate, .edit(sectionId: store.state.sections[0].id, preset: preset))
    }
  }

  @Test
  func hidePresetFirstTimeCancel() async throws {
    #expect(confirmPresetHiding == true)

    try await initialized { store, presets in
      let sectionId = store.state.sections[0].id
      let preset = presets[1]

      await store.send(
        \.sections,
         .element(
          id: sectionId,
          action: .rows(.element(id: preset.id, action: .delegate(.hidePresetTapped(preset.id))))
         )
      )

      await store.receive(\.sections[id: sectionId].delegate.hidePresetTapped, preset.id) {
        $0.destination = .alert(
          AlertState.confirmHidePreset(
            action: .hidePresetConfirmed(preset.id),
            displayName: preset.displayName
          )
        )
      }

      await store.send(.destination(.dismiss)) { $0.destination = nil }

      let updated = PresetInfo.visible(for: 1)
      #expect(updated[1] == presets[1])
      #expect(confirmPresetHiding == true)
    }
  }

  @Test
  func hidePresetFirstTimeConfirm() async throws {
    #expect(confirmPresetHiding == true)

    try await initialized { store, presets in
      let sectionId = store.state.sections[0].id
      let preset = presets[1]

      await store.send(
        \.sections,
         .element(
          id: sectionId,
          action: .rows(.element(id: preset.id, action: .delegate(.hidePresetTapped(preset.id))))
         )
      )

      await store.receive(\.sections[id: sectionId].delegate.hidePresetTapped, preset.id) {
        $0.destination = .alert(
          AlertState.confirmHidePreset(
            action: .hidePresetConfirmed(preset.id),
            displayName: preset.displayName
          )
        )
      }

      var updated: [PresetInfo] = presets // .init(presets.dropLast())

      await store.send(.destination(.presented(.alert(.hidePresetConfirmed(presets[1].id))))) {
        $0.destination = nil
        $0.sections = [
          .init(
            id: 0,
            title: "Presets",
            indexKey: "0",
            presets: updated[...]
          )
        ]
      }

      updated.remove(atOffsets: [1])
      await store.receive(\.rowsSourceUpdated, .init(presets: updated, showActive: false)) {
        $0.presets = updated
        $0.sections = [
          .init(
            id: 0,
            title: "Presets",
            indexKey: "0",
            presets: updated[...]
          )
        ]
      }

      updated = PresetInfo.visible(for: 1)
      #expect(updated.count == 1)
      #expect(confirmPresetHiding == false)
    }
  }

  @Test
  func editVisbility() async throws {
    let store = try setup()

    await store.send(.editingVisibilityChanged(true)) {
      $0.scrollToTarget = nil
      $0.editingVisibility = true
    }

    let all = PresetInfo.all(for: 1)

    await store.receive(\.rowsSourceUpdated) {
      $0.presets = all
      $0.sections = [
        .init(
          id: 0,
          title: "Presets",
          indexKey: "0",
          presets: all[...]
        )
      ]
    }

    let visible = PresetInfo.visible(for: 1)
    await store.send(.editingVisibilityChanged(false)) {
      $0.scrollToTarget = nil
      $0.editingVisibility = false
    }

    await store.receive(\.rowsSourceUpdated) {
      $0.presets = visible
      $0.sections = [
        .init(
          id: 0,
          title: "Presets",
          indexKey: "0",
          presets: visible[...]
        )
      ]
    }

    await store.send(.cancelEffects)
    await store.finish()
  }

  @Test
  func presetsListViewSearchingPreview() async throws {
    withDependencies {
      $0.defaultDatabase = previewDatabase()
    } operation: {
      let store = StoreOf<PresetsList>(initialState: .init(searchText: "ian")) { PresetsList() }
      let view = PresetsListView(store: store)
      withSnapshotTesting(record: .failed) {
        TestSupport.assertSnapshot(matching: view)
      }
    }
  }

  @Test
  func presetsListViewVisibilityEditing() async throws {
    withDependencies {
      $0.defaultDatabase = previewDatabase()
    } operation: {
      withSnapshotTesting(record: .failed) {
        TestSupport.assertSnapshot(matching: PresetsListView.previewEditing)
      }
    }
  }

  @Test
  func presetsListViewPreview() async throws {
    withDependencies {
      $0.defaultDatabase = previewDatabase()
    } operation: {
      withSnapshotTesting(record: .failed) {
        TestSupport.assertSnapshot(matching: PresetsListView.preview)
      }
    }
  }
}

// Test-only conformance so `store.receive(\.delegate, .edit(...))` can compare payloads. Synthesis is not available
// outside the defining module, so each case is compared explicitly.
extension PresetsList.Action.Delegate: Equatable {
  static func == (lhs: Self, rhs: Self) -> Bool {
    switch (lhs, rhs) {
    case let (.activePresetIdChanged(lhs), .activePresetIdChanged(rhs)):
      lhs == rhs
    case let (.edit(lhsSectionId, lhsPreset), .edit(rhsSectionId, rhsPreset)):
      lhsSectionId == rhsSectionId && lhsPreset == rhsPreset
    case let (.missingSoundFontDetected(lhs), .missingSoundFontDetected(rhs)):
      lhs == rhs
    case (.activePresetIdChanged, _), (.edit, _), (.missingSoundFontDetected, _):
      false
    }
  }
}
