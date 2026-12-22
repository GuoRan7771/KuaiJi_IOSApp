//
//  FXRateFields.swift
//  KuaiJi
//

import SwiftUI

/// 汇率输入框和下面的换算说明（含「反转」按钮），放在表单的 Section 里用。
struct FXRateFields: View {
    @Binding var rateText: String
    let placeholder: String
    let info: String
    let onInvert: () -> Void

    var body: some View {
        TextField(L.personalFieldFXRate.localized,
                  text: $rateText,
                  prompt: Text(placeholder).foregroundStyle(.secondary))
            .decimalInput($rateText, maxDecimalPlaces: 6)
        HStack(spacing: 8) {
            Text(info)
                .foregroundStyle(.secondary)
            Spacer()
            Button(L.personalTransferInvert.localized, action: onInvert)
                .font(.caption)
        }
    }
}
