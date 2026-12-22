//
//  PersonalLedgerViews.swift
//  KuaiJi
//
//  Simplified SwiftUI surfaces for the personal ledger module.
//

import Charts
import Combine
import SwiftUI
import UIKit

enum PersonalLedgerRoute: Hashable {
    case allRecords(Date)
    case allRecordsAll
    case accounts
    case stats
    case export
    case archive
    case recordDetail(PersonalRecordRowViewData)
}

struct PersonalLedgerNavigator: View {
    @ObservedObject var root: PersonalLedgerRootViewModel
    @StateObject private var homeViewModel: PersonalLedgerHomeViewModel
    @State private var path: [PersonalLedgerRoute] = []
    @State private var entrySheet: PersonalEntrySheetTarget?
    @EnvironmentObject var appState: AppState
    @Environment(\.isFoldable) private var isFoldable
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// 左栏的按钮此刻在侧边竖条里，左栏顶上就不再放。
    @State private var usesSideActions = false
    private var isTwoColumn: Bool { isFoldable && sizeClass == .regular }

    init(root: PersonalLedgerRootViewModel) {
        self.root = root
        _homeViewModel = StateObject(wrappedValue: root.makeHomeViewModel())
    }

    var body: some View {
        if isFoldable {
            splitBody
        } else {
            stackBody
        }
    }

    private var stackBody: some View {
        NavigationStack(path: $path) {
            home(open: { path.append($0) })
                .navigationDestination(for: PersonalLedgerRoute.self) { destination($0) }
        }
    }

    /// iPhone Duo：首页在左栏；`path` 的第一项是右栏的首页，后面的在右栏里继续推进。
    /// 右栏没点开东西时显示统计。
    private var splitBody: some View {
        FoldableSplitView(isShowingDetail: Binding(get: { !path.isEmpty }, set: { if !$0 { path = [] } })) {
            home(open: { path = [$0] })
                #if DEBUG
                .onAppear {
                    switch DemoData.open {
                    case "accounts": path = [.accounts]
                    case "export": path = [.export]
                    case "records": path = [.allRecordsAll]
                    default: break
                    }
                }
                #endif
        } detail: {
            NavigationStack(path: Binding(get: { Array(path.dropFirst()) },
                                          set: { path = Array(path.prefix(1)) + $0 })) {
                FoldableDetailRoot(route: path.first, defaultRoute: PersonalLedgerRoute.stats) { destination($0) }
                    .navigationDestination(for: PersonalLedgerRoute.self) { destination($0) }
            }
        }
        .sideListActions([
            .init(title: L.personalExportCSV.localized, symbol: "square.and.arrow.up") { path = [.export] },
            .init(title: L.personalStatsTitle.localized, symbol: "chart.line.uptrend.xyaxis") { path = [.stats] },
            .init(title: L.personalAccountsManage.localized, symbol: "creditcard") { path = [.accounts] }
        ], isActive: $usesSideActions)
    }

    private func home(open: @escaping (PersonalLedgerRoute) -> Void) -> some View {
        PersonalLedgerHomeView(viewModel: homeViewModel,
                               onCreateRecord: { entrySheet = .newRecord },
                               onShowArchive: {
                                   homeViewModel.prepareArchive()
                                   open(.archive)
                               },
                               onShowAllRecords: { open(.allRecordsAll) },
                               onShowAccounts: { open(.accounts) },
                               onShowStats: { open(.stats) },
                               onShowExport: { open(.export) },
                               onOpenRecord: { open(.recordDetail($0)) },
                               onDeleteRecords: { ids in
                                   do {
                                       try root.store.deleteTransactionsOrTransfers(ids: ids)
                                       closeDetail(of: ids)
                                   } catch {
                                       homeViewModel.lastErrorMessage = error.localizedDescription
                                   }
                               },
                               onEditRecord: { entrySheet = .edit($0) },
                               usesSideActions: usesSideActions)
            .sheet(item: $entrySheet) { target in
                PersonalEntrySheet(root: root, target: target) {
                    entrySheet = nil
                    Task { await homeViewModel.refresh() }
                }
            }
            .navigationTitle(L.personalHomeTitle.localized)
            // initial：从图标长按菜单冷启动时，这一页建好之前目标就已经设好了
            .onChange(of: appState.quickActionTarget, initial: true) { _, target in
                guard case .personal = target else { return }
                entrySheet = .newRecord
                appState.quickActionTarget = nil
            }
    }

    /// 记录在列表里被删掉时，右栏（或上一层）开着的那一页一起收起。
    private func closeDetail(of ids: [UUID]) {
        path.removeAll { route in
            if case .recordDetail(let record) = route { return ids.contains(record.id) }
            return false
        }
    }

    private func destination(_ route: PersonalLedgerRoute) -> some View {
        PersonalLedgerDestinationView(root: root,
                                      homeViewModel: homeViewModel,
                                      route: route,
                                      isTwoColumn: isTwoColumn,
                                      path: $path,
                                      entrySheet: $entrySheet)
    }
}

/// 个人账本里点开的每一页。
private struct PersonalLedgerDestinationView: View {
    let root: PersonalLedgerRootViewModel
    let homeViewModel: PersonalLedgerHomeViewModel
    let route: PersonalLedgerRoute
    let isTwoColumn: Bool
    @Binding var path: [PersonalLedgerRoute]
    @Binding var entrySheet: PersonalEntrySheetTarget?

    var body: some View {
        switch route {
        case .allRecords(let date):
            PersonalAllRecordsView(root: root, viewModel: root.makeAllRecordsViewModel(anchorDate: date))
        case .allRecordsAll:
            PersonalAllRecordsView(root: root, viewModel: root.makeAllRecordsViewModelForAll())
        case .accounts:
            PersonalAccountsView(root: root, viewModel: root.makeAccountsViewModel())
        case .stats:
            PersonalStatsHost(root: root)
        case .export:
            PersonalCSVExportView(root: root, viewModel: root.makeCSVExportViewModel(), showsCreateButton: !isTwoColumn)
        case .archive:
            PersonalMonthlyArchiveView(viewModel: homeViewModel,
                                       onSelect: { month in
                withAnimation(.easeInOut) {
                    path.append(.allRecords(month.date))
                }
            })
        case .recordDetail(let record):
            Group {
                if record.isTransfer {
                    PersonalTransferDetailView(root: root, record: record) { entrySheet = .edit(record) }
                } else {
                    PersonalRecordDetailView(root: root, record: record) { entrySheet = .edit($0) }
                }
            }
            .onReceive(root.store.$activeAccounts.dropFirst().receive(on: RunLoop.main)) { _ in
                // 这一笔已经被删掉（在这里或左栏）：退出这一页
                let exists = record.isTransfer ? root.store.transfer(with: record.id) != nil : root.store.transaction(with: record.id) != nil
                if !exists { path.removeAll { $0 == route } }
            }
        }
    }
}

/// 持有统计的 ViewModel：右栏里统计页一直开着，左栏刷新时不能把选好的月份、货币重置。
private struct PersonalStatsHost: View {
    private let root: PersonalLedgerRootViewModel
    @StateObject private var viewModel: PersonalStatsViewModel

    init(root: PersonalLedgerRootViewModel) {
        self.root = root
        _viewModel = StateObject(wrappedValue: root.makeStatsViewModel())
    }

    var body: some View {
        PersonalStatsView(viewModel: viewModel)
            // 两栏时在左边记了一笔，右边的统计跟着更新
            .onReceive(root.store.$activeAccounts.dropFirst().receive(on: RunLoop.main)) { _ in
                Task { await viewModel.refresh() }
            }
    }
}
