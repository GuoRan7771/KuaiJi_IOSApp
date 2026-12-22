//
//  SharedLedgerStatsView.swift
//  KuaiJi
//
//  Shared ledger statistics views and view model.
//

import SwiftUI
import Charts

struct SharedLedgerStatsCategoryShare: Identifiable, Hashable {
    var id: ExpenseCategory { category }
    var category: ExpenseCategory
    var amountMinorUnits: Int
    var transactionCount: Int
}

@MainActor
class SharedLedgerStatsViewModel: ObservableObject {
    @Published var breakdown: [SharedLedgerStatsCategoryShare] = []
    @Published var totalAmount: Int = 0
    
    let ledgerId: UUID
    let ledgerName: String
    let currency: CurrencyCode
    @Published private var records: [LedgerRecordViewData] = []
    
    init(ledgerId: UUID, ledgerName: String, currency: CurrencyCode, records: [LedgerRecordViewData]) {
        self.ledgerId = ledgerId
        self.ledgerName = ledgerName
        self.currency = currency
        update(records: records)
    }
    
    /// 账本里的记录变了：重新统计。
    func update(records: [LedgerRecordViewData]) {
        // 与账本概览的“总支出”一致：清账转账不是消费，不计入分类统计
        self.records = records.filter { !$0.isSettlement }
        computeStats()
    }
    
    private func computeStats() {
        var categoryMap: [ExpenseCategory: (amount: Int, count: Int)] = [:]
        var total = 0
        
        for record in records {
            categoryMap[record.category, default: (0, 0)].amount += record.amountMinorUnits
            categoryMap[record.category, default: (0, 0)].count += 1
            total += record.amountMinorUnits
        }
        
        self.totalAmount = total
        self.breakdown = categoryMap.map { category, data in
            SharedLedgerStatsCategoryShare(category: category, amountMinorUnits: data.amount, transactionCount: data.count)
        }.sorted { $0.amountMinorUnits > $1.amountMinorUnits }
    }
    
    func records(for category: ExpenseCategory) -> [LedgerRecordViewData] {
        records.filter { $0.category == category }.sorted { $0.date > $1.date }
    }
}

struct SharedLedgerCategoryRecordsView: View {
    let category: ExpenseCategory
    @ObservedObject var viewModel: SharedLedgerStatsViewModel
    private var records: [LedgerRecordViewData] { viewModel.records(for: category) }
    
    var body: some View {
        List {
            if records.isEmpty {
                ContentUnavailableView(L.recordsEmpty.localized,
                                     systemImage: "doc.text",
                                     description: Text(L.recordsEmptyDesc.localized))
            } else {
                ForEach(records) { record in
                    LedgerRecordRow(record: record, showsCategory: false)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.appBackground)
        .navigationTitle(category.displayName)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SharedLedgerStatsView: View {
    private let overview: LedgerOverviewScreenModel
    @StateObject private var viewModel: SharedLedgerStatsViewModel
    
    init(overview: LedgerOverviewScreenModel) {
        self.overview = overview
        _viewModel = StateObject(wrappedValue: SharedLedgerStatsViewModel(ledgerId: overview.ledger.id,
                                                                          ledgerName: overview.ledger.name,
                                                                          currency: overview.ledger.currency,
                                                                          records: overview.records))
    }
    
    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                donutView()
                    .padding(.top, 20)
                
                if viewModel.breakdown.isEmpty {
                    Text(L.personalStatsEmpty.localized)
                        .foregroundStyle(.secondary)
                        .padding()
                } else {
                    LazyVStack(spacing: 16) {
                        ForEach(viewModel.breakdown) { item in
                            NavigationLink {
                                SharedLedgerCategoryRecordsView(category: item.category, viewModel: viewModel)
                            } label: {
                                categoryRow(for: item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
            }
            .padding(.bottom, 24)
        }
        .background(Color.appBackground)
        .onReceive(overview.$records) { viewModel.update(records: $0) }
        .navigationTitle(L.ledgerStatsTitle.localized(viewModel.ledgerName))
        .navigationBarTitleDisplayMode(.inline)
    }
    
    private func donutView() -> some View {
        ZStack {
            if viewModel.breakdown.isEmpty {
                Circle()
                    .stroke(Color.appSurfaceAlt, lineWidth: 20)
                    .frame(width: 180, height: 180)
                Text(formattedAmount(0))
                    .font(.headline)
            } else {
                Chart(viewModel.breakdown) { item in
                    SectorMark(angle: .value("Amount", Double(item.amountMinorUnits)),
                               innerRadius: .ratio(0.6),
                               angularInset: 1)
                        .foregroundStyle(item.category.color)
                }
                .frame(width: 220, height: 220)
                
                VStack(spacing: 4) {
                    Text(L.ledgerTotalSpent.localized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(formattedAmount(viewModel.totalAmount))
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        // 圆环中间的空洞直径约 132
                        .frame(maxWidth: 112)
                }
            }
        }
    }
    
    private func categoryRow(for item: SharedLedgerStatsCategoryShare) -> some View {
        let color = item.category.color
        let percentage = viewModel.totalAmount > 0 ? Double(item.amountMinorUnits) / Double(viewModel.totalAmount) : 0
        
        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: item.category.systemImage)
                    .foregroundStyle(color)
            }
            
            VStack(alignment: .leading, spacing: 2) {
                Text(item.category.displayName)
                    .font(.body.weight(.medium))
                Text(L.personalStatsRecordCount.localized(item.transactionCount))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            Spacer()
            
            VStack(alignment: .trailing, spacing: 2) {
                Text(formattedAmount(item.amountMinorUnits))
                    .font(.callout.weight(.medium))
                Text(percentage.formatted(.percent.precision(.fractionLength(1))))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(Color.appSurface)
        .cornerRadius(12)
    }
    
    private func formattedAmount(_ minorUnits: Int) -> String {
        AmountFormatter.string(minorUnits: minorUnits, currency: viewModel.currency, locale: Locale.current)
    }
}
