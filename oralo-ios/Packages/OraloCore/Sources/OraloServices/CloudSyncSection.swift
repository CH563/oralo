import SwiftUI

/// Shared controls keep first-use consent and deletion wording identical on every device.
public struct CloudSyncSection: View {
    private let sync: ScriptCloudSync
    private let canDelete: Bool
    @State private var confirmEnable = false
    @State private var confirmDelete = false
    public init(sync: ScriptCloudSync, canDelete: Bool) { self.sync = sync; self.canDelete = canDelete }

    public var body: some View {
        Section {
            Toggle(isOn: Binding(get: { sync.isEnabled }, set: { enabled in
                if enabled { confirmEnable = true }
                else { Task { await sync.disable() } }
            })) { Text("Sync scripts with iCloud", bundle: .module) }
                .disabled(!sync.isConfigured || sync.isBusy)
                .accessibilityIdentifier("icloud-enabled")
            Label(statusText, systemImage: sync.status == .synced ? "checkmark.icloud" : "icloud")
                .foregroundStyle(.secondary).accessibilityIdentifier("icloud-status")
            if sync.pendingCount > 0, sync.isEnabled {
                Text("Pending changes: \(sync.pendingCount)", bundle: .module).font(.caption)
            }
            if let date = sync.lastSyncedAt, sync.isEnabled {
                LabeledContent { Text(date, format: .dateTime.month().day().hour().minute()) }
                    label: { Text("Last synced", bundle: .module) }
            }
            if sync.isConfigured {
                Button { Task { if sync.isEnabled { await sync.refresh() } else { confirmEnable = true } } }
                    label: { Text("Sync now", bundle: .module) }
                    .disabled(sync.isBusy).accessibilityIdentifier("icloud-refresh")
            }
            if sync.isEnabled {
                Button(role: .destructive) { confirmDelete = true }
                    label: { Text("Delete scripts from iCloud and all devices…", bundle: .module) }
                    .disabled(!canDelete || sync.isBusy).accessibilityIdentifier("icloud-delete-scripts")
            }
        } header: { Text("iCloud", bundle: .module) }
        .confirmationDialog(Text("Enable iCloud sync?", bundle: .module), isPresented: $confirmEnable, titleVisibility: .visible) {
            Button { Task { await sync.enable() } } label: { Text("Enable sync", bundle: .module) }
            Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
        } message: {
            Text("This combines scripts on this device with your private iCloud library. Conflicting edits are kept as separate copies. Audio and transcripts are not uploaded.", bundle: .module)
        }
        .confirmationDialog(Text("Delete synced scripts?", bundle: .module), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(role: .destructive) { Task { await sync.deleteSyncedScripts() } }
                label: { Text("Delete from all devices", bundle: .module) }
            Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
        } message: {
            Text("Deletes the synced scripts, their readings and associated session records as each device syncs. This cannot be undone. Conflicting offline edits may be kept as recoverable copies. Exported files and device backups are unaffected.", bundle: .module)
        }
    }

    private var statusText: String {
        switch sync.status {
        case .off: String(localized: "Saved on this device · Sync is off", bundle: .module)
        case .unavailable: String(localized: "iCloud is unavailable in this build", bundle: .module)
        case .checkingAccount: String(localized: "Checking your iCloud account…", bundle: .module)
        case .syncing: String(localized: "Syncing…", bundle: .module)
        case .savedLocally: String(localized: "Saved on this device · Waiting to sync", bundle: .module)
        case .synced: String(localized: "Synced with iCloud", bundle: .module)
        case .needsAccount: String(localized: "Sign in to iCloud in System Settings, then try again.", bundle: .module)
        case .accountChanged: String(localized: "Your iCloud account changed. These scripts are kept here and will not upload to another account. Sign back in to the original account to resume.", bundle: .module)
        case .cloudDataRemoved: String(localized: "The iCloud library was removed. Your local scripts are kept and sync is off.", bundle: .module)
        case .failed(let message): Bundle.module.localizedString(forKey: message, value: nil, table: nil)
        }
    }
}
