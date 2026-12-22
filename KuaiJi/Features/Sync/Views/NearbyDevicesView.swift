//
//  NearbyDevicesView.swift
//  KuaiJi
//
//  附近设备同步界面
//

import SwiftUI
import MultipeerConnectivity

struct NearbyDevicesView: View {
    @StateObject private var multipeerManager = MultipeerManager()
    @StateObject private var syncCoordinator = SyncSessionCoordinator()
    @ObservedObject var rootViewModel: AppRootViewModel
    @Environment(\.dismiss) private var dismiss
    
    @State private var showSyncWarning = false
    @State private var showSyncResult = false
    @State private var syncResultMessage = ""
    
    private let suppressWarningKey = "SuppressSyncWarning"
    
    var body: some View {
        List {
            // 当前设备
            Section {
                HStack(spacing: 16) {
                    Image(systemName: deviceIcon(for: multipeerManager.currentDeviceName))
                        .font(.title)
                        .foregroundStyle(Color.appSelection)
                        .frame(width: 48, height: 48)
                        .background(Circle().fill(Color.appSelection.opacity(0.1)))
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L.syncCurrentDevice.localized)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(multipeerManager.currentDeviceName)
                            .font(.headline)
                    }
                    
                    Spacer()
                }
                .padding(.vertical, 8)
            }
            
            // 附近的设备
            if multipeerManager.isBrowsing {
                Section {
                    if multipeerManager.discoveryFailed {
                        Label(L.syncDiscoveryFailed.localized, systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(Color.appWarning)
                            .padding(.vertical, 8)
                    }
                    if multipeerManager.displayPeers.isEmpty {
                        HStack {
                            ProgressView()
                                .controlSize(.small)
                            Text(L.syncNoDevicesFound.localized)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    } else {
                        ForEach(multipeerManager.displayPeers, id: \.self) { peer in
                            peerRow(peer)
                        }
                    }
                } header: {
                    Text(L.syncNearbyDevices.localized)
                } footer: {
                    Text(L.syncCellularHint.localized)
                }
            }
            
            // 同步进行中：提示正在等待对方，避免误以为卡住
            if syncCoordinator.isSyncing {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(syncCoordinator.progressText ?? "")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
            }
            
            // 同步按钮（仅在有连接设备时显示）
            if !multipeerManager.connectedPeers.isEmpty {
                Section {
                    Button {
                        handleSyncButtonTap()
                    } label: {
                        HStack {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            Text(L.syncStartSync.localized)
                        }
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.appSuccess)
                    // 同步进行中不能再次发起，避免重复发送打乱收发
                    .disabled(syncCoordinator.isSyncing)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.appBackground)
        .navigationTitle(L.syncShareLedger.localized)
        .navigationBarTitleDisplayMode(.inline)
        .alert(L.syncWarningTitle.localized, isPresented: $showSyncWarning) {
            Button(L.cancel.localized, role: .cancel) { }
            Button(L.syncWarningConfirm.localized) {
                performSync()
            }
            Button(L.syncWarningConfirmNoRemind.localized) {
                UserDefaults.standard.set(true, forKey: suppressWarningKey)
                performSync()
            }
        } message: {
            Text(L.syncWarningMessage.localized)
        }
        .alert(L.syncResultTitle.localized, isPresented: $showSyncResult) {
            Button(L.ok.localized) {
                dismiss()
            }
        } message: {
            Text(syncResultMessage)
        }
        .onReceive(syncCoordinator.$resultMessage.compactMap { $0 }) { message in
            syncCoordinator.resultMessage = nil
            multipeerManager.syncStatus = .completed
            syncResultMessage = message
            showSyncResult = true
        }
        .onAppear {
            setupSyncHandler()
            // 停留在同步页时保持屏幕常亮：锁屏会让系统断开近场连接，导致同步中断
            UIApplication.shared.isIdleTimerDisabled = true
            // 自动开始搜索设备
            multipeerManager.startAdvertising()
            multipeerManager.startBrowsing()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            syncCoordinator.reset()
            multipeerManager.stopBrowsing()
            multipeerManager.stopAdvertising()
            multipeerManager.disconnectAll()
        }
    }
    
    // 处理同步按钮点击
    private func handleSyncButtonTap() {
        // 检查是否已经选择不再提醒
        let suppressWarning = UserDefaults.standard.bool(forKey: suppressWarningKey)
        if suppressWarning {
            performSync()
        } else {
            showSyncWarning = true
        }
    }
    
    // 设备行组件
    @ViewBuilder
    private func peerRow(_ peer: MCPeerID) -> some View {
        let state = multipeerManager.connectionState(for: peer)
        let isConnected = state == .connected
        HStack(spacing: 16) {
            Image(systemName: deviceIcon(for: peer.displayName))
                .font(.title2)
                .foregroundStyle(isConnected ? Color.appSuccess : Color.appSelection)
                .frame(width: 40, height: 40)
                .background(Circle().fill(isConnected ? Color.appSuccess.opacity(0.1) : Color.appSelection.opacity(0.1)))
            
            VStack(alignment: .leading, spacing: 4) {
                Text(cleanDeviceName(peer.displayName))
                    .font(.subheadline)
                    .fontWeight(.medium)
                
                switch state {
                case .connected:
                    Text(L.syncDeviceConnected.localized)
                        .font(.caption)
                        .foregroundStyle(Color.appSuccess)
                case .connecting:
                    Text(L.syncDeviceConnecting.localized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .available:
                    Text(L.syncDeviceAvailable.localized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            
            Spacer()
            
            switch state {
            case .connected:
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.appSuccess)
            case .connecting:
                // 连接进行中不再提供按钮，避免重复邀请打断握手
                ProgressView()
                    .controlSize(.small)
            case .available:
                Button(L.syncConnect.localized) {
                    multipeerManager.invitePeer(peer)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
    }
    
    // 清理设备名称（去除.local后缀）
    private func cleanDeviceName(_ name: String) -> String {
        if name.hasSuffix(".local") {
            return String(name.dropLast(6))
        }
        return name
    }
    
    private func deviceIcon(for name: String) -> String {
        let lowercased = name.lowercased()
        if lowercased.contains("ipad") {
            return "ipad"
        } else if lowercased.contains("mac") {
            return "laptopcomputer"
        } else if lowercased.contains("watch") {
            return "applewatch"
        } else if lowercased.contains("mini") {
            return "iphone.gen3"
        } else {
            return "iphone"
        }
    }
    
    private func setupSyncHandler() {
        let rootViewModel = rootViewModel
        let manager = multipeerManager
        let coordinator = syncCoordinator
        coordinator.attach(SyncSessionCoordinator.Dependencies(
            makePackage: {
                guard let dataManager = rootViewModel.dataManager,
                      let currentUser = dataManager.currentUser else { return nil }
                return SyncEngine.prepareSyncData(from: dataManager, currentUserId: currentUser.userId)
            },
            merge: { package in
                guard let dataManager = rootViewModel.dataManager,
                      let currentUser = dataManager.currentUser else { return nil }
                let result = SyncEngine.mergeSyncData(package, into: dataManager, currentUserId: currentUser.userId)
                // 刷新视图
                rootViewModel.loadFromPersistence()
                return result
            },
            // 弱引用 manager：manager 的回调也持有 coordinator，避免互相持有导致页面关闭后无法释放
            send: { [weak manager] data, peer in
                guard let manager else { throw CancellationError() }
                try manager.sendData(data, to: [peer])
            },
            supportsCompression: { [weak manager] peer in
                manager?.supportsCompressedSync(with: peer) ?? false
            }
        ))
        manager.onDataReceived = { [weak coordinator] data, peer in
            coordinator?.handleIncoming(data, from: peer)
        }
        manager.onPeerDisconnected = { [weak coordinator] peer in
            coordinator?.peerDisconnected(peer)
        }
    }
    
    private func performSync() {
        guard let dataManager = rootViewModel.dataManager,
              dataManager.currentUser != nil else {
            syncResultMessage = L.defaultUnknown.localized
            showSyncResult = true
            return
        }
        guard !syncCoordinator.isSyncing else { return }
        
        multipeerManager.syncStatus = .syncing(progress: 0.5)
        // 发送给所有已连接的设备；对方会自动回传数据，结果由 syncCoordinator 汇总
        syncCoordinator.startSync(with: multipeerManager.connectedPeers)
    }
}

struct NearbyDevicesHost: View {
    @ObservedObject var rootViewModel: AppRootViewModel
    
    var body: some View {
        NavigationStack {
            NearbyDevicesView(rootViewModel: rootViewModel)
        }
        .background(Color.appBackground)
    }
}

