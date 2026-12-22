//
//  MultipeerManager.swift
//  KuaiJi
//
//  蓝牙/近场数据共享管理器
//

import Foundation
@preconcurrency import MultipeerConnectivity
import SwiftUI
import Combine
import UIKit

enum SyncStatus: Equatable {
    case idle
    case discovering
    case connecting
    case syncing(progress: Double)
    case completed
    case error(String)
}

/// 单个附近设备在界面上的连接状态
enum PeerConnectionState: Equatable {
    case available
    case connecting
    case connected
}

@MainActor
final class MultipeerManager: NSObject, ObservableObject {
    private static let peerIdStorageKey = "MultipeerManager.savedPeerID"
    /// 本机安装实例的唯一标识（与显示名无关，iOS 16+ 设备名大多都是“iPhone”）
    private static let instanceKeyStorageKey = "MultipeerManager.instanceKey"
    /// discoveryInfo 中携带本机唯一标识的字段
    private static let discoveryKeyField = "kid"
    /// discoveryInfo 中携带近场同步协议版本的字段（见 SyncWire.protocolVersion）
    private static let syncVersionField = "sv"
    /// 单次邀请超时。蜂窝网络下只能走蓝牙/点对点 Wi‑Fi，握手比局域网慢得多
    private static let invitationTimeout: TimeInterval = 30
    /// 主动连接失败后的自动重试次数
    private static let maxAutoRetries = 2
    /// 自动重试前的等待时间
    private static let retryDelayNanoseconds: UInt64 = 1_500_000_000

    @Published var availablePeers: [MCPeerID] = []
    @Published var connectedPeers: [MCPeerID] = []
    /// 正在连接（含等待自动重试）的设备
    @Published private(set) var connectingPeers: [MCPeerID] = []
    @Published var isAdvertising = false
    @Published var isBrowsing = false
    @Published var syncStatus: SyncStatus = .idle
    /// 广播或搜索无法启动（通常是没有授予“本地网络”权限）
    @Published private(set) var discoveryFailed = false

    private let peerID: MCPeerID
    private let localKey: String
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?

    /// 每一次连接尝试（发出邀请或接受邀请）都使用独立的 MCSession。
    /// 以前所有邀请共用一个 session：双方同时点“连接”时，两次握手挤在同一个 session 里互相打断，
    /// 结果双方都连不上。拆开后，交叉邀请由下面的仲裁规则只保留一条。
    private var links: [PeerLink] = []
    /// 对端实例标识（来自 discoveryInfo 或邀请 context）
    private var remoteKeys: [MCPeerID: String] = [:]
    /// 对端声明的同步协议版本（来自 discoveryInfo；旧版本没有）
    private var remoteSyncVersions: [MCPeerID: Int] = [:]
    private var foregroundObserver: NSObjectProtocol?
    /// 用户点过“连接”、还没连上、由本机负责发起（和重试）的设备
    private var pendingRequests: Set<MCPeerID> = []
    private var retryCounts: [MCPeerID: Int] = [:]
    private var retryTasks: [MCPeerID: Task<Void, Never>] = [:]

    private let serviceType = "kuaiji-sync"

    var onDataReceived: ((Data, MCPeerID) -> Void)?
    /// 已连接的设备断开时回调（用于结束正在等待该设备的同步）
    var onPeerDisconnected: ((MCPeerID) -> Void)?

    var currentDeviceName: String {
        Self.getDeviceName()
    }

    /// 界面展示用的设备列表：搜索到的设备 + 正在连接/已连接的设备。
    /// 蜂窝环境下搜索结果会因蓝牙/点对点 Wi‑Fi 切换短暂丢失，连接中的设备不应因此从列表消失。
    var displayPeers: [MCPeerID] {
        var result = availablePeers
        for peer in connectedPeers where !result.contains(peer) {
            result.append(peer)
        }
        for peer in connectingPeers where !result.contains(peer) {
            result.append(peer)
        }
        return result
    }

    func connectionState(for peer: MCPeerID) -> PeerConnectionState {
        if connectedPeers.contains(peer) { return .connected }
        if connectingPeers.contains(peer) { return .connecting }
        return .available
    }

    // 获取真实的设备名称（静态方法）
    private static func getDeviceName() -> String {
        var deviceName = ""

        // 方法1: 尝试从 ProcessInfo 获取（iOS 16+）
        if #available(iOS 16.0, *) {
            let hostName = ProcessInfo.processInfo.hostName
            if !hostName.isEmpty && hostName != "localhost" {
                deviceName = hostName
            }
        }

        // 方法2: 使用 UIDevice.current.name
        if deviceName.isEmpty {
            deviceName = UIDevice.current.name
        }

        // 清理设备名称：去除 .local 后缀
        if deviceName.hasSuffix(".local") {
            deviceName = String(deviceName.dropLast(6))
        }

        return deviceName
    }

    override init() {
        // 优先从本地持久化中恢复稳定的 MCPeerID，避免设备名称变更导致的身份漂移
        if let saved = UserDefaults.standard.data(forKey: Self.peerIdStorageKey),
           let restored = try? NSKeyedUnarchiver.unarchivedObject(ofClass: MCPeerID.self, from: saved) {
            self.peerID = restored
        } else {
            let deviceName = Self.getDeviceName()
            let trimmed = String(deviceName.prefix(63)) // MC 要求最长 63
            let newPeer = MCPeerID(displayName: trimmed)
            self.peerID = newPeer
            if let data = try? NSKeyedArchiver.archivedData(withRootObject: newPeer, requiringSecureCoding: true) {
                UserDefaults.standard.set(data, forKey: Self.peerIdStorageKey)
            }
        }

        if let savedKey = UserDefaults.standard.string(forKey: Self.instanceKeyStorageKey), !savedKey.isEmpty {
            self.localKey = savedKey
        } else {
            let newKey = UUID().uuidString
            UserDefaults.standard.set(newKey, forKey: Self.instanceKeyStorageKey)
            self.localKey = newKey
        }
        super.init()

        // 回到前台后重新开始广播和搜索：系统在后台会停止它们，恢复后常常搜不到对方
        foregroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.restartDiscoveryAfterForeground()
            }
        }
    }

    deinit {
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
    }

    /// 对方是否支持压缩的同步数据（新版本协议）
    func supportsCompressedSync(with peer: MCPeerID) -> Bool {
        (remoteSyncVersions[peer] ?? 0) >= SyncWire.protocolVersion
    }

    private func restartDiscoveryAfterForeground() {
        let wasAdvertising = advertiser != nil
        let wasBrowsing = browser != nil
        if wasAdvertising {
            stopAdvertising()
            startAdvertising()
        }
        if wasBrowsing {
            stopBrowsing()
            startBrowsing()
        }
        refreshConnectionState()
    }

    // MARK: - 广播和发现

    func startAdvertising() {
        guard advertiser == nil else { return }

        discoveryFailed = false
        let advertiser = MCNearbyServiceAdvertiser(
            peer: peerID,
            discoveryInfo: [Self.discoveryKeyField: localKey,
                            Self.syncVersionField: String(SyncWire.protocolVersion)],
            serviceType: serviceType
        )
        advertiser.delegate = self
        advertiser.startAdvertisingPeer()
        self.advertiser = advertiser
        isAdvertising = true
        syncStatus = .discovering
    }

    func stopAdvertising() {
        advertiser?.stopAdvertisingPeer()
        advertiser?.delegate = nil
        advertiser = nil
        isAdvertising = false
    }

    func startBrowsing() {
        guard browser == nil else { return }

        discoveryFailed = false
        let browser = MCNearbyServiceBrowser(peer: peerID, serviceType: serviceType)
        browser.delegate = self
        browser.startBrowsingForPeers()
        self.browser = browser
        isBrowsing = true
        syncStatus = .discovering
    }

    func stopBrowsing() {
        browser?.stopBrowsingForPeers()
        browser?.delegate = nil
        browser = nil
        isBrowsing = false
        availablePeers.removeAll()
    }

    // MARK: - 连接管理

    func invitePeer(_ peer: MCPeerID) {
        // 已连接或正在连接时忽略重复点击：对同一设备重复发邀请会打断正在进行的握手
        guard connectionState(for: peer) == .available else { return }

        pendingRequests.insert(peer)
        retryCounts[peer] = 0
        sendInvitation(to: peer)
    }

    func disconnectAll() {
        for task in retryTasks.values {
            task.cancel()
        }
        retryTasks.removeAll()
        retryCounts.removeAll()
        pendingRequests.removeAll()

        let current = links
        links.removeAll()
        for link in current {
            link.shutdown()
        }

        connectedPeers.removeAll()
        connectingPeers.removeAll()
        stopAdvertising()
        stopBrowsing()
        syncStatus = .idle
    }

    private func sendInvitation(to peer: MCPeerID) {
        guard let browser = browser else {
            // 搜索已经停止，无法再发邀请
            clearPendingRequest(for: peer)
            refreshConnectionState()
            return
        }
        guard !isConnected(to: peer), !hasLink(to: peer) else {
            refreshConnectionState()
            return
        }

        let session = makeSession()
        links.append(PeerLink(session: session, peer: peer, role: .outgoing))
        // 在邀请里带上本机标识，对方据此判断“同时点连接”时由谁发起
        browser.invitePeer(peer, to: session, withContext: Data(localKey.utf8), timeout: Self.invitationTimeout)
        refreshConnectionState()
    }

    private func makeSession() -> MCSession {
        let session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        return session
    }

    private func close(_ link: PeerLink) {
        links.removeAll { $0 === link }
        link.shutdown()
    }

    private func isConnected(to peer: MCPeerID) -> Bool {
        links.contains { $0.session.connectedPeers.contains(peer) }
    }

    private func hasLink(to peer: MCPeerID) -> Bool {
        links.contains { $0.peer == peer }
    }

    /// 双方都点了“连接”时，只让标识较小的一方发起，另一方接受。两边用同一对标识比较，结论一致。
    private func localSideShouldInitiate(with peer: MCPeerID) -> Bool {
        guard let remoteKey = remoteKeys[peer], remoteKey != localKey else {
            // 对方是没有标识的旧版本：沿用旧行为，接受对方邀请
            return false
        }
        return localKey < remoteKey
    }

    // MARK: - 自动重试

    private func scheduleRetry(for peer: MCPeerID) {
        guard pendingRequests.contains(peer) else { return }

        let attempts = retryCounts[peer] ?? 0
        guard attempts < Self.maxAutoRetries else {
            clearPendingRequest(for: peer)
            return
        }
        retryCounts[peer] = attempts + 1

        retryTasks[peer]?.cancel()
        retryTasks[peer] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.retryDelayNanoseconds)
            guard !Task.isCancelled, let self = self else { return }
            self.retryTasks[peer] = nil
            self.retryIfStillNeeded(peer)
        }
    }

    private func retryIfStillNeeded(_ peer: MCPeerID) {
        defer { refreshConnectionState() }
        guard pendingRequests.contains(peer), !isConnected(to: peer), !hasLink(to: peer) else { return }
        guard availablePeers.contains(peer) else {
            // 对方已经不在搜索结果里，放弃；重新出现后用户可再点连接
            clearPendingRequest(for: peer)
            return
        }
        sendInvitation(to: peer)
    }

    private func clearPendingRequest(for peer: MCPeerID) {
        pendingRequests.remove(peer)
        retryCounts[peer] = nil
        retryTasks[peer]?.cancel()
        retryTasks[peer] = nil
    }

    // MARK: - 状态汇总

    private func refreshConnectionState() {
        let previouslyConnected = connectedPeers
        var connected: [MCPeerID] = []
        for link in links {
            for peer in link.session.connectedPeers where !connected.contains(peer) {
                connected.append(peer)
            }
        }
        // 保持原有顺序，避免列表跳动
        let orderedConnected = connectedPeers.filter { connected.contains($0) }
            + connected.filter { !connectedPeers.contains($0) }
        if orderedConnected != connectedPeers {
            connectedPeers = orderedConnected
        }
        for peer in previouslyConnected where !orderedConnected.contains(peer) {
            onPeerDisconnected?(peer)
        }

        var connecting: [MCPeerID] = []
        for link in links where !connected.contains(link.peer) && !connecting.contains(link.peer) {
            connecting.append(link.peer)
        }
        let waitingForRetry = pendingRequests
            .filter { !connected.contains($0) && !connecting.contains($0) }
            .sorted { $0.displayName < $1.displayName }
        connecting.append(contentsOf: waitingForRetry)
        if connecting != connectingPeers {
            connectingPeers = connecting
        }

        if !connecting.isEmpty {
            if syncStatus == .idle || syncStatus == .discovering {
                syncStatus = .connecting
            }
        } else if syncStatus == .connecting {
            syncStatus = .idle
        }
    }

    // MARK: - 数据发送

    func sendData(_ data: Data, to peers: [MCPeerID]) throws {
        guard !peers.isEmpty else { return }

        let sentCount = try send(data, to: Set(peers))
        guard sentCount > 0 else {
            throw NSError(domain: "MultipeerManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "No connected peers"])
        }
    }

    /// 每个设备只通过一个已连接的 session 发送一次
    @discardableResult
    private func send(_ data: Data, to targets: Set<MCPeerID>) throws -> Int {
        var remaining = targets
        var sentCount = 0
        for link in links {
            let recipients = link.session.connectedPeers.filter { remaining.contains($0) }
            guard !recipients.isEmpty else { continue }
            try link.session.send(data, toPeers: recipients, with: .reliable)
            recipients.forEach { remaining.remove($0) }
            sentCount += recipients.count
        }
        return sentCount
    }

    // MARK: - 事件处理（主线程）

    private func handleStateChange(_ state: MCSessionState, peer: MCPeerID, session: MCSession) {
        // 已经关闭的 session 的迟到回调直接忽略
        guard let link = links.first(where: { $0.session === session }) else { return }

        switch state {
        case .connected:
            if peer == link.peer {
                clearPendingRequest(for: peer)
            }
            syncStatus = .idle

        case .connecting:
            break

        case .notConnected:
            if peer == link.peer {
                close(link)
                // 只有发起方负责重试，避免两边同时重连再次形成交叉邀请
                if link.role == .outgoing {
                    scheduleRetry(for: peer)
                }
            }

        @unknown default:
            break
        }

        refreshConnectionState()
    }

    private func handleInvitation(from peer: MCPeerID, remoteKey: String?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        if let remoteKey = remoteKey, !remoteKey.isEmpty {
            remoteKeys[peer] = remoteKey
        }

        // 已经连上了：多半是对方交叉邀请时迟到的那一份，拒绝以免打断现有连接
        if isConnected(to: peer) {
            invitationHandler(false, nil)
            return
        }

        let outgoing = links.filter { $0.peer == peer && $0.role == .outgoing }
        if !outgoing.isEmpty {
            // 双方几乎同时点了“连接”
            if localSideShouldInitiate(with: peer) {
                // 由本机发起：拒绝对方的邀请，对方会接受本机的邀请
                invitationHandler(false, nil)
                return
            }
            // 由对方发起：撤回本机的邀请，改为接受对方的
            outgoing.forEach { close($0) }
        }

        // 连接改由对方负责，本机不再自动重试
        clearPendingRequest(for: peer)

        // 对方重新发起邀请，说明它那边之前的尝试已经失败，丢掉旧的半开连接
        links.filter { $0.peer == peer && $0.role == .incoming }.forEach { close($0) }

        let session = makeSession()
        links.append(PeerLink(session: session, peer: peer, role: .incoming))
        invitationHandler(true, session)
        refreshConnectionState()
    }

    private func handleFoundPeer(_ peer: MCPeerID, info: [String: String]?) {
        if let version = info?[Self.syncVersionField].flatMap(Int.init) {
            remoteSyncVersions[peer] = version
        }
        if let key = info?[Self.discoveryKeyField], !key.isEmpty {
            // 同一台设备换了 MCPeerID（例如重装 App）：用新的替换旧条目
            availablePeers.removeAll { existing in
                existing != peer
                    && remoteKeys[existing] == key
                    && connectionState(for: existing) == .available
            }
            remoteKeys[peer] = key
        } else {
            // 旧版本没有标识：同名且未在连接中的旧条目视为过期实例，替换掉
            availablePeers.removeAll { existing in
                existing != peer
                    && remoteKeys[existing] == nil
                    && existing.displayName == peer.displayName
                    && connectionState(for: existing) == .available
            }
        }

        if !availablePeers.contains(peer) {
            availablePeers.append(peer)
        }
    }

    private func handleLostPeer(_ peer: MCPeerID) {
        availablePeers.removeAll { $0 == peer }
    }

    private func handleDiscoveryFailure(_ error: Error) {
        print("[MultipeerManager] 无法启动附近设备发现: \(error)")
        discoveryFailed = true
        syncStatus = .error(error.localizedDescription)
    }
}

// MARK: - PeerLink

/// 一次连接尝试：一个独立的 MCSession 对应一台对端设备
private final class PeerLink {
    enum Role {
        /// 本机发出的邀请
        case outgoing
        /// 本机接受的邀请
        case incoming
    }

    let session: MCSession
    let peer: MCPeerID
    let role: Role

    init(session: MCSession, peer: MCPeerID, role: Role) {
        self.session = session
        self.peer = peer
        self.role = role
    }

    func shutdown() {
        // 先摘掉 delegate，关闭后的回调不再进入状态机
        session.delegate = nil
        // MCSession 断开（尤其握手进行中时）可能阻塞调用线程，放到后台执行，避免主线程卡住
        let session = self.session
        let peer = self.peer
        DispatchQueue.global(qos: .utility).async {
            session.cancelConnectPeer(peer)
            session.disconnect()
        }
    }
}

// MARK: - MCSessionDelegate
// 回调统一经主队列按到达顺序处理：各自创建的 Task 不保证执行顺序，连接状态可能被乱序处理

extension MultipeerManager: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.handleStateChange(state, peer: peerID, session: session) }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.onDataReceived?(data, peerID) }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {
        // 不使用流
    }

    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {
        // 不使用资源传输
    }

    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {
        // 不使用资源传输
    }

    nonisolated func session(_ session: MCSession, didReceiveCertificate certificate: [Any]?, fromPeer peerID: MCPeerID, certificateHandler: @escaping (Bool) -> Void) {
        // 未使用自定义证书，直接接受，避免握手卡在证书校验
        certificateHandler(true)
    }
}

// MARK: - MCNearbyServiceAdvertiserDelegate

extension MultipeerManager: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        let remoteKey = context.flatMap { String(data: $0, encoding: .utf8) }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.handleInvitation(from: peerID, remoteKey: remoteKey, invitationHandler: invitationHandler) }
        }
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.handleDiscoveryFailure(error) }
        }
    }
}

// MARK: - MCNearbyServiceBrowserDelegate

extension MultipeerManager: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String : String]?) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.handleFoundPeer(peerID, info: info) }
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.handleLostPeer(peerID) }
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.handleDiscoveryFailure(error) }
        }
    }
}
