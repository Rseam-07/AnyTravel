import Foundation

/// Best-effort draft of the trip currently being planned. It is separate from
/// the saved-trip store and holds at most one snapshot.
struct PlannerAutosaveStore: Sendable {
    let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
    }

    private static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base
            .appendingPathComponent("AnyTravel", isDirectory: true)
            .appendingPathComponent("planner-autosave.json", isDirectory: false)
    }

    func save(_ trip: SavedTrip) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(trip)
        try data.write(to: fileURL, options: .atomic)
    }

    func load() -> SavedTrip? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let trip = try? decoder.decode(SavedTrip.self, from: data),
              trip.deletedAt == nil,
              !trip.days.isEmpty || !trip.draft.destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return trip
    }

    func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
