import CasePaths
public import ComposableArchitecture
import Dependencies
import FeatureSupport
import Keyboard
import MIDIAssignments
import MIDIConnections
import MIDIControllers
import MIDITrafficIndicator
import MorkAndMIDI
import Sharing
import SQLiteData
public import SwiftUI
import Tuning

public struct SettingsView: View {
  static let coordinateSpaceName = "settingsScrollView"

  @Bindable private var store: StoreOf<Settings>
  @State private var changingKeyWidth: Bool = false
  @State private var beingDismissed = false

  private var isAUv3: Bool { store.sharedState.isAUv3 }
  private var isApp: Bool { !isAUv3 }
  private let showFakeKeyboard: Bool
  private let bundle = Bundle.main
  private let anchor: UnitPoint = .topLeading

  public init(store: StoreOf<Settings>, showFakeKeyboard: Bool) {
    self.store = store
    self.showFakeKeyboard = showFakeKeyboard
  }

  private var sectionPicker: some View {
    Picker("", selection: $store.currentSection.sending(\.currentSectionSelected)) {
      ForEach(Settings.SectionId.filteredAllCases(isAUv3), id: \.self) {
        Text($0.label(isAUv3: isAUv3))
          .lineLimit(1)
      }
    }
    .pickerStyle(.menu)
  }

  public var body: some View {
    NavigationStack(path: $store.scope(state: \.path, action: \.path)) {
      ScrollViewReader { scrollViewProxy in
        Form {
          AboutSection(store: store)
          AppSection(store: store)
          FontsSection(store: store)
          PresetsSection(store: store)
          if isApp {
            KeyboardSection(store: store, showFakeKeyboard: showFakeKeyboard)
            if store.hasMIDI {
              MIDISection(store: store)
            }
          }
          TuningSection(store: store)
        }
        .coordinateSpace(name: Self.coordinateSpaceName)
        .font(.settings)
        .formStyle(.grouped)
        .circledCheckMarkToggleStyle()
        .onPreferenceChange(SettingsSectionPositionKey.self) { positions in
          // Originally moved to reducer, but that caused runtime warnings when the view was dismissed, apparently due to
          // queued preference change events.
          let update = positions
            .sorted { $0.value < $1.value }
            .first?.key
          if let update,
             store.currentSection != update {
            store.currentSection = update
          }
        }
        .onChange(of: store.scrollTo) { _, new in
          if let new, !beingDismissed {
            scrollViewProxy.scrollTo(new, anchor: .top)
          }
        }
      }
      .task {
        await store.send(.onAppear).finish()
      }
      .navigationTitle("Settings")
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          sectionPicker
        }
        ToolbarItem(placement: .automatic) {
          Button {
            beingDismissed = true
            store.send(.dismissButtonTapped, animation: .default)
          } label: {
            Image(systemName: .saveButtonImageName)
          }
        }
      }
    } destination: { store in
      switch store.case {
      case .midiAssignments(let store): MIDIAssignmentsView(store: store)
      case .midiConnections(let store): MIDIConnectionsView(store: store)
      case .midiControllers(let store): MIDIControllersView(store: store)
      }
    }
    .alert($store.scope(state: \.destination?.alert, action: \.destination.alert))
  }
}

private struct SettingsSection<Content: View>: View {
  private let id: Settings.SectionId
  private let content: Content
  @Environment(\.isAUv3) var isAUv3

  init(id: Settings.SectionId, @ViewBuilder content: () -> Content) {
    self.id = id
    self.content = content()
  }

  var body: some View {
    Section {
      content
    } header: {
      Text(id.label(isAUv3: isAUv3))
        .id(id)
        .background(
          GeometryReader { proxy in
            Color.clear.preference(
              key: SettingsSectionPositionKey.self,
              value: [id: proxy.frame(in: .named(SettingsView.coordinateSpaceName)).minY]
            )
          }
        )
    }
  }
}

private func toggleInfo(_ name: LocalizedStringKey, _ description: () -> LocalizedStringKey) -> some View {
  VStack(alignment: .leading, spacing: 8) {
    Text(name)
    Text(description())
      .font(.settingsDescription)
  }
}

private struct PresetsSection: View {
  @State var store: StoreOf<Settings>

  var body: some View {
    SettingsSection(id: .presets) {
      @Binding(store.sharedState.$favoritesOnTop) var favoritesOnTop
      Toggle(isOn: $favoritesOnTop) {
        toggleInfo("Favorites on top") {
"""
When enabled, favorites appear before presets. Otherwise, they appear after the preset they originated from.
"""
        }
      }
      @Binding(store.sharedState.$showOnlyFavorites) var showOnlyFavorites
      Toggle(isOn: $showOnlyFavorites) {
        toggleInfo("Show only favorites") {
"""
When enabled, only favorites will appear in the preset list.
"""
        }
      }
      @Binding(store.sharedState.$starFavoriteNames) var starFavoriteNames
      Toggle(isOn: $starFavoriteNames) {
        toggleInfo("Show \(Image(systemName: store.sharedState.favoriteSymbolName)) in favorites") {
"""
When enabled, prefix favorite names with a \(Image(systemName: store.sharedState.favoriteSymbolName)).
"""
        }
      }
      @Binding(store.sharedState.$sortPresetsByName) var sortPresetsByName
      Toggle(isOn: $sortPresetsByName) {
        toggleInfo("Sort presets by name") {
"""
When enabled, order presets by their name. Otherwise, order them by their index in the soundfont file.
"""
        }
      }
      @Binding(store.sharedState.$playSoundOnPresetChange) var playSoundOnPresetChange
      Toggle(isOn: $playSoundOnPresetChange) {
        toggleInfo("Play sound on preset change") {
"""
When enabled, changing a preset will play a short note in the synthesizer using the new preset.
"""
        }
      }
      @Binding(store.sharedState.$showPresetIndexView) var showPresetIndexView
      Toggle(isOn: $showPresetIndexView) {
        toggleInfo("Show preset index strip") {
"""
When enabled, overlay the presets list with a compact list of section indices for quick access to a section.
"""
        }
      }
    }
  }
}

private struct KeyboardSection: View {
  @State var store: StoreOf<Settings>
  @State var changingKeyWidth: Bool = false
  let showFakeKeyboard: Bool

  var body: some View {
    SettingsSection(id: .keys) {
      @Binding(store.sharedState.$keyLabels) var keyLabels
      VStack(alignment: .leading) {
        HStack {
          Text("Labels")
          Spacer()
          Picker(selection: $keyLabels) {
            ForEach(KeyLabels.allCases) { kind in
              Text(kind.rawValue)
            }
          } label: {
            Text("Labels")
          }
          .pickerStyle(.segmented)
        }
        Text("Which keys display a MIDI note label.")
          .font(.settingsDescription)
      }
      @Binding(store.sharedState.$showKeyNotes) var showKeyNotes
      Toggle(isOn: $showKeyNotes) {
        toggleInfo("Show key note in toolbar") {
"""
The MIDI note label will briefly appear in the toolbar when a key is touched.
"""
        }
      }
      @Binding(store.sharedState.$showSolfegeTags) var showSolfegeTags
      Toggle(isOn: $showSolfegeTags) {
        toggleInfo("Show solfège tag in toolbar") {
          """
The solfège tag for a note will briefly appear in the toolbar when a key is touched.
"""
        }
      }
      @Binding(store.sharedState.$keyboardSlides) var keyboardSlides
      Toggle(isOn: $keyboardSlides) {
        toggleInfo("Keyboard slides with touch") {
"""
When enabled, the keyboard will slide with the movement of a key touch. Otherwise, it will remain fixed \
and key touch movements will trigger neighboring keys. \
Controlled by the \(Image(systemName: .fixedKeyboardButtonImageName)) button in the toolbar.
"""
        }
      }
      VStack {
        Text("Width")
        Slider(
          value: $store.keyWidth,
          in: 32...96, step: 1,
          onEditingChanged: { changingKeyWidth = $0 }
        )
      }
      if showFakeKeyboard && changingKeyWidth {
        KeyboardView(store: Store(initialState: .init(settingsDemo: true)) { Keyboard() })
          .transition(.opacity)
          .animation(.smooth, value: changingKeyWidth)
      }
    }
  }
}

private struct MIDISection: View {
  @State var store: StoreOf<Settings>

  var body: some View {
    SettingsSection(id: .midi) {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text("Channel")
          Spacer()
          Text(store.sharedState.midiChannel == -1 ? "Any" : "\(store.sharedState.midiChannel + 1)")
          Spacer()
          @Binding(store.sharedState.$midiChannel) var midiChannel
          Stepper("", value: $midiChannel, in: -1...15)
            .labelsHidden()
        }
        // Both descriptions are always laid out so the row keeps the height of the taller one. Form rows do not
        // animate height changes well, so we only crossfade between the two texts.
        let anyChannel = store.sharedState.midiChannel == -1
        ZStack(alignment: .topLeading) {
          Text(
"""
Process any traffic regardless of MIDI channel.
Change to limit traffic to a specific channel.
"""
          )
          .opacity(anyChannel ? 1 : 0)
          Text(
"""
Only process traffic on MIDI channel \(anyChannel ? 1 : store.sharedState.midiChannel + 1).
Adjust to change channel or decrement completely to allow any channel traffic. A MIDI traffic indicator will flash \
green if the MIDI traffic arrives over accepting MIDI channel. Otherwise it will flash yellow.
"""
          )
          .opacity(anyChannel ? 0 : 1)
        }
        .font(.settingsDescription)
        .animation(.smooth, value: anyChannel)
      }
      HStack {
        Spacer()
        MIDITrafficIndicatorView(store: store.scope(state: \.midiTrafficIndicator, action: \.midiTrafficIndicator))
        Button {
          store.send(.midiConnectionsButtonTapped)
        } label: {
          Text(store.midiDevicesConnected)
        }
        Spacer()
      }
      @Binding(store.sharedState.$midiAutoConnect) var midiAutoConnect
      Toggle(isOn: $midiAutoConnect) {
        toggleInfo("New devices will auto-connect") {
"""
When enabled, new unknown devices will auto-connect to the synthesizer. Otherwise, you must connect the \
device using the button above.
"""
        }
      }
      @Binding(store.sharedState.$showMIDITrafficIndicator) var showMIDITrafficIndicator
      Toggle(isOn: $showMIDITrafficIndicator) {
        toggleInfo("Show MIDI activity indicator in toolbar") {
"""
When enabled, the toolbar will indicate MIDI traffic by flashing small circle. Accepted traffic will flash green and \
ignored traffic will flash amber.
"""
        }
      }
      @Binding(store.sharedState.$showMIDINotesOnKeyboard) var showMIDINotesOnKeyboard
      Toggle(isOn: $showMIDINotesOnKeyboard) {
        toggleInfo("Show MIDI note activity on keyboard") {
"""
When enabled, the virtual keyboard will highlight MIDI note activity that corresponds to the keyboard keys. \
The keys will normally flash green, but they will flash red if the volume of the device is muted or there is no \
active preset.
"""
        }
      }
      HStack {
        Text("Bluetooth MIDI")
        Spacer()
        Button {
          store.send(.bluetoothMIDILocateButtonTapped)
        } label: {
          Text("Locate")
        }
      }
      VStack(alignment: .leading) {
        HStack {
          Text("Pitch bend range (semitones)")
          Spacer()
          Text("\(store.sharedState.pitchBendRange)")
          Spacer()
          @Binding(store.sharedState.$pitchBendRange) var pitchBendRange
          Stepper("", value: $pitchBendRange, in: 1...24)
            .labelsHidden()
        }
        Text(
"""
The range of the pitch wheel messages received by the synthesizer. Default is 2 semtones but it can be as much \
as 2 octaves (24 semitones).
"""
        )
        .font(.settingsDescription)
      }
      HStack {
        Spacer()
        Button {
          store.send(.midiControllersButtonTapped)
        } label: {
          Text("MIDI Controllers")
        }
        Spacer()
        Button {
          store.send(.midiAssignmentsButtonTapped)
        } label: {
          Text("MIDI Assignments")
        }
        Spacer()
      }
      .buttonStyle(.borderless) // !!! keep from activating entire row and *both* buttons when one is touched
    }
    .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
  }
}

private struct TuningSection: View {
  @State var store: StoreOf<Settings>

  var body: some View {
    SettingsSection(id: .tuning) {
      TuningView(store: store.scope(state: \.tuning, action: \.tuning))
    }
  }
}

private struct FontsSection: View {
  @State var store: StoreOf<Settings>
  @Environment(\.isAUv3) var isAUv3

  var body: some View {
    SettingsSection(id: .fonts) {
      Group {
        if !isAUv3 {
          Toggle(isOn: $store.copyFileWhenInstalling) {
            toggleInfo("Copy SF2 files to app folder on device when adding") {
"""
Enabled is the safest option but files consume space on your device. \
Disable to link directly to files in iCloud or on external drives.
"""
            }
          }
        }
        @Binding(store.sharedState.$hideEmptyTags) var hideEmptyTags
        Toggle(isOn: $hideEmptyTags) {
          toggleInfo("Hide tags with no sound fonts") {
"""
Enable to reduce clutter in the main tags view. You can also change tag visibility in the tags editor (slide-right or long-press on
any tag.
"""
          }
        }
        @Binding(store.sharedState.$hideBuiltinFonts) var hideBuiltinFonts
        Toggle(isOn: $hideBuiltinFonts) {
          toggleInfo("Hide built-in SF2 files") {
"""
Do not show the pre-installed sound fonts when the "All" tag is active.
"""
          }
        }
      }
    }
  }
}

private struct AppSection: View {
  @State var store: StoreOf<Settings>
  @Environment(\.isAUv3) var isAUv3

  var body: some View {
    SettingsSection(id: .app) {
      Group {
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text("Color scheme")
            Spacer()
            @Binding(store.sharedState.$colorSchemeBehavior) var colorSchemeBehavior
            Picker(
              selection: $colorSchemeBehavior
            ) {
              ForEach(ColorSchemeBehavior.allCases) { kind in
                Text(kind.rawValue)
              }
            } label: {
              Text("")
            }
            .pickerStyle(.segmented)
          }
          Text(
"""
The color scheme can track the device's setting, or it can be fixed to a constant scheme.
"""
          )
          .font(.footnote)
        }
        @Binding(store.sharedState.$showActiveVoiceCount) var showActiveVoiceCount
        Toggle(isOn: $showActiveVoiceCount) {
          toggleInfo("Show active voice counter") {
"""
When active, show in the toolbar the number of voices playing in the synthesizer.
"""
          }
        }
        if !isAUv3 {
#if os(iOS)
          @Binding(store.sharedState.$mixWithOtherApps) var mixWithOtherApps
          Toggle(isOn: $mixWithOtherApps) {
            toggleInfo("Mix audio with other apps on device") {
"""
When enabled, the synthesizer audio output is mixed with other audio output generated on the device. Otherwise, you will \
only hear the synthesizer output.
"""
            }
          }
          @Binding(store.sharedState.$duckOtherApps) var duckOtherApps
          Toggle(isOn: $duckOtherApps) {
            toggleInfo("Reduce audio from other apps") {
"""
When enabled, the audio from other apps will be reduced before being mixed with the synthesizer output.
"""
            }
          }
          .disabled(store.sharedState.mixWithOtherApps == false)
          @Binding(store.sharedState.$backgroundProcessing) var backgroundProcessing
          Toggle(isOn: $backgroundProcessing) {
            toggleInfo("Background processing mode") {
"""
When enabled, the application will continueto process MIDI messages while the app is not active.
"""
            }
          }
#endif // os(iOS)
          Toggle(isOn: $store.disableIdleTimer) {
            toggleInfo("Disable device locking while active") {
"""
Controls whether the device will stay open and unlocked as long as the app is active. This can increase the drain on the \
battery.
"""
            }
          }
          HStack {
            VStack(alignment: .leading, spacing: 8) {
              Text("Restore to initial install")
              Text(
"""
Removes all installed SF2 files and any customizations — same as reinstalling application.
"""
              )
              .font(.settingsDescription)
            }
            Spacer()
            Button {
              store.send(.delegate(.reinitialize))
            } label: {
              Text("Reinitialize")
            }
          }
        }
      }
    }
  }
}

private struct AboutSection: View {
  @State var store: StoreOf<Settings>
  @Environment(\.isAUv3) var isAUv3

  var body: some View {
    SettingsSection(id: .about) {
      Group {
        if !isAUv3 {
          HStack {
            Text("View change history")
            Spacer()
            Button {
              store.send(.delegate(.showChanges))
            } label: {
              Text("Changes")
            }
          }
          HStack {
            Text("View tutorial screens")
            Spacer()
            Button {
              store.send(.delegate(.showTutorial))
            } label: {
              Text("Tutorial")
            }
          }
        }
        HStack {
          Text("Version \(Bundle.main.releaseVersionNumber)")
          Spacer()
          if !isAUv3 {
            Button {
              store.send(.reviewAppTapped)
            } label: {
              Text("Review App")
            }
          }
        }
        if !isAUv3 {
          HStack {
            Text("Contact developer (bradhowes@mac.com)")
            Spacer()
            Button {
              store.send(.contactDeveloperTapped)
            } label: {
              Image(systemName: .emailButtonImageName)
            }
          }
        }
      }
    }
  }
}

extension View {

  public func settingsSheet(_ store: Binding<StoreOf<Settings>?>, showFakeKeyboard: Bool) -> some View {
    self
      .sheet(item: store) {
        SettingsView(store: $0, showFakeKeyboard: showFakeKeyboard)
      }
  }
}

#if DEBUG

extension SettingsView {
  static var preview: some View {
    prepareDependencies {
      let midi = MIDIProvider.makeMIDI(clientName: "Test")
      $0.midiProvider = .init(midiProvider: { midi })
      navigationBarTitleStyle()
    }
    return VStack {
      SettingsView(
        store: Store(initialState: .init()) {
          Settings()
        },
        showFakeKeyboard: false
      )
    }
  }
}

#Preview {
  // swiftlint:disable:next redundant_discardable_let
  let _ = prepareDependencies {
    $0.defaultDatabase = previewDatabase()
  }
  SettingsView.preview
}

#endif // DEBUG
