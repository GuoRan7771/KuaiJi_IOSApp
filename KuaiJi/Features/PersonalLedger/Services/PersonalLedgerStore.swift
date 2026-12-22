//
//  PersonalLedgerStore.swift
//  KuaiJi
//
//  Personal ledger domain service coordinating SwiftData operations and aggregates.
//

import Foundation
import Combine
import SwiftData
import SwiftUI

@MainActor
final class PersonalLedgerStore: ObservableObject {
    let context: ModelContext
    let calendar: Calendar
    private let recoveryDefaultCurrency: CurrencyCode

    @Published private(set) var preferences: PersonalPreferences
    @Published private(set) var activeAccounts: [PersonalAccount] = []
    @Published private(set) var archivedAccounts: [PersonalAccount] = []
    @Published private(set) var recordTemplates: [PersonalRecordTemplate] = []
    @Published private(set) var customCategories: [PersonalCategoryDefinition] = []

    init(context: ModelContext, defaultCurrency: CurrencyCode = .cny, calendar: Calendar = .current) throws {
        self.context = context
        self.calendar = calendar
        self.recoveryDefaultCurrency = defaultCurrency
        self.preferences = try PersonalLedgerStore.ensurePreferences(in: context, defaultCurrency: defaultCurrency)
        try refreshCustomCategories()
        try refreshAccounts()
        try refreshTemplates()
    }

    // MARK: - 保存

    private var writeDepth = 0

    /// 所有改动都走这里：做完一次存好；中途出错或没存进去就整个撤回，用户重试时不会记成两笔。
    /// 可以嵌套，几步操作包在一起时只在最外层保存一次。
    func write<T>(_ changes: () throws -> T) throws -> T {
        writeDepth += 1
        defer { writeDepth -= 1 }
        do {
            let result = try changes()
            if writeDepth == 1 {
                do {
                    try context.save()
                } catch {
                    debugLog("❌ 个人账本保存失败:", error)
                    throw PersonalLedgerError.saveFailed
                }
            }
            return result
        } catch {
            if writeDepth == 1 {
                context.rollback()
                try? reloadAfterExternalChange()
            }
            throw error
        }
    }

    // MARK: - Preferences

    func updatePreferences(_ block: (PersonalPreferences) -> Void) throws {
        try write {
            ensurePreferencesConsistency()
            block(preferences)
        }
        objectWillChange.send()
    }

    private static func ensurePreferences(in context: ModelContext, defaultCurrency: CurrencyCode) throws -> PersonalPreferences {
        var descriptor = FetchDescriptor<PersonalPreferences>()
        descriptor.fetchLimit = 1
        if let existing = try context.fetch(descriptor).first {
            return existing
        }

        let prefs = PersonalPreferences(primaryDisplayCurrency: defaultCurrency)
        context.insert(prefs)
        try context.save()
        return prefs
    }

    /// 在可能被外部数据清理后，确保 preferences 始终存在且为有效对象
    private func ensurePreferencesConsistency() {
        var descriptor = FetchDescriptor<PersonalPreferences>()
        descriptor.fetchLimit = 1
        if let existing = try? context.fetch(descriptor).first {
            // 如果当前持有的引用不一致或已失效，则用数据库中的有效对象替换
            if existing.remoteId != preferences.remoteId || preferences.modelContext == nil {
                preferences = existing
            }
            return
        }
        // 已被清空，重建一份。正在进行的改动会连它一起保存，不能提前存
        let prefs = PersonalPreferences(primaryDisplayCurrency: recoveryDefaultCurrency)
        context.insert(prefs)
        if writeDepth == 0 {
            try? context.save()
        }
        preferences = prefs
    }

    // MARK: - Safe accessors for preferences
    func getPreferences() -> PersonalPreferences {
        ensurePreferencesConsistency()
        return preferences
    }

    func safePrimaryDisplayCurrency() -> CurrencyCode {
        ensurePreferencesConsistency()
        return preferences.primaryDisplayCurrency
    }

    func safeCountFeeInStats() -> Bool {
        ensurePreferencesConsistency()
        return preferences.countFeeInStats
    }

    func safeDefaultFXRate() -> Decimal? {
        ensurePreferencesConsistency()
        return preferences.defaultFXRate
    }

    func safeDefaultConversionFee() -> Decimal? {
        ensurePreferencesConsistency()
        return preferences.defaultConversionFee
    }

    func systemCategoryColorHex(for key: String) -> String? {
        ensurePreferencesConsistency()
        return preferences.systemCategoryColors?[key]
    }

    func systemCategoryHidden(_ key: String) -> Bool {
        ensurePreferencesConsistency()
        return preferences.hiddenSystemCategoryKeys?.contains(key) ?? false
    }

    func safeLastUsedAccountId() -> UUID? {
        ensurePreferencesConsistency()
        return preferences.lastUsedAccountId
    }

    func safeLastUsedCategoryKey() -> String? {
        ensurePreferencesConsistency()
        return preferences.lastUsedCategoryKey
    }

    func safeDefaultFeeCategoryKey() -> String? {
        ensurePreferencesConsistency()
        return preferences.defaultFeeCategoryKey
    }

    func safeFXRate(for currency: CurrencyCode) -> Decimal? {
        ensurePreferencesConsistency()
        return preferences.fxRates[currency]
    }

    /// 1 单位 `source` 等于多少 `target`。只有知道两边对主币种的汇率时才给得出；不知道就返回 nil，由用户填写，绝不按 1:1 猜。
    func exchangeRate(from source: CurrencyCode, to target: CurrencyCode) -> Decimal? {
        guard source != target else { return 1 }
        guard let sourceRate = rateToPrimary(source), let targetRate = rateToPrimary(target) else { return nil }
        return sourceRate / targetRate
    }

    private func rateToPrimary(_ currency: CurrencyCode) -> Decimal? {
        if currency == safePrimaryDisplayCurrency() { return 1 }
        if let stored = safeFXRate(for: currency), stored > 0 { return stored }
        if let fallback = safeDefaultFXRate(), fallback > 0 { return fallback }
        return nil
    }

    /// 记住用户刚填的汇率，下次同样的币种直接作为默认值。
    func rememberExchangeRate(_ rate: Decimal, from source: CurrencyCode, to target: CurrencyCode) throws {
        guard rate > 0, source != target else { return }
        let primary = safePrimaryDisplayCurrency()
        if source == primary {
            try updatePreferences { $0.fxRates[target] = 1 / rate }
        } else if target == primary {
            try updatePreferences { $0.fxRates[source] = rate }
        } else if let targetRate = safeFXRate(for: target), targetRate > 0 {
            try updatePreferences { $0.fxRates[source] = rate * targetRate }
        }
    }

    // MARK: - Categories

    func refreshCustomCategories() throws {
        let descriptor = FetchDescriptor<PersonalCategoryDefinition>(
            sortBy: [
                SortDescriptor(\.sortIndex, order: .forward),
                SortDescriptor(\.createdAt, order: .forward)
            ])
        customCategories = try context.fetch(descriptor)
    }

    @discardableResult
    func saveCategory(_ input: PersonalCategoryInput) throws -> PersonalCategoryDefinition {
        let trimmedName = input.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw PersonalLedgerError.nameRequired }
        let trimmedSymbol = input.systemImage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSymbol.isEmpty else { throw PersonalLedgerError.categoryRequired }
        let resolvedHex = input.color.toHexRGB() ?? Color.appBrand.toHexRGB() ?? "FF7F50"

        let category = try write {
            let category: PersonalCategoryDefinition
            if let id = input.id, let existing = try findCategory(by: id) {
                category = existing
            } else {
                let sortIndex = input.sortIndex ?? ((customCategories.filter { $0.kind == input.kind }.map(\.sortIndex).max() ?? -1) + 1)
                category = PersonalCategoryDefinition(key: UUID().uuidString,
                                                      name: trimmedName,
                                                      kind: input.kind,
                                                      systemImage: trimmedSymbol,
                                                      colorHex: resolvedHex,
                                                      mappedSystemCategory: input.mappedSystemCategory,
                                                      sortIndex: sortIndex)
                context.insert(category)
            }

            category.name = trimmedName
            category.kind = input.kind
            category.systemImage = trimmedSymbol
            category.colorHex = resolvedHex
            category.mappedSystemCategory = input.mappedSystemCategory
            if let sortIndex = input.sortIndex {
                category.sortIndex = sortIndex
            }
            category.updatedAt = Date.now
            return category
        }
        try refreshCustomCategories()
        objectWillChange.send()
        return category
    }

    func transactionCount(forCategoryKey key: String) throws -> Int {
        let predicate = #Predicate<PersonalTransaction> { $0.categoryKey == key }
        let descriptor = FetchDescriptor<PersonalTransaction>(predicate: predicate)
        return try context.fetchCount(descriptor)
    }

    func reassignTransactions(from oldKey: String, to newKey: String) throws {
        let predicate = #Predicate<PersonalTransaction> { $0.categoryKey == oldKey }
        let descriptor = FetchDescriptor<PersonalTransaction>(predicate: predicate)
        let transactions = try context.fetch(descriptor)
        try write {
            for transaction in transactions {
                transaction.categoryKey = newKey
                transaction.updatedAt = Date.now
            }
            for template in recordTemplates where template.categoryKey == oldKey {
                template.categoryKey = newKey
                template.updatedAt = Date.now
            }
        }
        objectWillChange.send()
    }

    func transactionCount(forCategoryId id: UUID) throws -> Int {
        guard let category = try findCategory(by: id) else { return 0 }
        return try transactionCount(forCategoryKey: category.key)
    }

    /// 删除自定义分类；给了 `newKey` 时，原来归在它下面的记录和模版一起改过去。
    func deleteCategory(id: UUID, reassigningTo newKey: String? = nil) throws {
        guard let category = try findCategory(by: id) else { return }
        try write {
            if let newKey {
                try reassignTransactions(from: category.key, to: newKey)
            }
            // 还指着这个分类的模版和默认值一起清掉，否则界面上会露出内部编号
            for template in recordTemplates where template.categoryKey == category.key {
                template.categoryKey = ""
                template.updatedAt = Date.now
            }
            ensurePreferencesConsistency()
            if preferences.lastUsedCategoryKey == category.key { preferences.lastUsedCategoryKey = nil }
            if preferences.defaultFeeCategoryKey == category.key { preferences.defaultFeeCategoryKey = nil }
            context.delete(category)
        }
        try refreshCustomCategories()
        try refreshTemplates()
        objectWillChange.send()
    }

    func categoryOptions(for kind: PersonalTransactionKind) -> [PersonalCategoryOption] {
        categoryOptions(for: kind, includeHiddenKey: nil)
    }

    func categoryOptions(for kind: PersonalTransactionKind, includeHiddenKey: String?) -> [PersonalCategoryOption] {
        let base: [PersonalCategoryOption]
        switch kind {
        case .expense: base = systemExpenseCategories
        case .income: base = systemIncomeCategories
        case .fee: base = feeCategories
        }
        let visibleSystem = base.compactMap { option -> PersonalCategoryOption? in
            if systemCategoryHidden(option.key) && option.key != includeHiddenKey {
                return nil
            }
            return applySystemOverrides(to: option)
        }
        let custom = customCategories
            .filter { $0.kind == kind }
            .sorted { lhs, rhs in
                if lhs.sortIndex == rhs.sortIndex { return lhs.createdAt < rhs.createdAt }
                return lhs.sortIndex < rhs.sortIndex
            }
            .map(makeOption(from:))
        return visibleSystem + custom
    }

    /// 收入和支出里都有 "investment"，知道类型时按类型查，才不会把收入显示成支出的分类。
    func categoryOption(for key: String, kind: PersonalTransactionKind) -> PersonalCategoryOption? {
        if let system = PersonalCategoryOption.defaultCategories(for: kind).first(where: { $0.key == key }) {
            return applySystemOverrides(to: system)
        }
        return categoryOption(for: key)
    }

    func categoryOption(for key: String) -> PersonalCategoryOption? {
        if let custom = customCategories.first(where: { $0.key == key }) {
            return makeOption(from: custom)
        }
        if let system = systemOption(for: key) {
            return system
        }
        return nil
    }

    func categoryName(for key: String) -> String {
        if let option = categoryOption(for: key) { return option.localizedName }
        // 自定义分类的 key 是内部编号，分类已不存在时不能直接显示出来
        if key.isEmpty || UUID(uuidString: key) != nil { return L.personalTemplatesNoCategory.localized }
        return key
    }

    func categoryColor(for key: String) -> Color {
        if let option = categoryOption(for: key) {
            return option.color
        }
        return hashedCategoryColor(for: key)
    }

    func categoryIcon(for key: String) -> String {
        if let option = categoryOption(for: key) {
            return option.systemImage
        }
        if let legacy = legacyExpenseIconMap[key] {
            return legacy
        }
        return "tag"
    }

    private func makeOption(from category: PersonalCategoryDefinition) -> PersonalCategoryOption {
        let group: PersonalCategoryOption.Group
        switch category.kind {
        case .expense: group = .expense
        case .income: group = .income
        case .fee: group = .neutral
        }
        let color = Color(hex: category.colorHex) ?? Color.appBrand
        return PersonalCategoryOption(customKey: category.key,
                                      name: category.name,
                                      systemImage: category.systemImage,
                                      group: group,
                                      color: color,
                                      mappedSystemCategory: category.mappedSystemCategory)
    }

    private func systemOption(for key: String) -> PersonalCategoryOption? {
        if let base = (systemExpenseCategories + systemIncomeCategories + feeCategories).first(where: { $0.key == key }) {
            return applySystemOverrides(to: base)
        }
        return nil
    }

    private func applySystemOverrides(to option: PersonalCategoryOption) -> PersonalCategoryOption {
        let overrideColor = systemCategoryColorHex(for: option.key).flatMap(Color.init(hex:)) ?? option.color
        return PersonalCategoryOption(key: option.key,
                                      nameKey: option.nameKey ?? option.key,
                                      systemImage: option.systemImage,
                                      group: option.group,
                                      color: overrideColor,
                                      mappedSystemCategory: option.mappedSystemCategory,
                                      isCustom: false)
    }

    private func findCategory(by id: UUID) throws -> PersonalCategoryDefinition? {
        let predicate = #Predicate<PersonalCategoryDefinition> { $0.remoteId == id }
        var descriptor = FetchDescriptor<PersonalCategoryDefinition>(predicate: predicate)
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    func setSystemCategoryColor(_ color: Color, for key: String) throws {
        guard !key.isEmpty else { return }
        try updatePreferences { prefs in
            var map = prefs.systemCategoryColors ?? [:]
            map[key] = color.toHexRGB() ?? "FF7F50"
            prefs.systemCategoryColors = map
        }
        objectWillChange.send()
    }

    func setSystemCategoryHidden(_ hidden: Bool, for key: String) throws {
        guard !key.isEmpty else { return }
        try updatePreferences { prefs in
            var set = Set(prefs.hiddenSystemCategoryKeys ?? [])
            if hidden {
                set.insert(key)
            } else {
                set.remove(key)
            }
            prefs.hiddenSystemCategoryKeys = Array(set)
        }
        objectWillChange.send()
    }

    // MARK: - Accounts

    func refreshAccounts() throws {
        let descriptor = FetchDescriptor<PersonalAccount>(
            sortBy: [
                SortDescriptor(\.sortIndex, order: .forward),
                SortDescriptor(\.createdAt, order: .forward)
            ])
        let fetched = try context.fetch(descriptor)
        activeAccounts = fetched.filter { $0.status == .active }
        archivedAccounts = fetched.filter { $0.status == .archived }
    }

    // 依据显示顺序持久化账户排序
    func reorderAccounts(idsInDisplayOrder: [UUID]) throws {
        let existing = activeAccounts + archivedAccounts
        let map = Dictionary(uniqueKeysWithValues: existing.map { ($0.remoteId, $0) })
        try write {
            for (idx, id) in idsInDisplayOrder.enumerated() {
                if let account = map[id] {
                    account.sortIndex = idx
                    account.updatedAt = Date.now
                }
            }
        }
        try refreshAccounts()
    }

    func createAccount(from draft: PersonalAccountDraft) throws -> PersonalAccount {
        let trimmed = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PersonalLedgerError.nameRequired
        }
        if nameExists(trimmed, excluding: nil) {
            throw PersonalLedgerError.duplicateAccountName
        }
        let balanceMinor = SettlementMath.minorUnits(from: draft.initialBalance, scale: 2)
        let creditMinor: Int?
        if draft.type == .creditCard, let limit = draft.creditLimit {
            creditMinor = SettlementMath.minorUnits(from: limit, scale: 2)
        } else {
            creditMinor = nil
        }
        let account = PersonalAccount(name: trimmed,
                                      type: draft.type,
                                      currency: draft.currency,
                                      includeInNetWorth: draft.includeInNetWorth,
                                      balanceMinorUnits: balanceMinor,
                                      note: draft.note,
                                      status: draft.status,
                                      creditLimitMinorUnits: creditMinor,
                                      sortIndex: ((activeAccounts + archivedAccounts).map(\.sortIndex).max() ?? -1) + 1)
        try write {
            context.insert(account)
        }
        try refreshAccounts()
        return account
    }

    func updateAccount(from draft: PersonalAccountDraft) throws {
        guard let id = draft.id else { return }
        guard let account = try findAccount(by: id) else { throw PersonalLedgerError.accountNotFound }
        let trimmed = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            throw PersonalLedgerError.nameRequired
        }
        if nameExists(trimmed, excluding: account.remoteId) {
            throw PersonalLedgerError.duplicateAccountName
        }
        try write {
            account.name = trimmed
            account.type = draft.type
            account.currency = draft.currency
            account.includeInNetWorth = draft.includeInNetWorth
            account.note = draft.note
            account.status = draft.status
            account.updatedAt = Date.now
            if draft.initialBalance != SettlementMath.decimal(fromMinorUnits: account.balanceMinorUnits, scale: 2) {
                account.balanceMinorUnits = SettlementMath.minorUnits(from: draft.initialBalance, scale: 2)
            }
            if draft.type == .creditCard, let limit = draft.creditLimit {
                account.creditLimitMinorUnits = SettlementMath.minorUnits(from: limit, scale: 2)
            } else {
                account.creditLimitMinorUnits = nil
            }
        }
        try refreshAccounts()
    }

    func archiveAccount(id: UUID) throws {
        guard let account = try findAccount(by: id) else { throw PersonalLedgerError.accountNotFound }
        try write {
            account.status = .archived
            account.updatedAt = Date.now
        }
        try refreshAccounts()
    }

    func activateAccount(id: UUID) throws {
        guard let account = try findAccount(by: id) else { throw PersonalLedgerError.accountNotFound }
        try write {
            account.status = .active
            account.updatedAt = Date.now
        }
        try refreshAccounts()
    }

    /// 这个账户名下有多少笔记录和转账；大于 0 时界面会建议归档而不是删除。
    func entryCount(forAccount id: UUID) throws -> Int {
        let records = try context.fetchCount(FetchDescriptor<PersonalTransaction>(predicate: #Predicate { $0.accountId == id }))
        let transfers = try context.fetchCount(FetchDescriptor<AccountTransfer>(predicate: #Predicate { $0.fromAccountId == id || $0.toAccountId == id }))
        return records + transfers
    }

    /// 删除账户和它名下的记录、转账。转账另一头的账户余额不变：那笔钱确实转过。
    func deleteAccount(id: UUID) throws {
        guard let account = try findAccount(by: id) else { throw PersonalLedgerError.accountNotFound }
        try write {
            ensurePreferencesConsistency()
            for transaction in try context.fetch(FetchDescriptor<PersonalTransaction>(predicate: #Predicate { $0.accountId == id })) {
                try removeTransaction(transaction)
            }
            for transfer in try context.fetch(FetchDescriptor<AccountTransfer>(predicate: #Predicate { $0.fromAccountId == id || $0.toAccountId == id })) {
                context.delete(transfer)
            }
            for template in recordTemplates where template.accountId == id {
                template.accountId = nil
            }
            if preferences.lastUsedAccountId == account.remoteId {
                preferences.lastUsedAccountId = nil
            }
            context.delete(account)
        }
        try refreshTemplates()
        try refreshAccounts()
    }

    private func nameExists(_ name: String, excluding id: UUID?) -> Bool {
        let lowered = name.lowercased()
        let existing = activeAccounts + archivedAccounts
        return existing.contains { account in
            if let id = id, account.remoteId == id { return false }
            return account.name.lowercased() == lowered
        }
    }

    private func findAccount(by id: UUID) throws -> PersonalAccount? {
        let predicate = #Predicate<PersonalAccount> { $0.remoteId == id }
        var descriptor = FetchDescriptor<PersonalAccount>(predicate: predicate)
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    func account(with id: UUID) -> PersonalAccount? {
        if let cached = activeAccounts.first(where: { $0.remoteId == id }) {
            return cached
        }
        if let cached = archivedAccounts.first(where: { $0.remoteId == id }) {
            return cached
        }
        return try? findAccount(by: id)
    }

    // MARK: - Templates

    func refreshTemplates() throws {
        let descriptor = FetchDescriptor<PersonalRecordTemplate>(
            sortBy: [
                SortDescriptor(\.sortIndex, order: .forward),
                SortDescriptor(\.createdAt, order: .forward)
            ])
        recordTemplates = try context.fetch(descriptor)
    }

    @discardableResult
    func saveTemplate(_ input: PersonalRecordTemplateInput) throws -> PersonalRecordTemplate {
        let trimmedName = input.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw PersonalLedgerError.templateNameRequired }
        let trimmedCategory = input.categoryKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if let accountId = input.accountId, try findAccount(by: accountId) == nil {
            throw PersonalLedgerError.accountNotFound
        }
        let cleanedNote: String?
        if let note = input.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            cleanedNote = note
        } else {
            cleanedNote = nil
        }

        let amountMinor = input.amount > 0 ? SettlementMath.minorUnits(from: input.amount, scale: 2) : 0
        let template = try write {
            let template: PersonalRecordTemplate
            if let id = input.id, let existing = try findTemplate(by: id) {
                template = existing
            } else {
                template = PersonalRecordTemplate(name: trimmedName,
                                                  accountId: input.accountId,
                                                  amountMinorUnits: amountMinor,
                                                  currency: input.currency,
                                                  categoryKey: trimmedCategory,
                                                  note: input.note,
                                                  sortIndex: (recordTemplates.map(\.sortIndex).max() ?? -1) + 1)
                context.insert(template)
            }

            template.name = trimmedName
            template.accountId = input.accountId
            template.amountMinorUnits = amountMinor
            template.currency = input.currency
            template.categoryKey = trimmedCategory
            template.note = cleanedNote
            template.updatedAt = Date.now
            return template
        }
        try refreshTemplates()
        return template
    }

    func deleteTemplate(id: UUID) throws {
        guard let template = try findTemplate(by: id) else { throw PersonalLedgerError.templateNotFound }
        try write {
            context.delete(template)
        }
        try refreshTemplates()
    }

    func reorderTemplates(idsInDisplayOrder: [UUID]) throws {
        let map = Dictionary(uniqueKeysWithValues: recordTemplates.map { ($0.remoteId, $0) })
        try write {
            for (idx, id) in idsInDisplayOrder.enumerated() {
                if let template = map[id] {
                    template.sortIndex = idx
                    template.updatedAt = Date.now
                }
            }
        }
        try refreshTemplates()
    }

    func template(with id: UUID) -> PersonalRecordTemplate? {
        return try? findTemplate(by: id)
    }

    private func findTemplate(by id: UUID) throws -> PersonalRecordTemplate? {
        let predicate = #Predicate<PersonalRecordTemplate> { $0.remoteId == id }
        var descriptor = FetchDescriptor<PersonalRecordTemplate>(predicate: predicate)
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    // MARK: - Transactions

    @discardableResult
    func saveTransaction(_ input: PersonalTransactionInput) throws -> PersonalTransaction {
        guard let accountId = input.accountId else {
            throw PersonalLedgerError.accountRequired
        }
        guard !input.categoryKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PersonalLedgerError.categoryRequired
        }
        guard input.amount > 0 else {
            throw PersonalLedgerError.amountMustBePositive
        }
        guard let account = try findAccount(by: accountId) else { throw PersonalLedgerError.accountNotFound }
        // 在修改任何数据之前确保偏好对象有效（重建时会立即保存）
        ensurePreferencesConsistency()
        let amountMinor = SettlementMath.minorUnits(from: input.amount, scale: 2)

        let transaction = try write {
            let transaction: PersonalTransaction
            if let id = input.id, let existing = try findTransaction(by: id) {
                try adjustBalance(for: existing, revert: true)
                transaction = existing
            } else {
                transaction = PersonalTransaction(kind: input.kind,
                                                  accountId: account.remoteId,
                                                  categoryKey: input.categoryKey,
                                                  amountMinorUnits: amountMinor,
                                                  occurredAt: input.occurredAt,
                                                  note: input.note,
                                                  attachmentPath: input.attachmentPath,
                                                  displayCurrency: input.displayCurrency,
                                                  fxRate: input.fxRate)
                context.insert(transaction)
            }

            transaction.kind = input.kind
            transaction.accountId = account.remoteId
            transaction.categoryKey = input.categoryKey
            transaction.amountMinorUnits = amountMinor
            transaction.occurredAt = input.occurredAt
            transaction.note = input.note
            transaction.attachmentPath = input.attachmentPath
            transaction.displayCurrency = input.displayCurrency
            transaction.fxRate = input.fxRate
            transaction.updatedAt = Date.now

            try adjustBalance(for: transaction, revert: false)
            try syncOwningTransferFee(with: transaction)
            preferences.lastUsedAccountId = account.remoteId
            preferences.lastUsedCategoryKey = input.categoryKey
            return transaction
        }
        try refreshAccounts()
        return transaction
    }

    func deleteTransactions(ids: [UUID]) throws {
        guard !ids.isEmpty else { return }
        let predicate = #Predicate<PersonalTransaction> { ids.contains($0.remoteId) }
        let descriptor = FetchDescriptor<PersonalTransaction>(predicate: predicate)
        let transactions = try context.fetch(descriptor)
        try write {
            for transaction in transactions {
                try removeTransaction(transaction)
            }
        }
        try refreshAccounts()
    }

    /// Deletes any personal records by id, including both transactions and transfers.
    /// When deleting transfers, also reverts their effects and removes any associated fee transactions.
    func deleteTransactionsOrTransfers(ids: [UUID]) throws {
        guard !ids.isEmpty else { return }

        try write {
            // Delete transactions that match
            do {
                let txPredicate = #Predicate<PersonalTransaction> { ids.contains($0.remoteId) }
                let txDescriptor = FetchDescriptor<PersonalTransaction>(predicate: txPredicate)
                let transactions = try context.fetch(txDescriptor)
                for transaction in transactions {
                    try removeTransaction(transaction)
                }
            }

            // Delete transfers that match
            do {
                let trPredicate = #Predicate<AccountTransfer> { ids.contains($0.remoteId) }
                let trDescriptor = FetchDescriptor<AccountTransfer>(predicate: trPredicate)
                let transfers = try context.fetch(trDescriptor)
                for transfer in transfers {
                    try revertTransferEffects(transfer)
                    context.delete(transfer)
                }
            }
        }
        try refreshAccounts()
    }

    /// 删除一笔记录并退回余额；如果它是某笔转账的手续费，同时清掉转账上的手续费，避免以后删转账时再退一次。
    private func removeTransaction(_ transaction: PersonalTransaction) throws {
        try adjustBalance(for: transaction, revert: true)
        if transaction.kind == .fee {
            let feeId: UUID? = transaction.remoteId
            let owners = try context.fetch(FetchDescriptor<AccountTransfer>(predicate: #Predicate { $0.feeTransactionId == feeId }))
            owners.forEach(clearFee)
        }
        context.delete(transaction)
    }

    /// 单独编辑了转账的手续费记录：转账上的手续费跟着变；改成了别的类型或别的账户就不再算这笔转账的手续费。
    private func syncOwningTransferFee(with transaction: PersonalTransaction) throws {
        let feeId: UUID? = transaction.remoteId
        for transfer in try context.fetch(FetchDescriptor<AccountTransfer>(predicate: #Predicate { $0.feeTransactionId == feeId })) {
            let side: PersonalTransferFeeSide
            if transaction.kind == .fee, transaction.accountId == transfer.fromAccountId {
                side = .from
            } else if transaction.kind == .fee, transaction.accountId == transfer.toAccountId {
                side = .to
            } else {
                clearFee(of: transfer)
                continue
            }
            transfer.feeMinorUnits = transaction.amountMinorUnits
            transfer.feeChargedOn = side
            transfer.feeCurrency = currency(for: transaction.accountId)
        }
    }

    private func clearFee(of transfer: AccountTransfer) {
        transfer.feeTransactionId = nil
        transfer.feeMinorUnits = nil
        transfer.feeCurrency = nil
        transfer.feeChargedOn = nil
    }

    private func findTransaction(by id: UUID) throws -> PersonalTransaction? {
        let predicate = #Predicate<PersonalTransaction> { $0.remoteId == id }
        var descriptor = FetchDescriptor<PersonalTransaction>(predicate: predicate)
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func adjustBalance(for transaction: PersonalTransaction, revert: Bool) throws {
        guard let account = try findAccount(by: transaction.accountId) else {
            // 账户已被删除：没有余额可以退回，但记录本身仍要能删除或改到别的账户
            if revert { return }
            throw PersonalLedgerError.accountNotFound
        }
        let sign: Int = revert ? -1 : 1
        switch transaction.kind {
        case .income:
            account.balanceMinorUnits += sign * transaction.amountMinorUnits
        case .expense, .fee:
            account.balanceMinorUnits -= sign * transaction.amountMinorUnits
        }
        account.updatedAt = Date.now
    }

    func records(filter: PersonalRecordFilter) throws -> [PersonalTransaction] {
        var predicate: Predicate<PersonalTransaction>? = nil
        if let range = filter.dateRange {
            let start = range.lowerBound
            let end = range.upperBound
            predicate = #Predicate { transaction in
                transaction.occurredAt >= start && transaction.occurredAt < end
            }
        }
        let descriptor = FetchDescriptor<PersonalTransaction>(predicate: predicate,
                                                              sortBy: [SortDescriptor(\.occurredAt, order: .reverse)])
        var results = try context.fetch(descriptor)
        if let kinds = filter.kinds, !kinds.isEmpty {
            results = results.filter { kinds.contains($0.kind) }
        }
        if let accountIds = filter.accountIds, !accountIds.isEmpty {
            results = results.filter { accountIds.contains($0.accountId) }
        }
        if let categoryKeys = filter.categoryKeys, !categoryKeys.isEmpty {
            results = results.filter { categoryKeys.contains($0.categoryKey) }
        }
        if let minAmount = filter.minimumAmountMinor {
            results = results.filter { $0.amountMinorUnits >= minAmount }
        }
        if let maxAmount = filter.maximumAmountMinor {
            results = results.filter { $0.amountMinorUnits <= maxAmount }
        }
        if let keyword = filter.keyword?.lowercased(), !keyword.isEmpty {
            results = results.filter {
                $0.note.lowercased().contains(keyword) ||
                categoryName(for: $0.categoryKey).lowercased().contains(keyword) ||
                (account(with: $0.accountId)?.name.lowercased().contains(keyword) ?? false)
            }
        }
        return results
    }

    func transfers(in dateRange: ClosedRange<Date>?) throws -> [AccountTransfer] {
        var predicate: Predicate<AccountTransfer>? = nil
        if let range = dateRange {
            let start = range.lowerBound
            let end = range.upperBound
            predicate = #Predicate { transfer in
                transfer.occurredAt >= start && transfer.occurredAt < end
            }
        }
        let descriptor = FetchDescriptor<AccountTransfer>(predicate: predicate,
                                                          sortBy: [SortDescriptor(\.occurredAt, order: .reverse)])
        return try context.fetch(descriptor)
    }

    func transfer(with id: UUID) -> AccountTransfer? {
        let predicate = #Predicate<AccountTransfer> { $0.remoteId == id }
        var descriptor = FetchDescriptor<AccountTransfer>(predicate: predicate)
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    func transaction(with id: UUID) -> PersonalTransaction? {
        let predicate = #Predicate<PersonalTransaction> { $0.remoteId == id }
        var descriptor = FetchDescriptor<PersonalTransaction>(predicate: predicate)
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    func monthlyTotals(for month: Date, includeFees: Bool) throws -> (expense: Int, income: Int) {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return (0, 0) }
        var kinds: Set<PersonalTransactionKind> = [.expense, .income]
        if includeFees {
            kinds.insert(.fee)
        }
        let transactions = try records(filter: PersonalRecordFilter(dateRange: interval.start...interval.end,
                                                                    kinds: kinds))
        var expense = 0
        var income = 0
        for transaction in transactions {
            let currency = currency(for: transaction.accountId)
            let converted = convertToDisplay(transaction, accountCurrency: currency)
            switch transaction.kind {
            case .income:
                income += converted
            case .expense:
                expense += converted
            case .fee:
                if includeFees {
                    expense += converted
                }
            }
        }
        return (expense, income)
    }

    func personalDataBounds() throws -> ClosedRange<Date> {
        func edgeTransaction(_ order: SortOrder) throws -> Date? {
            var descriptor = FetchDescriptor<PersonalTransaction>(sortBy: [SortDescriptor(\.occurredAt, order: order)])
            descriptor.fetchLimit = 1
            return try context.fetch(descriptor).first?.occurredAt
        }
        func edgeTransfer(_ order: SortOrder) throws -> Date? {
            var descriptor = FetchDescriptor<AccountTransfer>(sortBy: [SortDescriptor(\.occurredAt, order: order)])
            descriptor.fetchLimit = 1
            return try context.fetch(descriptor).first?.occurredAt
        }
        let earliestTransaction = try edgeTransaction(.forward)
        let latestTransaction = try edgeTransaction(.reverse)
        let earliestTransfer = try edgeTransfer(.forward)
        let latestTransfer = try edgeTransfer(.reverse)

        let candidates = [earliestTransaction, latestTransaction, earliestTransfer, latestTransfer].compactMap { $0 }
        guard let minDate = candidates.min(), let maxDate = candidates.max() else {
            let now = calendar.startOfMonth(for: Date())
            return now...now
        }
        let start = calendar.startOfMonth(for: minDate)
        let end = calendar.startOfMonth(for: maxDate)
        return start...end
    }

    // MARK: - Transfers

    @discardableResult
    func saveTransfer(_ input: PersonalTransferInput) throws -> AccountTransfer {
        guard let fromId = input.fromAccountId, let toId = input.toAccountId else {
            throw PersonalLedgerError.accountRequired
        }
        guard fromId != toId else { throw PersonalLedgerError.sameTransferAccount }
        guard input.amountFrom > 0 else { throw PersonalLedgerError.amountMustBePositive }
        guard input.fxRate > 0 else { throw PersonalLedgerError.invalidExchangeRate }
        guard let fromAccount = try findAccount(by: fromId), let toAccount = try findAccount(by: toId) else {
            throw PersonalLedgerError.accountNotFound
        }
        if let fee = input.feeAmount, fee > 0 {
            guard let side = input.feeSide else { throw PersonalLedgerError.invalidFeeSide }
            let feeCurrency = side == .from ? fromAccount.currency : toAccount.currency
            if let specified = input.feeCurrency, specified != feeCurrency {
                throw PersonalLedgerError.invalidFeeCurrency
            }
        }
        // 在修改任何数据之前确保偏好对象有效（重建时会立即保存）
        ensurePreferencesConsistency()

        let amountFromMinor = SettlementMath.minorUnits(from: input.amountFrom, scale: 2)
        let converted = input.amountFrom * input.fxRate
        let amountToMinor = SettlementMath.minorUnits(from: converted, scale: 2)

        let transfer = try write {
            let transfer: AccountTransfer
            if let id = input.id, let existing = try findTransfer(by: id) {
                try revertTransferEffects(existing)
                transfer = existing
            } else {
                transfer = AccountTransfer(fromAccountId: fromId,
                                           toAccountId: toId,
                                           amountFromMinorUnits: amountFromMinor,
                                           fxRate: input.fxRate,
                                           amountToMinorUnits: amountToMinor,
                                           feeMinorUnits: nil,
                                           feeCurrency: input.feeCurrency,
                                           feeChargedOn: input.feeSide,
                                           occurredAt: input.occurredAt,
                                           note: input.note,
                                           feeTransactionId: nil)
                context.insert(transfer)
            }

            transfer.fromAccountId = fromId
            transfer.toAccountId = toId
            transfer.amountFromMinorUnits = amountFromMinor
            transfer.fxRate = input.fxRate
            transfer.amountToMinorUnits = amountToMinor
            transfer.occurredAt = input.occurredAt
            transfer.note = input.note
            transfer.feeCurrency = input.feeCurrency
            transfer.feeChargedOn = input.feeSide
            transfer.updatedAt = Date.now

            fromAccount.balanceMinorUnits -= amountFromMinor
            toAccount.balanceMinorUnits += amountToMinor

            var feeTransaction: PersonalTransaction?
            if let feeDecimal = input.feeAmount, feeDecimal > 0 {
                guard let side = input.feeSide else { throw PersonalLedgerError.invalidFeeSide }
                let targetAccount = side == .from ? fromAccount : toAccount
                let currency = side == .from ? fromAccount.currency : toAccount.currency
                if let specifiedCurrency = input.feeCurrency, specifiedCurrency != currency {
                    throw PersonalLedgerError.invalidFeeCurrency
                }
                let feeMinor = SettlementMath.minorUnits(from: feeDecimal, scale: 2)
                targetAccount.balanceMinorUnits -= feeMinor
                transfer.feeMinorUnits = feeMinor
                transfer.feeCurrency = currency
                transfer.feeChargedOn = side

                let feeTransactionId = transfer.feeTransactionId ?? UUID()
                if let existingId = transfer.feeTransactionId, let existingFee = try findTransaction(by: existingId) {
                    feeTransaction = existingFee
                }
                if feeTransaction == nil {
                    feeTransaction = PersonalTransaction(remoteId: feeTransactionId,
                                                         kind: .fee,
                                                         accountId: targetAccount.remoteId,
                                                         categoryKey: preferences.defaultFeeCategoryKey ?? "fees",
                                                         amountMinorUnits: feeMinor,
                                                         occurredAt: input.occurredAt,
                                                         note: input.note.isEmpty ? L.personalTransferFee.localized : input.note)
                    if let feeTransaction {
                        context.insert(feeTransaction)
                    }
                }
                if let feeTransaction {
                    feeTransaction.kind = .fee
                    feeTransaction.accountId = targetAccount.remoteId
                    feeTransaction.categoryKey = preferences.defaultFeeCategoryKey ?? "fees"
                    feeTransaction.amountMinorUnits = feeMinor
                    feeTransaction.occurredAt = input.occurredAt
                    feeTransaction.note = input.note.isEmpty ? L.personalTransferFee.localized : input.note
                    feeTransaction.updatedAt = Date.now
                    transfer.feeTransactionId = feeTransaction.remoteId
                }
            } else {
                if let feeId = transfer.feeTransactionId, let feeTransaction = try findTransaction(by: feeId) {
                    try adjustBalance(for: feeTransaction, revert: true)
                    context.delete(feeTransaction)
                }
                transfer.feeMinorUnits = nil
                transfer.feeCurrency = nil
                transfer.feeChargedOn = nil
                transfer.feeTransactionId = nil
            }

            fromAccount.updatedAt = Date.now
            toAccount.updatedAt = Date.now
            return transfer
        }
        try refreshAccounts()
        return transfer
    }

    func deleteTransfer(id: UUID) throws {
        guard let transfer = try findTransfer(by: id) else { throw PersonalLedgerError.transferNotFound }
        try write {
            try revertTransferEffects(transfer)
            context.delete(transfer)
        }
        try refreshAccounts()
    }

    private func findTransfer(by id: UUID) throws -> AccountTransfer? {
        let predicate = #Predicate<AccountTransfer> { $0.remoteId == id }
        var descriptor = FetchDescriptor<AccountTransfer>(predicate: predicate)
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func revertTransferEffects(_ transfer: AccountTransfer) throws {
        // 其中一个账户可能已被删除：只退回还在的那个账户
        let fromAccount = try findAccount(by: transfer.fromAccountId)
        let toAccount = try findAccount(by: transfer.toAccountId)
        fromAccount?.balanceMinorUnits += transfer.amountFromMinorUnits
        toAccount?.balanceMinorUnits -= transfer.amountToMinorUnits
        if let feeId = transfer.feeTransactionId {
            // 手续费记录已不存在时，它的金额在删除那笔记录时就退回了
            if let feeTransaction = try findTransaction(by: feeId) {
                try adjustBalance(for: feeTransaction, revert: true)
                context.delete(feeTransaction)
            }
        } else if let feeMinor = transfer.feeMinorUnits, let side = transfer.feeChargedOn {
            let account = (side == .from) ? fromAccount : toAccount
            account?.balanceMinorUnits += feeMinor
        }
        clearFee(of: transfer)
        fromAccount?.updatedAt = Date.now
        toAccount?.updatedAt = Date.now
    }

    func currency(for accountId: UUID) -> CurrencyCode {
        if let cached = activeAccounts.first(where: { $0.remoteId == accountId }) {
            return cached.currency
        }
        if let cached = archivedAccounts.first(where: { $0.remoteId == accountId }) {
            return cached.currency
        }
        if let account = try? findAccount(by: accountId) {
            return account.currency
        }
        return preferences.primaryDisplayCurrency
    }

    private func conversionRate(from currency: CurrencyCode, fxRate: Decimal?) -> Decimal {
        guard currency != preferences.primaryDisplayCurrency else { return 1 }
        if let fxRate, fxRate > 0 {
            return fxRate
        }
        if let stored = preferences.fxRates[currency], stored > 0 {
            return stored
        }
        if let fallback = preferences.defaultFXRate, fallback > 0 {
            return fallback
        }
        return 1
    }

    /// 把一笔记录换算成主币种。记录里的 fxRate 是「输入币种 → 账户币种」，不能直接当「账户币种 → 主币种」用；
    /// 只有输入币种就是主币种时，才能用它反算。
    func convertToDisplay(_ transaction: PersonalTransaction, accountCurrency: CurrencyCode) -> Int {
        var rate: Decimal?
        if let entered = transaction.fxRate, entered > 0,
           transaction.displayCurrency == safePrimaryDisplayCurrency() {
            rate = 1 / entered
        }
        return convertToDisplay(minorUnits: transaction.amountMinorUnits, currency: accountCurrency, fxRate: rate)
    }

    func convertToDisplay(minorUnits: Int, currency: CurrencyCode, fxRate: Decimal?) -> Int {
        ensurePreferencesConsistency()
        guard currency != preferences.primaryDisplayCurrency else { return minorUnits }
        guard minorUnits != 0 else { return 0 }
        let amount = SettlementMath.decimal(fromMinorUnits: minorUnits, scale: 2)
        let converted = amount * conversionRate(from: currency, fxRate: fxRate)
        return SettlementMath.minorUnits(from: converted, scale: 2)
    }
}
