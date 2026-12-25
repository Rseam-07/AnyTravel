import SwiftUI

struct PriceChecks: View {
    let links: [CheckLink]
    let query: String
    let onFill: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("外部核价").font(.caption.weight(.bold))
                Spacer()
                Button("填回实付", action: onFill)
                    .accessibilityIdentifier("fill-actual-amount")
                    .buttonStyle(.borderedProminent)
            }
            if !links.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 7) {
                        ForEach(links) { link in
                            if let url = link.safeURL {
                                Link(destination: url) {
                                    Label(link.title, systemImage: "arrow.up.right")
                                        .padding(.horizontal, 10).frame(minHeight: 38)
                                        .background(AnyTravelPalette.route.opacity(0.09), in: Capsule())
                                }
                            }
                        }
                    }
                }.scrollIndicators(.hidden)
            }
            Button {
                UIPasteboard.general.string = query
                copied = true
            } label: {
                Label(copied ? "已复制核价条件" : "复制核价条件", systemImage: copied ? "checkmark" : "doc.on.doc")
                Text(query).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
            }
            .frame(minHeight: 42)
            .onChange(of: query) { copied = false }
        }
        .font(.caption2.weight(.medium))
        .tint(AnyTravelPalette.routeDark)
        .padding(10)
        .background(AnyTravelPalette.softSurface, in: RoundedRectangle(cornerRadius: 15))
    }
}

struct DoorComparison: View {
    let model: PlannerViewModel
    let options: [TransportOption]

    private var choices: [TransportOption] {
        [.train, .flight].compactMap { (mode: LongDistanceMode) in
            let matches = options.filter { $0.mode == mode && ($0.departureTime != nil || $0.airReference != nil) }
            return matches.first { $0.id == model.selectedTransportID || $0.id == model.selectedReturnTransportID }
                ?? matches.first { $0.quotes.contains(where: \.isCurrentPrice) } ?? matches.first
        }
    }

    var body: some View {
        let rows = choices
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("门到门 · 全员单程").font(.caption.bold())
                ForEach(rows) { option in
                    let result = model.transportComparison(option)
                    Button { model.selectTransport(option) } label: {
                        HStack {
                            Image(systemName: option.mode.symbolName)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(option.title).font(.caption.bold()).lineLimit(1)
                                Text("含两端接驳约 ¥\(result.transfer.costCNY) · \(result.transfer.minutes) 分")
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text(result.amount).font(.caption.bold()).foregroundStyle(AnyTravelPalette.warm)
                                Text(result.duration)
                            }
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(AnyTravelPressStyle())
                }
                Text("接驳按距离估算，未知时按车站 6 公里、机场 22 公里。候车预留 30 分钟，候机预留 100 分钟。机票为距离估算，直飞和含税价需核实。")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption2)
            .padding(11)
            .background(AnyTravelPalette.softSurface, in: RoundedRectangle(cornerRadius: 15))
        }
    }
}

extension TripLogistics {
    var partyText: String {
        let ages = effectiveChildrenAges.map(String.init).joined(separator: "、")
        return "\(effectiveAdults) 成人" + (ages.isEmpty ? "" : " · 儿童 \(ages) 岁")
    }

    func stayQuery(city: String, hotel: String) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        let dates = [startDate, endDate].compactMap { $0 }.map(format.string).joined(separator: " 至 ")
        return "\(city) \(hotel) \(dates) · \(partyText) · \(effectiveRooms) 间"
    }
}
