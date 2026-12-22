# KuaiJi Project Map

## Entry Points

- `KuaiJi/App/Lifecycle/KuaiJiApp.swift`: App bootstrap, model container setup, app state, and delegates.
- `KuaiJi/App/Root/ContentView.swift`: Main tab shell only. It wires Personal Ledger, Shared Ledger, and Settings tabs.
- `KuaiJi/App/Root/SideTabBar.swift`: iPhone Duo side tab bar (tap, press-and-slide, name capsule). Replaces the system tab bar only while the bars are vertical.
- `KuaiJi/App/Lifecycle/DemoData.swift`: DEBUG-only in-memory sample data for screenshots (`-demoData YES -hasCompletedOnboarding YES -demoTab personal|ledgers|settings`).
- `KuaiJi/App/Intents/`: App Intents and shortcut bridge.

## Shared Ledger

- `KuaiJi/Features/SharedLedger/Models/`: SwiftData domain models, view data, export DTOs, and presentation helpers.
- `KuaiJi/Features/SharedLedger/Services/`: Shared-ledger persistence, import/export, and quick-add helpers.
- `KuaiJi/Features/SharedLedger/ViewModels/`: Root view model, screen models, and protocols.
- `KuaiJi/Features/SharedLedger/Views/`: Navigation, ledger lists, overview, member/expense/settlement entry views, and management sheets.
- `KuaiJi/Features/SharedLedger/Stats/`: Shared-ledger statistics UI. `SharedLedgerCategoryPresentation.swift` is the only place for category names, icons, and colors.

## Personal Ledger

- `KuaiJi/Features/PersonalLedger/Views/PersonalLedgerNavigator.swift`: Personal-ledger route enum and navigator.
- `KuaiJi/Features/PersonalLedger/Models/`: Personal view data, store input/snapshot types, and presentation helpers.
- `KuaiJi/Features/PersonalLedger/ViewModels/`: Root and home view models.
- `KuaiJi/Features/PersonalLedger/Records/`: Record form, all-records view, and related view models.
  `PersonalEntrySheet` opens the right form for a record or a transfer; use it for every edit entry point.
- `KuaiJi/Features/PersonalLedger/Accounts/`: Account list/form views and view models.
- `KuaiJi/Features/PersonalLedger/Templates/`: Template list/form views and view models.
- `KuaiJi/Features/PersonalLedger/Transfers/`: Transfer form view and view model.
- `KuaiJi/Features/PersonalLedger/Stats/`: Personal statistics views and view models.
- `KuaiJi/Features/PersonalLedger/Categories/`: Category settings, edit sheets, and category settings view model.
- `KuaiJi/Features/PersonalLedger/Export/`: CSV export view and view model.
- `KuaiJi/Features/PersonalLedger/Services/`: Core `PersonalLedgerStore` plus import/export and analytics extensions.

## Other Features

- `KuaiJi/Features/Settings/Views/`: Settings, contact, support, and settings navigation views.
- `KuaiJi/Features/Settings/ViewModels/`: Settings state and import/export orchestration.
- `KuaiJi/Features/Sync/`: Multipeer connectivity, sync engine/models, and nearby-device UI.
- `KuaiJi/Features/Friends/QRCode/`: Friend QR generation and scanning views.
- `KuaiJi/Features/Onboarding/Views/`: Onboarding, welcome guide, usage guide, and avatar picker.
- `KuaiJi/Features/Support/Services/`: App review prompts and StoreKit manager.

## Shared Infrastructure

- `KuaiJi/Shared/Foundation/`: Small foundation helpers such as logging, parsing, and amount formatting.
- `KuaiJi/Shared/Foundation/AppSchema.swift`: The full list of SwiftData models. Register new models here only (app, preview, and tests all use it).
- `KuaiJi/Shared/Foundation/CSVFile.swift`: The only place that writes CSV (quoting, BOM, formula guard, file names).
- `KuaiJi/Shared/UI/ShareSheet.swift`: Presents the system share sheet for a file.
- `KuaiJi/Shared/UI/SaveFailureAlert.swift`: The "couldn't save" alert, shown above any sheet when `.persistentDataSaveFailed` is posted.
- `KuaiJi/Shared/UI/AvatarEmojiPicker.swift`: Avatar emoji list, grid, and full picker (onboarding, profile, friends).
- `KuaiJi/Shared/UI/View+FormHelpers.swift`: `decimalInput`, `errorAlert`, and `saveToolbar`; use these instead of repeating the code in each form.
- `KuaiJi/Shared/Localization/`: Locale preference and localization key access.
- `KuaiJi/Shared/Feedback/`: Haptics and celebration overlay.
- `KuaiJi/Shared/UI/`: Small app-wide SwiftUI/UIKit helpers such as keyboard dismissal and `onChange` compatibility.
- `KuaiJi/Shared/UI/Duo/`: iPhone Duo support. `DuoEnvironment` exposes `isFoldable` and `verticalBarEdge`; `FoldableSplitView` / `FoldableDetailRoot` are the two-column layout used by each tab's navigator. Other iPhones and iPad keep the `NavigationStack` path.
- `KuaiJi/Shared/UI/Styling/`: Theme colors, styles, and color conversion helpers.

## Resources And Configuration

- `KuaiJi/Resources/Assets/`: Base asset catalog and app icon source.
- `KuaiJi/Resources/Themes/`: Theme-specific asset catalogs such as Alps, Christmas, Forest, Lavender, Morandi, and Peach.
- `KuaiJi/Resources/Localization/`: Localized `InfoPlist.strings` and `Localizable.strings` by `.lproj`.
- `KuaiJi/Resources/StoreKit/`: StoreKit configuration files for App Store and local testing.
- `KuaiJi/SupportingFiles/`: Build configuration files such as `Info.plist` and entitlements.

## iPhone Duo Rules

- Do not use `UIScreen.main`; measure the container instead.
- Side strip on the inner display in landscape, top to bottom: detail-page buttons (system toolbar), list-column buttons (`sideListActions`), tab bar. In other poses the list-column buttons stay in the toolbar above the list.
- Use `FoldableEditButton` instead of `EditButton`, which is text-only and stays in the top bar.
- Toolbar buttons need a `Label` (title + symbol) to move into the vertical side bar; text-only items stay in the top bar.
- The detail column stays visible next to the list, so pages shown there must refresh when the store changes.

## Data Rules

- Never assume a 1:1 exchange rate: `PersonalLedgerStore.exchangeRate(from:to:)` returns nil when unknown, and the user must enter it.
- Deleting an account deletes its records and transfers but keeps the other account's balance; the UI offers archiving first.
- A friend who is still a member of a ledger cannot be deleted.
- Every write in `PersistentDataManager` goes through its `save()` helper: on failure it rolls back, alerts the user, and returns false. Forms close only when the write returned true.
- Every write in `PersonalLedgerStore` goes through `write { }`: it saves once at the end and rolls everything back on any error. Wrap several store calls that belong to one user action in one `store.write { }`; never call `context.save()` directly.
- Importing a backup deletes and inserts in one save (`importSharedData(_:alongside:)` + `PersonalLedgerStore.stageImport`). Never call `save()` in between, or a failure loses the old data.
- The current user is identified by the `currentUserRemoteId` default, not by creation order.

## Refactor Rules

- Keep business logic, persistence keys, localization keys, colors, modifiers, and gesture ordering unchanged.
- Prefer moving complete types or complete extension responsibilities.
- For SwiftData store changes, run at least:
  `xcodebuild -project KuaiJi.xcodeproj -scheme KuaiJi -destination 'generic/platform=iOS' build`
