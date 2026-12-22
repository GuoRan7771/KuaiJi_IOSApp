//
//  PersonalTransferFormViewModel.swift
//  KuaiJi
//

import Combine
import Foundation
import SwiftData
import SwiftUI

@MainActor
final class PersonalTransferFormViewModel: ObservableObject {
    @Published var fromAccountId: UUID? {
        didSet { handleAccountChange() }
    }
    @Published var toAccountId: UUID? {
        didSet { handleAccountChange() }
    }
    @Published var amountText: String = ""
    @Published var fxRateText: String = ""
    @Published var feeText: String = ""
    @Published var selectedFeeSide: PersonalTransferFeeSide = .from
    @Published var note: String = ""
    @Published var occurredAt: Date = Date()
    @Published var errorMessage: String?
    @Published var isSaving = false
    @Published private(set) var fxRateEditable = true

    private let store: PersonalLedgerStore
    private let transferId: UUID?

    /// 可选的账户；正在编辑的转账用到已归档的账户时也列出来。
    var accounts: [PersonalAccount] {
        store.activeAccounts + store.archivedAccounts.filter { $0.remoteId == fromAccountId || $0.remoteId == toAccountId }
    }
    var isEditing: Bool { transferId != nil }
    private var defaultFeeValue: Decimal { store.safeDefaultConversionFee() ?? 0 }
    var fxRatePlaceholder: String {
        guard let rate = knownRate else { return L.personalFieldFXRate.localized }
        return L.personalFXPlaceholder.localized(NumberParsing.rateString(from: rate))
    }
    /// 转出币种 → 转入币种；不知道时为 nil，必须由用户填写。
    private var knownRate: Decimal? {
        guard let from = currentFromAccount(), let to = currentToAccount() else { return nil }
        return store.exchangeRate(from: from.currency, to: to.currency)
    }
    var feePlaceholder: String {
        let string = NSDecimalNumber(decimal: defaultFeeValue).stringValue
        return L.personalFeePlaceholder.localized(string)
    }

    // 汇率方向信息，例如："1 CNY = 0.14 USD"，当无法解析汇率时显示问号
    var fxInfoText: String {
        guard let from = currentFromAccount()?.currency,
              let to = currentToAccount()?.currency else { return "" }
        let trimmed = fxRateText.trimmingCharacters(in: .whitespacesAndNewlines)
        let rateText: String
        if let parsed = NumberParsing.parseDecimal(trimmed), parsed > 0 {
            rateText = NumberParsing.rateString(from: parsed)
        } else if trimmed.isEmpty, let knownRate {
            rateText = NumberParsing.rateString(from: knownRate)
        } else {
            rateText = "?"
        }
        return L.personalTransferFXInfo.localized(from.rawValue, rateText, to.rawValue)
    }

    init(store: PersonalLedgerStore, transferId: UUID? = nil) {
        self.store = store
        self.transferId = transferId
        if let transferId, let transfer = store.transfer(with: transferId) {
            // 编辑已有转账：回填原有内容，避免保存时用默认账户和空白金额覆盖原记录
            fromAccountId = transfer.fromAccountId
            toAccountId = transfer.toAccountId
            amountText = NumberParsing.editableString(from: SettlementMath.decimal(fromMinorUnits: transfer.amountFromMinorUnits, scale: 2))
            note = transfer.note
            occurredAt = transfer.occurredAt
            if let side = transfer.feeChargedOn {
                selectedFeeSide = side
            }
            handleAccountChange()
            if fxRateEditable {
                fxRateText = NumberParsing.editableString(from: transfer.fxRate)
            }
            if let fee = transfer.feeMinorUnits, fee > 0 {
                feeText = NumberParsing.editableString(from: SettlementMath.decimal(fromMinorUnits: fee, scale: 2))
            } else if defaultFeeValue > 0 {
                // 原转账没有手续费：显式填 0，避免保存时套用默认手续费
                feeText = NumberParsing.editableString(from: 0)
            }
        } else {
            fromAccountId = store.activeAccounts.first?.remoteId
            toAccountId = store.activeAccounts.dropFirst().first?.remoteId
            handleAccountChange()
        }
    }

    private func handleAccountChange() {
        guard let fromAccount = currentFromAccount() else {
            fxRateEditable = true
            return
        }
        if let toAccount = currentToAccount(), fromAccount.currency == toAccount.currency {
            fxRateEditable = false
            fxRateText = ""
        } else {
            fxRateEditable = true
        }
    }

    private func shouldAllowFXRate() -> Bool {
        fxRateEditable
    }

    private func currentFromAccount() -> PersonalAccount? {
        guard let fromAccountId else { return nil }
        return store.account(with: fromAccountId)
    }

    private func currentToAccount() -> PersonalAccount? {
        guard let toAccountId else { return nil }
        return store.account(with: toAccountId)
    }

    // 一键反转汇率：fxRateText = 1 / 当前值
    func invertFXRate() {
        let trimmed = fxRateText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = NumberParsing.parseDecimal(trimmed), parsed > 0 else { return }
        fxRateText = NumberParsing.rateString(from: 1 / parsed)
    }

    private var hasSaved = false

    func submit() async -> Bool {
        guard !isSaving, !hasSaved else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            guard let fromId = fromAccountId, let toId = toAccountId else {
                throw PersonalLedgerError.accountRequired
            }
            guard let amount = NumberParsing.parseDecimal(amountText), amount > 0 else {
                throw PersonalLedgerError.amountMustBePositive
            }
            let fxRate: Decimal
            if shouldAllowFXRate() {
                let trimmed = fxRateText.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    guard let from = currentFromAccount(), let to = currentToAccount() else {
                        throw PersonalLedgerError.accountRequired
                    }
                    guard let knownRate else {
                        throw PersonalLedgerError.exchangeRateRequired(from: from.currency, to: to.currency)
                    }
                    fxRate = knownRate
                } else {
                    guard let parsed = NumberParsing.parseDecimal(trimmed), parsed > 0 else {
                        throw PersonalLedgerError.invalidExchangeRate
                    }
                    fxRate = parsed
                }
            } else {
                fxRate = 1
            }
            var feeAmount: Decimal? = nil
            let trimmedFee = feeText.trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveFee: Decimal
            if trimmedFee.isEmpty {
                effectiveFee = defaultFeeValue
            } else {
                guard let parsed = NumberParsing.parseDecimal(trimmedFee), parsed >= 0 else {
                    throw PersonalLedgerError.amountMustBePositive
                }
                effectiveFee = parsed
            }
            if effectiveFee > 0 {
                feeAmount = effectiveFee
            }
            let input = PersonalTransferInput(id: transferId,
                                              fromAccountId: fromId,
                                              toAccountId: toId,
                                              amountFrom: amount,
                                              fxRate: fxRate,
                                              occurredAt: occurredAt,
                                              note: note,
                                              feeAmount: feeAmount,
                                              feeCurrency: nil,
                                              feeSide: feeAmount == nil ? nil : selectedFeeSide)
            try store.write {
                try store.saveTransfer(input)
                if let from = currentFromAccount(), let to = currentToAccount() {
                    try store.rememberExchangeRate(fxRate, from: from.currency, to: to.currency)
                }
            }
            hasSaved = true
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
