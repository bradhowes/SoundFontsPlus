// Copyright © 2025 Brad Howes. All rights reserved.

public import ComposableArchitecture

/**
 Wrapper feature that gives each AUv3 instance its own effect cancellation scope.

 A host runs all of its instances of an AUv3 extension in the same process. TCA tracks cancellable effects in one
 process-wide table, keyed by the cancellation ID and the navigation path of the reducer that created the effect. A root
 store has an empty navigation path, so if `AUv3Root` were the root reducer, an effect started with `cancelInFlight: true`
 in one instance would cancel the same effect in every other instance. For example, the second instance's
 `PresetsList.fetchAllQueryChanged` would cancel the first instance's database query, leaving its presets list empty.

 Hosting `AUv3Root` via `ifLet` adds the instance's unique `AUv3Root.State.id` to the navigation path of every effect
 that it and its child features create, so cancellation IDs no longer collide between instances.
 */
@Reducer
public struct AUv3Instance {

  @ObservableState
  public struct State: Equatable {
    public var root: AUv3Root.State?

    public init(root: AUv3Root.State) {
      self.root = root
    }
  }

  public enum Action {
    case root(AUv3Root.Action)
  }

  public init() {}

  public var body: some ReducerOf<Self> {
    EmptyReducer()
      .ifLet(\.root, action: \.root) {
        AUv3Root()
      }
  }
}
