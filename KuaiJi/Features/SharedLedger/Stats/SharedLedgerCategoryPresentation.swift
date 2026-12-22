//
//  SharedLedgerCategoryPresentation.swift
//  KuaiJi
//
//  Names, icons and colors for shared ledger categories.
//

import SwiftUI

extension ExpenseCategory {
    var nameKey: String {
        switch self {
        case .food: return L.categoryFood
        case .transport: return L.categoryTransport
        case .accommodation: return L.categoryAccommodation
        case .entertainment: return L.categoryEntertainment
        case .utilities: return L.categoryUtilities
        case .selfImprovement: return L.categorySelfImprovement
        case .school: return L.categorySchool
        case .medical: return L.categoryMedical
        case .clothing: return L.categoryClothing
        case .investment: return L.categoryInvestment
        case .social: return L.categorySocial
        case .other: return L.categoryOther
        }
    }

    var displayName: String { nameKey.localized }

    var systemImage: String {
        switch self {
        case .food: return "fork.knife"
        case .transport: return "car.fill"
        case .accommodation: return "bed.double.fill"
        case .entertainment: return "theatermasks.fill"
        case .utilities: return "lightbulb.fill"
        case .selfImprovement: return "brain.head.profile"
        case .school: return "graduationcap.fill"
        case .medical: return "cross.case.fill"
        case .clothing: return "tshirt.fill"
        case .investment: return "chart.line.uptrend.xyaxis"
        case .social: return "person.2.fill"
        case .other: return "ellipsis.circle.fill"
        }
    }

    var color: Color { Color(hex: colorHex) ?? .gray }

    private var colorHex: String {
        switch self {
        case .food: return "FF7F50"
        case .transport: return "4C9CFF"
        case .accommodation: return "A86BFF"
        case .entertainment: return "FFB347"
        case .utilities: return "4FB286"
        case .selfImprovement: return "FF6FAF"
        case .school: return "6EC6A6"
        case .medical: return "FF6B6B"
        case .clothing: return "8E9CFF"
        case .investment: return "4DD0E1"
        case .social: return "F0C419"
        case .other: return "8D8D93"
        }
    }
}
