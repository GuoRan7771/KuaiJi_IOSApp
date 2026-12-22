//
//  SharedLedgerRegressionTests.swift
//  KuaiJiTests
//

import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import KuaiJi

@MainActor
@Suite("Shared ledger regressions", .serialized)
struct SharedLedgerRegressionTests {
    private let container: ModelContainer
    private let manager: PersistentDataManager

    init() throws {
        let schema = Schema(AppSchema.allModels)
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        manager = PersistentDataManager(modelContext: container.mainContext)
        manager.completeOnboarding(name: "Alice", emoji: "🙂", currency: .eur)
    }

    private func makeLedger() throws -> (me: UUID, friend: UUID, ledger: UUID) {
        manager.addFriend(name: "Bob", emoji: nil, currency: .eur)
        let me = try #require(manager.currentUser).remoteId
        let friend = try #require(manager.allFriends.first).remoteId
        manager.createLedger(name: "Trip", memberIds: [me, friend], currency: .eur)
        return (me, friend, try #require(manager.allLedgers.first).remoteId)
    }

    private func addExpense(_ ids: (me: UUID, friend: UUID, ledger: UUID), participants: [ExpenseParticipantShare]) {
        manager.addExpense(ledgerId: ids.ledger, payerId: ids.me, title: "Dinner", amount: 100, currency: .eur, date: Date(),
                           category: .food, note: "", splitStrategy: .payerAA, includePayer: true, participants: participants)
    }

    @Test("Importing a backup keeps who I am even when a friend was created earlier")
    func importKeepsCurrentUser() throws {
        let ids = try makeLedger()
        try #require(manager.allFriends.first).createdAt = Date(timeIntervalSince1970: 0)
        try container.mainContext.save()
        let snapshot = try #require(manager.exportSnapshot())
        #expect(snapshot.currentUserId == ids.me)
        try manager.importSharedData(snapshot)
        #expect(manager.currentUser?.remoteId == ids.me)
        #expect(manager.allFriends.map(\.remoteId) == [ids.friend])
    }

    @Test("An expense without participants does not hide what the others owe")
    func expenseWithoutParticipants() throws {
        let ids = try makeLedger()
        let everyone = [ids.me, ids.friend].map { ExpenseParticipantShare(userId: $0, shareType: .aa) }
        addExpense(ids, participants: everyone)
        addExpense(ids, participants: [])
        let root = AppRootViewModel()
        root.setDataManager(manager)
        let balances = root.netBalancesViewData(ledgerId: ids.ledger, filters: LedgerFilterState())
        #expect(balances.first { $0.id == ids.me }?.amountMinorUnits == 5_000)
        root.clearLedgerBalances(ledgerId: ids.ledger)
        #expect(root.netBalancesViewData(ledgerId: ids.ledger, filters: LedgerFilterState()).isEmpty)
    }

    @Test("A friend who is still in a ledger cannot be deleted")
    func friendInLedgerIsKept() throws {
        let ids = try makeLedger()
        #expect(manager.ledgerNames(withMember: ids.friend) == ["Trip"])
        manager.deleteFriend(id: ids.friend)
        #expect(manager.allFriends.count == 1)
        manager.deleteLedger(id: ids.ledger)
        manager.deleteFriend(id: ids.friend)
        #expect(manager.allFriends.isEmpty)
    }

    // MARK: - 导入与保存失败

    /// 一份存在磁盘上的完整数据：共享账本一笔支出，个人账本一个账户一笔记录和一个自定义分类。
    @MainActor
    private struct DiskApp {
        let container: ModelContainer
        let manager: PersistentDataManager
        let store: PersonalLedgerStore
        let root = AppRootViewModel()

        /// `readOnly` 时数据库不让写，用来让保存真的失败。
        init(url: URL, readOnly: Bool = false) throws {
            let schema = Schema(AppSchema.allModels)
            container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, allowsSave: !readOnly)])
            SharedLedgerRegressionTests.retained.append(container)
            store = try PersonalLedgerStore(context: container.mainContext, defaultCurrency: .eur)
            manager = PersistentDataManager(modelContext: container.mainContext)
            root.setDataManager(manager)
        }

        func fill() throws {
            manager.completeOnboarding(name: "Alice", emoji: "🙂", currency: .eur)
            manager.addFriend(name: "Bob", emoji: nil, currency: .eur)
            let everyone = [try #require(manager.currentUser).remoteId, try #require(manager.allFriends.first).remoteId]
            manager.createLedger(name: "Trip", memberIds: everyone, currency: .eur)
            #expect(addExpense("Dinner"))
            let account = try store.createAccount(from: PersonalAccountDraft(name: "Wallet", type: .cash, currency: .eur, initialBalance: 100))
            try store.saveCategory(PersonalCategoryInput(name: "Pets", kind: .expense, systemImage: "pawprint", color: .red))
            try store.saveTransaction(PersonalTransactionInput(kind: .expense, accountId: account.remoteId, categoryKey: "food",
                                                              amount: 10, occurredAt: Date()))
            root.loadFromPersistence()
        }

        @discardableResult
        func addExpense(_ title: String) -> Bool {
            guard let me = manager.currentUser?.remoteId, let friend = manager.allFriends.first?.remoteId,
                  let ledger = manager.allLedgers.first?.remoteId else { return false }
            return manager.addExpense(ledgerId: ledger, payerId: me, title: title, amount: 100, currency: .eur, date: Date(),
                                      category: .food, note: "", splitStrategy: .payerAA, includePayer: true,
                                      participants: [me, friend].map { ExpenseParticipantShare(userId: $0, shareType: .aa) })
        }

        func backup() throws -> URL {
            let visibility = FeatureVisibilitySnapshot(showSharedAndFriends: true, showPersonal: true, quickAction: nil)
            return try #require(SettingsScreenModel(root: root).exportFullData(personalStore: store, visibility: visibility))
        }

        /// 数据库里有什么，连同关系是否完整。
        func contents() throws -> [String] {
            let context = container.mainContext
            let ledger = try #require(manager.allLedgers.first)
            let expenses = manager.getLedgerExpenses(ledgerId: ledger.remoteId).map { "\($0.title):\($0.participants.count):\($0.ledger?.name ?? "-")" }.sorted()
            return try ["me \(manager.currentUser?.name ?? "-")", "friends \(manager.allFriends.map(\.name))",
                        "ledgers \(manager.allLedgers.map(\.name))", "expenses \(expenses)",
                        "members \(manager.getLedgerMembers(ledgerId: ledger.remoteId).map(\.name).sorted())",
                        "memberships \(ledger.memberships.count) \(context.fetchCount(FetchDescriptor<Membership>()))",
                        "participants \(context.fetchCount(FetchDescriptor<ExpenseParticipant>()))",
                        "accounts \(store.activeAccounts.map { "\($0.name) \($0.balanceMinorUnits)" })",
                        "categories \(store.customCategories.map(\.name))",
                        "transactions \(context.fetchCount(FetchDescriptor<PersonalTransaction>()))",
                        "preferences \(context.fetchCount(FetchDescriptor<PersonalPreferences>()))"]
        }

        func importBackup(_ url: URL) throws {
            _ = try SettingsScreenModel(root: root).importFullData(from: url, personalStore: store)
        }
    }

    private static var retained: [ModelContainer] = []

    private func diskURL() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("KuaiJiTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("test.store")
    }

    @Test("Restoring a backup over the same data replaces it without losing or duplicating anything")
    func importReplacesData() throws {
        let url = try diskURL()
        let app = try DiskApp(url: url)
        try app.fill()
        let before = try app.contents()
        let backup = try app.backup()
        app.addExpense("After backup")
        #expect(try app.contents() != before)

        try app.importBackup(backup)
        #expect(try app.contents() == before)
        // 重新打开数据库再看一遍，确认是真的存下来了
        #expect(try DiskApp(url: url).contents() == before)
    }

    @Test("A failed import keeps the old data")
    func failedImportKeepsData() throws {
        let url = try diskURL()
        let app = try DiskApp(url: url)
        try app.fill()
        let backup = try app.backup()
        app.addExpense("After backup")
        let before = try app.contents()
        let me = UserDefaults.standard.string(forKey: "currentUserRemoteId")

        // 写到一半出错
        struct Interrupted: Error {}
        let shared = try #require(app.manager.exportSnapshot())
        #expect(throws: Interrupted.self) { try app.manager.importSharedData(shared) { throw Interrupted() } }
        #expect(try app.contents() == before)

        // 坏文件、没有用户的备份
        let broken = url.deletingLastPathComponent().appendingPathComponent("broken.json")
        try Data(try Data(contentsOf: backup).dropLast(200)).write(to: broken)
        #expect(throws: (any Error).self) { try app.importBackup(broken) }
        let empty = ExportData(version: "1.0", exportDate: Date(), currentUserId: UUID(), hasCompletedOnboarding: true, users: [], ledgers: [])
        #expect(throws: BackupImportError.noUsers) { try app.manager.importSharedData(empty) }
        #expect(try app.contents() == before)

        // 最后一步存不进去
        let locked = try DiskApp(url: url, readOnly: true)
        #expect(throws: (any Error).self) { try locked.importBackup(backup) }
        #expect(try locked.contents() == before)
        #expect(try DiskApp(url: url).contents() == before)
        #expect(UserDefaults.standard.string(forKey: "currentUserRemoteId") == me)
    }

    @Test("A change that could not be saved is undone and reported")
    func saveFailureIsReported() throws {
        let url = try diskURL()
        try DiskApp(url: url).fill()
        let app = try DiskApp(url: url, readOnly: true)
        let before = try app.contents()
        let friend = try #require(app.manager.allFriends.first)
        let ledger = try #require(app.manager.allLedgers.first)
        var reports = 0
        let observer = NotificationCenter.default.addObserver(forName: .persistentDataSaveFailed, object: nil, queue: nil) { _ in reports += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }

        let changes: [(String, () -> Bool)] = [
            ("add expense", { app.addExpense("Lost") }),
            ("rename friend", { app.root.updateFriend(id: friend.remoteId, name: "Robert", currency: .usd) }),
            ("add friend", { app.root.addFriend(named: "Carol", currency: .eur) }),
            ("scan friend", { app.manager.addFriendFromQRCode(userId: "dave", name: "Dave", emoji: nil, currency: .eur) != .failed }),
            ("create ledger", { app.root.createLedger(name: "Home", memberIds: [app.root.currentUser.id, friend.remoteId], currency: .eur) }),
            ("settle up", { app.manager.clearLedgerBalances(ledgerId: ledger.remoteId) }),
            ("edit profile", { app.root.updateUserProfile(name: "Alicia", emoji: "🙂", currency: .eur) }),
            ("delete ledger", { app.manager.deleteLedger(id: ledger.remoteId) }),
            ("clear shared data", { app.manager.clearAllData() }),
            ("erase everything", { app.manager.eraseAbsolutelyAllDataAndPreferences() })
        ]
        for (index, change) in changes.enumerated() {
            #expect(!change.1(), "\(change.0)")
            #expect(reports == index + 1, "\(change.0)")
            #expect(try app.contents() == before, "\(change.0)")
        }
        #expect(app.root.ledgerInfos.values.first?.expenses.count == 1)

        // 同步的失败写在同步结果里，不另外弹提示
        let member = { (id: UUID, user: String, name: String) in
            SyncUserProfile(userId: user, remoteId: id, name: name, avatarEmoji: nil, currency: .eur)
        }
        let me = try #require(app.manager.currentUser)
        let package = SyncPackage(senderUserId: "erin", senderName: "Erin", senderAvatarEmoji: nil, senderCurrency: .eur, timestamp: Date(),
                                  ledgers: [SyncLedger(ledgerId: UUID(), ledgerName: "Flat", currency: .eur, createdAt: Date(), updatedAt: Date(),
                                                       expenses: [], members: [member(me.remoteId, me.userId, "Alice"), member(UUID(), "erin", "Erin")])])
        #expect(SyncEngine.mergeSyncData(package, into: app.manager, currentUserId: me.userId).saveFailed)
        #expect(reports == changes.count)
        #expect(try app.contents() == before)
    }

    // MARK: - 个人账本保存失败

    /// 个人账本里的每一条内容，用来确认失败后和原来一模一样。
    private func personalContents(_ store: PersonalLedgerStore) throws -> [String] {
        let context = store.context
        let prefs = store.getPreferences()
        return try context.fetch(FetchDescriptor<PersonalAccount>()).map { "account \($0.name) \($0.balanceMinorUnits) \($0.status) \($0.sortIndex)" }.sorted()
            + context.fetch(FetchDescriptor<PersonalTransaction>()).map { "record \($0.kind) \($0.categoryKey) \($0.amountMinorUnits) \($0.note)" }.sorted()
            + context.fetch(FetchDescriptor<AccountTransfer>()).map { "transfer \($0.amountFromMinorUnits) \($0.feeMinorUnits ?? 0) \($0.note)" }.sorted()
            + context.fetch(FetchDescriptor<PersonalRecordTemplate>()).map { "template \($0.name) \($0.categoryKey) \($0.sortIndex)" }.sorted()
            + context.fetch(FetchDescriptor<PersonalCategoryDefinition>()).map { "category \($0.name)" }.sorted()
            + ["cached \(store.activeAccounts.map(\.name)) \(store.archivedAccounts.map(\.name)) \(store.recordTemplates.map(\.name)) \(store.customCategories.map(\.name))",
               "preferences \(prefs.primaryDisplayCurrency) \(prefs.lastUsedCategoryKey ?? "-") \(prefs.fxRates) \(prefs.hiddenSystemCategoryKeys ?? [])",
               "pending \(context.hasChanges)"]
    }

    private func fillPersonal(_ store: PersonalLedgerStore) throws {
        let savings = try store.createAccount(from: PersonalAccountDraft(name: "Savings", type: .bankCard, currency: .usd, initialBalance: 50))
        let wallet = try #require(store.activeAccounts.first { $0.name == "Wallet" })
        let pets = try #require(store.customCategories.first).key
        try store.saveTransaction(PersonalTransactionInput(kind: .expense, accountId: wallet.remoteId, categoryKey: pets, amount: 5, occurredAt: Date()))
        try store.saveTransfer(PersonalTransferInput(fromAccountId: wallet.remoteId, toAccountId: savings.remoteId, amountFrom: 20, fxRate: 2,
                                                     occurredAt: Date(), note: "Move", feeAmount: 1, feeSide: .from))
        for name in ["Rent", "Coffee"] {
            try store.saveTemplate(PersonalRecordTemplateInput(name: name, categoryKey: pets))
        }
    }

    @Test("A personal change that could not be saved is undone completely")
    func personalSaveFailureIsUndone() async throws {
        let url = try diskURL()
        let writable = try DiskApp(url: url)
        try writable.fill()
        try fillPersonal(writable.store)
        let store = try DiskApp(url: url, readOnly: true).store
        let before = try personalContents(store)
        let wallet = try #require(store.activeAccounts.first { $0.name == "Wallet" }).remoteId
        let savings = try #require(store.activeAccounts.first { $0.name == "Savings" }).remoteId
        let category = try #require(store.customCategories.first).remoteId
        let templates = store.recordTemplates.map(\.remoteId)
        let record = try #require(try store.records(filter: PersonalRecordFilter()).first { $0.kind == .expense }).remoteId
        let transfer = try #require(try store.transfers(in: nil).first).remoteId

        let changes: [(String, () throws -> Void)] = [
            ("add record", { try store.saveTransaction(PersonalTransactionInput(kind: .income, accountId: wallet, categoryKey: "salary", amount: 9, occurredAt: Date())) }),
            ("edit record", { try store.saveTransaction(PersonalTransactionInput(id: record, kind: .income, accountId: savings, categoryKey: "salary", amount: 9, occurredAt: Date())) }),
            ("delete record", { try store.deleteTransactions(ids: [record]) }),
            ("delete record and transfer", { try store.deleteTransactionsOrTransfers(ids: [record, transfer]) }),
            ("add transfer", { try store.saveTransfer(PersonalTransferInput(fromAccountId: savings, toAccountId: wallet, amountFrom: 3, fxRate: 1, occurredAt: Date())) }),
            ("edit transfer", { try store.saveTransfer(PersonalTransferInput(id: transfer, fromAccountId: savings, toAccountId: wallet, amountFrom: 3, fxRate: 1, occurredAt: Date())) }),
            ("delete transfer", { try store.deleteTransfer(id: transfer) }),
            ("add account", { _ = try store.createAccount(from: PersonalAccountDraft(name: "New", type: .cash)) }),
            ("edit account", { try store.updateAccount(from: PersonalAccountDraft(id: wallet, name: "Renamed", type: .cash, initialBalance: 1)) }),
            ("archive account", { try store.archiveAccount(id: wallet) }),
            ("delete account", { try store.deleteAccount(id: wallet) }),
            ("reorder accounts", { try store.reorderAccounts(idsInDisplayOrder: [savings, wallet]) }),
            ("add template", { try store.saveTemplate(PersonalRecordTemplateInput(name: "New", categoryKey: "food")) }),
            ("delete template", { try store.deleteTemplate(id: templates[0]) }),
            ("reorder templates", { try store.reorderTemplates(idsInDisplayOrder: templates.reversed()) }),
            ("add category", { try store.saveCategory(PersonalCategoryInput(name: "New", kind: .expense, systemImage: "tag", color: .red)) }),
            ("delete category", { try store.deleteCategory(id: category, reassigningTo: "food") }),
            ("hide category", { try store.setSystemCategoryHidden(true, for: "food") }),
            ("change currency", { try store.updatePreferences { $0.primaryDisplayCurrency = .jpy } }),
            ("remember rate", { try store.rememberExchangeRate(7, from: .usd, to: .eur) }),
            ("clear everything", { try store.clearAllPersonalData() })
        ]
        for change in changes {
            do {
                try change.1()
                Issue.record("\(change.0) should have failed")
            } catch PersonalLedgerError.saveFailed {
            } catch {
                Issue.record("\(change.0): \(error)")
            }
            #expect(try personalContents(store) == before, "\(change.0)")
        }

        // 表单里连按两次保存：两次都提示失败，什么也没留下
        let form = PersonalRecordFormViewModel(store: store)
        form.selectAccount(wallet)
        form.amountText = "12"
        for _ in 0..<2 {
            form.errorMessage = nil
            #expect(await form.submit() == false)
            #expect(form.errorMessage == L.saveErrorMessage.localized)
            #expect(try personalContents(store) == before)
        }
        #expect(try personalContents(DiskApp(url: url).store) == before)
    }

    @Test("Retrying after a failure records the entry once, together with its fee and rate")
    func personalRetryRecordsOnce() async throws {
        let app = try DiskApp(url: try diskURL())
        try app.fill()
        try fillPersonal(app.store)
        let store = app.store
        let before = try personalContents(store)
        let wallet = try #require(store.activeAccounts.first { $0.name == "Wallet" })
        let balance = wallet.balanceMinorUnits
        let input = PersonalTransactionInput(kind: .expense, accountId: wallet.remoteId, categoryKey: "food", amount: 12, occurredAt: Date(), note: "Retry")

        // 几步操作做到一半出错：前面已完成的步骤也要撤回
        struct Interrupted: Error {}
        #expect(throws: Interrupted.self) {
            try store.write {
                try store.saveTransaction(input)
                throw Interrupted()
            }
        }
        #expect(try personalContents(store) == before)
        try store.saveTransaction(input)
        #expect(try store.records(filter: PersonalRecordFilter()).filter { $0.note == "Retry" }.count == 1)
        #expect(store.account(with: wallet.remoteId)?.balanceMinorUnits == balance - 1_200)

        // 外币记录：记录、手续费和汇率一起存下
        let form = PersonalRecordFormViewModel(store: store)
        form.selectAccount(wallet.remoteId)
        form.selectAmountCurrency(.gbp)
        form.amountText = "10"
        form.fxRateText = "2"
        form.feeText = "1"
        form.note = "Abroad"
        #expect(await form.submit())
        #expect(await form.submit() == false)
        let added = try store.records(filter: PersonalRecordFilter()).filter { $0.note.hasPrefix("Abroad") }
        #expect(added.map(\.amountMinorUnits).sorted() == [100, 2_000])
        #expect(store.account(with: wallet.remoteId)?.balanceMinorUnits == balance - 1_200 - 2_100)
        #expect(store.exchangeRate(from: .gbp, to: .eur) == 2)
        #expect(store.safeLastUsedCategoryKey() == form.categoryKey)
        #expect(!store.context.hasChanges)
    }
}
