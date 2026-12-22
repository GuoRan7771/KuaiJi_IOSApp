//
//  AppSchema.swift
//  KuaiJi
//
//  数据库里的全部模型。新增模型只改这里。
//

import SwiftData

enum AppSchema {
    static let personalModels: [any PersistentModel.Type] = [
        PersonalCategoryDefinition.self,
        PersonalAccount.self,
        PersonalTransaction.self,
        AccountTransfer.self,
        PersonalRecordTemplate.self,
        PersonalPreferences.self
    ]

    static let allModels: [any PersistentModel.Type] = [
        UserProfile.self,
        Ledger.self,
        Membership.self,
        Expense.self,
        ExpenseParticipant.self,
        BalanceSnapshot.self,
        TransferPlan.self,
        AuditLog.self
    ] + personalModels
}
