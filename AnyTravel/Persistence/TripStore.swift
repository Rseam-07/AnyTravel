import Foundation
import Observation

@Observable
final class TripStore {
    // This store owns no executor-bound resources. Avoid the isolated deinit
    // back-deployment thunk used by Swift 6.2 on older deployment targets.
    nonisolated deinit {}

    private(set) var trips: [SavedTrip] = []
    private(set) var deletedTrips: [SavedTrip] = []
    private(set) var lastErrorMessage: String?

    /// Trash entries older than this are hidden on load.
    static let trashRetentionDays = 30

    private let fileURL: URL
    private var primaryWasUnreadable = false

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        load()
    }

    /// Number of previous contents retained per saved trip. The plan asks for
    /// at least three rollback points; five keeps short editing sessions useful.
    static let versionLimit = 5

    func save(_ trip: SavedTrip) throws {
        let previousTrips = trips
        if let index = trips.firstIndex(where: { $0.id == trip.id }) {
            let previous = trips[index]
            var updated = trip
            updated.versions = previous.versions
            if !Self.hasSameContent(previous, trip) {
                var versions = previous.versions ?? []
                versions.insert(SavedTripVersion(trip: previous), at: 0)
                updated.versions = Array(versions.prefix(Self.versionLimit))
            }
            trips[index] = updated
        } else {
            trips.insert(trip, at: 0)
        }
        trips.sort { $0.createdAt > $1.createdAt }
        do {
            try persist()
        } catch {
            trips = previousTrips
            throw error
        }
    }

    /// Replace a saved trip with an earlier version. The content being replaced
    /// is itself recorded as a version first, so a restore can be undone.
    @discardableResult
    func restore(_ version: SavedTripVersion, for tripID: UUID) throws -> SavedTrip? {
        guard let current = trips.first(where: { $0.id == tripID }) else { return nil }
        var restored = current
        restored.title = version.title
        restored.draft = version.draft
        restored.destinationCenter = version.destinationCenter
        restored.days = version.days
        restored.logisticsSnapshot = version.logisticsSnapshot
        try save(restored)
        return trips.first { $0.id == tripID }
    }

    private static func hasSameContent(_ lhs: SavedTrip, _ rhs: SavedTrip) -> Bool {
        lhs.title == rhs.title
            && lhs.draft == rhs.draft
            && lhs.destinationCenter == rhs.destinationCenter
            && lhs.days == rhs.days
            && lhs.logisticsSnapshot == rhs.logisticsSnapshot
    }

    func delete(_ trip: SavedTrip) throws {
        let previousTrips = trips
        let previousDeleted = deletedTrips
        var removed = trip
        removed.deletedAt = .now
        trips.removeAll { $0.id == trip.id }
        deletedTrips.removeAll { $0.id == trip.id }
        deletedTrips.insert(removed, at: 0)
        do {
            try persist()
        } catch {
            trips = previousTrips
            deletedTrips = previousDeleted
            throw error
        }
    }

    func restore(_ trip: SavedTrip) throws {
        let previousTrips = trips
        let previousDeleted = deletedTrips
        guard let index = deletedTrips.firstIndex(where: { $0.id == trip.id }) else { return }
        var restored = deletedTrips.remove(at: index)
        restored.deletedAt = nil
        trips.removeAll { $0.id == trip.id }
        trips.insert(restored, at: 0)
        trips.sort { $0.createdAt > $1.createdAt }
        do {
            try persist()
        } catch {
            trips = previousTrips
            deletedTrips = previousDeleted
            throw error
        }
    }

    func clearAll() throws {
        let previousTrips = trips
        let previousDeleted = deletedTrips
        trips = []
        deletedTrips = []
        do {
            try persist()
        } catch {
            trips = previousTrips
            deletedTrips = previousDeleted
            throw error
        }
    }

    func permanentlyDelete(_ trip: SavedTrip) throws {
        let previousDeleted = deletedTrips
        deletedTrips.removeAll { $0.id == trip.id }
        do {
            try persist()
        } catch {
            deletedTrips = previousDeleted
            throw error
        }
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }

        do {
            let data = try Data(contentsOf: fileURL)
            try apply(Self.decoder.decode([SavedTrip].self, from: data))
        } catch {
            primaryWasUnreadable = true
            do {
                let backup = try Data(contentsOf: backupURL)
                try apply(Self.decoder.decode([SavedTrip].self, from: backup))
                lastErrorMessage = "最近一次旅册未能读取，已找回上次备份；原文件会先另存保留。"
            } catch {
                lastErrorMessage = "已保存行程暂时无法读取，原文件会保留，不会被新行程静默覆盖。"
                trips = []
                deletedTrips = []
            }
        }
    }

    private func apply(_ decoded: [SavedTrip]) {
        let cutoff = Calendar.current.date(
            byAdding: .day, value: -Self.trashRetentionDays, to: .now
        ) ?? .distantPast
        trips = decoded.filter { $0.deletedAt == nil }.sorted { $0.createdAt > $1.createdAt }
        deletedTrips = decoded
            .filter { trip in
                guard let deletedAt = trip.deletedAt else { return false }
                return deletedAt >= cutoff
            }
            .sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

    private func persist() throws {
        do {
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            var recoveryCopy: URL?
            if FileManager.default.fileExists(atPath: fileURL.path) {
                let previous = try Data(contentsOf: fileURL)
                if primaryWasUnreadable {
                    let recoveryURL = nextRecoveryURL()
                    try previous.write(to: recoveryURL, options: .atomic)
                    recoveryCopy = recoveryURL
                } else {
                    _ = try Self.decoder.decode([SavedTrip].self, from: previous)
                    try previous.write(to: backupURL, options: .atomic)
                }
            }
            let data = try Self.encoder.encode(trips + deletedTrips)
            try data.write(to: fileURL, options: .atomic)
            primaryWasUnreadable = false
            if let recoveryCopy {
                lastErrorMessage = "旧的未读旅册已另存为 \(recoveryCopy.lastPathComponent)，新记录已经安全保存。"
            } else {
                lastErrorMessage = nil
            }
        } catch {
            lastErrorMessage = error.localizedDescription
            throw PlanningError.saveFailed
        }
    }

    private var backupURL: URL {
        fileURL.appendingPathExtension("backup")
    }

    private func nextRecoveryURL() -> URL {
        let base = fileURL.appendingPathExtension("unreadable")
        guard FileManager.default.fileExists(atPath: base.path) else { return base }
        return fileURL.appendingPathExtension("unreadable-\(UUID().uuidString)")
    }

    private static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base
            .appendingPathComponent("AnyTravel", isDirectory: true)
            .appendingPathComponent("saved-trips.json", isDirectory: false)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
