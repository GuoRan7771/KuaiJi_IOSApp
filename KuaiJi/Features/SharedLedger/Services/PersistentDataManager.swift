//
//  PersistentDataManager.swift
//  KuaiJi
//
//  持久化数据管理器
//

import Foundation
import SwiftData
import Combine

extension Notification.Name {
    static let persistentDataDidChange = Notification.Name("kuaji.persistentDataDidChange")
    /// 共享账本的改动没有存进数据库；app 根视图收到后弹出提示。
    static let persistentDataSaveFailed = Notification.Name("kuaji.persistentDataSaveFailed")
}

@MainActor
class PersistentDataManager: ObservableObject {
    let modelContext: ModelContext
    
    @Published var currentUser: UserProfile?
    @Published var allLedgers: [Ledger] = []
    @Published var allFriends: [UserProfile] = []
    /// Incremented after each loadData so observers can reliably refresh UI (e.g., outstanding totals)
    @Published private(set) var dataRevision: Int = 0
    
    // 用于标识是否已完成首次设置的 UserDefaults key
    private let hasCompletedOnboardingKey = "hasCompletedOnboarding"
    /// 「我」是哪一位用户。导入的备份里朋友可能比自己创建得更早，不能靠先后顺序猜。
    private let currentUserIdKey = "currentUserRemoteId"
    /// 批量写入同步支出时推迟逐条 save/loadData，结束后统一处理一次
    private var syncBatchDepth = 0
    private var hasPendingSyncBatchChanges = false
    private var didFailInSyncBatch = false
    
    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        loadData()
    }
    
    // MARK: - 保存

    /// 存进数据库。失败时撤回这次改动、提示用户并返回 false：界面不能当作已经记上了。
    private func save(alertsOnFailure: Bool = true) -> Bool {
        do {
            try modelContext.save()
            return true
        } catch {
            debugLog("❌ 共享账本保存失败:", error)
            modelContext.rollback()
            if syncBatchDepth > 0 {
                // 同步的结果由同步页统一显示
                didFailInSyncBatch = true
            } else if alertsOnFailure {
                reportSaveFailure()
            }
            return false
        }
    }

    private func saveAndReload(alertsOnFailure: Bool = true) -> Bool {
        let saved = save(alertsOnFailure: alertsOnFailure)
        loadData()
        return saved
    }

    func reportSaveFailure() {
        NotificationCenter.default.post(name: .persistentDataSaveFailed, object: nil)
    }

    // MARK: - 查询与删除

    private func first<T: PersistentModel>(_ predicate: Predicate<T>) -> T? {
        (try? modelContext.fetch(FetchDescriptor(predicate: predicate)))?.first
    }

    private func deleteAll<T: PersistentModel>(_ type: T.Type, where predicate: Predicate<T>? = nil) throws {
        for item in try modelContext.fetch(FetchDescriptor<T>(predicate: predicate)) {
            modelContext.delete(item)
        }
    }

    // MARK: - 首次设置检查
    
    /// 检查是否已完成首次设置
    func hasCompletedOnboarding() -> Bool {
        return UserDefaults.standard.bool(forKey: hasCompletedOnboardingKey)
    }
    
    /// 完成首次设置，创建当前用户
    @discardableResult
    func completeOnboarding(name: String, emoji: String, currency: CurrencyCode) -> Bool {
        // 删除可能存在的旧用户（以防万一）
        try? deleteAll(UserProfile.self)
        
        // 创建新用户，生成唯一的用户ID
        let createdAt = Date()
        let userId = UserProfile.generateUserId(name: name, createdAt: createdAt)
        let localeIdentifier = LocaleManager.preferredLocaleIdentifier ?? Locale.current.identifier
        let newUser = UserProfile(
            userId: userId,
            name: name,
            avatarEmoji: emoji,
            localeIdentifier: localeIdentifier,
            currency: currency,
            createdAt: createdAt,
            updatedAt: createdAt
        )
        modelContext.insert(newUser)
        guard save() else { return false }
        currentUser = newUser
        UserDefaults.standard.set(newUser.remoteId.uuidString, forKey: currentUserIdKey)
        
        // 标记已完成设置
        UserDefaults.standard.set(true, forKey: hasCompletedOnboardingKey)
        return true
    }
    
    // MARK: - 加载数据
    
    func loadData() {
        // 如果未完成首次设置，不加载用户数据
        guard hasCompletedOnboarding() else {
            currentUser = nil
            allLedgers = []
            allFriends = []
            return
        }
        
        // 加载当前用户；旧版本没有存过标识，用第一个创建的用户
        let userDescriptor = FetchDescriptor<UserProfile>(
            sortBy: [SortDescriptor(\.createdAt, order: .forward)]
        )
        
        let storedId = UserDefaults.standard.string(forKey: currentUserIdKey).flatMap(UUID.init(uuidString:))
        if let users = try? modelContext.fetch(userDescriptor),
           let user = users.first(where: { $0.remoteId == storedId }) ?? users.first {
            currentUser = user
            
            // 加载所有朋友（除了当前用户）
            let currentUserId = user.remoteId
            let friendDescriptor = FetchDescriptor<UserProfile>(
                predicate: #Predicate { friend in
                    friend.remoteId != currentUserId
                },
                sortBy: [SortDescriptor(\.name)]
            )
            allFriends = (try? modelContext.fetch(friendDescriptor)) ?? []
        } else {
            currentUser = nil
            allFriends = []
        }
        
        // 加载所有账本
        let ledgerDescriptor = FetchDescriptor<Ledger>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        allLedgers = (try? modelContext.fetch(ledgerDescriptor)) ?? []

        // Bump revision so UI layers can reliably pick up data refreshes
        dataRevision &+= 1

        // 通知观察者数据已更新，用于刷新 UI（包括归档账本待结算）
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .persistentDataDidChange, object: nil)
        }
    }
    
    // MARK: - 朋友管理
    
    /// 添加朋友（手动输入）
    @discardableResult
    func addFriend(name: String, emoji: String?, currency: CurrencyCode) -> Bool {
        // 手动添加时生成userId
        let createdAt = Date()
        return insertFriend(userId: UserProfile.generateUserId(name: name, createdAt: createdAt),
                            name: name, emoji: emoji, currency: currency, createdAt: createdAt)
    }

    private func insertFriend(userId: String, name: String, emoji: String?, currency: CurrencyCode, createdAt: Date) -> Bool {
        let localeIdentifier = currentUser?.localeIdentifier ?? LocaleManager.preferredLocaleIdentifier ?? Locale.current.identifier
        let friend = UserProfile(
            userId: userId,
            name: name,
            avatarEmoji: emoji,
            localeIdentifier: localeIdentifier,
            currency: currency,
            createdAt: createdAt,
            updatedAt: createdAt
        )
        modelContext.insert(friend)
        return saveAndReload()
    }
    
    /// 添加朋友（通过二维码扫描）
    /// 如果朋友已存在，则更新其最新信息（昵称、头像、货币）
    func addFriendFromQRCode(userId: String, name: String, emoji: String?, currency: CurrencyCode) -> QRCodeFriendResult {
        // 检查是否是自己
        if let currentUser = currentUser, currentUser.userId == userId {
            return .isCurrentUser
        }
        
        // 检查是否已存在
        if let existingFriend = first(#Predicate<UserProfile> { $0.userId == userId }) {
            // 朋友已存在，更新其最新信息
            existingFriend.name = name
            existingFriend.avatarEmoji = emoji
            existingFriend.currency = currency
            existingFriend.updatedAt = Date()
            
            return saveAndReload() ? .saved : .failed
        }
        
        // 朋友不存在，添加新朋友
        return insertFriend(userId: userId, name: name, emoji: emoji, currency: currency, createdAt: Date()) ? .saved : .failed
    }
    
    @discardableResult
    func updateFriend(id: UUID, name: String, emoji: String?, currency: CurrencyCode) -> Bool {
        guard let friend = first(#Predicate<UserProfile> { $0.remoteId == id }) else { return true }
        friend.name = name
        friend.avatarEmoji = emoji
        friend.currency = currency
        friend.updatedAt = Date()
        return saveAndReload()
    }
    
    /// 这位朋友参与的账本。还在账本里的朋友不能删，否则历史账目里会变成「未知成员」。
    func ledgerNames(withMember id: UUID) -> [String] {
        let memberships = (try? modelContext.fetch(FetchDescriptor<Membership>(predicate: #Predicate { $0.userId == id }))) ?? []
        return memberships.compactMap { $0.ledger?.name }
    }

    @discardableResult
    func deleteFriend(id: UUID) -> Bool {
        guard ledgerNames(withMember: id).isEmpty,
              let friend = first(#Predicate<UserProfile> { $0.remoteId == id }) else { return true }
        modelContext.delete(friend)
        return saveAndReload()
    }
    
    // MARK: - 账本管理
    
    private func ledgerSettings(currency: CurrencyCode) -> LedgerSettings {
        LedgerSettings(defaultCurrency: currency, defaultLocale: "zh_CN", includePayerInAA: true)
    }

    @discardableResult
    func createLedger(name: String, memberIds: [UUID], currency: CurrencyCode) -> Bool {
        guard let currentUser = currentUser else { return true }
        
        let ledger = Ledger(
            name: name,
            ownerId: currentUser.remoteId,
            currency: currency,
            settings: ledgerSettings(currency: currency)
        )
        
        modelContext.insert(ledger)
        
        // 创建成员关系
        for memberId in memberIds {
            let membership = Membership(
                userId: memberId,
                role: memberId == currentUser.remoteId ? .owner : .editor,
                ledger: ledger
            )
            modelContext.insert(membership)
        }
        
        return saveAndReload()
    }
    
    @discardableResult
    func deleteLedger(id: UUID) -> Bool {
        guard let ledger = first(#Predicate<Ledger> { $0.remoteId == id }) else { return true }
        modelContext.delete(ledger)
        return saveAndReload()
    }
    
    // MARK: - 支出管理
    
    /// `alertsOnFailure` 为 false 时不弹通用提示，由调用方自己说明。
    @discardableResult
    func addExpense(
        ledgerId: UUID,
        payerId: UUID,
        title: String,
        amount: Decimal,
        currency: CurrencyCode,
        date: Date,
        category: ExpenseCategory,
        note: String,
        splitStrategy: SplitStrategy,
        includePayer: Bool,
        participants: [ExpenseParticipantShare],
        alertsOnFailure: Bool = true
    ) -> Bool {
        guard let ledger = first(#Predicate<Ledger> { $0.remoteId == ledgerId }) else {
            if alertsOnFailure { reportSaveFailure() }
            return false
        }
        
        let amountMinor = SettlementMath.minorUnits(from: amount, scale: 2)
        
        let expense = Expense(
            ledgerId: ledgerId,
            payerId: payerId,
            title: title,
            amountMinorUnits: amountMinor,
            currency: currency,
            date: date,
            note: note,
            category: category,
            metadata: ExpenseMetadata(includePayer: includePayer),
            splitStrategy: splitStrategy,
            ledger: ledger
        )
        
        modelContext.insert(expense)
        
        insertParticipants(participants, into: expense)
        
        ledger.updatedAt = Date()
        return saveAndReload(alertsOnFailure: alertsOnFailure)
    }
    
    private func insertParticipants(_ participants: [ExpenseParticipantShare], into expense: Expense) {
        for participant in participants {
            modelContext.insert(ExpenseParticipant(
                expenseId: expense.remoteId,
                userId: participant.userId,
                shareType: participant.shareType,
                shareValue: participant.shareValue,
                expense: expense
            ))
        }
    }

    // MARK: - 删除支出
    
    @discardableResult
    func deleteExpense(expenseId: UUID) -> Bool {
        guard let expense = first(#Predicate<Expense> { $0.remoteId == expenseId }) else { return true }
        
        // 删除支出（级联删除会自动删除关联的参与者记录）
        modelContext.delete(expense)
        
        // 更新账本的更新时间
        if let ledger = expense.ledger {
            ledger.updatedAt = Date()
        }
        
        return saveAndReload()
    }
    
    // MARK: - 一键清账
    
    @discardableResult
    func clearLedgerBalances(ledgerId: UUID) -> Bool {
        // 1. 获取账本信息
        guard let ledger = first(#Predicate<Ledger> { $0.remoteId == ledgerId }) else { return true }
        
        // 2. 获取账本的所有支出
        let expenseDescriptor = FetchDescriptor<Expense>(
            predicate: #Predicate<Expense> { expense in
                expense.ledgerId == ledgerId
            }
        )
        
        guard let expenses = try? modelContext.fetch(expenseDescriptor) else { return true }
        
        // 3. 将支出转换为 ExpenseInput 格式
        let expenseInputs: [ExpenseInput] = expenses.compactMap { expense in
            let expenseId = expense.remoteId  // 捕获到局部变量
            let participantDescriptor = FetchDescriptor<ExpenseParticipant>(
                predicate: #Predicate<ExpenseParticipant> { participant in
                    participant.expenseId == expenseId
                }
            )
            
            guard let participants = try? modelContext.fetch(participantDescriptor) else { return nil }
            
            // 没有参与者的支出不影响谁欠谁；留着会让整本账都算不出来
            guard !participants.isEmpty else { return nil }
            
            return ExpenseInput(expense, participants: participants)
        }
        
        // 4. 计算净额
        guard let netBalances = try? SettlementCalculator.computeNetBalances(
            ledgerCurrency: ledger.currency,
            expenses: expenseInputs,
            settings: ledgerSettings(currency: ledger.currency)
        ) else { return true }
        
        // 5. 生成转账方案
        let transferPlan = TransferPlanner.greedyMinTransfers(from: netBalances)
        
        // 6. 获取用户信息用于生成标题
        let userDescriptor = FetchDescriptor<UserProfile>()
        let allUsers = (try? modelContext.fetch(userDescriptor)) ?? []
        let userLookup = Dictionary(uniqueKeysWithValues: allUsers.map { ($0.remoteId, $0) })
        
        // 7. 将每笔转账作为支出记录添加到账本
        let now = Date()
        for transfer in transferPlan.transfers {
            let fromUser = userLookup[transfer.from]
            let toUser = userLookup[transfer.to]
            let fromName = fromUser?.name ?? L.defaultUnknown.localized
            let toName = toUser?.name ?? L.defaultUnknown.localized
            let title = String(format: L.defaultClearBalanceTransfer.localized, fromName, toName)
            
            // 创建支出记录：from 付款，to 承担
            // 这样会导致：from 的付款增加，to 的应付增加，从而修正净额
            let settlementExpense = Expense(
                ledgerId: ledgerId,
                payerId: transfer.from,  // 付款人
                title: title,
                amountMinorUnits: transfer.amountMinorUnits,
                currency: ledger.currency,
                date: now,
                note: L.defaultClearBalanceNote.localized,
                category: .other,
                metadata: ExpenseMetadata(includePayer: false),
                splitStrategy: .actorAA,  // 收款人独自承担
                ledger: ledger,
                isSettlement: true  // 标记为清账记录
            )
            
            modelContext.insert(settlementExpense)
            
            // 添加参与者：只有 to，使用 AA 方式独自承担这笔金额
            let participant = ExpenseParticipant(
                expenseId: settlementExpense.remoteId,
                userId: transfer.to,  // 收款人承担
                shareType: .aa,  // 使用 AA 类型，让 to 承担这笔金额
                shareValue: nil,
                expense: settlementExpense
            )
            
            modelContext.insert(participant)
        }
        
        // 8. 更新账本的更新时间
        ledger.updatedAt = Date()
        
        return saveAndReload()
    }
    
    // MARK: - 获取账本成员
    
    func getLedgerMembers(ledgerId: UUID) -> [UserProfile] {
        let descriptor = FetchDescriptor<Membership>(
            predicate: #Predicate<Membership> { membership in
                membership.ledger?.remoteId == ledgerId
            }
        )
        
        guard let memberships = try? modelContext.fetch(descriptor) else { return [] }
        
        let userIds = memberships.map { $0.userId }
        
        let userDescriptor = FetchDescriptor<UserProfile>(
            predicate: #Predicate<UserProfile> { user in
                userIds.contains(user.remoteId)
            }
        )
        
        return (try? modelContext.fetch(userDescriptor)) ?? []
    }
    
    // MARK: - 更新用户信息
    
    @discardableResult
    func updateUserProfile(name: String, emoji: String, currency: CurrencyCode) -> Bool {
        guard let user = currentUser else { return true }
        
        user.name = name
        user.avatarEmoji = emoji
        user.currency = currency
        user.updatedAt = Date()
        
        return saveAndReload()
    }
    
    // MARK: - 数据同步辅助方法
    
    func getLedgerExpenses(ledgerId: UUID) -> [Expense] {
        let ledgerId = ledgerId
        let descriptor = FetchDescriptor<Expense>(
            predicate: #Predicate<Expense> { expense in
                expense.ledgerId == ledgerId
            }
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }
    
    /// 一次性取出全部参与者并按 expenseId 分组（保持数据库返回顺序），供批量刷新/同步使用
    func participantsGroupedByExpense() -> [UUID: [ExpenseParticipant]] {
        let all = (try? modelContext.fetch(FetchDescriptor<ExpenseParticipant>())) ?? []
        return Dictionary(grouping: all, by: { $0.expenseId })
    }

    /// 本地所有支出的 remoteId，用于同步时一次性判断哪些支出已存在
    func allExpenseIds() -> Set<UUID> {
        let all = (try? modelContext.fetch(FetchDescriptor<Expense>())) ?? []
        return Set(all.map { $0.remoteId })
    }

    /// 在批量块内调用 addExpenseFromSync 时不再逐条保存和刷新，块结束后统一保存并刷新一次。
    /// 朋友、账本的增改仍会立即保存并刷新，同步合并依赖它们的最新状态。
    /// 其中任何一次保存失败就返回 false；没存上的内容下次同步会补上。
    @discardableResult
    func performSyncBatch(_ updates: () -> Void) -> Bool {
        syncBatchDepth += 1
        updates()
        if hasPendingSyncBatchChanges {
            hasPendingSyncBatchChanges = false
            _ = saveAndReload()
        }
        syncBatchDepth -= 1
        defer { didFailInSyncBatch = false }
        return !didFailInSyncBatch
    }

    func createLedgerFromSync(
        ledgerId: UUID,
        name: String,
        memberIds: [UUID],
        currency: CurrencyCode,
        createdAt: Date,
        updatedAt: Date
    ) {
        let ledger = Ledger(
            remoteId: ledgerId,
            name: name,
            ownerId: memberIds.first ?? UUID(),
            currency: currency,
            createdAt: createdAt,
            updatedAt: updatedAt,
            settings: LedgerSettings(defaultCurrency: currency)
        )
        modelContext.insert(ledger)
        
        // 获取所有用户（包括当前用户和朋友）
        let userDescriptor = FetchDescriptor<UserProfile>()
        let allUsers = (try? modelContext.fetch(userDescriptor)) ?? []
        
        // 创建成员关系，并关联到对应的UserProfile
        for memberId in memberIds {
            // 查找对应的UserProfile
            let userProfile = allUsers.first { $0.remoteId == memberId }
            
            let membership = Membership(
                userId: memberId,
                role: memberId == memberIds.first ? .owner : .editor,
                ledger: ledger,
                user: userProfile  // 关联UserProfile
            )
            modelContext.insert(membership)
        }
        
        _ = saveAndReload()
    }
    
    func addExpenseFromSync(
        expenseId: UUID,
        ledgerId: UUID,
        payerId: UUID,
        title: String,
        amount: Decimal,
        currency: CurrencyCode,
        date: Date,
        category: ExpenseCategory,
        note: String,
        splitStrategy: SplitStrategy,
        includePayer: Bool,
        participants: [ExpenseParticipantShare],
        isSettlement: Bool,
        createdAt: Date,
        updatedAt: Date
    ) {
        let ledgerId = ledgerId
        guard let ledger = first(#Predicate<Ledger> { $0.remoteId == ledgerId }) else { return }
        
        let amountMinor = SettlementMath.minorUnits(from: amount, scale: 2)
        
        // 使用同步数据推进账本更新时间，确保归档账本也能检测到外部更新
        ledger.updatedAt = max(ledger.updatedAt, updatedAt)
        
        let expense = Expense(
            remoteId: expenseId,
            ledgerId: ledgerId,
            payerId: payerId,
            title: title,
            amountMinorUnits: amountMinor,
            currency: currency,
            date: date,
            note: note,
            category: category,
            createdAt: createdAt,
            updatedAt: updatedAt,
            metadata: ExpenseMetadata(includePayer: includePayer),
            splitStrategy: splitStrategy,
            ledger: ledger,
            isSettlement: isSettlement
        )
        
        modelContext.insert(expense)
        
        insertParticipants(participants, into: expense)
        
        if syncBatchDepth > 0 {
            hasPendingSyncBatchChanges = true
            return
        }
        _ = saveAndReload()
    }
    
    // MARK: - 清除所有数据
    
    @discardableResult
    func clearAllData() -> Bool {
        let ownerId = currentUser?.remoteId
        // 删除所有账本（级联删除会处理相关数据）
        try? deleteAll(Ledger.self)
        
        // 删除所有朋友信息（保留当前用户资料）
        if let ownerId {
            try? deleteAll(UserProfile.self, where: #Predicate { $0.remoteId != ownerId })
        }
        
        return saveAndReload()
    }
    
    // MARK: - 数据导出/导入
    
    func exportSnapshot() -> ExportData? {
        guard let currentUser = currentUser else { return nil }

        let allUsersDescriptor = FetchDescriptor<UserProfile>()
        let allLedgersDescriptor = FetchDescriptor<Ledger>()

        guard let users = try? modelContext.fetch(allUsersDescriptor),
              let ledgers = try? modelContext.fetch(allLedgersDescriptor) else {
            return nil
        }

        return ExportData(
            version: "1.0",
            exportDate: Date(),
            currentUserId: currentUser.remoteId,
            hasCompletedOnboarding: hasCompletedOnboarding(),
            users: users.map { ExportUserProfile(from: $0) },
            ledgers: ledgers.map { ExportLedger(from: $0) }
        )
    }

    /// 用备份替换现有数据。旧数据的删除和新数据的写入一次存完：中途任何一步失败都会整体撤回，旧数据原样保留。
    /// `alongside` 用来在同一次保存里写入备份的其他部分（个人账本），里面不要自己保存。
    func importSharedData(_ importData: ExportData, alongside: () throws -> Void = {}) throws {
        do {
            guard !importData.users.isEmpty else { throw BackupImportError.noUsers }
            try deleteAllRecords()
            insertSharedData(importData)
            try alongside()
            try modelContext.save()
        } catch {
            debugLog("❌ 导入失败，已撤回:", error)
            modelContext.rollback()
            loadData()
            throw error
        }

        if importData.users.contains(where: { $0.remoteId == importData.currentUserId }) {
            UserDefaults.standard.set(importData.currentUserId.uuidString, forKey: currentUserIdKey)
        }
        if importData.hasCompletedOnboarding {
            UserDefaults.standard.set(true, forKey: hasCompletedOnboardingKey)
        }
        loadData()
    }

    private func insertSharedData(_ importData: ExportData) {
        var userMapping: [UUID: UserProfile] = [:]
        for exportUser in importData.users {
            let user = UserProfile(
                remoteId: exportUser.remoteId,
                userId: exportUser.userId,
                name: exportUser.name,
                avatarEmoji: exportUser.avatarEmoji,
                localeIdentifier: exportUser.localeIdentifier,
                currency: exportUser.currency,
                createdAt: exportUser.createdAt,
                updatedAt: exportUser.updatedAt
            )
            modelContext.insert(user)
            userMapping[exportUser.remoteId] = user
        }

        for exportLedger in importData.ledgers {
            let ledger = Ledger(
                remoteId: exportLedger.remoteId,
                name: exportLedger.name,
                ownerId: exportLedger.ownerId,
                currency: exportLedger.currency,
                createdAt: exportLedger.createdAt,
                updatedAt: exportLedger.updatedAt,
                settings: exportLedger.settings
            )
            modelContext.insert(ledger)

            for exportMembership in exportLedger.memberships {
                let membership = Membership(
                    remoteId: exportMembership.remoteId,
                    userId: exportMembership.userId,
                    role: exportMembership.role,
                    joinedAt: exportMembership.joinedAt,
                    ledger: ledger,
                    user: userMapping[exportMembership.userId]
                )
                modelContext.insert(membership)
            }

            for exportExpense in exportLedger.expenses {
                let expense = Expense(
                    remoteId: exportExpense.remoteId,
                    ledgerId: exportExpense.ledgerId,
                    payerId: exportExpense.payerId,
                    title: exportExpense.title,
                    amountMinorUnits: exportExpense.amountMinorUnits,
                    currency: exportExpense.currency,
                    date: exportExpense.date,
                    note: exportExpense.note,
                    category: exportExpense.category,
                    createdAt: exportExpense.createdAt,
                    updatedAt: exportExpense.updatedAt,
                    metadata: exportExpense.metadata,
                    splitStrategy: exportExpense.splitStrategy,
                    ledger: ledger,
                    isSettlement: exportExpense.isSettlement ?? false
                )
                modelContext.insert(expense)

                for exportParticipant in exportExpense.participants {
                    let participant = ExpenseParticipant(
                        remoteId: exportParticipant.remoteId,
                        expenseId: exportParticipant.expenseId,
                        userId: exportParticipant.userId,
                        shareType: exportParticipant.shareType,
                        shareValue: exportParticipant.shareValue,
                        expense: expense
                    )
                    modelContext.insert(participant)
                }
            }
        }
    }
    
    /// 删除数据库里的所有记录，但不保存：由调用方决定什么时候存、失败时怎么撤回。
    /// 导入旧版备份时，个人账本的模板和自定义分类会保留。
    private func deleteAllRecords() throws {
        try deleteAll(AuditLog.self)
        try deleteAll(TransferPlan.self)
        try deleteAll(BalanceSnapshot.self)
        try deleteAll(ExpenseParticipant.self)
        try deleteAll(Expense.self)
        try deleteAll(Membership.self)
        try deleteAll(Ledger.self)
        try deleteAll(UserProfile.self)
        // 个人账本
        try deleteAll(PersonalTransaction.self)
        try deleteAll(AccountTransfer.self)
        try deleteAll(PersonalAccount.self)
        // 偏好会在首次访问时自动重建
        try deleteAll(PersonalPreferences.self)
    }

    /// 彻底抹除应用的所有数据与偏好设置（共享账本、朋友、个人账本与所有设置）
    @discardableResult
    func eraseAbsolutelyAllDataAndPreferences() -> Bool {
        // 1) 清空数据库所有实体
        do {
            try deleteAllRecords()
            // 导入流程不会删除的个人账本模板与自定义分类，在彻底抹除时一并删除
            try deleteAll(PersonalRecordTemplate.self)
            try deleteAll(PersonalCategoryDefinition.self)
        } catch {
            modelContext.rollback()
            reportSaveFailure()
            return false
        }
        // 没删成就什么都不动，设置也不重置
        guard save() else {
            loadData()
            return false
        }
        
        // 2) 重置所有与功能相关的用户偏好与标记
        let defaults = UserDefaults.standard
        let keysToReset: [String] = [
            hasCompletedOnboardingKey,              // 首次设置完成标记
            currentUserIdKey,                       // 当前用户标识
            "hasSeenWelcomeGuide",                // 欢迎引导已查看
            "defaultLedgerIdForQuickAction",      // 旧版默认账本ID
            "defaultQuickActionTarget",           // 快速操作目标
            "showSharedLedgerTab",                // Tab 显示偏好
            "showPersonalLedgerTab",
            "sharedLandingPref",                  // 共享账本落地页偏好
            "personal.lastSaveAndShareLedgerId",  // 保存并计入上次选择的共享账本
            "SuppressSyncWarning",                // 同步警告不再提示
            "com.kuaiji.shortcut.pendingQuickAdd" // 快捷指令挂起标记
        ]
        for key in keysToReset { defaults.removeObject(forKey: key) }
        defaults.synchronize()
        
        // 3) 内存态复位
        currentUser = nil
        allLedgers = []
        allFriends = []
        return true
    }
}

/// 扫码加朋友的结果。
enum QRCodeFriendResult {
    case saved
    /// 扫到的是自己的码
    case isCurrentUser
    /// 没存上，已经弹出提示
    case failed
}

enum BackupImportError: LocalizedError {
    case noUsers

    var errorDescription: String? { L.settingsImportInvalidFile.localized }
}
