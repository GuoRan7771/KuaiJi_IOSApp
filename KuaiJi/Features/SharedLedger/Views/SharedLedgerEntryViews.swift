//
//  SharedLedgerEntryViews.swift
//  KuaiJi
//
//  Shared ledger expense, settlement, and member detail views.
//

import SwiftUI

struct ExpenseFormView<Model: ExpenseFormViewModelProtocol>: View {
    @ObservedObject var viewModel: Model
    @State private var showingOtherPayerSheet = false
    @State private var showingHelpPayPayerSheet = false
    @State private var showingBeneficiarySheet = false
    @State private var showingCategorySheet = false
    @State private var amountText: String = ""
    @FocusState private var isAmountFocused: Bool
    
    private var selectedHelpPayPayerName: String {
        guard let id = viewModel.selectedHelpPayPayerId else { return "" }
        return viewModel.selectableHelpPayPayers.first(where: { $0.id == id })?.name ?? ""
    }
    
    private var selectedBeneficiaryName: String {
        guard let id = viewModel.selectedBeneficiaryId else { return "" }
        return viewModel.selectableBeneficiaries.first(where: { $0.id == id })?.name ?? ""
    }

    var body: some View {
        Form {
            // 第一栏：支出金额
            Section {
                HStack(spacing: 8) {
                    Text(viewModel.currencyCode)
                        .foregroundStyle(.secondary)
                        .font(.title3)
                        .fontWeight(.medium)
                     TextField(placeholderText, text: $amountText)
                         .keyboardType(.decimalPad)
                         .multilineTextAlignment(.trailing)
                        .font(.title2)
                        .fontWeight(.semibold)
                        .focused($isAmountFocused)
                        .onChange(of: amountText) { oldValue, newValue in
                            // 实时验证并限制只能输入2位小数
                            let validated = NumberParsing.validateDecimalInput(newValue, maxDecimalPlaces: 2, oldValue: oldValue)
                            if validated != newValue {
                                amountText = validated
                            }
                            if let decimal = NumberParsing.parseDecimal(validated) {
                                viewModel.draft.amount = decimal
                                viewModel.regeneratePreview()
                            } else if validated.isEmpty {
                                // 清空输入时同步清零，避免直接点保存时沿用删除前的金额
                                viewModel.draft.amount = 0
                                viewModel.regeneratePreview()
                            }
                        }
                        .onChange(of: isAmountFocused) { oldValue, focused in
                            if focused && amountText == placeholderText {
                                amountText = ""
                            } else if !focused && amountText.isEmpty {
                                amountText = placeholderText
                            }
                        }
                        .onAppear {
                            if viewModel.draft.amount == 0 {
                                amountText = placeholderText
                            } else {
                                // 使用当前区域设置格式化金额
                                amountText = formatAmount(viewModel.draft.amount)
                            }
                        }
                }
                .padding(.vertical, 8)
            } header: {
                Text(L.expenseAmount.localized)
            } footer: {
                // 显示验证错误
                if let error = viewModel.validationError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(ExpenseSplitOption.allCases) { option in
                        VStack(alignment: .leading, spacing: 4) {
                            Button {
                                viewModel.selectSplitOption(option)
                                if option == .otherAllAA || option == .otherTreat {
                                    if !viewModel.selectableOtherPayers.isEmpty {
                                        showingOtherPayerSheet = true
                                    }
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: viewModel.splitOption == option ? "checkmark.circle.fill" : "circle")
                                        .font(.title3)
                                        .foregroundStyle(viewModel.splitOption == option ? Color.appSelection : Color.secondary)
                                    
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(option.title)
                                            .font(.headline)
                                            .foregroundStyle(Color.appTextPrimary)
                                        
                                        Text(option.description)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    
                                    Spacer()
                                }
                                .padding(.vertical, 8)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                
                if viewModel.splitOption == .otherAllAA || viewModel.splitOption == .otherTreat {
                    if viewModel.selectableOtherPayers.isEmpty {
                        Text(L.splitAddOtherMembers.localized)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    } else {
                        HStack {
                            Text(L.splitPayer.localized)
                            Spacer()
                            Text(selectedOtherPayerName)
                                .foregroundStyle(Color.appTextPrimary)
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(Color.appSecondaryText)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            showingOtherPayerSheet = true
                        }
                        .confirmationDialog(L.splitSelectPayer.localized, isPresented: $showingOtherPayerSheet, titleVisibility: .visible) {
                            ForEach(viewModel.selectableOtherPayers) { member in
                                Button(member.name) {
                                    viewModel.selectOtherPayer(id: member.id)
                                }
                            }
                            Button(L.cancel.localized, role: .cancel) { }
                        }
                    }
                }
                
                if viewModel.splitOption == .helpPay {
                    if viewModel.availableMembers.count < 2 {
                        Text(L.splitAddOtherMembers.localized)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    } else {
                        VStack(spacing: 12) {
                            // 付款人选择器
                            HStack {
                                Text(L.splitPayer.localized)
                                Spacer()
                                Text(selectedHelpPayPayerName)
                                    .foregroundStyle(.blue)
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                showingHelpPayPayerSheet = true
                            }
                            .confirmationDialog(L.splitSelectPayer.localized, isPresented: $showingHelpPayPayerSheet, titleVisibility: .visible) {
                                ForEach(viewModel.selectableHelpPayPayers) { member in
                                    Button(member.name) {
                                        viewModel.selectHelpPayPayer(id: member.id)
                                    }
                                }
                                Button(L.cancel.localized, role: .cancel) { }
                            }
                            
                            Divider()
                            
                            // 受益人选择器
                            HStack {
                                Text(L.splitBeneficiary.localized)
                                Spacer()
                                Text(selectedBeneficiaryName)
                                    .foregroundStyle(Color.appTextPrimary)
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                showingBeneficiarySheet = true
                            }
                            .confirmationDialog(L.splitSelectBeneficiary.localized, isPresented: $showingBeneficiarySheet, titleVisibility: .visible) {
                                ForEach(viewModel.selectableBeneficiaries) { member in
                                    Button(member.name) {
                                        viewModel.selectBeneficiary(id: member.id)
                                    }
                                }
                                Button(L.cancel.localized, role: .cancel) { }
                            }
                        }
                    }
                }
            } header: {
                Text(L.expenseSplitMethod.localized)
            }
            
            // 第四栏：基本信息（可选填写）
            Section {
                // 用途
                TextField(L.expensePurpose.localized, text: binding(
                    get: { viewModel.draft.title },
                    set: { viewModel.draft.title = $0 }
                ))
                .submitLabel(.done)
                
                // 将日期与分类顺序对调：先分类，后日期
                HStack {
                    Text(L.expenseCategory.localized)
                    Spacer()
                    Text(viewModel.draft.category.displayName)
                        .foregroundStyle(Color.appTextPrimary)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .onTapGesture { showingCategorySheet = true }
                .confirmationDialog(L.expenseCategory.localized, isPresented: $showingCategorySheet, titleVisibility: .visible) {
                    ForEach(ExpenseCategory.allCases, id: \.self) { category in
                        Button(category.displayName) {
                            viewModel.draft.category = category
                            viewModel.regeneratePreview()
                        }
                    }
                    Button(L.cancel.localized, role: .cancel) { }
                }

                DatePicker(L.expenseDate.localized, selection: binding(
                    get: { viewModel.draft.date },
                    set: { viewModel.draft.date = $0 }
                ), displayedComponents: [.date, .hourAndMinute])
            } header: {
                Text(L.expenseBasicInfo.localized)
            } footer: {
                Text(L.expenseOptionalFields.localized)
                    .font(.caption2)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.appBackground)
        .tint(Color.appTextPrimary)
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardOnTap()
    }

    private var selectedOtherPayerName: String {
        guard let id = viewModel.selectedOtherPayerId,
              let member = viewModel.selectableOtherPayers.first(where: { $0.id == id }) else {
            return L.splitSelectPayer.localized
        }
        return member.name
    }

    private func binding<Value>(get: @escaping () -> Value, set: @escaping (Value) -> Void) -> Binding<Value> {
        Binding(get: get, set: { newValue in
            set(newValue)
            viewModel.regeneratePreview()
        })
    }

    /// placeholder 文本（根据地区设置显示）
    private var placeholderText: String {
        "0\(NumberParsing.decimalSeparator())00"
    }
    
    /// 使用当前区域设置格式化金额
    private func formatAmount(_ amount: Decimal) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale.current
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(decimal: amount)) ?? "\(amount)"
    }
}

struct ExpenseFormHost: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: ExpenseFormScreenModel
    @State private var hasSaved = false

    init(rootViewModel: AppRootViewModel, ledgerId: UUID) {
        _viewModel = StateObject(wrappedValue: rootViewModel.makeExpenseFormViewModel(ledgerId: ledgerId))
    }

    var body: some View {
        NavigationStack {
            ExpenseFormView(viewModel: viewModel)
                .navigationTitle(L.expenseTitle.localized)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L.cancel.localized, action: dismiss.callAsFunction)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L.save.localized) {
                            // 先验证，验证通过才保存
                            // 连点两次「保存」不能记两笔
                            if !hasSaved, viewModel.validateSplitAmounts() {
                                hasSaved = viewModel.saveDraft()
                                // 没存上时留在表单里，填好的内容还在，可以直接重试
                                if hasSaved { dismiss() }
                            }
                            // 如果验证失败，validationError 会自动显示在UI上
                        }
                        .disabled(viewModel.draft.amount <= .zero)
                    }
                }
        }
    }
}
