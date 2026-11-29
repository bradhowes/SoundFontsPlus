// Copyright © 2025 Brad Howes. All rights reserved.

import HostSynths
import SwiftUI

#if canImport(UIKit)
import UIKit

public struct AUv3View: UIViewControllerRepresentable {
  private let instance: SynthInstance

  public init(instance: SynthInstance) {
    self.instance = instance
  }

  public func makeUIViewController(context: Context) -> AUv3ContainerViewController {
    AUv3ContainerViewController()
  }

  public func updateUIViewController(_ controller: AUv3ContainerViewController, context: Context) {
    controller.show(instance.viewController)
  }

  public static func dismantleUIViewController(_ controller: AUv3ContainerViewController, coordinator: ()) {
    controller.show(nil)
  }
}

@MainActor
public final class AUv3ContainerViewController: UIViewController {
  private var hostedController: UIViewController?

  public func show(_ controller: UIViewController?) {
    guard hostedController !== controller else { return }
    if let hostedController {
      hostedController.willMove(toParent: nil)
      hostedController.view.removeFromSuperview()
      hostedController.removeFromParent()
      self.hostedController = nil
    }
    guard let controller, controller.parent == nil else { return }

    controller.loadViewIfNeeded()
    guard let childView = controller.view else { return }
    addChild(controller)
    childView.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(childView)
    NSLayoutConstraint.activate([
      childView.topAnchor.constraint(equalTo: view.topAnchor),
      childView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      childView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      childView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
    ])
    controller.didMove(toParent: self)
    hostedController = controller
  }
}

#else
import AppKit

public struct AUv3View: NSViewControllerRepresentable {
  private let instance: SynthInstance

  public init(instance: SynthInstance) {
    self.instance = instance
  }

  public func makeNSViewController(context: Context) -> AUv3ContainerViewController {
    AUv3ContainerViewController()
  }

  public func updateNSViewController(_ controller: AUv3ContainerViewController, context: Context) {
    controller.show(instance.viewController)
  }

  public static func dismantleNSViewController(_ controller: AUv3ContainerViewController, coordinator: ()) {
    controller.show(nil)
  }
}

@MainActor
public final class AUv3ContainerViewController: NSViewController {
  private var hostedController: NSViewController?

  public override func loadView() {
    view = NSView()
  }

  public func show(_ controller: NSViewController?) {
    guard hostedController !== controller else { return }
    if let hostedController {
      hostedController.view.removeFromSuperview()
      hostedController.removeFromParent()
      self.hostedController = nil
    }
    guard let controller, controller.parent == nil else { return }

    addChild(controller)
    let childView = controller.view
    childView.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(childView)
    NSLayoutConstraint.activate([
      childView.topAnchor.constraint(equalTo: view.topAnchor),
      childView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      childView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      childView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
    ])
    hostedController = controller
  }
}
#endif
