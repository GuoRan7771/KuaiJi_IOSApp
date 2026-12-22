//
//  PersonalRecordFormViewModel.swift
//  KuaiJi
//

import Combine
import Foundation
import SwiftData
import SwiftUI

@MainActor
final class PersonalRecordFormViewModel: ObservableObject {
    @Published var kind: PersonalTransactionKind = .expense {
        didSet {
            reloadCategories()
            updateFXState()
        }
    }
    @Published var accountId: UUID?
    @Published var categoryKey: String = PersonalCategoryOption.commonExpenseKeys.first ?? ""
    @Published var amountText: String = ""
    @Published var amountCurrency: CurrencyCode
    @Published var occurredAt: Date = Date()
    @Published var note: String = ""
    @Published var fxRateText: String = ""
    @Published var feeText: String = ""
    @Published var showFXField = false
    @Published var isSaving = false
    @Published var errorMessage: String?
    @Published private(set) var templates: [PersonalRecordTemplateViewData] = []
    @Published private(set) var categoryOptions: [PersonalCategoryOption] = []

    /// 可选的账户；正在编辑的记录属于已归档账户时，那个账户也列出来，否则选择框是空的。
    var accounts: [PersonalAccount] {
        guard let current = currentAccount(), current.status == .archived else { return store.activeAccounts }
        return store.activeAccounts + [current]
    }
    var isEditing: Bool { editingRecord != nil }
    var currencyOptions: [CurrencyCode] { CurrencyCode.allCases }
    var accountCurrencyCode: String {
        currentAccount()?.currency.rawValue ?? amountCurrency.rawValue
    }
    var fxRatePlaceholder: String {
        guard let account = currentAccount(),
              let rate = store.exchangeRate(from: amountCurrency, to: account.currency) else {
            return L.personalFieldFXRate.localized
        }
        return L.personalFXPlaceholder.localized(NumberParsing.rateString(from: rate))
    }
    var feePlaceholder: String {
        let value = store.safeDefaultConversionFee() ?? 0
        let string = NSDecimalNumber(decimal: value).stringValue
        return L.personalFeePlaceholder.localized(string)
    }

    // 汇率方向信息，例如："1 CNY = 0.14 USD"，当无法解析汇率时显示问号
    var fxInfoText: String {
        guard showFXField, let account = currentAccount() else { return "" }
        let from = amountCurrency
        let to = account.currency
        let trimmed = fxRateText.trimmingCharacters(in: .whitespacesAndNewlines)
        let rateText: String
        if let parsed = NumberParsing.parseDecimal(trimmed), parsed > 0 {
            rateText = NumberParsing.rateString(from: parsed)
        } else if trimmed.isEmpty, let known = store.exchangeRate(from: from, to: to) {
            rateText = NumberParsing.rateString(from: known)
        } else {
            rateText = "?"
        }
        return L.personalTransferFXInfo.localized(from.rawValue, rateText, to.rawValue)
    }

    private let store: PersonalLedgerStore
    private let editingRecord: PersonalRecordRowViewData?
    private var userSetCustomCurrency = false
    private var cancellables: Set<AnyCancellable> = []

    init(store: PersonalLedgerStore, editingRecord: PersonalRecordRowViewData? = nil) {
        self.store = store
        self.editingRecord = editingRecord
        if let record = editingRecord, let recordKind = record.transactionKind {
            self.kind = recordKind
            self.accountId = record.accountId
            self.categoryKey = record.categoryKey
            self.amountText = Self.decimalString(from: record.amountMinorUnits)
            self.occurredAt = record.occurredAt
            self.note = record.note
            self.amountCurrency = record.currency
        } else {
            // 上次用的账户可能已经归档，归档的不能再作默认
            let lastUsed = store.safeLastUsedAccountId().flatMap { id in store.activeAccounts.first { $0.remoteId == id } }
            let defaultAccountId = (lastUsed ?? store.activeAccounts.first)?.remoteId
            self.accountId = defaultAccountId
            if let account = store.activeAccounts.first(where: { $0.remoteId == defaultAccountId }) {
                self.amountCurrency = account.currency
            } else {
                self.amountCurrency = store.safePrimaryDisplayCurrency()
            }
            self.amountText = ""
            self.note = ""
            self.occurredAt = Date()
        }
        userSetCustomCurrency = currentAccount()?.currency != amountCurrency
        reloadCategories()
        updateFXState()
        loadTemplates()
        subscribeToStore()
    }

    func selectAccount(_ id: UUID?) {
        accountId = id
        if !userSetCustomCurrency, let account = currentAccount() {
            amountCurrency = account.currency
        }
        updateFXState()
    }

    func selectAmountCurrency(_ currency: CurrencyCode) {
        amountCurrency = currency
        userSetCustomCurrency = currentAccount()?.currency != currency
        updateFXState()
    }

    private func currentAccount() -> PersonalAccount? {
        guard let accountId else { return nil }
        return store.account(with: accountId)
    }

    private func updateFXState() {
        let previous = showFXField
        guard let account = currentAccount() else {
            showFXField = false
            fxRateText = ""
            feeText = ""
            return
        }
        if amountCurrency != account.currency {
            showFXField = true
            if !previous {
                fxRateText = ""
                feeText = ""
            }
        } else {
            showFXField = false
            fxRateText = ""
            feeText = ""
            userSetCustomCurrency = false
        }
    }

    // 一键反转汇率：fxRateText = 1 / 当前值
    func invertFXRate() {
        let trimmed = fxRateText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = NumberParsing.parseDecimal(trimmed), parsed > 0 else { return }
        fxRateText = NumberParsing.rateString(from: 1 / parsed)
    }

    func applyTemplate(_ template: PersonalRecordTemplateViewData) {
        kind = .expense
        // 模版没有指定账户（或账户已归档）时，保留用户已经选好的
        if let id = template.accountId, store.activeAccounts.contains(where: { $0.remoteId == id }) {
            accountId = id
        }
        if template.amountMinorUnits > 0 {
            amountCurrency = template.currency
            userSetCustomCurrency = currentAccount()?.currency != template.currency
            amountText = Self.decimalString(from: template.amountMinorUnits)
        } else if let account = currentAccount(), !userSetCustomCurrency {
            amountCurrency = account.currency
        }
        if !template.categoryKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            categoryKey = template.categoryKey
            reloadCategories()
        }
        if let note = template.note {
            self.note = note
        }
        updateFXState()
    }

    private var hasSaved = false

    func submit() async -> Bool {
        // 连点两次「保存」不能记两笔
        guard !isSaving, !hasSaved else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            guard let account = currentAccount() else { throw PersonalLedgerError.accountRequired }
            guard let amount = NumberParsing.parseDecimal(amountText), amount > 0 else {
                throw PersonalLedgerError.amountMustBePositive
            }
            var convertedAmount = amount
            var fxRate: Decimal? = nil
            if showFXField {
                let trimmedRate = fxRateText.trimmingCharacters(in: .whitespacesAndNewlines)
                let effectiveRate: Decimal
                if trimmedRate.isEmpty {
                    guard let known = store.exchangeRate(from: amountCurrency, to: account.currency) else {
                        throw PersonalLedgerError.exchangeRateRequired(from: amountCurrency, to: account.currency)
                    }
                    effectiveRate = known
                } else {
                    guard let rate = NumberParsing.parseDecimal(trimmedRate), rate > 0 else {
                        throw PersonalLedgerError.invalidExchangeRate
                    }
                    effectiveRate = rate
                }
                convertedAmount = amount * effectiveRate
                fxRate = effectiveRate
            }
            let feeValue: Decimal
            if showFXField {
                let trimmedFee = feeText.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmedFee.isEmpty {
                    feeValue = store.safeDefaultConversionFee() ?? 0
                } else {
                    guard let parsed = NumberParsing.parseDecimal(trimmedFee), parsed >= 0 else {
                        throw PersonalLedgerError.amountMustBePositive
                    }
                    feeValue = parsed
                }
            } else {
                feeValue = 0
            }

            // 编辑时只改了备注等内容：原来的外币信息和附件照旧保留
            let original = editingRecord.flatMap { store.transaction(with: $0.id) }
            let keepsForeignInfo = !showFXField && original.map { store.currency(for: $0.accountId) } == account.currency
            let input = PersonalTransactionInput(id: editingRecord?.id,
                                                 kind: kind,
                                                 accountId: account.remoteId,
                                                 categoryKey: categoryKey,
                                                 amount: convertedAmount,
                                                 occurredAt: occurredAt,
                                                 note: note,
                                                 attachmentPath: original?.attachmentPath,
                                                 displayCurrency: showFXField ? amountCurrency : (keepsForeignInfo ? original?.displayCurrency : nil),
                                                 fxRate: showFXField ? fxRate : (keepsForeignInfo ? original?.fxRate : nil))
            // 记录、汇率和手续费一次存完：不会只记下一半，也不会重试时重复记
            try store.write {
                try store.saveTransaction(input)
                if let fxRate {
                    try store.rememberExchangeRate(fxRate, from: amountCurrency, to: account.currency)
                }
                if showFXField, feeValue > 0, editingRecord == nil {
                    let previousCategory = store.safeLastUsedCategoryKey()
                    let feeNote: String
                    if note.isEmpty {
                        feeNote = L.personalConversionFeeNote.localized
                    } else {
                        feeNote = note + " · " + L.personalConversionFeeNote.localized
                    }
                    let feeInput = PersonalTransactionInput(kind: .fee,
                                                            accountId: account.remoteId,
                                                            categoryKey: store.safeDefaultFeeCategoryKey() ?? "fees",
                                                            amount: feeValue,
                                                            occurredAt: occurredAt,
                                                            note: feeNote,
                                                            displayCurrency: nil,
                                                            fxRate: nil)
                    try store.saveTransaction(feeInput)
                    try store.updatePreferences { prefs in
                        prefs.lastUsedCategoryKey = previousCategory
                    }
                }
            }
            hasSaved = true
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func reloadCategories() {
        let includeHiddenKey = store.systemCategoryHidden(categoryKey) ? categoryKey : nil
        categoryOptions = store.categoryOptions(for: kind, includeHiddenKey: includeHiddenKey)
        ensureValidCategory()
    }

    private func ensureValidCategory() {
        if store.systemCategoryHidden(categoryKey), editingRecord == nil {
            let visible = store.categoryOptions(for: kind, includeHiddenKey: nil)
            if let first = visible.first {
                categoryKey = first.key
                return
            }
        }
        if categoryOptions.contains(where: { $0.key == categoryKey }) {
            return
        }
        if kind == .fee {
            categoryKey = "fees"
            return
        }
        // 编辑的记录原来的分类已经不在了：归到「其他」，不要悄悄换成别的分类
        if editingRecord != nil,
           let other = categoryOptions.first(where: { $0.key == (kind == .income ? "otherIncome" : "other") }) {
            categoryKey = other.key
            return
        }
        if let last = store.safeLastUsedCategoryKey(),
           categoryOptions.contains(where: { $0.key == last }) {
            categoryKey = last
            return
        }
        if let first = categoryOptions.first {
            categoryKey = first.key
            return
        }
        if let fallback = PersonalCategoryOption.defaultCategories(for: kind).first {
            categoryKey = fallback.key
            return
        }
    }

    private static func decimalString(from minorUnits: Int) -> String {
        let decimal = SettlementMath.decimal(fromMinorUnits: minorUnits, scale: 2)
        return NumberParsing.editableString(from: decimal)
    }

    private func loadTemplates() {
        templates = store.recordTemplates.map { store.row(for: $0) }
    }

    private func subscribeToStore() {
        store.$recordTemplates
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.loadTemplates() }
            .store(in: &cancellables)
        store.$activeAccounts
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.loadTemplates() }
            .store(in: &cancellables)
        store.$archivedAccounts
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.loadTemplates() }
            .store(in: &cancellables)
        store.$customCategories
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.reloadCategories()
                self?.loadTemplates()
            }
            .store(in: &cancellables)
        store.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reloadCategories() }
            .store(in: &cancellables)
    }

    func sharedCategoryForSharedLedger() -> ExpenseCategory? {
        guard let option = store.categoryOption(for: categoryKey) else {
            return ExpenseCategory(rawValue: categoryKey)
        }
        if option.isCustom {
            return option.mappedSystemCategory
        }
        return ExpenseCategory(rawValue: option.key)
    }

    func isCustomCategoryMissingSharedMapping() -> Bool {
        guard let option = store.categoryOption(for: categoryKey) else { return false }
        return option.isCustom && option.mappedSystemCategory == nil
    }
}
