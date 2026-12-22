//
//  ShareSheet.swift
//  KuaiJi
//

import UIKit

extension UIApplication {
    /// 当前最上层的页面；正在收起的页面不算。
    @MainActor
    var topViewController: UIViewController? {
        let scenes = connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
              var top = (scene.keyWindow ?? scene.windows.first)?.rootViewController else { return nil }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}

enum ShareSheet {
    /// 从当前最上层的页面弹出系统分享面板。
    @MainActor
    static func present(url: URL) {
        guard let top = UIApplication.shared.topViewController else { return }
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        // iPad、iPhone Duo 内屏上分享面板是气泡，必须给出锚点
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
    }
}
