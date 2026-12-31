// Copyright © 2025 Brad Howes. All rights reserved.

import BaseSupport
public import CasePaths
public import Foundation
public import ComposableArchitecture
public import FeatureSupport

@Reducer
public struct MIDITrafficIndicator {

  /// How long one blink lasts. The observable `traffic` state changes at most once per blink so that a flood of MIDI
  /// events does not cause a flood of view updates.
  public static let blinkDuration: Duration = .milliseconds(500)

  @ObservableState
  public struct State: Equatable {
    public let tag: String
    /// The most recent traffic shown by the indicator, or nil if none has been seen yet.
    public var traffic: Traffic?
    /// When `traffic` last changed. Used to throttle blinks without making views observe every event.
    @ObservationStateIgnored
    public var lastBlinkDate: Date?

    public init(tag: String) {
      self.tag = tag
    }
  }

  /**
   One observed piece of MIDI traffic. The `sequence` value increases with each event so that identical stats in a row
   still register as a change and trigger a new blink.
   */
  public struct Traffic: Equatable, Sendable {
    public let stat: MIDITrafficStat
    public let sequence: Int
  }

  public enum Action {
    case cancelEffects
    case midiTrafficReceived(MIDITrafficStat)
    case onAppear
  }

  public init() {}

  @Dependency(\.date.now) private var now

  public var body: some ReducerOf<Self> {
    Reduce<State, Action> { state, action in
      switch action {
      case .cancelEffects: .merge(CancelId.allCases.map { .cancel(id: $0) })
      case .midiTrafficReceived(let stat): midiTrafficReceived(&state, stat: stat)
      case .onAppear: onAppear(&state)
      }
    }
  }

  private enum CancelId: String, CaseIterable {
    case midiTrafficIndicatorMonitorMIDITraffic
  }
}

extension MIDITrafficIndicator {

  private func midiTrafficReceived(_ state: inout State, stat: MIDITrafficStat) -> Effect<Action> {
    // Throttle like Combine's `throttle(latest: false)`: show the first event and ignore the rest until the blink is over.
    if let lastBlinkDate = state.lastBlinkDate,
       now.timeIntervalSince(lastBlinkDate) < Self.blinkDuration / .seconds(1) {
      return .none
    }
    state.lastBlinkDate = now
    state.traffic = .init(stat: stat, sequence: (state.traffic?.sequence ?? 0) &+ 1)
    return .none
  }

  private func onAppear(_ state: inout State) -> Effect<Action> {
    monitorMIDITraffic(&state)
  }

  private func monitorMIDITraffic(_ state: inout State) -> Effect<Action> {
    @Shared(.midiMonitor) var midiMonitor
    guard let midiMonitor else { return .none }
    // Every event is forwarded so that parents (e.g. MIDIConnections) can see them all; throttling of the blink happens
    // in the reducer.
    return .run { send in
      for await stat in midiMonitor.trafficEvents() {
        await send(.midiTrafficReceived(stat))
      }
    }.cancellable(id: CancelId.midiTrafficIndicatorMonitorMIDITraffic)
  }
}

public struct MIDITrafficIndicatorView: View {
  private var store: StoreOf<MIDITrafficIndicator>

  public init(store: StoreOf<MIDITrafficIndicator>) {
    self.store = store
  }

  public var body: some View {
    Circle()
      .trafficBlinker(traffic: store.traffic, duration: MIDITrafficIndicator.blinkDuration)
  }
}

/**
 Blink a dot each time `traffic` changes. If the channel of the MIDI source is accepted, then show in green. Otherwise,
 show in orange.
 */
public struct MIDITrafficBlinker: ViewModifier {
  @State private var isAnimating = false
  @State private var color: Color = .clear

  let traffic: MIDITrafficIndicator.Traffic?
  let duration: Duration

  public init(traffic: MIDITrafficIndicator.Traffic?, duration: Duration) {
    self.traffic = traffic
    self.duration = duration
  }

  public func body(content: Content) -> some View {
    content
      .foregroundStyle(color)
      .frame(width: 24, height: 24)
      .scaleEffect(isAnimating ? 1.0 : 0.1)
      .opacity(isAnimating ? 0.5 : 0.0)
      .onChange(of: traffic) { _, traffic in
        guard let traffic else { return }
        let seconds = (duration / 2) / .seconds(1)
        color = traffic.stat.accepted ? .green : .orange
        withAnimation(.smooth(duration: seconds)) {
          isAnimating = true
        } completion: {
          withAnimation(.smooth(duration: seconds)) {
            isAnimating = false
          }
        }
      }
  }
}

extension View {
  public func trafficBlinker(traffic: MIDITrafficIndicator.Traffic?, duration: Duration) -> some View {
    modifier(MIDITrafficBlinker(traffic: traffic, duration: duration))
  }
}

private let log: Logger = .init(category: "MIDITrafficIndicator")
