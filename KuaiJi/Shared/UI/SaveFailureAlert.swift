//
//  SaveFailureAlert.swift
//  KuaiJi
//

import UIKit

/// 「没有保存成功」的提示。用 UIKit 弹在最上层：保存大多发生在表单里，根视图上的 SwiftUI 提示会被表单挡住、弹不出来。
@MainActor
enum SaveFailureAlert {
    private static var pending: Task<Void, Never>?

    static func present() {
        // 一次操作可能连续失败几回，只提示一次
        guard pending == nil else { return }
        pending = Task {
            defer { pending = nil }
            while !Task.isCancelled {
                if let top = UIApplication.shared.topViewController {
                    if top is Alert { return }
                    // 等确认框之类的收起后再弹，否则系统会忽略
                    if !(top is UIAlertController), top.presentedViewController == nil, !top.isBeingPresented {
                        let alert = Alert(title: L.saveErrorTitle.localized, message: L.saveErrorMessage.localized, preferredStyle: .alert)
                        alert.addAction(UIAlertAction(title: L.ok.localized, style: .default))
                        top.present(alert, animated: true)
                        return
                    }
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private final class Alert: UIAlertController {}
}
