import Foundation
import libxlsxwriter

/// Freeze the displayed amounts before leaving the main actor. User/provider
/// strings always go through write_string, never through Excel's formula parser.
nonisolated struct TripWorkbook: Sendable {
    let title: String
    let travelers: Int
    let budget: Int
    let expenses: [ExpenseLine]
    let sources: [String]
    let days: [PlanExportDay]
    let includesExpenses: Bool

    @MainActor init(_ payload: PlanExportPayload) {
        title = payload.title
        travelers = max(payload.draft.logistics.effectiveTotalTravelers, 1)
        budget = payload.draft.budgetPerPerson
        expenses = payload.expenses
        sources = payload.expenses.map { $0.source.title }
        days = payload.days
        includesExpenses = payload.includeExpenses
    }

    @concurrent func write(to url: URL) async throws -> URL {
        try Task.checkCancellation()
        let temp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard let book = workbook_new(temp.path) else { throw PlanExportError.cannotCreateFile }
        var closed = false
        defer { if !closed { workbook_close(book) } }
        typealias Sheet = UnsafeMutablePointer<lxw_worksheet>
        let budgetSheet: Sheet? = includesExpenses ? workbook_add_worksheet(book, "旅行预算") : nil
        if includesExpenses, budgetSheet == nil { throw PlanExportError.cannotCreateFile }
        guard let schedule = workbook_add_worksheet(book, "每日行程"),
              let header = workbook_add_format(book), let body = workbook_add_format(book),
              let money = workbook_add_format(book), let input = workbook_add_format(book)
        else { throw PlanExportError.cannotCreateFile }
        format_set_bold(header)
        format_set_bg_color(header, 0x126E66)
        format_set_font_color(header, 0xFFFFFF)
        format_set_text_wrap(body)
        format_set_font_color(input, 0x155BA4)
        for format in [money, input] {
            format_set_num_format(format, "\"¥\"#,##0.00;[Red]-\"¥\"#,##0.00")
        }
        format_set_bold(money)
        format_set_bg_color(money, 0xDFF1ED)
        func check(_ code: lxw_error) throws {
            guard code == LXW_NO_ERROR else { throw PlanExportError.cannotCreateFile }
        }
        func row(_ target: Sheet, _ index: UInt32, _ strings: [String], heading: Bool = false) throws {
            try check(worksheet_set_row(target, index, heading ? 24 : 44, nil))
            for (column, value) in strings.enumerated() where !value.isEmpty {
                try check(worksheet_write_string(target, index, UInt16(column), value, heading ? header : body))
            }
        }
        if let sheet = budgetSheet {
            for (index, width) in [24.0, 18, 19, 56, 36].enumerated() {
                try check(worksheet_set_column(sheet, UInt16(index), UInt16(index), width, nil))
            }
            try row(sheet, 0, ["AnyTravel", "", "", title], heading: true)
            try row(sheet, 1, ["同行人数", "", "", "蓝色金额可以修改。调整人数只影响总预算和人均分摊，原报价需另行复核。"])
            try check(worksheet_write_number(sheet, 1, 1, Double(travelers), nil))
            try row(sheet, 2, ["人均预算", "", "", "人民币，含预算预留。待核项目请在预订前确认。"])
            try check(worksheet_write_number(sheet, 2, 1, Double(budget), input))
            try row(sheet, 3, ["费用项目", "全员金额", "导出时来源", "计价说明", "待核项目"], heading: true)
            worksheet_freeze_panes(sheet, 4, 1)
            for (index, item) in expenses.enumerated() {
                let r = UInt32(index + 4)
                try row(sheet, r, [item.title, "", sources[index], item.detail, item.unpricedComponents.joined(separator: "、")])
                try check(worksheet_write_number(sheet, r, 1, Double(item.amountCNY), input))
            }
            let sumRow = expenses.count + 5
            let total = expenses.reduce(0.0) { $0 + Double($1.amountCNY) }
            let confirmed = expenses.filter { $0.source == .confirmed }.reduce(0.0) { $0 + Double($1.amountCNY) }
            let range = "B5:B\(sumRow - 1)"
            let summaries: [(String, String, Double)] = [
                ("计划合计", expenses.isEmpty ? "=0" : "=SUM(\(range))", total),
                ("人均计划", "=IF(B2>0,B\(sumRow)/B2,0)", total / Double(travelers)),
                ("已确认支出", expenses.isEmpty ? "=0" : "=SUMIF(C5:C\(sumRow - 1),\"已确认支出\",\(range))", confirmed),
                ("预算余额", "=B2*B3-B\(sumRow)", Double(budget) * Double(travelers) - total)
            ]
            for (offset, summary) in summaries.enumerated() {
                let r = UInt32(sumRow - 1 + offset)
                try row(sheet, r, [summary.0], heading: true)
                try check(worksheet_write_formula_num(sheet, r, 1, summary.1, money, summary.2))
            }
        }
        for (index, width) in [18.0, 20, 34, 69].enumerated() {
            try check(worksheet_set_column(schedule, UInt16(index), UInt16(index), width, nil))
        }
        try row(schedule, 0, ["日期", "时间", "安排", "地点与说明"], heading: true)
        worksheet_freeze_panes(schedule, 1, 1)
        var r: UInt32 = 1
        for day in days {
            let label = day.date?.formatted(date: .numeric, time: .omitted) ?? "第 \(day.itinerary.index + 1) 天"
            for item in day.schedule {
                let address = day.itinerary.stops.first { $0.id == item.placeID }?.address
                try row(schedule, r, [label, item.timeText, item.title, [address, item.detail].compactMap { $0 }.joined(separator: " · ")])
                r += 1
            }
        }
        let status = workbook_close(book)
        closed = true
        try check(status)
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } else {
            try FileManager.default.moveItem(at: temp, to: url)
        }
        return url
    }
}
