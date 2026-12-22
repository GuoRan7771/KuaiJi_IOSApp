//
//  CSVFile.swift
//  KuaiJi
//
//  生成 CSV：按 RFC 4180 加引号，带 UTF-8 BOM（Excel 才不会把中文显示成乱码）。
//

import Foundation

enum CSVFile {
    static func text(rows: [[String]]) -> String {
        "\u{FEFF}" + rows.map { $0.map(field).joined(separator: ",") + "\r\n" }.joined()
    }

    /// 写到临时文件夹，返回可分享的文件。
    static func write(rows: [[String]], name: String) throws -> URL {
        let safeName = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r")).joined(separator: "_")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).csv")
        try text(rows: rows).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// 用户写的文字（备注、名称）：以 = + - @ 开头时表格软件会当成公式执行，前面加一个单引号。
    static func userText(_ value: String) -> String {
        guard let first = value.first, "=+-@\t\r".contains(first) else { return value }
        return "'" + value
    }

    static func timestamp(_ date: Date) -> String {
        format(date, "yyyy-MM-dd HH:mm")
    }

    static func day(_ date: Date) -> String {
        format(date, "yyyy-MM-dd")
    }

    /// 固定格式必须用固定地区，否则在佛历、和历等设置下年份会不对。
    private static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    private static func field(_ value: String) -> String {
        guard value.contains(where: { ",\"\n\r".contains($0) || $0 == "\r\n" }) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

extension CSVFile {
    /// 个人账本的记录和转账。
    static func personalRows(_ records: [PersonalRecordRowViewData]) -> [[String]] {
        let header = [L.personalFieldDate, L.personalFieldAccount, L.personalFieldType, L.personalFieldCategory,
                      L.personalFieldAmount, L.personalFieldCurrency, L.personalFieldNote].map(\.localized)
        return [header] + records.map { record in
            let amount = SettlementMath.decimal(fromMinorUnits: abs(record.amountMinorUnits), scale: 2)
            return [timestamp(record.occurredAt),
                    userText(record.transferDescription ?? record.accountName),
                    record.kindDisplay,
                    userText(record.categoryName),
                    NSDecimalNumber(decimal: amount).stringValue,
                    record.currency.rawValue,
                    userText(record.note)]
        }
    }
}
