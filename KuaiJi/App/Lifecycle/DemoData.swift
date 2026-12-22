//
//  DemoData.swift
//  KuaiJi
//
//  调试用的示例数据，只在 DEBUG 构建里有。
//

#if DEBUG
import Foundation
import SwiftData

/// 启动参数（截图、检查 iPhone Duo 各种姿势时用）：
/// - `-demoData YES`：数据库只放在内存里并填上示例数据，不读也不写真实账本。
/// - `-demoTab personal|ledgers|settings`：打开时停在哪个标签页。
/// - `-demoOpen accounts|export|records|friends|templates|csv`：iPhone Duo 上直接打开那个标签页里的某一页。
/// - `-demoTabName YES`：侧边标签栏的名字一直露着。
@MainActor
enum DemoData {
    nonisolated static var isEnabled: Bool { UserDefaults.standard.bool(forKey: "demoData") }
    static var tab: String? { UserDefaults.standard.string(forKey: "demoTab") }
    static var open: String? { UserDefaults.standard.string(forKey: "demoOpen") }
    static var showsTabName: Bool { UserDefaults.standard.bool(forKey: "demoTabName") }

    static func fill(manager: PersistentDataManager, store: PersonalLedgerStore, context: ModelContext) {
        guard isEnabled, manager.allLedgers.isEmpty else { return }
        let me = UserProfile(userId: "demo", name: "Guo", avatarEmoji: "🦊", localeIdentifier: "zh_CN", currency: .cny)
        context.insert(me)
        try? context.save()
        manager.loadData()
        for (name, emoji) in [("小林", "🐼"), ("Léa", "🐰"), ("阿杰", "🐯")] {
            manager.addFriend(name: name, emoji: emoji, currency: .cny)
        }
        let everyone = [me.remoteId] + manager.allFriends.map(\.remoteId)
        for name in ["合租日常", "巴黎周末", "京都旅行"] {
            manager.createLedger(name: name, memberIds: everyone, currency: .cny)
        }
        let expenses: [(String, Decimal, ExpenseCategory)] = [
            ("晚餐", 328, .food), ("酒店两晚", 1680, .accommodation), ("新干线", 960, .transport), ("美术馆门票", 240, .entertainment)
        ]
        for ledger in manager.allLedgers {
            for (index, item) in expenses.enumerated() {
                manager.addExpense(ledgerId: ledger.remoteId, payerId: everyone[index % everyone.count], title: item.0,
                                   amount: item.1, currency: .cny, date: Date().addingTimeInterval(Double(-index) * 86400),
                                   category: item.2, note: "", splitStrategy: .payerAA, includePayer: true,
                                   participants: everyone.map { ExpenseParticipantShare(userId: $0, shareType: .aa) })
            }
        }
        guard let bank = try? store.createAccount(from: PersonalAccountDraft(name: "招商银行", initialBalance: 12000)) else { return }
        _ = try? store.createAccount(from: PersonalAccountDraft(name: "现金", type: .cash, initialBalance: 800))
        let records: [(PersonalTransactionKind, String, Decimal, String)] = [
            (.expense, "food", 46, "午饭"), (.expense, "transport", 18, "地铁"), (.expense, "entertainment", 88, "电影"),
            (.expense, "food", 25, "咖啡"), (.income, "salary", 9800, "工资")
        ]
        for (kind, category, amount, note) in records {
            _ = try? store.saveTransaction(PersonalTransactionInput(kind: kind, accountId: bank.remoteId, categoryKey: category,
                                                                    amount: amount, occurredAt: Date(), note: note))
        }
    }
}
#endif
