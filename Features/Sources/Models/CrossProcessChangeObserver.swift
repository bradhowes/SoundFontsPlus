// Copyright © 2025 Brad Howes. All rights reserved.

import BaseSupport
import Foundation
import GRDB
import OSLog

private let log: Logger = .init(category: "CrossProcessChangeObserver")

/// Darwin notification posted after any process commits a change to the shared database. Must be the same value in
/// the app and the AUv3 extension.
private var databaseChangedNotificationName: CFString { "com.braysoftware.SFP.databaseChanged" as CFString }

/**
 Propagates database changes between processes (or separate `DatabasePool` instances) that share the same SQLite file.

 SQLite / GRDB only detect changes made through a connection they own, so a `ValueObservation` (and thus any
 `@FetchAll` / `@FetchOne`) will not see writes from another AUv3 instance or the app until something local triggers a
 refetch. This observer mitigates that with the following:

 - a local transaction that commits modified rows posts a Darwin notification
 - when a Darwin notification arrives, it calls `Database.notifyChanges(in:)` so all local observations refetch their queries

 Two safeguards prevent redundant work and feedback loops:

 - `databaseDidChange()` (the callback triggered by `notifyChanges(in:)`) does not mark the transaction as dirty, so
   a refresh is never re-broadcast to other processes.
 - `PRAGMA data_version` only changes when a *different* connection commits, so the Darwin notification that is
   echoed back to the posting process is silently dropped.

 State is only touched on the database writer queue, which serializes all access.
 */
final class CrossProcessChangeObserver: TransactionObserver, @unchecked Sendable {
  private weak var writer: (any DatabaseWriter)?
  private var dirty = false
  private var lastDataVersion: Int?
  private var resumeObserver: (any NSObjectProtocol)?

  /**
   Install a new observer on the given database writer. The observer lives as long as the database does.

   - parameter writer: the database to monitor
   */
  static func install(in writer: any DatabaseWriter) throws {
    // It makes no sense to use with a read-only database, since it can neither make changes nor call `notifyChanges(in:)`.
    guard !writer.configuration.readonly else { return }
    let observer = CrossProcessChangeObserver(writer: writer)
    try writer.write { db in
      observer.lastDataVersion = try dataVersion(db)
      db.add(transactionObserver: observer, extent: .databaseLifetime)
    }
    observer.startListening()
  }

  private init(writer: any DatabaseWriter) {
    self.writer = writer
  }

  deinit {
    unsafe CFNotificationCenterRemoveEveryObserver(
      CFNotificationCenterGetDarwinNotifyCenter(),
      Unmanaged.passUnretained(self).toOpaque()
    )
    if let resumeObserver {
      NotificationCenter.default.removeObserver(resumeObserver)
    }
  }

  // MARK: - TransactionObserver

  func observes(eventsOfKind eventKind: DatabaseEventKind) -> Bool { true }

  func databaseDidChange(with event: DatabaseEvent) {
    dirty = true
  }

  func databaseDidChange() {
    // Triggered by `notifyChanges(in:)` -- do not re-broadcast.
  }

  func databaseDidCommit(_ db: Database) {
    guard dirty else { return }
    dirty = false
    // Our own commit does not change our `data_version` so there is no need to update `lastDataVersion` here.
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(),
      CFNotificationName(databaseChangedNotificationName),
      nil,
      nil,
      true
    )
  }

  func databaseDidRollback(_ db: Database) {
    dirty = false
  }

  // MARK: - Remote change handling

  private func startListening() {
    unsafe CFNotificationCenterAddObserver(
      CFNotificationCenterGetDarwinNotifyCenter(),
      Unmanaged.passUnretained(self).toOpaque(),
      { _, observer, _, _, _ in

        // Notification arrived -- refresh all active queries
        guard let observer = unsafe observer else { return }
        unsafe Unmanaged<CrossProcessChangeObserver>.fromOpaque(observer).takeUnretainedValue().refresh()
      },
      databaseChangedNotificationName,
      nil,
      .deliverImmediately
    )

    // Darwin notifications are not queued for a suspended process, so check for missed changes when resuming.
    resumeObserver = NotificationCenter.default.addObserver(
      forName: Database.resumeNotification,
      object: nil,
      queue: nil
    ) { [weak self] _ in
      self?.refresh()
    }
  }

  private func refresh() {
    guard let writer else { return }
    writer.asyncWrite({ [self] db in
      let version = try Self.dataVersion(db)
      guard version != lastDataVersion else { return }
      lastDataVersion = version
      log.debug("refresh - external change detected")
      try db.notifyChanges(in: .fullDatabase)
    }, completion: { _, result in
      if case .failure(let error) = result {
        log.error("refresh failed - \(error.localizedDescription)")
      }
    })
  }

  private static func dataVersion(_ db: Database) throws -> Int? {
    try Int.fetchOne(db, sql: "PRAGMA data_version")
  }
}
