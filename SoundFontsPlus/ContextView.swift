// Copyright © 2026 Brad Howes. All rights reserved.

import AppRoot
import ComposableArchitecture
import FeatureSupport
import SwiftUI

struct ContentView: View {
  let store: StoreOf<AppRoot>
  @Shared(.colorSchemeBehavior) var colorSchemeBehavior

  var body: some View {
    AppRootView(store: store)
      .tint(.mainAccentColor)
      .environment(\.font, FeatureSupport.Font.body)
#if canImport(UIKit)
    // Track changes to `colorSchemeBehavior` and override the style at the window level to let UIKit push the trait change to
    // all presented view controllers immediately. Only animate actual changes, not the initial application at launch.
      .onChange(of: colorSchemeBehavior, initial: true) { oldValue, newValue in
        applyInterfaceStyle(newValue, animated: oldValue != newValue)
      }
#endif
#if os(iOS)
    // We don't want to mistake music keyboard activity for iOS app switching or other system gestures
      .defersSystemGestures(on: [.bottom, .leading, .trailing])
#endif
  }
}

#if canImport(UIKit)

extension ContentView {

  /**
   Apply the given color scheme behavior to every window of the app.

   - parameter behavior: the color scheme behavior to apply
   - parameter animated: when true, cross-dissolve between the old and new appearance, similar to what the system does when
   the device appearance changes.
   */
  private func applyInterfaceStyle(_ behavior: ColorSchemeBehavior, animated: Bool) {
    let style: UIUserInterfaceStyle = switch behavior {
    case .system: .unspecified
    case .light: .light
    case .dark: .dark
    }
    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
      for window in scene.windows where window.overrideUserInterfaceStyle != style {
        if animated {
          UIView.transition(with: window, duration: 0.3, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            window.overrideUserInterfaceStyle = style
          }
        } else {
          window.overrideUserInterfaceStyle = style
        }
      }
    }
  }
}

#endif

#Preview {
  let store = prepareDependencies {
    $0.defaultAppStorage = .inMemory
    $0.defaultFileStorage = .inMemory
    installApplicationFont()
    return AppRoot.makeWithDependencies()
  }
  ContentView(store: store)
}
