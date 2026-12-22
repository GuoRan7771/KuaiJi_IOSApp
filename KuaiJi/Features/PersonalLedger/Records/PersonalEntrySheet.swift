//
//  PersonalEntrySheet.swift
//  KuaiJi
//
//  新建或编辑一笔：普通记录打开记账表单，转账打开转账表单。
//

import SwiftUI

enum PersonalEntrySheetTarget: Identifiable, Hashable {
    case newRecord
    case edit(PersonalRecordRowViewData)

    var id: String {
        switch self {
        case .newRecord: return "new"
        case .edit(let record): return record.id.uuidString
        }
    }
}

struct PersonalEntrySheet: View {
    let root: PersonalLedgerRootViewModel
    let target: PersonalEntrySheetTarget
    var onDismiss: () -> Void

    var body: some View {
        switch target {
        case .newRecord:
            PersonalRecordFormHost(root: root, existing: nil, onDismiss: onDismiss)
        case .edit(let record) where record.isTransfer:
            PersonalTransferFormHost(root: root, transferId: record.id, onDismiss: onDismiss)
        case .edit(let record):
            PersonalRecordFormHost(root: root, existing: record, onDismiss: onDismiss)
        }
    }
}
