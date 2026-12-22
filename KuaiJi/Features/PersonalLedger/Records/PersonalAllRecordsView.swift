//
//  PersonalAllRecordsView.swift
//  KuaiJi
//

import SwiftUI

struct PersonalAllRecordsView: View {
    @ObservedObject var root: PersonalLedgerRootViewModel
    @StateObject private var viewModel: PersonalAllRecordsViewModel
    @State private var editingRecord: PersonalRecordRowViewData?

    init(root: PersonalLedgerRootViewModel, viewModel: @autoclosure @escaping () -> PersonalAllRecordsViewModel) {
        self.root = root
        _viewModel = StateObject(wrappedValue: viewModel())
    }

    var body: some View {
        List(selection: $viewModel.selection) {
            Section {
                ForEach(viewModel.records) { record in
                    PersonalRecordRow(record: record,
                                      onTap: { editingRecord = record },
                                      onEdit: {
                                          editingRecord = record
                                      },
                                      onDelete: {
                                          Task { await viewModel.deleteRecord(id: record.id) }
                                      },
                                      timestampText: timestampText(for: record))
                }
                .onDelete { indexSet in
                    for index in indexSet {
                        let id = viewModel.records[index].id
                        Task { await viewModel.deleteRecord(id: id) }
                    }
                }
            }
        }
        .overlay {
            if viewModel.records.isEmpty {
                ContentUnavailableView(L.recordsEmpty.localized, systemImage: "doc.text")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.appBackground)
        .navigationTitle(monthTitle())
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Menu {
                    Picker("", selection: $viewModel.sortMode) {
                        ForEach(PersonalAllRecordsViewModel.SortMode.allCases) { mode in
                            Text(mode.title)
                                .foregroundStyle(Color.appLedgerContentText)
                                .tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label(L.personalSortTitle.localized, systemImage: "arrow.up.arrow.down")
                        .foregroundStyle(Color.appLedgerContentText)
                }
                if !viewModel.selection.isEmpty {
                    Button(role: .destructive) {
                        Task { await viewModel.deleteSelected() }
                    } label: {
                        Text(L.delete.localized).foldableToolbarLabel(systemImage: "trash")
                    }
                }
            }
        }
        .task { await viewModel.refresh() }
        .errorAlert($viewModel.lastError)
        .sheet(item: $editingRecord) { record in
            PersonalEntrySheet(root: root, target: .edit(record)) {
                editingRecord = nil
                Task { await viewModel.refresh() }
            }
        }
    }

    private func monthTitle() -> String {
        // 正好是整月时用月份作标题，否则是「全部记录」
        if let range = viewModel.filterState.dateRange {
            let cal = Calendar.current
            if let interval = cal.dateInterval(of: .month, for: range.lowerBound), interval.start == range.lowerBound && interval.end == range.upperBound {
                return range.lowerBound.formatted(.dateTime.year().month(.wide))
            }
        }
        return L.personalAllRecordsTitle.localized
    }

    private func timestampText(for record: PersonalRecordRowViewData) -> String {
        let date: Date
        switch viewModel.sortMode {
        case .occurredAt:
            date = record.occurredAt
        case .createdAt:
            date = record.createdAt
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
