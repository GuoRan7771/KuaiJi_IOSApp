//
//  NumberParsing.swift
//  KuaiJi
//
//  Locale-aware helpers for parsing and validating decimal numbers.
//

import Foundation

enum NumberParsing {
    static func decimalSeparator(for locale: Locale = .current) -> String {
        locale.decimalSeparator ?? "."
    }

    static func groupingSeparator(for locale: Locale = .current) -> String {
        locale.groupingSeparator ?? ","
    }

    /// Parse a decimal string using the provided locale (defaults to current).
    /// - Important: Removes grouping separators before parsing.
    static func parseDecimal(_ string: String, locale: Locale = .current) -> Decimal? {
        let clean = string.replacingOccurrences(of: groupingSeparator(for: locale), with: "")
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale
        if let number = formatter.number(from: clean) {
            let value = number.decimalValue
            // NumberFormatter 内部经由 Double 解析，会带入二进制误差（如 0.07 → 0.07000000000000001）。
            // 校验通过后按字面值精确解析；仅在两者几乎相等时采用，保证不改变解析语义。
            let literal = clean.replacingOccurrences(of: decimalSeparator(for: locale), with: ".")
            if let exact = Decimal(string: literal, locale: Locale(identifier: "en_US_POSIX")),
               abs(exact - value) < Decimal(sign: .plus, exponent: -9, significand: 1) {
                return exact
            }
            return value
        }
        return nil
    }

    /// 生成可回填到输入框的数字字符串：使用指定地区的小数分隔符、不带千位分隔符，
    /// 保证能被 `parseDecimal(_:locale:)` 再次解析（`NSDecimalNumber.stringValue` 固定使用 "."）。
    static func editableString(from value: Decimal, locale: Locale = .current) -> String {
        NSDecimalNumber(decimal: value).description(withLocale: locale)
    }

    /// 汇率：最多 6 位小数（和输入框一致），去掉末尾的 0。
    static func rateString(from value: Decimal, locale: Locale = .current) -> String {
        var source = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 6, .plain)
        return editableString(from: rounded > 0 ? rounded : value, locale: locale)
    }

    /// Validate and normalize user input for decimal numbers with a max number of fraction digits.
    /// Preserves the locale-specific decimal separator and strips grouping separators.
    static func validateDecimalInput(_ input: String, maxDecimalPlaces: Int, locale: Locale = .current, oldValue: String) -> String {
        if input.isEmpty { return input }
        let separator = decimalSeparator(for: locale)
        let cleanInput = input.replacingOccurrences(of: groupingSeparator(for: locale), with: "")

        let components = cleanInput.split(separator: Character(separator), omittingEmptySubsequences: false)
        if components.count > 2 { return oldValue }

        if components.count == 2 {
            let decimalPart = String(components[1])
            if decimalPart.count > maxDecimalPlaces {
                return "\(components[0])\(separator)\(decimalPart.prefix(maxDecimalPlaces))"
            }
        }

        if cleanInput.last?.description == separator {
            let prefix = String(cleanInput.dropLast())
            if prefix.isEmpty || parseDecimal(prefix, locale: locale) != nil {
                return cleanInput
            }
        }

        guard parseDecimal(cleanInput, locale: locale) != nil else { return oldValue }
        return cleanInput
    }
}


