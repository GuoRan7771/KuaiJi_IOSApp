//
//  View+FormHelpers.swift
//  KuaiJi
//

import SwiftUI

extension View {
    /// 数字输入框：弹出数字键盘，并限制小数位数。
    func decimalInput(_ text: Binding<String>, maxDecimalPlaces: Int = 2) -> some View {
        keyboardType(.decimalPad)
            .onChange(of: text.wrappedValue) { oldValue, newValue in
                let validated = NumberParsing.validateDecimalInput(newValue, maxDecimalPlaces: maxDecimalPlaces, oldValue: oldValue)
                if validated != newValue { text.wrappedValue = validated }
            }
    }

    /// `message` 不为空时弹出提示，关闭后清空。
    func errorAlert(_ message: Binding<String?>) -> some View {
        alert(message.wrappedValue ?? "",
              isPresented: Binding(get: { message.wrappedValue != nil }, set: { _ in message.wrappedValue = nil })) {
            Button(L.ok.localized, action: {})
        }
    }

    /// 表单的「取消 / 保存」按钮；保存成功后调用 `onDone`，保存中显示进度。
    func saveToolbar(isSaving: Bool, submit: @escaping () async -> Bool, onDone: @escaping () -> Void) -> some View {
        toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L.cancel.localized, action: onDone)
            }
            ToolbarItem(placement: .confirmationAction) {
                if isSaving {
                    ProgressView()
                } else {
                    Button(L.save.localized) {
                        Task {
                            let success = await submit()
                            if success { onDone() }
                        }
                    }
                }
            }
        }
    }
}
