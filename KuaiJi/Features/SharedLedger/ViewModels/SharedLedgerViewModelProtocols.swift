//
//  SharedLedgerViewModelProtocols.swift
//  KuaiJi
//
//  Shared ledger view model protocol contracts.
//

import Foundation
import Combine

// MARK: - ViewModel Protocols
// 这些协议仅用于驱动 SwiftUI 界面，按设计限定在主线程执行，避免并发隔离告警。
@MainActor
protocol LedgerListViewModelProtocol: ObservableObject {
    var ledgers: [LedgerSummaryViewData] { get }
    var archivedLedgers: [LedgerSummaryViewData] { get }
    var availableMembers: [MemberSummaryViewData] { get }
    var currentUser: MemberSummaryViewData { get }
    /// 返回 false 表示没有存上（提示已经弹出），表单应当留着让用户重试；下面的保存方法相同。
    func createLedger(name: String, memberIds: [UUID], currency: CurrencyCode) -> Bool
    func deleteLedger(id: UUID)
    func archiveLedger(id: UUID)
    func unarchiveLedger(id: UUID)
}

@MainActor
protocol LedgerOverviewViewModelProtocol: ObservableObject {
    var ledger: LedgerDetailViewData { get }
    var filters: LedgerFilterState { get set }
    var balances: [NetBalanceViewData] { get }
    var members: [MemberSummaryViewData] { get }
    var memberExpenses: [MemberExpenseViewData] { get }
    var records: [LedgerRecordViewData] { get }
    var transferPlan: [TransferRecordViewData] { get }
    func refresh()
    func member(for userId: UUID) -> MemberSummaryViewData?
    func deleteExpense(at offsets: IndexSet)
    func clearAllBalances()
}

@MainActor
protocol ExpenseFormViewModelProtocol: ObservableObject {
    var draft: ExpenseDraftViewData { get set }
    var splitPreview: [NetBalanceViewData] { get }
    var currencyCode: String { get }
    var splitOption: ExpenseSplitOption { get }
    var availableMembers: [MemberSummaryViewData] { get }
    var selectableOtherPayers: [MemberSummaryViewData] { get }
    var selectedOtherPayerId: UUID? { get }
    var selectableHelpPayPayers: [MemberSummaryViewData] { get }
    var selectedHelpPayPayerId: UUID? { get }
    var selectableBeneficiaries: [MemberSummaryViewData] { get }
    var selectedBeneficiaryId: UUID? { get }
    var validationError: String? { get }  // 新增：验证错误信息
    func selectSplitOption(_ option: ExpenseSplitOption)
    func selectOtherPayer(id: UUID)
    func selectHelpPayPayer(id: UUID)
    func selectBeneficiary(id: UUID)
    func regeneratePreview()
    func saveDraft() -> Bool
    func validateSplitAmounts() -> Bool  // 新增：验证分账金额
}

@MainActor
protocol FriendListViewModelProtocol: ObservableObject {
    var friends: [MemberSummaryViewData] { get }
    func addFriend(named name: String, emoji: String?, currency: CurrencyCode) -> Bool
    func addFriendFromQRCode(userId: String, named name: String, emoji: String?, currency: CurrencyCode) -> QRCodeFriendResult
    func deleteFriend(id: UUID)
    /// 这位朋友还在哪些账本里；不为空时不能删除。
    func ledgerNames(withFriend id: UUID) -> [String]
    func updateFriend(id: UUID, name: String, currency: CurrencyCode, emoji: String?) -> Bool
}

@MainActor
protocol SettingsViewModelProtocol: ObservableObject {
    func clearAllData()
    func eraseAbsolutelyAll()
    func getCurrentUser() -> UserProfile?
    func updateUserProfile(name: String, emoji: String, currency: CurrencyCode) -> Bool
    func exportFullData(personalStore: PersonalLedgerStore, visibility: FeatureVisibilitySnapshot) -> URL?
    func importFullData(from url: URL, personalStore: PersonalLedgerStore) throws -> FeatureVisibilitySnapshot?
}
