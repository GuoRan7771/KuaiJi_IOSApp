//
//  SyncWireFormat.swift
//  KuaiJi
//
//  近场同步消息的编码与解码。
//  - 旧版本只认识未压缩的 SyncPackage JSON，因此压缩和确认消息只发给声明支持的设备。
//  - 新版本可以解析所有格式：未压缩 JSON、带前缀的压缩 JSON、确认消息。
//

import Foundation

/// 收到回传数据后发给对方的确认，对方据此确认回传已送达再结束同步
struct SyncAck: Codable, Equatable {
    static let messageType = "ack"

    var type: String = SyncAck.messageType
    /// 被确认的那条回传数据的 exchangeId
    var exchangeId: UUID
}

enum SyncWireMessage {
    case package(SyncPackage)
    case ack(SyncAck)
}

enum SyncWire {
    /// 近场同步协议版本，通过 discoveryInfo 告知对方。2：支持压缩数据与确认消息
    static let protocolVersion = 2

    /// 压缩消息的前缀。JSON 总以 "{" 开头，不会与之混淆
    static let compressedPrefix = Data("KJZ1".utf8)

    static func encode(_ package: SyncPackage, compressed: Bool) throws -> Data {
        let json = try JSONEncoder().encode(package)
        guard compressed else { return json }
        let body = try (json as NSData).compressed(using: .zlib) as Data
        return compressedPrefix + body
    }

    static func encode(_ ack: SyncAck) throws -> Data {
        try JSONEncoder().encode(ack)
    }

    static func decode(_ data: Data) throws -> SyncWireMessage {
        let json: Data
        if data.starts(with: compressedPrefix) {
            let body = Data(data.dropFirst(compressedPrefix.count))
            json = try (body as NSData).decompressed(using: .zlib) as Data
        } else {
            json = data
        }
        let decoder = JSONDecoder()
        if let ack = try? decoder.decode(SyncAck.self, from: json), ack.type == SyncAck.messageType {
            return .ack(ack)
        }
        return .package(try decoder.decode(SyncPackage.self, from: json))
    }
}
