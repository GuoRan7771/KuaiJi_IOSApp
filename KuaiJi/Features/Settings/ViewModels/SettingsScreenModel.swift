//
//  SettingsScreenModel.swift
//  KuaiJi
//

import Combine
import Foundation
import SwiftUI

@MainActor
final class SettingsScreenModel: ObservableObject, SettingsViewModelProtocol {
    private weak var root: AppRootViewModel?

    init(root: AppRootViewModel) {
        self.root = root
    }

    func clearAllData() {
        root?.clearAllData()
    }

    func eraseAbsolutelyAll() {
        guard let manager = root?.dataManager else { return }
        manager.eraseAbsolutelyAllDataAndPreferences()
        // 通知 AppState 重新检查首次设置和引导
        root?.notifyEraseAll()
    }
    
    func getCurrentUser() -> UserProfile? {
        return root?.dataManager?.currentUser
    }
    
    func updateUserProfile(name: String, emoji: String, currency: CurrencyCode) {
        root?.updateUserProfile(name: name, emoji: emoji, currency: currency)
    }
    
    func exportFullData(personalStore: PersonalLedgerStore, visibility: FeatureVisibilitySnapshot) -> URL? {
        guard let shared = root?.dataManager?.exportSnapshot() else { return nil }
        let personalSnapshot: PersonalLedgerSnapshot
        do {
            personalSnapshot = try personalStore.exportSnapshot()
        } catch {
            debugLog("❌ 导出个人账本失败:", error)
            return nil
        }

        let payload = FullAppExportData(
            version: "2.0",
            shared: shared,
            personal: personalSnapshot,
            visibility: visibility
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        guard let jsonData = try? encoder.encode(payload) else {
            return nil
        }

        let timestamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let filename = "KuaiJi_FullBackup_\(timestamp).json"
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(filename)

        do {
            try jsonData.write(to: tempURL)
            return tempURL
        } catch {
            debugLog("❌ 导出数据失败:", error)
            return nil
        }
    }
    
    func importFullData(from url: URL, personalStore: PersonalLedgerStore) throws -> FeatureVisibilitySnapshot? {
        let jsonData = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        if let full = try? decoder.decode(FullAppExportData.self, from: jsonData) {
            try root?.dataManager?.importSharedData(full.shared)
            try personalStore.importSnapshot(full.personal)
            if let dataManager = root?.dataManager {
                root?.setDataManager(dataManager)
            }
            return full.visibility
        } else {
            let shared = try decoder.decode(ExportData.self, from: jsonData)
            try root?.dataManager?.importSharedData(shared)
            // 旧版备份只含共享账本，但导入前已清空了个人账本数据，需要刷新个人账本缓存
            try personalStore.reloadAfterExternalChange()
            if let dataManager = root?.dataManager {
                root?.setDataManager(dataManager)
            }
            return nil
        }
    }
}

// MARK: - Root Helpers
