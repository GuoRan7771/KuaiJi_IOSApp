//
//  SyncMergePerformanceTests.swift
//  KuaiJiTests
//
//  Merging a large nearby-sync package must not flood the main thread with UI reloads.
//

import Combine
import Foundation
import SwiftData
import Testing
@testable import KuaiJi

@MainActor
@Suite("Sync merge performance", .serialized)
struct SyncMergePerformanceTests {
    private let container: ModelContainer

    init() throws {
        let schema = Schema(AppSchema.allModels)
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: [configuration])
    }

    private func makePackage(receiver: UserProfile, expenseCount: Int) -> SyncPackage {
        let senderUserId = "Bob_20250101_1200"
        let senderRemoteId = UUID()
        let receiverRemoteIdOnSender = UUID()
        let ledgerId = UUID()
        let expenses = (0..<expenseCount).map { index -> SyncExpense in
            let payer = index.isMultiple(of: 2) ? senderRemoteId : receiverRemoteIdOnSender
            return SyncExpense(remoteId: UUID(), ledgerId: ledgerId, payerId: payer, title: "E\(index)",
                               amountMinorUnits: 1_000 + index, currency: .eur, date: Date(timeIntervalSince1970: Double(index) * 3_600),
                               note: "", category: .food, createdAt: Date(), updatedAt: Date(), splitStrategy: .payerAA,
                               isSettlement: false, metadata: ExpenseMetadata(includePayer: true),
                               participants: [
                                SyncParticipant(userId: senderRemoteId, shareType: .aa, shareValue: nil, actualShareMinorUnits: nil),
                                SyncParticipant(userId: receiverRemoteIdOnSender, shareType: .aa, shareValue: nil, actualShareMinorUnits: nil)
                               ])
        }
        let ledger = SyncLedger(ledgerId: ledgerId, ledgerName: "Trip", currency: .eur, createdAt: Date(), updatedAt: Date(),
                                expenses: expenses,
                                members: [
                                    SyncUserProfile(userId: receiver.userId, remoteId: receiverRemoteIdOnSender, name: receiver.name, avatarEmoji: nil, currency: .eur),
                                    SyncUserProfile(userId: senderUserId, remoteId: senderRemoteId, name: "Bob", avatarEmoji: nil, currency: .eur)
                                ])
        return SyncPackage(senderUserId: senderUserId, senderName: "Bob", timestamp: Date(), ledgers: [ledger])
    }

    @Test("Merging hundreds of new expenses triggers only a few UI reloads")
    func largeMergeCoalescesReloads() async throws {
        let manager = PersistentDataManager(modelContext: container.mainContext)
        manager.completeOnboarding(name: "Alice", emoji: "🙂", currency: .eur)
        let me = try #require(manager.currentUser)
        let root = AppRootViewModel()
        root.setDataManager(manager)

        var reloads = 0
        let cancellable = root.$ledgerSummaries.dropFirst().sink { _ in reloads += 1 }
        defer { cancellable.cancel() }
        try await drainMainQueue()
        reloads = 0

        let start = Date()
        let result = SyncEngine.mergeSyncData(makePackage(receiver: me, expenseCount: 200), into: manager, currentUserId: me.userId)
        root.loadFromPersistence()
        let mergeSeconds = Date().timeIntervalSince(start)
        try await drainMainQueue()
        let totalSeconds = Date().timeIntervalSince(start)
        print("[SyncMergePerformance] merge \(mergeSeconds)s, total incl. queued reloads \(totalSeconds)s, reloads \(reloads)")

        #expect(result.addedExpenses == 200)
        #expect(root.ledgerInfos.values.first?.expenses.count == 200)
        #expect(reloads <= 5)
    }

    /// 等待主线程上排队的刷新全部执行完（连续几次检查都没有新的刷新）
    private func drainMainQueue() async throws {
        var idleRounds = 0
        var lastTick = Date()
        let deadline = Date().addingTimeInterval(300)
        while idleRounds < 3, Date() < deadline {
            try await Task.sleep(nanoseconds: 100_000_000)
            let now = Date()
            // 主线程忙时 sleep 会明显超时，说明还有排队任务
            if now.timeIntervalSince(lastTick) < 0.2 { idleRounds += 1 } else { idleRounds = 0 }
            lastTick = now
        }
    }
}
