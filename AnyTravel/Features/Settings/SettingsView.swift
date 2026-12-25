import SwiftUI

struct SettingsView: View {
    @Bindable var model: PlannerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var assistantCheckResult: String?
    @State private var checkingAssistant = false
    @State private var clearingTrips = false

    var body: some View {
        NavigationStack {
            Form {
                Section("每段旅程的底色") {
                    TextField("常用出发地", text: Binding(
                        get: { model.draft.logistics.origin },
                        set: { model.draft.logistics.origin = $0 }
                    ))
                    Stepper(
                        "默认人数：\(model.draft.logistics.travelers)",
                        value: $model.draft.logistics.travelers,
                        in: 1...8
                    )
                    Stepper(
                        "人均预算：¥\(model.draft.budgetPerPerson.formatted(.number.grouping(.automatic)))",
                        value: $model.draft.budgetPerPerson,
                        in: 1_000...30_000,
                        step: 500
                    )
                    LabeledContent("默认脚步", value: "轻松")
                }

                Section {
                    Text("由 AnyTravel 在线服务解析行程。住宿查询来自 RollingGo，车次与票价来自铁路 12306。")
                    Button {
                        checkingAssistant = true
                        assistantCheckResult = nil
                        Task {
                            assistantCheckResult = await model.testAssistantConnection()
                            checkingAssistant = false
                        }
                    } label: {
                        HStack {
                            Label("检查智能服务", systemImage: "sparkles")
                            Spacer()
                            if checkingAssistant { ProgressView() }
                        }
                    }
                    .disabled(checkingAssistant)
                    .accessibilityIdentifier("assistant-connection-test")

                    if let assistantCheckResult {
                        Text(assistantCheckResult)
                            .font(.caption)
                            .foregroundStyle(AnyTravelPalette.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } header: {
                    Text("旅途里的智能向导")
                } footer: {
                    Text("机票区间、门票和通勤费仅供参考。核价时会跳转到外部平台，付款后可填写实付金额。")
                }

                Section {
                    NavigationLink {
                        DataPrivacyView()
                    } label: {
                        Label("数据与隐私", systemImage: "hand.raised")
                    }
                    .accessibilityIdentifier("data-privacy-link")
                    Button(role: .destructive) {
                        clearingTrips = true
                    } label: {
                        Label("清除本机旅册与最近删除", systemImage: "trash")
                    }
                    .disabled(model.tripStore.trips.isEmpty && model.tripStore.deletedTrips.isEmpty)
                } header: {
                    Text("数据与隐私")
                } footer: {
                    Text("旅册、预订备注与实付金额只保存在这台设备；清除前会再次确认。")
                }

                Section {
                    Link(destination: URL(string: "https://www.openstreetmap.org/copyright")!) {
                        Label("OpenStreetMap 地图与地点", systemImage: "map")
                    }
                    Link(destination: URL(string: "https://www.wikidata.org/wiki/Wikidata:Licensing")!) {
                        Label("Wikidata 公共知识", systemImage: "books.vertical")
                    }
                    Link(destination: URL(string: "https://audiala.com/")!) {
                        Label("Data by Audiala · 旅行资料", systemImage: "book.pages")
                    }
                    Link(destination: URL(string: "https://sjfw.mct.gov.cn/site/dataservice/base")!) {
                        Label("文化和旅游部 A 级景区名录", systemImage: "checkmark.seal")
                    }
                } header: {
                    Text("这张地图从哪里生长")
                } footer: {
                    Text("地点资料辅助检索。门票和预约提示来自公开资料，出发前请核实开放时间。")
                }
            }
            .navigationTitle("旅途偏好与价格渠道")
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear {
                model.persistPlanningDefaults()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .alert("清除本机旅册与最近删除？", isPresented: $clearingTrips) {
            Button("清除", role: .destructive) {
                model.clearAllSavedTrips()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会立即删除这台设备上的全部已保存行程、历史版本和最近删除；不会影响你已在外部平台完成的预订。")
        }
    }
}

private struct DataPrivacyView: View {
    var body: some View {
        List {
            Section("保存在这台设备") {
                Text("已保存行程（地点、时间、已选住处与班次）、最多 5 个历史版本、最近删除 30 天、默认偏好，以及你在确认预订时填写的备注和实付金额。")
            }
            Section("会离开设备的内容") {
                Text("查询住宿、铁路、航班与门票时，会向AnyTravel 在线服务发送目的地、日期、人数、房间数与儿童年龄等查询条件。")
                Text("智能向导会收到你输入的话和当前行程上下文（含景点名、日期、人数、预算、兴趣与最近 3 轮对话）。")
                Text("天气会把目的地坐标发送给 Open-Meteo；地图与地点检索使用 Apple 地图，必要时经伴随服务补充高德或 OpenStreetMap 数据。")
                Text("预订备注 不会作为报价查询条件发送给酒店或交通渠道；预订备注也不会写入 PDF、Excel 或日历文件。你在确认预订时填写的实付金额会显示在费用页，并随费用明细进入导出文件。你在景点上写的地点备注会随行程进入导出文件，但不会发送给报价渠道或智能助手。")
            }
            Section("删除与分享") {
                Text("旅册里的删除会先进入最近删除，保留 30 天后自动清理，可随时恢复或彻底删除。")
                Text("PDF、Excel 与日历文件只会写入你主动导出时页面上的行程与费用内容；导出后由你选择分享对象。当前版本不提供 iOS 云同步。")
            }
        }
        .navigationTitle("数据与隐私")
        .navigationBarTitleDisplayMode(.inline)
    }
}
