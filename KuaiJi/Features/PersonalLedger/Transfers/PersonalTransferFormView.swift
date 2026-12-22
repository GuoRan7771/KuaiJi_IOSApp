//
//  PersonalTransferFormView.swift
//  KuaiJi
//

import SwiftUI

struct PersonalTransferFormHost: View {
    @StateObject private var viewModel: PersonalTransferFormViewModel
    var onDismiss: () -> Void

    init(root: PersonalLedgerRootViewModel, transferId: UUID? = nil, onDismiss: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: root.makeTransferFormViewModel(transferId: transferId))
        self.onDismiss = onDismiss
    }

    var body: some View {
        NavigationStack {
            PersonalTransferFormView(viewModel: viewModel, onDone: onDismiss)
                .navigationTitle(L.personalTransferTitle.localized)
                .navigationBarTitleDisplayMode(.inline)
        }
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardOnTap()
    }
}

struct PersonalTransferFormView: View {
    @ObservedObject var viewModel: PersonalTransferFormViewModel
    var onDone: () -> Void

    var body: some View {
        Form {
            Section(header: Text(L.personalTransferAccounts.localized)) {
                Picker(L.personalTransferFrom.localized, selection: $viewModel.fromAccountId) {
                    if viewModel.fromAccountId == nil { Text("—").tag(nil as UUID?) }
                    ForEach(viewModel.accounts) { account in
                        Text(account.name).tag(account.remoteId as UUID?)
                    }
                }
                Picker(L.personalTransferTo.localized, selection: $viewModel.toAccountId) {
                    if viewModel.toAccountId == nil { Text("—").tag(nil as UUID?) }
                    ForEach(viewModel.accounts) { account in
                        Text(account.name).tag(account.remoteId as UUID?)
                    }
                }
            }
            Section(header: Text(L.personalTransferAmount.localized)) {
                TextField(L.personalFieldAmount.localized, text: $viewModel.amountText)
                    .decimalInput($viewModel.amountText)
                if viewModel.fxRateEditable {
                    FXRateFields(rateText: $viewModel.fxRateText,
                                 placeholder: viewModel.fxRatePlaceholder,
                                 info: viewModel.fxInfoText,
                                 onInvert: viewModel.invertFXRate)
                }
                TextField(L.personalTransferFee.localized,
                          text: $viewModel.feeText,
                          prompt: Text(viewModel.feePlaceholder).foregroundStyle(.secondary))
                    .decimalInput($viewModel.feeText)
                Picker(L.personalTransferFeeSide.localized, selection: $viewModel.selectedFeeSide) {
                    Text(L.personalTransferFeeFrom.localized).tag(PersonalTransferFeeSide.from)
                    Text(L.personalTransferFeeTo.localized).tag(PersonalTransferFeeSide.to)
                }
                Text(L.personalTransferFeeHint.localized)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                DatePicker(L.personalFieldDate.localized, selection: $viewModel.occurredAt, displayedComponents: [.date, .hourAndMinute])
                TextField(L.personalFieldNote.localized, text: $viewModel.note)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.appBackground)
        .tint(Color.appTextPrimary)
        .dismissKeyboardOnTap()
        .saveToolbar(isSaving: viewModel.isSaving, submit: viewModel.submit, onDone: onDone)
        .errorAlert($viewModel.errorMessage)
    }
}
