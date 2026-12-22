//
//  SyncSessionCoordinator.swift
//  KuaiJi
//
//  近场同步的收发流程：发出请求 → 对方合并并回传 → 本机合并并确认。
//  每一步都有超时与断线处理，避免一方一直等待；回传方在对方确认收到后才结束，
//  防止关闭页面断开连接时把还在发送的回传数据截断。
//

import Foundation
import MultipeerConnectivity

@MainActor
final class SyncSessionCoordinator: ObservableObject {
    struct Dependencies {
        /// 生成本机要发送的数据；无法生成时返回 nil
        var makePackage: () -> SyncPackage?
        /// 合并对方数据；返回 nil 表示本机暂时无法处理（如尚未完成首次设置），忽略该消息
        var merge: (SyncPackage) -> SyncResult?
        var send: (Data, MCPeerID) throws -> Void
        /// 对方是否支持压缩数据（新版本协议）
        var supportsCompression: (MCPeerID) -> Bool
    }

    private struct PendingExchange {
        let peer: MCPeerID
        /// 回传方：确认后要展示的同步结果
        var message: String?
        var timeoutTask: Task<Void, Never>?
    }

    /// 是否有尚未结束的同步（等待回传或等待确认）
    @Published private(set) var isSyncing = false
    @Published private(set) var progressText: String?
    /// 所有进行中的同步结束后给出的结果，界面展示后置为 nil
    @Published var resultMessage: String?

    private var dependencies: Dependencies?
    /// 本机发出的请求：请求 exchangeId → 对方
    private var pendingReplies: [UUID: PendingExchange] = [:]
    /// 本机发出的回传：回传 exchangeId → 对方
    private var pendingAcks: [UUID: PendingExchange] = [:]
    private var messages: [String] = []
    /// 已处理过的消息，防止重复合并或来回回传
    private static var processedExchangeIds = Set<UUID>()

    private let replyTimeout: TimeInterval
    private let ackTimeout: TimeInterval

    /// - Parameters:
    ///   - replyTimeout: 等待对方回传的最长时间（蓝牙传输较慢，留足余量）
    ///   - ackTimeout: 回传后等待对方确认的最长时间
    init(replyTimeout: TimeInterval = 90, ackTimeout: TimeInterval = 20) {
        self.replyTimeout = replyTimeout
        self.ackTimeout = ackTimeout
    }

    func attach(_ dependencies: Dependencies) {
        self.dependencies = dependencies
    }

    // MARK: - 发起同步

    func startSync(with peers: [MCPeerID]) {
        guard let dependencies, !peers.isEmpty else { return }
        guard var package = dependencies.makePackage() else {
            messages.append(L.syncErrorPreparing.localized)
            finishIfIdle()
            return
        }
        package.replyTo = nil
        package.supportsAck = true

        for peer in peers {
            // 每台设备使用独立的 exchangeId，回传与超时一一对应
            package.exchangeId = UUID()
            guard let data = try? SyncWire.encode(package, compressed: dependencies.supportsCompression(peer)) else {
                messages.append(L.syncErrorEncoding.localized)
                continue
            }
            // 先登记再发送：即使回传来得很快也能对上
            let exchangeId = package.exchangeId
            pendingReplies[exchangeId] = PendingExchange(peer: peer, timeoutTask: makeTimeout(replyTimeout) { coordinator in
                coordinator.replyMissing(exchangeId)
            })
            do {
                try dependencies.send(data, peer)
            } catch {
                pendingReplies.removeValue(forKey: exchangeId)?.timeoutTask?.cancel()
                messages.append(L.syncSendBackError.localized(error.localizedDescription))
            }
        }
        finishIfIdle()
    }

    // MARK: - 接收

    func handleIncoming(_ data: Data, from peer: MCPeerID) {
        guard let dependencies else { return }
        let message: SyncWireMessage
        do {
            message = try SyncWire.decode(data)
        } catch {
            messages.append(L.syncErrorInvalidData.localized)
            finishIfIdle()
            return
        }

        switch message {
        case .ack(let ack):
            if let pending = pendingAcks.removeValue(forKey: ack.exchangeId) {
                pending.timeoutTask?.cancel()
                if let text = pending.message { messages.append(text) }
            }
            finishIfIdle()

        case .package(let package):
            guard !Self.processedExchangeIds.contains(package.exchangeId) else { return }
            guard let result = dependencies.merge(package) else { return }
            Self.processedExchangeIds.insert(package.exchangeId)
            let received = L.syncReceivedFrom.localized(package.senderName) + "\n" + result.summary

            if let requestId = package.replyTo {
                handleReply(package, requestId: requestId, received: received, from: peer, dependencies: dependencies)
            } else {
                handleRequest(package, received: received, from: peer, dependencies: dependencies)
            }
            finishIfIdle()
        }
    }

    /// 对方回传了数据：本次同步完成，告知对方已收到
    private func handleReply(_ reply: SyncPackage, requestId: UUID, received: String, from peer: MCPeerID, dependencies: Dependencies) {
        pendingReplies.removeValue(forKey: requestId)?.timeoutTask?.cancel()
        messages.append(received)
        if reply.supportsAck == true, let ack = try? SyncWire.encode(SyncAck(exchangeId: reply.exchangeId)) {
            try? dependencies.send(ack, peer)
        }
    }

    /// 对方发起同步：合并后自动回传本机数据（回传不再触发对方回传，避免循环）
    private func handleRequest(_ request: SyncPackage, received: String, from peer: MCPeerID, dependencies: Dependencies) {
        guard var reply = dependencies.makePackage() else {
            messages.append(received)
            return
        }
        reply.exchangeId = UUID()
        reply.replyTo = request.exchangeId
        reply.supportsAck = true
        guard let data = try? SyncWire.encode(reply, compressed: dependencies.supportsCompression(peer)) else {
            messages.append(L.syncErrorEncoding.localized)
            return
        }

        let success = L.syncBidirectionalComplete.localized + "\n\n" + received + "\n\n" + L.syncSentBack.localized
        // 只有声明会确认的新版本才等待确认；旧版本沿用原来的行为，立即给出结果
        let waitsForAck = request.supportsAck == true
        let replyId = reply.exchangeId
        if waitsForAck {
            pendingAcks[replyId] = PendingExchange(peer: peer, message: success, timeoutTask: makeTimeout(ackTimeout) { coordinator in
                coordinator.ackMissing(replyId)
            })
        }
        do {
            try dependencies.send(data, peer)
            if !waitsForAck { messages.append(success) }
        } catch {
            pendingAcks.removeValue(forKey: replyId)?.timeoutTask?.cancel()
            messages.append(received + "\n\n" + L.syncSendBackError.localized(error.localizedDescription))
        }
    }

    // MARK: - 断线与超时

    func peerDisconnected(_ peer: MCPeerID) {
        for (id, pending) in pendingReplies where pending.peer == peer {
            replyMissing(id)
        }
        for (id, pending) in pendingAcks where pending.peer == peer {
            ackMissing(id)
        }
    }

    private func replyMissing(_ exchangeId: UUID) {
        guard let pending = pendingReplies.removeValue(forKey: exchangeId) else { return }
        pending.timeoutTask?.cancel()
        messages.append(L.syncNoReply.localized(pending.peer.displayName))
        finishIfIdle()
    }

    private func ackMissing(_ exchangeId: UUID) {
        guard let pending = pendingAcks.removeValue(forKey: exchangeId) else { return }
        pending.timeoutTask?.cancel()
        // 数据已合并、回传已发出，只是无法确认对方收到
        messages.append((pending.message.map { $0 + "\n\n" } ?? "") + L.syncReplyUnconfirmed.localized)
        finishIfIdle()
    }

    private func makeTimeout(_ seconds: TimeInterval, action: @escaping (SyncSessionCoordinator) -> Void) -> Task<Void, Never> {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            action(self)
        }
    }

    // MARK: - 状态

    private func finishIfIdle() {
        if pendingReplies.isEmpty && pendingAcks.isEmpty {
            isSyncing = false
            progressText = nil
            if !messages.isEmpty {
                resultMessage = messages.joined(separator: "\n\n")
                messages.removeAll()
            }
        } else {
            isSyncing = true
            progressText = pendingReplies.isEmpty
                ? L.syncWaitingConfirmation.localized
                : L.syncWaitingResponse.localized(pendingReplies.count)
        }
    }

    /// 离开同步页面时调用：取消所有等待，不再给出结果
    func reset() {
        for pending in pendingReplies.values { pending.timeoutTask?.cancel() }
        for pending in pendingAcks.values { pending.timeoutTask?.cancel() }
        pendingReplies.removeAll()
        pendingAcks.removeAll()
        messages.removeAll()
        isSyncing = false
        progressText = nil
        resultMessage = nil
    }
}
