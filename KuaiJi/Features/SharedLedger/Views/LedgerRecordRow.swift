//
//  LedgerRecordRow.swift
//  KuaiJi
//

import SwiftUI

/// 流水列表里的一行。
struct LedgerRecordRow: View {
    let record: LedgerRecordViewData
    var showsCategory = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.title)
                        .font(.headline)
                    Text("\(record.payerName) · \(record.splitModeDisplay)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(record.amountDisplay)
                        .font(.headline)
                        .foregroundStyle(Color.appSelection)
                    Text(record.date, style: .date)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if showsCategory {
                HStack(spacing: 8) {
                    Image(systemName: record.category.systemImage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(record.category.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
