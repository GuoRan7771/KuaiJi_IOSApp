//
//  StoreKitManager.swift
//  KuaiJi
//
//  Minimal StoreKit 2 wrapper for tips
//

import Foundation
import Combine
import StoreKit
#if DEBUG && canImport(StoreKitTest)
import StoreKitTest
#endif

@MainActor
final class StoreKitManager: ObservableObject {
    /// 整个 app 共用一个：启动时就开始监听，延后批准的付款（如「请求购买」）才不会漏掉。
    static let shared = StoreKitManager()

    @Published private(set) var isLoading = false
    private var updatesTask: Task<Void, Never>?
    @Published var products: [Product] = []
    @Published var purchasing = false
    private var handledTransactionIDs = Set<Transaction.ID>()
    
    private let productIds: Set<String> = [
        "tip.coffee.099",
        "tip.bakery.299",
        "tip.sushi.999"
    ]
    
    #if DEBUG && canImport(StoreKitTest)
    private static var testSession: SKTestSession?
    private func attachLocalTestSessionIfAvailable() {
        guard Self.testSession == nil else { return }
        if let url = Bundle.main.url(forResource: "Products", withExtension: "storekit") {
            do {
                let session = try SKTestSession(configurationFileURL: url)
                session.disableDialogs = false
                try? session.resetToDefaultState()
                if UserDefaults.standard.bool(forKey: "iap.failTransactions") {
                    session.failTransactionsEnabled = true
                    session.failureError = .unknown
                }
                Self.testSession = session
                debugLog("[IAP] StoreKitTest session attached from bundle")
            } catch {
                debugLog("[IAP] SKTestSession init error:", error.localizedDescription)
            }
        } else {
            debugLog("[IAP] Products.storekit not found in app bundle; Scheme-based configuration is required for local testing")
        }
    }
    #endif
    
    func load() async {
        guard products.isEmpty, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            #if DEBUG && canImport(StoreKitTest)
            attachLocalTestSessionIfAvailable()
            #endif
            products = try await Product.products(for: Array(productIds))
            debugLog("[IAP] loaded products:", products.map { $0.id })
        } catch {
            // 页面上会显示「加载失败」和重试按钮
            debugLog("[IAP] load error:", error.localizedDescription)
        }
    }
    
    func displayPrice(for id: String, fallback: String) -> String {
        if let p = products.first(where: { $0.id == id }) { return p.displayPrice }
        return fallback
    }
    
    func buy(_ id: String) async {
        guard let product = products.first(where: { $0.id == id }) else {
            showAlert(L.supportLoadFailed.localized)
            debugLog("[IAP] buy aborted, product not loaded:", id)
            return
        }
        purchasing = true
        defer { purchasing = false }
        do {
            debugLog("[IAP] start purchase:", product.id)
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let tx: Transaction = try verify(verification)
                handledTransactionIDs.insert(tx.id)
                await tx.finish()
                UserDefaults.standard.set(true, forKey: "support.hasSupported")
                showAlert(L.supportPurchaseSuccess.localized)
                CelebrationManager.shared.trigger()
                debugLog("[IAP] purchase success & finished:", product.id)
            case .userCancelled:
                // 用户自己点的取消，不用再提示
                debugLog("[IAP] user cancelled:", product.id)
            case .pending:
                showAlert(L.supportPurchasePending.localized)
                debugLog("[IAP] pending:", product.id)
            @unknown default:
                break
            }
        } catch {
            showAlert(L.supportPurchaseFailed.localized)
            debugLog("[IAP] purchase error:", error.localizedDescription)
        }
    }
    
    private func showAlert(_ message: String) {
        AppDelegate.appState?.iapAlertTitle = L.supportPurchaseTitle.localized
        AppDelegate.appState?.iapAlertMessage = message
    }

    private func verify<T>(_ vr: VerificationResult<T>) throws -> T {
        switch vr {
        case .verified(let safe): return safe
        case .unverified(_, let error): throw error
        }
    }
    
    func listenForUpdates() {
        guard updatesTask == nil else { return }
        updatesTask = Task.detached { [weak self] in
            for await update in Transaction.updates {
                guard case .verified(let tx) = update else { continue }
                guard let shouldHandle = await self?.markShouldHandle(tx) else { await tx.finish(); continue }
                if shouldHandle {
                    await self?.showSuccessAndCelebrate()
                }
                await tx.finish()
            }
        }
    }

    @MainActor
    private func markShouldHandle(_ tx: Transaction) -> Bool {
        if handledTransactionIDs.contains(tx.id) { return false }
        handledTransactionIDs.insert(tx.id)
        return true
    }

    @MainActor
    private func showSuccessAndCelebrate() {
        UserDefaults.standard.set(true, forKey: "support.hasSupported")
        showAlert(L.supportPurchaseSuccess.localized)
        CelebrationManager.shared.trigger()
    }
}


