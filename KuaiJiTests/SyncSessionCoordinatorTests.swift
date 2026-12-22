//
//  SyncSessionCoordinatorTests.swift
//  KuaiJiTests
//
//  Nearby sync message flow: request → reply → ack, compatibility with older versions, timeouts and disconnects.
//

import Foundation
import MultipeerConnectivity
import Testing
@testable import KuaiJi

@MainActor
@Suite("Nearby sync coordinator")
struct SyncSessionCoordinatorTests {
    let peerA = MCPeerID(displayName: "Device A")
    let peerB = MCPeerID(displayName: "Device B")

    private func package(from sender: String, expenses: Int = 0) -> SyncPackage {
        let ledgerId = UUID()
        let payer = UUID()
        let items = (0..<expenses).map { index in
            SyncExpense(remoteId: UUID(), ledgerId: ledgerId, payerId: payer, title: "Dinner \(index)", amountMinorUnits: 1_000,
                        currency: .eur, date: Date(), note: "", category: .food, createdAt: Date(), updatedAt: Date(),
                        splitStrategy: .payerAA, isSettlement: false, metadata: ExpenseMetadata(includePayer: true),
                        participants: [SyncParticipant(userId: payer, shareType: .aa, shareValue: nil, actualShareMinorUnits: 500)])
        }
        let ledgers = expenses == 0 ? [] : [SyncLedger(ledgerId: ledgerId, ledgerName: "Trip", currency: .eur, createdAt: Date(),
                                                         updatedAt: Date(), expenses: items, members: [])]
        return SyncPackage(senderUserId: "\(sender)_id", senderName: sender, timestamp: Date(), ledgers: ledgers)
    }

    /// 记录一台设备的发送与合并
    final class Probe {
        var sent: [Data] = []
        var merged: [SyncPackage] = []
    }

    private func makeCoordinator(name: String,
                                 probe: Probe,
                                 compression: Bool = true,
                                 replyTimeout: TimeInterval = 5,
                                 ackTimeout: TimeInterval = 5,
                                 deliver: ((Data) -> Void)? = nil) -> SyncSessionCoordinator {
        let coordinator = SyncSessionCoordinator(replyTimeout: replyTimeout, ackTimeout: ackTimeout)
        coordinator.attach(.init(
            makePackage: { self.package(from: name) },
            merge: { package in
                probe.merged.append(package)
                return SyncResult()
            },
            send: { data, _ in
                probe.sent.append(data)
                // 与 MultipeerConnectivity 一样异步送达
                if let deliver { DispatchQueue.main.async { deliver(data) } }
            },
            supportsCompression: { _ in compression }
        ))
        return coordinator
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(3)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    // MARK: - Wire format

    @Test("Compressed, plain and ack messages all decode; compression shrinks large packages")
    func wireFormatRoundTrip() throws {
        let original = package(from: "Alice", expenses: 200)
        let plain = try SyncWire.encode(original, compressed: false)
        let compressed = try SyncWire.encode(original, compressed: true)
        #expect(plain.first == UInt8(ascii: "{"))
        #expect(compressed.starts(with: SyncWire.compressedPrefix))
        #expect(compressed.count * 3 < plain.count)

        for data in [plain, compressed] {
            guard case .package(let decoded) = try SyncWire.decode(data) else {
                Issue.record("expected a package"); return
            }
            #expect(decoded.exchangeId == original.exchangeId)
            #expect(decoded.ledgers.first?.expenses.count == 200)
        }

        let ackId = UUID()
        guard case .ack(let ack) = try SyncWire.decode(try SyncWire.encode(SyncAck(exchangeId: ackId))) else {
            Issue.record("expected an ack"); return
        }
        #expect(ack.exchangeId == ackId)
    }

    @Test("Packages from older versions (no supportsAck field) still decode")
    func legacyPackageDecodes() throws {
        let legacy = package(from: "Old")
        let json = try JSONEncoder().encode(legacy)
        #expect(String(decoding: json, as: UTF8.self).contains("supportsAck") == false)
        guard case .package(let decoded) = try SyncWire.decode(json) else {
            Issue.record("expected a package"); return
        }
        #expect(decoded.supportsAck == nil)
    }

    // MARK: - Flow

    @Test("Both sides new: reply is acknowledged and both devices finish with a result")
    func fullExchangeWithAck() async throws {
        let probeA = Probe(), probeB = Probe()
        var a: SyncSessionCoordinator!
        var b: SyncSessionCoordinator!
        a = makeCoordinator(name: "Alice", probe: probeA) { [peerA] data in b.handleIncoming(data, from: peerA) }
        b = makeCoordinator(name: "Bob", probe: probeB) { [peerB] data in a.handleIncoming(data, from: peerB) }

        a.startSync(with: [peerB])
        #expect(a.isSyncing)
        try await waitUntil { a.resultMessage != nil && b.resultMessage != nil }

        #expect(probeA.merged.map(\.senderName) == ["Bob"])
        #expect(probeB.merged.map(\.senderName) == ["Alice"])
        #expect(probeA.sent.count == 2)   // 请求 + 确认
        #expect(probeB.sent.count == 1)   // 回传
        #expect(!a.isSyncing && !b.isSyncing)
        #expect(b.resultMessage?.contains(L.syncSentBack.localized) == true)
        #expect(b.resultMessage?.contains(L.syncReplyUnconfirmed.localized) == false)
    }

    @Test("Reply from an older version finishes without sending an ack")
    func legacyReplyFinishesWithoutAck() throws {
        let probeA = Probe()
        let a = makeCoordinator(name: "Alice", probe: probeA)
        a.startSync(with: [peerB])
        guard case .package(let request) = try SyncWire.decode(try #require(probeA.sent.first)) else {
            Issue.record("expected a package"); return
        }
        #expect(request.supportsAck == true)

        var reply = package(from: "Bob")
        reply.replyTo = request.exchangeId   // 旧版本：没有 supportsAck，未压缩
        a.handleIncoming(try JSONEncoder().encode(reply), from: peerB)

        #expect(probeA.sent.count == 1)
        #expect(!a.isSyncing)
        #expect(a.resultMessage?.contains(L.syncReceivedFrom.localized("Bob")) == true)
    }

    @Test("Request from an older version is answered and finishes immediately")
    func legacyRequestFinishesImmediately() throws {
        let probeB = Probe()
        let b = makeCoordinator(name: "Bob", probe: probeB, compression: false)
        b.handleIncoming(try JSONEncoder().encode(package(from: "Old")), from: peerA)

        #expect(probeB.sent.count == 1)
        #expect(probeB.sent.first?.first == UInt8(ascii: "{"))   // 不支持压缩的对方收到未压缩数据
        #expect(!b.isSyncing)
        #expect(b.resultMessage?.contains(L.syncSentBack.localized) == true)
    }

    @Test("Disconnect while waiting for the reply ends the sync with a message")
    func disconnectEndsWaiting() {
        let a = makeCoordinator(name: "Alice", probe: Probe())
        a.startSync(with: [peerB])
        #expect(a.isSyncing)
        a.peerDisconnected(peerB)
        #expect(!a.isSyncing)
        #expect(a.resultMessage == L.syncNoReply.localized(peerB.displayName))
    }

    @Test("Missing reply times out instead of waiting forever")
    func replyTimesOut() async throws {
        let a = makeCoordinator(name: "Alice", probe: Probe(), replyTimeout: 0.05)
        a.startSync(with: [peerB])
        try await waitUntil { a.resultMessage != nil }
        #expect(!a.isSyncing)
        #expect(a.resultMessage == L.syncNoReply.localized(peerB.displayName))
    }

    @Test("Missing ack still shows the result, with a warning")
    func ackTimesOut() async throws {
        let probeB = Probe()
        let b = makeCoordinator(name: "Bob", probe: probeB, ackTimeout: 0.05)
        var request = package(from: "Alice")
        request.supportsAck = true
        b.handleIncoming(try SyncWire.encode(request, compressed: true), from: peerA)
        #expect(b.isSyncing)
        try await waitUntil { b.resultMessage != nil }
        #expect(b.resultMessage?.contains(L.syncSentBack.localized) == true)
        #expect(b.resultMessage?.contains(L.syncReplyUnconfirmed.localized) == true)
    }

    @Test("The same message delivered twice is merged once")
    func duplicateDeliveryIsIgnored() throws {
        let probeB = Probe()
        let b = makeCoordinator(name: "Bob", probe: probeB)
        let data = try SyncWire.encode(package(from: "Alice"), compressed: false)
        b.handleIncoming(data, from: peerA)
        b.handleIncoming(data, from: peerA)
        #expect(probeB.merged.count == 1)
        #expect(probeB.sent.count == 1)
    }
}
