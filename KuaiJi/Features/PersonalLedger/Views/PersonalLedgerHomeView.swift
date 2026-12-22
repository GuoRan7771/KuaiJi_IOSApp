//
//  PersonalLedgerHomeView.swift
//  KuaiJi
//

import SwiftUI

struct PersonalLedgerHomeView: View {
    @ObservedObject var viewModel: PersonalLedgerHomeViewModel
    var onCreateRecord: () -> Void
    var onShowArchive: () -> Void
    var onShowAllRecords: () -> Void
    var onShowAccounts: () -> Void
    var onShowStats: () -> Void
    var onShowExport: () -> Void
    var onOpenRecord: (PersonalRecordRowViewData) -> Void
    var onDeleteRecords: ([UUID]) async -> Void
    var onEditRecord: (PersonalRecordRowViewData) -> Void
    /// 按钮在侧边竖条里（iPhone Duo 内屏横放）时，自己的工具栏不再放。
    var usesSideActions = false
    @Environment(\.isFoldable) private var isFoldable

    @State private var selection: Set<UUID> = []
    @State private var showingDeleteConfirmation = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            List(selection: $selection) {
                Section {
                    if !isFoldable {
                        archiveLink
                            .padding(.horizontal)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }

                    PersonalOverviewCard(selectedMonth: viewModel.selectedMonth,
                                         overview: viewModel.overview,
                                         canGoPrevious: viewModel.canGoToPreviousMonth,
                                         canGoNext: viewModel.canGoToNextMonth,
                                         onPrevious: { viewModel.changeMonth(by: -1) },
                                         onNext: { viewModel.changeMonth(by: 1) })
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } header: {
                    // iPhone Duo：放在分组标题的位置，卡片和共享账本、设置的第一张卡片一样高
                    if isFoldable { archiveLink }
                }
                Section(header: TodayHeader(onShowAll: onShowAllRecords)) {
                    if viewModel.todayRecords.isEmpty {
                        Text(L.personalTodayEmpty.localized)
                            .font(.system(size: 14, weight: .regular, design: .rounded))
                            .foregroundStyle(Color.appSecondaryText)
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(viewModel.todayRecords) { record in
                            PersonalRecordRow(record: record,
                                              onTap: { onOpenRecord(record) },
                                              onEdit: { onEditRecord(record) },
                                              onDelete: { deleteRecords([record.id]) })
                            .listRowBackground(Color.clear)
                        }
                        .onDelete { indexSet in
                            let ids = indexSet.compactMap { viewModel.todayRecords[$0].id }
                            deleteRecords(ids)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            // 最后一行不被右下角的「+」挡住
            .contentMargins(.bottom, 88, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .background(Color.appBackground)
            .toolbar {
                if !usesSideActions {
                    ToolbarItemGroup(placement: .navigationBarLeading) {
                        Button(action: onShowExport) {
                            Label(L.personalExportCSV.localized, systemImage: "square.and.arrow.up")
                        }
                        .tint(Color.appTextPrimary)
                        Button(action: onShowStats) {
                            Label(L.personalStatsTitle.localized, systemImage: "chart.line.uptrend.xyaxis")
                        }
                        .tint(Color.appTextPrimary)
                    }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if !selection.isEmpty {
                        Button(role: .destructive) {
                            showingDeleteConfirmation = true
                        } label: {
                            Label(L.delete.localized, systemImage: "trash")
                        }
                    }
                    if !usesSideActions {
                        Button(action: onShowAccounts) {
                            Label(L.personalAccountsManage.localized, systemImage: "creditcard")
                        }
                        .tint(Color.appTextPrimary)
                    }
                }
            }
            .alert(L.delete.localized, isPresented: $showingDeleteConfirmation) {
                Button(L.cancel.localized, role: .cancel) { }
                Button(L.delete.localized, role: .destructive) {
                    deleteRecords(Array(selection))
                }
            } message: {
                Text(L.personalDeleteConfirm.localized)
            }
            .errorAlert($viewModel.lastErrorMessage)

            FloatingActionButton(systemImage: "plus", action: onCreateRecord)
                .padding(.trailing, 24)
                .padding(.bottom, 24)
        }
        .task { await viewModel.refresh() }
        .refreshable { await viewModel.refresh() }
    }

    private var archiveLink: some View {
        HStack {
            Spacer()
            Button(action: onShowArchive) {
                Text(L.all.localized)
                    .foregroundStyle(Color.appLedgerContentText)
            }
        }
    }

    private func deleteRecords(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        Task {
            await onDeleteRecords(ids)
            selection.subtract(ids)
            await viewModel.refresh()
        }
    }
}

private struct TodayHeader: View {
    var onShowAll: () -> Void

    var body: some View {
        HStack {
            Text(L.personalTodayTitle.localized)
                .font(.headline)
            Spacer()
            Button(action: onShowAll) {
                Text(L.all.localized)
                    .foregroundStyle(Color.appLedgerContentText)
            }
        }
    }
}
