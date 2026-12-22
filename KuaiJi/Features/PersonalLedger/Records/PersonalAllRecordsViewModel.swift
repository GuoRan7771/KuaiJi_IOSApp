//
//  PersonalAllRecordsViewModel.swift
//  KuaiJi
//

import Combine
import Foundation
import SwiftData
import SwiftUI

@MainActor
final class PersonalAllRecordsViewModel: ObservableObject {
    enum SortMode: CaseIterable, Identifiable {
        case occurredAt
        case createdAt

        var id: String {
            switch self {
            case .occurredAt: return "occurredAt"
            case .createdAt: return "createdAt"
            }
        }

        var title: String {
            switch self {
            case .occurredAt: return L.personalSortOccurred.localized
            case .createdAt: return L.personalSortCreated.localized
            }
        }

        func sorted(_ records: [PersonalRecordRowViewData]) -> [PersonalRecordRowViewData] {
            switch self {
            case .occurredAt:
                return records.sorted { lhs, rhs in
                    if lhs.occurredAt == rhs.occurredAt { return lhs.createdAt > rhs.createdAt }
                    return lhs.occurredAt > rhs.occurredAt
                }
            case .createdAt:
                return records.sorted { lhs, rhs in rhs.createdAt < lhs.createdAt }
            }
        }
    }

    @Published var filterState: PersonalRecordFilterState
    @Published private(set) var records: [PersonalRecordRowViewData] = []
    @Published var selection: Set<UUID> = []
    @Published var sortMode: SortMode = .occurredAt { didSet { Task { await refresh() } } }
    @Published var lastError: String?

    private let store: PersonalLedgerStore
    private var cancellables: Set<AnyCancellable> = []

    init(store: PersonalLedgerStore, anchorDate: Date = Date()) {
        self.store = store
        if let interval = Calendar.current.dateInterval(of: .month, for: anchorDate) {
            filterState = PersonalRecordFilterState(dateRange: interval.start...interval.end,
                                                    kinds: [.income, .expense, .fee],
                                                    accountIds: [],
                                                    categoryKeys: [],
                                                    minAmountText: "",
                                                    maxAmountText: "",
                                                    keyword: "")
        } else {
            filterState = .default
        }
        Task { await refresh() }
        store.$activeAccounts
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { await self?.refresh() }
            }
            .store(in: &cancellables)
    }

    func refresh() async {
        do {
            let filter = filterState.toFilter()
            let transactions = try store.records(filter: filter)
            var combined = transactions.compactMap { store.row(for: $0) }
            let transfers = try store.transfers(in: filter.dateRange)
                .compactMap { store.row(for: $0) }
            combined.append(contentsOf: transfers)
            records = sortMode.sorted(combined)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func deleteSelected() async {
        do {
            try store.deleteTransactionsOrTransfers(ids: Array(selection))
            selection.removeAll()
            await refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func deleteRecord(id: UUID) async {
        do {
            try store.deleteTransactionsOrTransfers(ids: [id])
            await refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }
}
