import SwiftUI

struct SavedTripsView: View {
    @Bindable var model: PlannerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var pendingRemoval: TripRemoval?
    @State private var versionHistoryTrip: SavedTrip?

    private enum TripRemoval: Identifiable {
        case moveToTrash(SavedTrip)
        case permanentlyDelete(SavedTrip)

        var id: String {
            switch self {
            case let .moveToTrash(trip): "trash-\(trip.id)"
            case let .permanentlyDelete(trip): "purge-\(trip.id)"
            }
        }
        var trip: SavedTrip {
            switch self {
            case let .moveToTrash(trip), let .permanentlyDelete(trip): trip
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if model.tripStore.trips.isEmpty {
                    ContentUnavailableView(
                        "旅册还是空白",
                        systemImage: "book.closed",
                        description: Text("把一段路线收进行囊，它就会留在这里，等你再次翻开。")
                    )
                } else {
                    List {
                        if let message = model.tripStore.lastErrorMessage {
                            Section {
                                Label(message, systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(AnyTravelPalette.warm)
                            }
                        }

                        Section("收进这台设备的旅程") {
                            ForEach(model.tripStore.trips) { trip in
                                Button {
                                    model.loadSavedTrip(trip)
                                    dismiss()
                                } label: {
                                    SavedTripRow(trip: trip)
                                }
                                .buttonStyle(AnyTravelPressStyle())
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        pendingRemoval = .moveToTrash(trip)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                    Button {
                                        versionHistoryTrip = trip
                                    } label: {
                                        Label("历史版本", systemImage: "clock.arrow.circlepath")
                                    }
                                    .tint(.blue)
                                }
                            }
                        }

                        if !model.tripStore.deletedTrips.isEmpty {
                            Section("最近删除（保留 30 天）") {
                                ForEach(model.tripStore.deletedTrips) { trip in
                                    HStack(spacing: 10) {
                                        SavedTripRow(trip: trip)
                                        VStack(spacing: 6) {
                                            Button("恢复") {
                                                model.restoreDeletedTrip(trip)
                                            }
                                            .font(.caption.weight(.semibold))
                                            Button("彻底删除", role: .destructive) {
                                                pendingRemoval = .permanentlyDelete(trip)
                                            }
                                            .font(.caption2)
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("我的旅册")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .sheet(item: $versionHistoryTrip) { trip in
            SavedTripVersionHistoryView(model: model, tripID: trip.id)
        }
        .confirmationDialog(
            pendingRemovalTitle,
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let removal = pendingRemoval {
                switch removal {
                case let .moveToTrash(trip):
                    Button("移到最近删除", role: .destructive) {
                        model.deleteSavedTrip(trip)
                        pendingRemoval = nil
                    }
                case let .permanentlyDelete(trip):
                    Button("彻底删除", role: .destructive) {
                        model.permanentlyDeleteTrip(trip)
                        pendingRemoval = nil
                    }
                }
            }
            Button("取消", role: .cancel) { pendingRemoval = nil }
        } message: {
            Text(pendingRemovalMessage)
        }
    }
}

extension SavedTripsView {
    private var pendingRemovalTitle: String {
        switch pendingRemoval {
        case let .moveToTrash(trip): "把“\(trip.title)”移到最近删除？"
        case let .permanentlyDelete(trip): "彻底删除“\(trip.title)”？"
        case nil: ""
        }
    }

    private var pendingRemovalMessage: String {
        switch pendingRemoval {
        case .moveToTrash: "会先进入最近删除，保留 30 天后自动清理，也可在列表里恢复或彻底删除。"
        case .permanentlyDelete: "彻底删除后无法从这台设备恢复。"
        case nil: ""
        }
    }
}

private struct SavedTripRow: View {
    let trip: SavedTrip

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(AnyTravelPalette.route, in: RoundedRectangle(cornerRadius: 13, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(trip.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text("\(trip.days.count)天 · \(trip.days.reduce(0) { $0 + $1.stops.count })个地点 · \(trip.createdAt.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }
}


private struct SavedTripVersionHistoryView: View {
    @Bindable var model: PlannerViewModel
    let tripID: SavedTrip.ID
    @Environment(\.dismiss) private var dismiss

    private var trip: SavedTrip? {
        model.tripStore.trips.first { $0.id == tripID }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let versions = trip?.versions, !versions.isEmpty {
                    List {
                        if let message = model.noticeMessage {
                            Section {
                                Text(message)
                                    .font(.caption)
                                    .foregroundStyle(AnyTravelPalette.routeDark)
                            }
                        }
                        Section("最近保存前的内容（最多 5 个）") {
                            ForEach(versions) { version in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(version.savedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.subheadline.weight(.semibold))
                                    Text("\(version.days.count)天 · \(version.stopCount)个地点 · \(version.title)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Button("恢复这个版本") {
                                        if let trip {
                                            model.restoreSavedTripVersion(version, of: trip)
                                        }
                                    }
                                    .font(.caption.weight(.semibold))
                                    .frame(minHeight: 44)
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                } else {
                    ContentUnavailableView(
                        "还没有历史版本",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("再次保存修改后的行程时，原来的内容会留在这里，最多保留 5 个。")
                    )
                }
            }
            .navigationTitle("历史版本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
