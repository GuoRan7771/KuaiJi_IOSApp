//
//  PersonalCSVExportViewModel.swift
//  KuaiJi
//

import Combine
import Foundation
import SwiftData
import SwiftUI

@MainActor
final class PersonalCSVExportViewModel: ObservableObject {
    enum PeriodMode: CaseIterable, Identifiable {
        case range
        case month
        case quarter
        case year

        var id: String {
            switch self {
            case .range: return "range"
            case .month: return "month"
            case .quarter: return "quarter"
            case .year: return "year"
            }
        }
    }

    @Published var periodMode: PeriodMode = .month { didSet { Task { await refresh() } } }
    @Published var anchorDate: Date = Date() { didSet { Task { await refresh() } } }
    @Published var fromDate: Date = Calendar.current.startOfDay(for: Date()) { didSet { Task { await refresh() } } }
    @Published var toDate: Date = Date() { didSet { Task { await refresh() } } }
    @Published var selectedAccountIds: Set<UUID> = [] { didSet { Task { await refresh() } } }
    @Published var selectedCurrencies: Set<CurrencyCode> = [] { didSet { Task { await refresh() } } }
    @Published private(set) var records: [PersonalRecordRowViewData] = []
    @Published var sortMode: PersonalAllRecordsViewModel.SortMode = .occurredAt { didSet { Task { await refresh() } } }

    @Published var lastError: String?

    private let store: PersonalLedgerStore
    private let calendar = Calendar.current

    init(store: PersonalLedgerStore) {
        self.store = store
        Task { await refresh() }
    }

    /// 归档账户的历史记录也能导出。
    var availableAccounts: [PersonalAccount] { store.activeAccounts + store.archivedAccounts }
    var availableCurrencies: [CurrencyCode] { Array(Set(availableAccounts.map { $0.currency })).sorted { $0.rawValue < $1.rawValue } }

    func effectiveDateRange() -> ClosedRange<Date> {
        switch periodMode {
        case .range:
            // 起止日期选反了就对调，直接用会闪退
            let start = calendar.startOfDay(for: min(fromDate, toDate))
            let endDay = calendar.startOfDay(for: max(fromDate, toDate))
            let end = calendar.date(byAdding: .day, value: 1, to: endDay) ?? endDay
            return start...end
        case .month:
            let interval = calendar.dateInterval(of: .month, for: anchorDate) ?? DateInterval(start: anchorDate, duration: 0)
            return interval.start...interval.end
        case .quarter:
            let month = calendar.component(.month, from: anchorDate)
            let quarterIndex = ((month - 1) / 3) * 3
            var components = calendar.dateComponents([.year], from: anchorDate)
            components.month = quarterIndex + 1
            let start = calendar.date(from: components) ?? anchorDate
            let end = calendar.date(byAdding: .month, value: 3, to: start) ?? start
            return start...end
        case .year:
            let interval = calendar.dateInterval(of: .year, for: anchorDate) ?? DateInterval(start: anchorDate, duration: 0)
            return interval.start...interval.end
        }
    }

    func refresh() async {
        do {
            try reload()
        } catch {
            records = []
            lastError = error.localizedDescription
        }
    }

    private func reload() throws {
        let range = effectiveDateRange()
        let filter = PersonalRecordFilter(dateRange: range,
                                          kinds: [.income, .expense, .fee],
                                          accountIds: selectedAccountIds.isEmpty ? nil : selectedAccountIds,
                                          categoryKeys: nil,
                                          minimumAmountMinor: nil,
                                          maximumAmountMinor: nil,
                                          keyword: nil)
        var combined = try store.records(filter: filter).compactMap { store.row(for: $0) }
        let transfers = try store.transfers(in: range).compactMap { store.row(for: $0) }
        combined.append(contentsOf: transfers)
        if !selectedCurrencies.isEmpty {
            combined = combined.filter { selectedCurrencies.contains($0.currency) }
        }
        records = sortMode.sorted(combined)
    }

    func exportCSV() throws -> URL {
        // 导出前按当前筛选重新取一次，保证文件和界面一致
        try reload()
        let range = effectiveDateRange()
        let lastDay = calendar.date(byAdding: .day, value: -1, to: range.upperBound) ?? range.upperBound
        return try CSVFile.write(rows: CSVFile.personalRows(records),
                                 name: "\(L.personalHomeTitle.localized) \(CSVFile.day(range.lowerBound)) - \(CSVFile.day(lastDay))")
    }

    func delete(recordId: UUID) async {
        do {
            try store.deleteTransactionsOrTransfers(ids: [recordId])
            await refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }
}
