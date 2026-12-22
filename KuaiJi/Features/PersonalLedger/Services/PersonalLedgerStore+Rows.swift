//
//  PersonalLedgerStore+Rows.swift
//  KuaiJi
//
//  把记录和转账变成列表里的一行。首页、全部记录、导出、统计共用。
//

import Foundation

extension PersonalLedgerStore {
    func row(for transaction: PersonalTransaction) -> PersonalRecordRowViewData? {
        guard let account = account(with: transaction.accountId) else { return nil }
        let category = categoryOption(for: transaction.categoryKey, kind: transaction.kind)
        return PersonalRecordRowViewData(id: transaction.remoteId,
                                         categoryKey: transaction.categoryKey,
                                         categoryName: category?.localizedName ?? categoryName(for: transaction.categoryKey),
                                         categoryColorHex: (category?.color ?? categoryColor(for: transaction.categoryKey)).toHexRGB(),
                                         systemImage: category?.systemImage ?? categoryIcon(for: transaction.categoryKey),
                                         note: transaction.note,
                                         amountMinorUnits: transaction.amountMinorUnits,
                                         currency: account.currency,
                                         occurredAt: transaction.occurredAt,
                                         createdAt: transaction.createdAt,
                                         accountName: account.name,
                                         accountId: account.remoteId,
                                         entryNature: .transaction(transaction.kind),
                                         transferDescription: nil)
    }

    func row(for transfer: AccountTransfer) -> PersonalRecordRowViewData? {
        guard let fromAccount = account(with: transfer.fromAccountId),
              let toAccount = account(with: transfer.toAccountId) else { return nil }
        return PersonalRecordRowViewData(id: transfer.remoteId,
                                         categoryKey: "transfer",
                                         categoryName: L.personalTransferTitle.localized,
                                         systemImage: "arrow.left.arrow.right",
                                         note: transfer.note,
                                         amountMinorUnits: -transfer.amountFromMinorUnits,
                                         currency: fromAccount.currency,
                                         occurredAt: transfer.occurredAt,
                                         createdAt: transfer.createdAt,
                                         accountName: fromAccount.name,
                                         accountId: fromAccount.remoteId,
                                         entryNature: .transfer,
                                         transferDescription: L.personalTransferDirection.localized(fromAccount.name, toAccount.name))
    }

    func row(for template: PersonalRecordTemplate) -> PersonalRecordTemplateViewData {
        let category = categoryOption(for: template.categoryKey, kind: .expense)
        return PersonalRecordTemplateViewData(id: template.remoteId,
                                              name: template.name,
                                              accountId: template.accountId,
                                              accountName: template.accountId.flatMap { account(with: $0)?.name },
                                              amountMinorUnits: template.amountMinorUnits,
                                              currency: template.currency,
                                              categoryKey: template.categoryKey,
                                              categoryName: category?.localizedName ?? categoryName(for: template.categoryKey),
                                              systemImage: category?.systemImage ?? categoryIcon(for: template.categoryKey),
                                              note: template.note)
    }
}
