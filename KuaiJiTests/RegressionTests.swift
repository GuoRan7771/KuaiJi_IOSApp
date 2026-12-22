//
//  RegressionTests.swift
//  KuaiJiTests
//
//  Regression tests for fixed bugs (backup ordering, stale preferences, transfer editing, parsing, stats).
//

import Foundation
import SwiftData
import Testing
@testable import KuaiJi

@MainActor
@Suite("Regressions")
struct RegressionTests {
    private let container: ModelContainer

    init() throws {
        let schema = Schema(AppSchema.personalModels)
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: [configuration])
        Self.retained.append(container)
    }

    /// 界面模型会在后台再刷新一次。app 里数据库一直在；测试里也要留着，否则刷新时数据库已经释放，会闪退。
    private static var retained: [ModelContainer] = []

    private func makeStore() throws -> PersonalLedgerStore {
        try PersonalLedgerStore(context: container.mainContext, defaultCurrency: .cny)
    }

    private func restore(_ snapshot: PersonalLedgerSnapshot, into store: PersonalLedgerStore) throws {
        try store.stageImport(snapshot)
        try container.mainContext.save()
        try store.reloadAfterExternalChange()
    }

    @Test("Backup round trip keeps the custom account order")
    func backupKeepsAccountOrder() throws {
        let store = try makeStore()
        let first = try store.createAccount(from: PersonalAccountDraft(name: "A", type: .cash))
        let second = try store.createAccount(from: PersonalAccountDraft(name: "B", type: .cash))
        let third = try store.createAccount(from: PersonalAccountDraft(name: "C", type: .cash))
        try store.reorderAccounts(idsInDisplayOrder: [third.remoteId, first.remoteId, second.remoteId])

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(try store.exportSnapshot())
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        try restore(try decoder.decode(PersonalLedgerSnapshot.self, from: data), into: store)

        #expect(store.activeAccounts.map(\.name) == ["C", "A", "B"])
    }

    @Test("Backups written before sortIndex existed still import")
    func legacyAccountWithoutSortIndexDecodes() throws {
        let json = """
        {"remoteId":"\(UUID().uuidString)","name":"Old","type":"cash","currency":"CNY","includeInNetWorth":true,
         "balanceMinorUnits":100,"status":"active","createdAt":"2025-01-01T00:00:00Z","updatedAt":"2025-01-01T00:00:00Z"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let account = try decoder.decode(PersonalLedgerSnapshot.Account.self, from: Data(json.utf8))
        #expect(account.sortIndex == nil)
    }

    @Test("Import works after preferences were deleted outside the store")
    func importAfterExternalPreferencesDeletion() throws {
        let store = try makeStore()
        _ = try store.createAccount(from: PersonalAccountDraft(name: "Wallet", type: .cash))
        try store.updatePreferences { $0.primaryDisplayCurrency = .eur }
        let snapshot = try store.exportSnapshot()

        // 模拟共享账本侧导入前的清理：直接删除个人账本偏好与账户
        let context = container.mainContext
        for prefs in try context.fetch(FetchDescriptor<PersonalPreferences>()) { context.delete(prefs) }
        for account in try context.fetch(FetchDescriptor<PersonalAccount>()) { context.delete(account) }
        try context.save()

        try restore(snapshot, into: store)

        let stored = try context.fetch(FetchDescriptor<PersonalPreferences>())
        #expect(stored.count == 1)
        #expect(stored.first?.primaryDisplayCurrency == .eur)
        #expect(store.activeAccounts.map(\.name) == ["Wallet"])
    }

    @Test("Reload drops accounts deleted outside the store")
    func reloadAfterExternalChangeDropsDeletedAccounts() throws {
        let store = try makeStore()
        _ = try store.createAccount(from: PersonalAccountDraft(name: "Wallet", type: .cash))
        #expect(store.activeAccounts.count == 1)

        let context = container.mainContext
        for prefs in try context.fetch(FetchDescriptor<PersonalPreferences>()) { context.delete(prefs) }
        for account in try context.fetch(FetchDescriptor<PersonalAccount>()) { context.delete(account) }
        try context.save()

        try store.reloadAfterExternalChange()
        #expect(store.activeAccounts.isEmpty)
        #expect(try context.fetch(FetchDescriptor<PersonalPreferences>()).count == 1)
    }

    @Test("Editing a transfer starts from its saved values and keeps them on save")
    func transferEditPrefillsExistingValues() async throws {
        let store = try makeStore()
        _ = try store.createAccount(from: PersonalAccountDraft(name: "Default A", type: .cash))
        _ = try store.createAccount(from: PersonalAccountDraft(name: "Default B", type: .cash))
        let from = try store.createAccount(from: PersonalAccountDraft(name: "Bank", type: .bankCard, initialBalance: 1000))
        let to = try store.createAccount(from: PersonalAccountDraft(name: "Savings", type: .bankCard))
        try store.updatePreferences { $0.defaultConversionFee = 3 }
        let occurredAt = Date(timeIntervalSince1970: 1_700_000_000)
        let transfer = try store.saveTransfer(PersonalTransferInput(fromAccountId: from.remoteId,
                                                                   toAccountId: to.remoteId,
                                                                   amountFrom: Decimal(string: "200.5")!,
                                                                   occurredAt: occurredAt,
                                                                   note: "Move"))

        let viewModel = PersonalTransferFormViewModel(store: store, transferId: transfer.remoteId)
        #expect(viewModel.fromAccountId == from.remoteId)
        #expect(viewModel.toAccountId == to.remoteId)
        #expect(NumberParsing.parseDecimal(viewModel.amountText) == Decimal(string: "200.5"))
        #expect(viewModel.note == "Move")
        #expect(viewModel.occurredAt == occurredAt)

        let saved = await viewModel.submit()
        #expect(saved)
        let reloaded = try #require(store.transfer(with: transfer.remoteId))
        #expect(reloaded.amountFromMinorUnits == 20_050)
        #expect(reloaded.occurredAt == occurredAt)
        // 原转账没有手续费，编辑保存时不应套用默认手续费
        #expect(reloaded.feeMinorUnits == nil)
        #expect(store.account(with: from.remoteId)?.balanceMinorUnits == 79_950)
        #expect(store.account(with: to.remoteId)?.balanceMinorUnits == 20_050)
    }

    @Test("Deleting a transfer fee and then the transfer refunds the fee once")
    func feeIsRefundedOnce() throws {
        let store = try makeStore()
        let from = try store.createAccount(from: PersonalAccountDraft(name: "Bank", type: .bankCard, initialBalance: 1000))
        let to = try store.createAccount(from: PersonalAccountDraft(name: "Savings", type: .bankCard))
        let transfer = try store.saveTransfer(PersonalTransferInput(fromAccountId: from.remoteId, toAccountId: to.remoteId,
                                                                   amountFrom: 200, occurredAt: Date(),
                                                                   feeAmount: 5, feeCurrency: .cny, feeSide: .from))
        let feeId = try #require(transfer.feeTransactionId)
        try store.deleteTransactions(ids: [feeId])
        #expect(store.account(with: from.remoteId)?.balanceMinorUnits == 80_000)
        try store.deleteTransfer(id: transfer.remoteId)
        #expect(store.account(with: from.remoteId)?.balanceMinorUnits == 100_000)
    }

    @Test("Records of a deleted account can still be deleted")
    func deleteRecordsOfDeletedAccount() throws {
        let store = try makeStore()
        let gone = try store.createAccount(from: PersonalAccountDraft(name: "Gone", type: .cash, initialBalance: 100))
        let kept = try store.createAccount(from: PersonalAccountDraft(name: "Kept", type: .cash))
        let record = try store.saveTransaction(PersonalTransactionInput(kind: .expense, accountId: gone.remoteId,
                                                                        categoryKey: "food", amount: 10, occurredAt: Date()))
        let transfer = try store.saveTransfer(PersonalTransferInput(fromAccountId: gone.remoteId, toAccountId: kept.remoteId,
                                                                   amountFrom: 20, occurredAt: Date()))
        // 旧版本删账户会留下它的记录：直接从数据库删掉账户来模拟
        container.mainContext.delete(gone)
        try container.mainContext.save()
        try store.refreshAccounts()
        try store.deleteTransactionsOrTransfers(ids: [record.remoteId, transfer.remoteId])
        #expect(try store.records(filter: PersonalRecordFilter()).isEmpty)
        #expect(store.account(with: kept.remoteId)?.balanceMinorUnits == 0)
    }

    @Test("Deleting an account removes its history but not the other account's money")
    func deleteAccountWithHistory() throws {
        let store = try makeStore()
        let gone = try store.createAccount(from: PersonalAccountDraft(name: "Gone", type: .cash, initialBalance: 100))
        let kept = try store.createAccount(from: PersonalAccountDraft(name: "Kept", type: .cash))
        try store.saveTransaction(PersonalTransactionInput(kind: .expense, accountId: gone.remoteId,
                                                           categoryKey: "food", amount: 10, occurredAt: Date()))
        try store.saveTransfer(PersonalTransferInput(fromAccountId: gone.remoteId, toAccountId: kept.remoteId,
                                                     amountFrom: 20, occurredAt: Date()))
        #expect(try store.entryCount(forAccount: gone.remoteId) == 2)
        try store.deleteAccount(id: gone.remoteId)
        #expect(try store.records(filter: PersonalRecordFilter()).isEmpty)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<AccountTransfer>()) == 0)
        #expect(store.account(with: kept.remoteId)?.balanceMinorUnits == 2_000)
    }

    @Test("Exchange rates are never guessed as 1:1, and are remembered once entered")
    func exchangeRates() throws {
        let store = try makeStore()
        #expect(store.exchangeRate(from: .cny, to: .cny) == 1)
        #expect(store.exchangeRate(from: .usd, to: .cny) == nil)
        try store.rememberExchangeRate(8, from: .usd, to: .cny)
        #expect(store.exchangeRate(from: .usd, to: .cny) == 8)
        #expect(store.exchangeRate(from: .cny, to: .usd) == Decimal(string: "0.125"))
        try store.rememberExchangeRate(Decimal(string: "0.5")!, from: .eur, to: .usd)
        #expect(store.exchangeRate(from: .eur, to: .cny) == 4)
    }

    @Test("A foreign-currency record without a known rate is not saved")
    func recordNeedsRate() async throws {
        let store = try makeStore()
        _ = try store.createAccount(from: PersonalAccountDraft(name: "Cash", type: .cash))
        let form = PersonalRecordFormViewModel(store: store)
        form.selectAmountCurrency(.usd)
        form.amountText = "10"
        #expect(await form.submit() == false)
        #expect(try store.records(filter: PersonalRecordFilter()).isEmpty)
    }

    @Test("Saving twice records once")
    func doubleSave() async throws {
        let store = try makeStore()
        _ = try store.createAccount(from: PersonalAccountDraft(name: "Cash", type: .cash))
        let form = PersonalRecordFormViewModel(store: store)
        form.amountText = "10"
        #expect(await form.submit())
        #expect(await form.submit() == false)
        #expect(try store.records(filter: PersonalRecordFilter()).count == 1)
    }

    @Test("Deleting a category clears it from templates and never shows its internal key")
    func deletedCategoryInTemplates() throws {
        let store = try makeStore()
        let category = try store.saveCategory(PersonalCategoryInput(id: nil, name: "Cat food", kind: .expense, systemImage: "cat",
                                                                    color: .red, mappedSystemCategory: nil, sortIndex: nil))
        let key = category.key
        _ = try store.saveTemplate(PersonalRecordTemplateInput(name: "Weekly", categoryKey: key))
        #expect(store.categoryName(for: key) == "Cat food")
        try store.deleteCategory(id: category.remoteId)
        #expect(store.recordTemplates.first?.categoryKey == "")
        #expect(store.categoryName(for: key) != key)
        // 收入和支出里都有 investment，要按类型取
        #expect(store.categoryOption(for: "investment", kind: .income) == PersonalCategoryOption.defaultCategories(for: .income).first { $0.key == "investment" })
    }

    @Test("A reversed export range is swapped instead of crashing")
    func reversedExportRange() async throws {
        let store = try makeStore()
        let account = try store.createAccount(from: PersonalAccountDraft(name: "Cash", type: .cash))
        try store.saveTransaction(PersonalTransactionInput(kind: .expense, accountId: account.remoteId, categoryKey: "food",
                                                           amount: 10, occurredAt: Date(), note: "=1+1, \"x\""))
        let viewModel = PersonalCSVExportViewModel(store: store)
        viewModel.periodMode = .range
        viewModel.fromDate = Date().addingTimeInterval(86_400 * 3)
        viewModel.toDate = Date().addingTimeInterval(-86_400 * 3)
        let url = try viewModel.exportCSV()
        defer { try? FileManager.default.removeItem(at: url) }
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(viewModel.records.count == 1)
        #expect(text.contains("\"'=1+1, \"\"x\"\"\""))
    }

    @Test("CSV quoting and file names")
    func csvFile() throws {
        #expect(CSVFile.text(rows: [["a", "b,c", "d\"e", "f\ng"]]) == "\u{FEFF}a,\"b,c\",\"d\"\"e\",\"f\ng\"\r\n")
        #expect(CSVFile.userText("@sum") == "'@sum")
        let url = try CSVFile.write(rows: [["a"]], name: "Trip 5/6")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(url.lastPathComponent == "Trip 5_6.csv")
    }

    @Test("Totals do not use the entry rate as the rate to the primary currency")
    func totalsUseTheRightRate() throws {
        let store = try makeStore()
        try store.updatePreferences { $0.fxRates[.usd] = 7 }
        let usd = try store.createAccount(from: PersonalAccountDraft(name: "USD", type: .cash, currency: .usd))
        // 输入 100 CNY，按 0.125 记成 12.5 USD：换回主币种应是 100 CNY
        try store.saveTransaction(PersonalTransactionInput(kind: .expense, accountId: usd.remoteId, categoryKey: "food",
                                                            amount: Decimal(string: "12.5")!, occurredAt: Date(),
                                                            displayCurrency: .cny, fxRate: Decimal(string: "0.125")!))
        #expect(try store.monthlyTotals(for: Date(), includeFees: true).expense == 10_000)
    }

    @Test("Parsing keeps the literal decimal value and round-trips with comma locales")
    func parsingPrecisionAndRoundTrip() {
        let fr = Locale(identifier: "fr_FR")
        #expect(NumberParsing.parseDecimal("0,07", locale: fr) == Decimal(string: "0.07"))
        #expect(NumberParsing.parseDecimal("0.07", locale: Locale(identifier: "en_US")) == Decimal(string: "0.07"))

        let text = NumberParsing.editableString(from: Decimal(string: "12.5")!, locale: fr)
        #expect(text == "12,5")
        #expect(NumberParsing.parseDecimal(text, locale: fr) == Decimal(string: "12.5"))
    }

    @Test("Shared ledger stats exclude settlement transfers")
    func sharedStatsExcludeSettlements() {
        func record(_ amount: Int, settlement: Bool) -> LedgerRecordViewData {
            LedgerRecordViewData(id: UUID(), ledgerId: UUID(), ledgerName: "Trip", title: "t",
                                 amountDisplay: "", amountMinorUnits: amount, date: Date(),
                                 category: .other, payerName: "p", splitModeDisplay: "",
                                 isSettlement: settlement)
        }
        let viewModel = SharedLedgerStatsViewModel(ledgerId: UUID(), ledgerName: "Trip", currency: .eur,
                                                   records: [record(1_000, settlement: false), record(500, settlement: true)])
        #expect(viewModel.totalAmount == 1_000)
        #expect(viewModel.records(for: .other).count == 1)
    }
}
