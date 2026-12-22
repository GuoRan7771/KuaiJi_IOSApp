//
//  SharedLedgerRegressionTests.swift
//  KuaiJiTests
//

import Foundation
import SwiftData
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
}
