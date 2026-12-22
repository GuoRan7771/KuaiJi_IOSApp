//
//  PersonalLedgerCategories.swift
//  KuaiJi
//
//  Provides category metadata used by the personal ledger module.
//

import Foundation
import SwiftUI

struct PersonalCategoryOption: Identifiable, Hashable, Sendable {
    enum Group: Sendable {
        case expense
        case income
        case neutral
    }

    var id: String { key }
    let key: String
    let nameKey: String?
    let customName: String?
    let systemImage: String
    let group: Group
    let color: Color
    let mappedSystemCategory: ExpenseCategory?
    let isCustom: Bool

    var localizedName: String {
        if let name = customName { return name }
        return nameKey?.localized ?? key.capitalized
    }

    static func defaultCategories(for kind: PersonalTransactionKind) -> [PersonalCategoryOption] {
        switch kind {
        case .expense: return systemExpenseCategories
        case .income: return systemIncomeCategories
        case .fee: return feeCategories
        }
    }

    static let commonExpenseKeys: [String] = ExpenseCategory.allCases.map { $0.rawValue }

    init(key: String,
         nameKey: String,
         systemImage: String,
         group: Group,
         color: Color,
         mappedSystemCategory: ExpenseCategory? = nil,
         isCustom: Bool = false) {
        self.key = key
        self.nameKey = nameKey
        self.customName = nil
        self.systemImage = systemImage
        self.group = group
        self.color = color
        self.mappedSystemCategory = mappedSystemCategory
        self.isCustom = isCustom
    }

    init(customKey: String,
         name: String,
         systemImage: String,
         group: Group,
         color: Color,
         mappedSystemCategory: ExpenseCategory?) {
        self.key = customKey
        self.nameKey = nil
        self.customName = name
        self.systemImage = systemImage
        self.group = group
        self.color = color
        self.mappedSystemCategory = mappedSystemCategory
        self.isCustom = true
    }
}

private let systemCategoryColorHex: [String: String] = [
    // Income
    "salary": "36CFC9",
    "bonus": "FF9F59",
    "investmentIncome": "6AA9FF",
    "sideHustle": "B072F4",
    "giftIncome": "F06292",
    "refund": "7BC6F6",
    "otherIncome": "94A3B8",
    // Neutral / fees
    "fees": "A05A2C"
]

private func systemCategoryColor(for key: String) -> Color {
    if let hex = systemCategoryColorHex[key], let color = Color(hex: hex) {
        return color
    }
    return Color.appBrand
}

let systemExpenseCategories: [PersonalCategoryOption] = ExpenseCategory.allCases.map { category in
    PersonalCategoryOption(key: category.rawValue,
                           nameKey: category.nameKey,
                           systemImage: category.systemImage,
                           group: .expense,
                           color: category.color)
}

let systemIncomeCategories: [PersonalCategoryOption] = [
    PersonalCategoryOption(key: "salary", nameKey: "personal.category.salary", systemImage: "banknote", group: .income, color: systemCategoryColor(for: "salary")),
    PersonalCategoryOption(key: "bonus", nameKey: "personal.category.bonus", systemImage: "gift.fill", group: .income, color: systemCategoryColor(for: "bonus")),
    PersonalCategoryOption(key: "investment", nameKey: "personal.category.investment", systemImage: "chart.line.uptrend.xyaxis", group: .income, color: systemCategoryColor(for: "investmentIncome")),
    PersonalCategoryOption(key: "sideHustle", nameKey: "personal.category.sideHustle", systemImage: "briefcase.fill", group: .income, color: systemCategoryColor(for: "sideHustle")),
    PersonalCategoryOption(key: "giftIncome", nameKey: "personal.category.giftIncome", systemImage: "sparkles", group: .income, color: systemCategoryColor(for: "giftIncome")),
    PersonalCategoryOption(key: "refund", nameKey: "personal.category.refund", systemImage: "arrow.uturn.backward", group: .income, color: systemCategoryColor(for: "refund")),
    PersonalCategoryOption(key: "otherIncome", nameKey: "personal.category.otherIncome", systemImage: "square.grid.2x2", group: .income, color: systemCategoryColor(for: "otherIncome"))
]

let feeCategories: [PersonalCategoryOption] = [
    PersonalCategoryOption(key: "fees", nameKey: "personal.category.fees", systemImage: "creditcard", group: .neutral, color: systemCategoryColor(for: "fees"))
]

let legacyExpenseIconMap: [String: String] = [
    "shopping": "bag.fill",
    "housing": "house.fill",
    "health": "cross.case.fill",
    "education": "book.fill",
    "fees": "creditcard",
    "travel": "airplane",
    "utilities": "bolt.fill",
    "entertainment": "gamecontroller.fill"
]

let personalCategoryFallbackPalette: [Color] = [
    Color(red: 0.46, green: 0.33, blue: 0.93),
    Color(red: 0.99, green: 0.53, blue: 0.31),
    Color(red: 0.16, green: 0.68, blue: 0.93),
    Color(red: 0.19, green: 0.74, blue: 0.52),
    Color(red: 0.98, green: 0.46, blue: 0.71),
    Color(red: 0.96, green: 0.77, blue: 0.36),
    Color(red: 0.38, green: 0.69, blue: 0.98),
    Color(red: 0.57, green: 0.39, blue: 0.93),
    Color(red: 0.98, green: 0.65, blue: 0.33),
    Color(red: 0.24, green: 0.60, blue: 0.99)
]

func hashedCategoryColor(for key: String) -> Color {
    let hash = key.unicodeScalars.reduce(into: UInt64(0)) { partial, scalar in
        partial = partial &* 31 &+ UInt64(scalar.value)
    }
    let index = Int(hash % UInt64(personalCategoryFallbackPalette.count))
    return personalCategoryFallbackPalette[index]
}
