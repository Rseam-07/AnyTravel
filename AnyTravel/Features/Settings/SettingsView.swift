import SwiftUI

struct SettingsView: View {
    @Bindable var model: PlannerViewModel
    @Bindable var sessionStore: ProviderSessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var activeProvider: ProviderAccount?
    @AppStorage(PricingBackendClient.serviceURLDefaultsKey) private var pricingServiceURL = ""
    @State private var serviceCheckResult: String?
    @State private var serviceHealthy: Bool?
    @State private var checkingService = false
    @State private var customAPIKey = ""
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
                    Picker(
                        "回应来自",
                        selection: Binding(
                            get: { model.assistantSettings.mode },
                            set: {
                                model.assistantSettings.mode = $0
                                assistantCheckResult = nil
                            }
                        )
                    ) {
                        ForEach(AssistantProviderMode.allCases) { provider in
                            Text(provider.title)
                                .tag(provider)
                                .accessibilityIdentifier("assistant-mode-\(provider.rawValue)")
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("assistant-provider-picker")

                    if model.assistantSettings.mode == .managed {
                        LabeledContent("使用方式", value: "沿用应用预设")
                        Text("无需填写接口或密钥。只发送这次的问题与当前旅行条件；在线向导暂时不可用时，仍可继续使用本机基础规划。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        TextField(
                            "OpenAI 兼容 Base URL",
                            text: Binding(
                                get: { model.assistantSettings.customBaseURL },
                                set: { model.assistantSettings.customBaseURL = $0 }
                            )
                        )
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .accessibilityIdentifier("assistant-custom-base-url")

                        TextField(
                            "模型名称",
                            text: Binding(
                                get: { model.assistantSettings.customModel },
                                set: { model.assistantSettings.customModel = $0 }
                            )
                        )
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("assistant-custom-model")

                        SecureField(
                            model.assistantSettings.hasCustomAPIKey ? "已安全存入钥匙串；填写可替换" : "API Key",
                            text: $customAPIKey
                        )
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("assistant-custom-api-key")

                        HStack {
                            Button(model.assistantSettings.hasCustomAPIKey ? "替换钥匙" : "存入钥匙串") {
                                do {
                                    try model.assistantSettings.saveCustomAPIKey(customAPIKey)
                                    customAPIKey = ""
                                    assistantCheckResult = "钥匙已经收好，页面不会再把它读出来。"
                                } catch {
                                    assistantCheckResult = error.localizedDescription
                                }
                            }
                            .disabled(customAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            Spacer()
                            if model.assistantSettings.hasCustomAPIKey {
                                Button("删除钥匙", role: .destructive) {
                                    do {
                                        try model.assistantSettings.deleteCustomAPIKey()
                                        assistantCheckResult = "这把钥匙已经从本机离开。"
                                    } catch {
                                        assistantCheckResult = error.localizedDescription
                                    }
                                }
                            }
                        }
                    }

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
                    Text("自定义服务是可选项。向导的修改会经过本机检查；选择酒店或班次不代表已经预订。")
                }

                Section {
                    ForEach(ProviderAccount.allCases) { provider in
                        HStack {
                            Label(provider.title, systemImage: provider.symbolName)
                            Spacer()
                            if sessionStore.isConnected(provider) {
                                Button("清除") {
                                    Task { await sessionStore.disconnect(provider) }
                                }
                                .foregroundStyle(.red)
                                Button("重连") { activeProvider = provider }
                            } else {
                                Button("登录") { activeProvider = provider }
                            }
                        }
                    }
                } header: {
                    Text("随身的价格渠道")
                } footer: {
                    Text("平台登录在应用内网页中完成。报价与预订页会沿用同一会话；AnyTravel 不读取密码。清除后，该平台留在应用里的 Cookie 也会一并离开。自建采集节点使用独立浏览器会话。")
                }

                Section {
                    DisclosureGroup("自建服务（高级选项）") {
                    TextField("例如：http://192.168.1.10:8787/", text: $pricingServiceURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button {
                        checkingService = true
                        serviceCheckResult = nil
                        Task {
                            let healthy = await PricingBackendClient().healthCheck(urlText: pricingServiceURL)
                            serviceHealthy = healthy
                            serviceCheckResult = healthy ? "已连接 AnyTravel；是否有房、有票以本次查询为准" : "在线服务暂未连接，内置规划仍可用，请稍后重试"
                            checkingService = false
                        }
                    } label: {
                        HStack {
                            Label("检查自建服务", systemImage: "network")
                            Spacer()
                            if checkingService { ProgressView() }
                        }
                    }
                    if let serviceCheckResult {
                        Text(serviceCheckResult)
                            .font(.caption)
                            .foregroundStyle(serviceHealthy == true ? AnyTravelPalette.route : AnyTravelPalette.warm)
                    }
                    Button("恢复应用预设") { pricingServiceURL = ""; serviceCheckResult = "已恢复应用预设" }
                    }
                } header: {
                    Text("高级设置")
                } footer: {
                    Text("普通使用无需修改。留空将沿用此版本的默认服务。")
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
                    Text("内置攻略用于发现与排序，已经过城市归属、重复地点和代表性地标校验；营业、预约和票价仍会按你的出行日期重新查询。")
                }
            }
            .navigationTitle("旅途偏好与价格渠道")
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear {
                model.persistPlanningDefaults()
            }
            .task {
                await sessionStore.reconcileSavedSessions()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .sheet(item: $activeProvider) { provider in
            ProviderLoginView(provider: provider, sessionStore: sessionStore)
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
                Text("自定义模型的 API Key 只存入系统钥匙串；页面不会回显完整密钥。")
            }
            Section("会离开设备的内容") {
                Text("查询住宿、铁路、航班与门票时，会向默认报价服务或对应渠道发送目的地、日期、人数、房间数与儿童年龄等查询条件。")
                Text("智能向导会收到你输入的话和当前行程上下文（含景点名、日期、人数、预算、兴趣与最近 3 轮对话）。若选择自定义模型，这些内容会发送到你所填写的服务地址。")
                Text("天气会把目的地坐标发送给 Open-Meteo；地图与地点检索使用 Apple 地图，必要时经伴随服务补充高德或 OpenStreetMap 数据。")
                Text("预订备注与 API Key 不会作为报价查询条件发送给酒店或交通渠道；预订备注也不会写入 PDF、Excel 或日历文件。你在确认预订时填写的实付金额会显示在费用页，并随费用明细进入导出文件。你在景点上写的地点备注会随行程进入导出文件，但不会发送给报价渠道或智能助手。")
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
