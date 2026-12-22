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
        guard manager.eraseAbsolutelyAllDataAndPreferences() else { return }
        // 通知 AppState 重新检查首次设置和引导
        root?.notifyEraseAll()
    }
    
    func getCurrentUser() -> UserProfile? {
        return root?.dataManager?.currentUser
    }
    
    func updateUserProfile(name: String, emoji: String, currency: CurrencyCode) -> Bool {
        root?.updateUserProfile(name: name, emoji: emoji, currency: currency) ?? false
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
    
    /// 先读完整份备份，再一次写入；任何一步失败都会撤回，原来的数据不变。
    func importFullData(from url: URL, personalStore: PersonalLedgerStore) throws -> FeatureVisibilitySnapshot? {
        guard let root, let dataManager = root.dataManager else { throw CocoaError(.fileReadUnknown) }
        let jsonData = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let full = try? decoder.decode(FullAppExportData.self, from: jsonData)
        do {
            if let full {
                try dataManager.importSharedData(full.shared) { try personalStore.stageImport(full.personal) }
            } else {
                // 旧版备份只含共享账本
                try dataManager.importSharedData(try decoder.decode(ExportData.self, from: jsonData))
            }
        } catch {
            try? personalStore.reloadAfterExternalChange()
            throw error
        }
        // 个人账本的数据已经换掉，刷新它的缓存
        try? personalStore.reloadAfterExternalChange()
        root.setDataManager(dataManager)
        return full?.visibility
    }
}

// MARK: - Root Helpers
