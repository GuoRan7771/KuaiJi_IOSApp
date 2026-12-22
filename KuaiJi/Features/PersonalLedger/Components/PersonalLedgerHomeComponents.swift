//
//  PersonalLedgerHomeComponents.swift
//  KuaiJi
//

import SwiftUI

struct FloatingActionButton: View {
    var systemImage: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            FloatingButtonLabel(systemImage: systemImage)
        }
        .buttonStyle(.plain)
    }
}

struct FloatingButtonLabel: View {
    var systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.title)
            .foregroundStyle(Color.appTextPrimary)
            .frame(width: 56, height: 56)
            .background(Circle().fill(Color.appBackground))
            .shadow(color: Color.black.opacity(0.15), radius: 6, y: 3)
    }
}

struct PersonalOverviewCard: View {
    var selectedMonth: Date
    var overview: PersonalOverviewState
    var canGoPrevious: Bool
    var canGoNext: Bool
    var onPrevious: () -> Void
    var onNext: () -> Void

    @State private var dragOffset: CGFloat = 0
    @Environment(\.isFoldable) private var isFoldable
    private let dragThreshold: CGFloat = 60

    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("yMMMM")
        return formatter
    }()

    var body: some View {
        VStack(spacing: 12) {
            // 顶部：左右箭头 + 月份标题
            HStack(spacing: 12) {
                MonthArrow(direction: .previous, enabled: canGoPrevious, action: onPrevious)
                Spacer(minLength: 8)
                Text(Self.monthFormatter.string(from: selectedMonth))
                    .font(.headline)
                    .foregroundStyle(Color.appLedgerContentText)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                MonthArrow(direction: .next, enabled: canGoNext, action: onNext)
            }

            // 中部：统计
            VStack(spacing: 12) {
                ForEach(overview.entries) { entry in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(entry.currency.rawValue)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack(alignment: .firstTextBaseline, spacing: 24) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L.personalMonthlyExpense.localized)
                                    .font(.subheadline)
                                    .foregroundStyle(Color.appLedgerContentText.opacity(0.7))
                                AmountView(amountMinorUnits: entry.expenseMinorUnits,
                                           currency: entry.currency,
                                           tint: .red)
                            }

                            Spacer(minLength: isFoldable ? 0 : 16)

                            VStack(alignment: .trailing, spacing: 4) {
                                Text(L.personalMonthlyIncome.localized)
                                    .font(.subheadline)
                                    .foregroundStyle(Color.appLedgerContentText.opacity(0.7))
                                AmountView(amountMinorUnits: entry.incomeMinorUnits,
                                           currency: entry.currency,
                                           tint: .green,
                                           prefix: "+")
                            }
                        }
                    }
                }
            }
        }
        .padding(.vertical, 20)
        .padding(.horizontal, 24)
        .appCardStyle()
        // iPhone Duo：和共享账本、设置的卡片左右对齐
        .padding(.horizontal, isFoldable ? 0 : nil)
        .offset(x: dragOffset)
        .gesture(dragGesture)
        .animation(.spring(response: 0.25, dampingFraction: 0.85, blendDuration: 0.1), value: dragOffset)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let horizontal = value.translation.width
                let vertical = abs(value.translation.height)
                guard abs(horizontal) > vertical else { return }
                dragOffset = horizontal / 2
            }
            .onEnded { value in
                let horizontal = value.translation.width
                defer { dragOffset = 0 }
                guard abs(horizontal) > dragThreshold else { return }
                if horizontal > 0 {
                    if canGoPrevious { onPrevious() }
                } else {
                    if canGoNext { onNext() }
                }
            }
    }
}

private struct MonthArrow: View {
    enum Direction { case previous, next }

    var direction: Direction
    var enabled: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: direction == .previous ? "chevron.left" : "chevron.right")
                .font(.title2.weight(.semibold))
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .background(
            Circle()
                .strokeBorder(Color.secondary.opacity(0.15), lineWidth: 1)
                .background(Circle().fill(Color.secondary.opacity(0.08)))
        )
        .gesture(
            DragGesture(minimumDistance: 12)
                .onEnded { value in
                    guard enabled else { return }
                    let horizontal = value.translation.width
                    if abs(horizontal) < abs(value.translation.height) { return }
                    if direction == .previous, horizontal > 40 {
                        action()
                    } else if direction == .next, horizontal < -40 {
                        action()
                    }
                }
        )
    }
}

struct AmountView: View {
    var amountMinorUnits: Int
    var currency: CurrencyCode
    var tint: Color
    var prefix: String = ""

    var body: some View {
        Text(formatted)
            .font(.title3.weight(.semibold))
            .foregroundStyle(tint)
            // 地方窄或金额长：缩小而不是折行
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private var formatted: String {
        let base = AmountFormatter.string(minorUnits: amountMinorUnits,
                                          currency: currency,
                                          locale: Locale.current)
        if amountMinorUnits > 0 && !prefix.isEmpty {
            return prefix + base
        }
        return base
    }
}

struct PersonalRecordRow: View {
    var record: PersonalRecordRowViewData
    var onTap: () -> Void
    var onEdit: () -> Void
    var onDelete: () -> Void
    var timestampText: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: record.systemImage)
                .font(.title3)
                .foregroundStyle(record.categoryColorHex.flatMap { Color(hex: $0) } ?? Color.appBrand)
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(record.categoryName)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                if let direction = record.transferDescription {
                    Text(direction)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if !record.note.isEmpty {
                    Text(record.note)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(AmountFormatter.string(minorUnits: record.isTransfer ? abs(record.amountMinorUnits) : record.amountMinorUnits,
                                            currency: record.currency,
                                            locale: Locale.current))
                    // 转账只是在自己账户之间挪动，不是支出，不用红色
                    .foregroundStyle(record.isTransfer ? Color.appTextPrimary : (record.amountIsPositive ? Color.appSuccess : Color.appDanger))
                    .lineLimit(1)
                    .fixedSize()
                Text(timestampText ?? record.occurredAt.formatted(date: .omitted, time: .shortened))
                    .lineLimit(1)
                    .fixedSize()
                    .font(.system(size: 12, weight: .regular, design: .rounded))
                    .foregroundStyle(Color.appSecondaryText)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .contextMenu {
            Button(L.edit.localized, action: onEdit)
            Button(L.delete.localized, role: .destructive, action: onDelete)
        }
        .swipeActions {
            Button(role: .destructive, action: onDelete) {
                Label(L.delete.localized, systemImage: "trash")
            }
            Button(action: onEdit) {
                Label(L.edit.localized, systemImage: "pencil")
            }
            .tint(Color.appBrand)
        }
    }
}

struct PersonalRecordDetailView: View {
    @ObservedObject var root: PersonalLedgerRootViewModel
    var record: PersonalRecordRowViewData
    var onEdit: (PersonalRecordRowViewData) -> Void
    @State private var storeChangeTick = 0

    private var current: PersonalRecordRowViewData {
        root.store.transaction(with: record.id).flatMap { root.store.row(for: $0) } ?? record
    }

    private var foreignRate: String? {
        guard let tx = root.store.transaction(with: record.id),
              let currency = tx.displayCurrency, let rate = tx.fxRate, currency != current.currency else { return nil }
        return L.personalTransferFXInfo.localized(currency.rawValue, NumberParsing.rateString(from: rate), current.currency.rawValue)
    }

    var body: some View {
        List {
            Section(header: Text(L.personalDetailSection.localized)) {
                // 编辑后显示最新内容；刚被删掉、页面还没退出时显示原来的内容
                let shown = current
                DetailRow(title: L.personalDetailCategory.localized, value: shown.categoryName)
                DetailRow(title: L.personalDetailAccount.localized, value: shown.accountName)
                DetailRow(title: L.personalDetailType.localized, value: shown.kindDisplay)
                DetailRow(title: L.personalDetailAmount.localized,
                          value: AmountFormatter.string(minorUnits: shown.amountMinorUnits, currency: shown.currency, locale: Locale.current))
                if let foreign = foreignRate {
                    DetailRow(title: L.personalFieldFXRate.localized, value: foreign)
                }
                DetailRow(title: L.personalDetailDate.localized,
                          value: shown.occurredAt.formatted(date: .abbreviated, time: .shortened))
                if !shown.note.isEmpty {
                    DetailRow(title: L.personalDetailNote.localized, value: shown.note)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.appBackground)
        .navigationTitle(current.categoryName)
        .onReceive(root.store.objectWillChange) { _ in
            // bump a state to trigger view refresh when store changes (after edits)
            storeChangeTick &+= 1
        }
        .entryDetailActions(store: root.store, id: record.id) { onEdit(current) }
    }
}

struct PersonalTransferDetailView: View {
    @ObservedObject var root: PersonalLedgerRootViewModel
    var record: PersonalRecordRowViewData
    var onEdit: () -> Void
    @State private var storeChangeTick = 0

    var body: some View {
        List {
            if let transfer = root.store.transfer(with: record.id),
               let from = root.store.account(with: transfer.fromAccountId),
               let to = root.store.account(with: transfer.toAccountId) {
                Section(header: Text(L.personalDetailSection.localized)) {
                    DetailRow(title: L.personalDetailCategory.localized, value: L.personalTransferTitle.localized)
                    DetailRow(title: L.personalDetailAccount.localized, value: L.personalTransferDirection.localized(from.name, to.name))
                    DetailRow(title: L.personalDetailAmount.localized,
                              value: AmountFormatter.string(minorUnits: transfer.amountFromMinorUnits,
                                                           currency: from.currency,
                                                           locale: Locale.current))
                    if from.currency != to.currency {
                        DetailRow(title: L.personalTransferTo.localized,
                                  value: AmountFormatter.string(minorUnits: transfer.amountToMinorUnits,
                                                               currency: to.currency,
                                                               locale: Locale.current))
                        DetailRow(title: L.personalFieldFXRate.localized,
                                  value: L.personalTransferFXInfo.localized(from.currency.rawValue,
                                                                            NumberParsing.rateString(from: transfer.fxRate),
                                                                            to.currency.rawValue))
                    }
                    DetailRow(title: L.personalDetailDate.localized,
                              value: transfer.occurredAt.formatted(date: .abbreviated, time: .shortened))
                    if let fee = transfer.feeMinorUnits, fee > 0 {
                        DetailRow(title: L.personalTransferFee.localized,
                                  value: AmountFormatter.string(minorUnits: fee,
                                                               currency: (transfer.feeChargedOn == .from ? from.currency : to.currency),
                                                               locale: Locale.current))
                    }
                    if !transfer.note.isEmpty {
                        DetailRow(title: L.personalDetailNote.localized, value: transfer.note)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.appBackground)
        .navigationTitle(L.personalTransferTitle.localized)
        .onReceive(root.store.objectWillChange) { _ in storeChangeTick &+= 1 }
        .entryDetailActions(store: root.store, id: record.id) { onEdit() }
    }
}

private struct DetailRow: View {
    var title: String
    var value: String

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private extension View {
    /// 记录和转账详情页共用：右上角的编辑、删除按钮，以及删除确认。
    func entryDetailActions(store: PersonalLedgerStore, id: UUID, onEdit: @escaping () -> Void) -> some View {
        modifier(EntryDetailActions(store: store, id: id, onEdit: onEdit))
    }
}

private struct EntryDetailActions: ViewModifier {
    let store: PersonalLedgerStore
    let id: UUID
    let onEdit: () -> Void
    @State private var showingDeleteAlert = false
    @State private var deleteError: String?

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button(action: onEdit) {
                        Text(L.edit.localized).foldableToolbarLabel(systemImage: "pencil")
                    }
                    Button(role: .destructive) { showingDeleteAlert = true } label: {
                        Label(L.delete.localized, systemImage: "trash")
                    }
                }
            }
            .alert(L.delete.localized, isPresented: $showingDeleteAlert) {
                Button(L.cancel.localized, role: .cancel) {}
                Button(L.delete.localized, role: .destructive) {
                    do {
                        try store.deleteTransactionsOrTransfers(ids: [id])
                    } catch {
                        deleteError = error.localizedDescription
                    }
                }
            } message: {
                Text(L.personalDeleteConfirm.localized)
            }
            .errorAlert($deleteError)
    }
}
