//
//  SettingsNavigator.swift
//  KuaiJi
//

import SwiftUI

struct SettingsNavigator: View {
    @ObservedObject var viewModel: SettingsScreenModel
    @ObservedObject var rootViewModel: AppRootViewModel
    @ObservedObject var personalLedgerRoot: PersonalLedgerRootViewModel
    @StateObject private var personalSettingsModel: PersonalLedgerSettingsViewModel
    
    init(viewModel: SettingsScreenModel, rootViewModel: AppRootViewModel, personalLedgerRoot: PersonalLedgerRootViewModel) {
        self.viewModel = viewModel
        self.rootViewModel = rootViewModel
        self.personalLedgerRoot = personalLedgerRoot
        _personalSettingsModel = StateObject(wrappedValue: personalLedgerRoot.makeSettingsViewModel())
    }
    
    @EnvironmentObject private var appState: AppState
    @Environment(\.isFoldable) private var isFoldable
    /// iPhone Duo 右栏里开着的那一页；nil 是没点开（收成一栏时就是设置首页）。
    @State private var route: SettingsRoute?

    var body: some View {
        Group {
            if isFoldable {
                splitBody
            } else {
                NavigationStack {
                    settings(route: nil)
                }
            }
        }
        .background(Color.appBackground)
    }

    /// iPhone Duo：设置首页在左栏，下一层在右栏打开；右栏没点开东西时显示账户管理。
    private var splitBody: some View {
        FoldableSplitView(isShowingDetail: Binding(get: { route != nil }, set: { if !$0 { route = nil } })) {
            settings(route: $route)
                #if DEBUG
                .onAppear {
                    switch DemoData.open {
                    case "templates": route = .templates
                    case "csv":
                        // 顺便滚到「数据管理」，看得见高亮的那一行
                        route = .personalCSVExport
                        appState.settingsDeepLink = .dataManagement
                    default: break
                    }
                }
                #endif
        } detail: {
            NavigationStack {
                FoldableDetailRoot(route: route, defaultRoute: SettingsRoute.personalAccounts) { route in
                    SettingsDestinationView(route: route, personalLedgerRoot: personalLedgerRoot)
                }
            }
        }
    }

    private func settings(route: Binding<SettingsRoute?>?) -> some View {
        SettingsView(viewModel: viewModel,
                     rootViewModel: rootViewModel,
                     personalSettingsViewModel: personalSettingsModel,
                     personalLedgerRoot: personalLedgerRoot,
                     route: route)
    }
}

/// 设置里点开的下一层页面。
enum SettingsRoute: Hashable {
    case usageGuide
    case personalAccounts
    case personalCSVExport
    case templates
    case personalCategories
}

struct SettingsDestinationView: View {
    let route: SettingsRoute
    let personalLedgerRoot: PersonalLedgerRootViewModel

    var body: some View {
        switch route {
        case .usageGuide:
            UsageGuideView()
        case .personalAccounts:
            PersonalAccountsView(root: personalLedgerRoot, viewModel: personalLedgerRoot.makeAccountsViewModel())
        case .personalCSVExport:
            PersonalCSVExportView(root: personalLedgerRoot, viewModel: personalLedgerRoot.makeCSVExportViewModel())
        case .templates:
            PersonalRecordTemplatesView(root: personalLedgerRoot, viewModel: personalLedgerRoot.makeTemplatesViewModel())
        case .personalCategories:
            PersonalCategorySettingsView(viewModel: personalLedgerRoot.makeCategorySettingsViewModel())
        }
    }
}
