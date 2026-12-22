//
//  AppReviewManager.swift
//  KuaiJi
//
//  Lightweight helper for the system App Store rating dialog.
//

import Foundation
import StoreKit
import UIKit

enum AppReviewManager {
    @MainActor
    static func requestInAppReview() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        SKStoreReviewController.requestReview(in: scene)
    }
}
