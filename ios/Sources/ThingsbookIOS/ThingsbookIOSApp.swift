import CoreSpotlight
import PDFKit
import QuickLook
import SwiftUI
import ThingsbookCore
import UIKit

@main
struct ThingsbookIOSApp: App {
    @StateObject private var store = ThingsbookStore()

    var body: some Scene {
        WindowGroup {
            ZStack {
                IOSRootNavigationView(store: store)
                    .preferredColorScheme(store.resolvedColorScheme)
                    .onAppear {
                        store.applyThemeModeToApp()
                        store.wakeSyncOnInteractiveSurfaceAppear()
                    }
                    .onOpenURL { url in
                        store.handleDeepLink(url)
                    }
                    .onContinueUserActivity(CSSearchableItemActionType) { activity in
                        if let rawId = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
                           let target = MacSpotlightIndexService.parseIdentifier(rawId) {
                            store.navigateToSpotlightTarget(target)
                        }
                    }

                VStack(spacing: 10) {
                    if let timer = store.focusTimer {
                        IOSFocusTimerBanner(store: store, timer: timer)
                            .padding(.horizontal, 14)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    Spacer()

                    if let toast = store.toastMessage {
                        Text(toast)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(Color.black.opacity(0.84)))
                            .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
                            .padding(.horizontal, 20)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    if let undo = store.undoBanner {
                        IOSUndoToastBar(store: store, banner: undo)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 58)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.30, dampingFraction: 0.86), value: store.focusTimer)
                .animation(.spring(response: 0.28, dampingFraction: 0.86), value: store.undoBanner)
                .animation(.easeInOut(duration: 0.22), value: store.toastMessage)

                if store.isLocked {
                    IOSPrivacyLockOverlay(store: store)
                        .transition(.opacity)
                }
            }
            .sheet(item: $store.previewingAttachment) { att in
                IOSAttachmentPreviewSheet(store: store, attachment: att)
            }
            .sheet(isPresented: $store.isBackupPasswordSheetPresented) {
                IOSBackupUnlockPasswordSheet(store: store)
            }
        }
    }
}

struct IOSFocusTimerBanner: View {
    @ObservedObject var store: ThingsbookStore
    let timer: FocusTimerState

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: timer.isBreakMode ? "cup.and.saucer.fill" : "timer")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(timer.isBreakMode ? Color.mint : IOSPalette.todayStar)

            VStack(alignment: .leading, spacing: 2) {
                Text(timer.taskTitle.isEmpty ? store.tr("focus_timer_active_label") : timer.taskTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(timer.formattedCountdown)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Button {
                IOSHaptics.lightTap()
                store.toggleFocusTimerPause()
            } label: {
                Image(systemName: timer.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)

            Button {
                IOSHaptics.lightTap()
                store.addFiveMinutesToFocusTimer()
            } label: {
                Text(store.tr("focus_timer_plus_5m"))
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)

            Button {
                IOSHaptics.lightTap()
                store.stopFocusTimer()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.red.opacity(0.14)))
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        )
    }
}

struct IOSUndoToastBar: View {
    @ObservedObject var store: ThingsbookStore
    let banner: UndoBannerState

    var body: some View {
        HStack(spacing: 12) {
            Text(banner.message)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(2)

            Spacer(minLength: 8)

            Button {
                IOSHaptics.mediumTap()
                store.performUndo()
            } label: {
                Text(store.tr("action_undo"))
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(IOSPalette.todayStar)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(white: 0.14).opacity(0.95))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 5)
        )
    }
}

struct IOSPrivacyLockOverlay: View {
    @ObservedObject var store: ThingsbookStore

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.regularMaterial)
                .ignoresSafeArea()

            VStack(spacing: 18) {
                Image(systemName: BiometricLockService.supportsFaceID ? "faceid" : "lock.shield.fill")
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundStyle(IOSPalette.accentBlue)

                Text("Thingsbook")
                    .font(.system(size: 24, weight: .bold, design: .rounded))

                Text(store.tr("settings_biometric_lock_desc"))
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)

                Button {
                    store.unlockWithBiometrics()
                } label: {
                    Label(store.tr("settings_biometric_lock_title"), systemImage: BiometricLockService.supportsFaceID ? "faceid" : "lock.open.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(IOSPalette.accentBlue)
            }
            .padding(28)
        }
    }
}

struct IOSBackupUnlockPasswordSheet: View {
    @ObservedObject var store: ThingsbookStore
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(store.tr("backup_restore_enter_password"), text: $password)
                    if let errorText {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text(store.tr("backup_restore_encrypted_title"))
                }
            }
            .navigationTitle(store.tr("backup_restore_encrypted_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(store.tr("action_cancel")) {
                        store.pendingEncryptedBackupData = nil
                        store.isBackupPasswordSheetPresented = false
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.tr("backup_restore_button")) {
                        do {
                            try store.unlockAndRestorePendingBackup(password: password)
                            dismiss()
                        } catch {
                            errorText = store.tr("backup_err_wrong_password")
                        }
                    }
                    .disabled(password.isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct IOSAttachmentPreviewSheet: View {
    @ObservedObject var store: ThingsbookStore
    let attachment: TaskAttachment
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let resolvedURL = store.database.resolveAttachmentURL(attachment)
        NavigationStack {
            Group {
                if let url = resolvedURL, FileManager.default.fileExists(atPath: url.path) {
                    IOSQuickLookPreviewRepresentable(fileURL: url)
                        .ignoresSafeArea(edges: .bottom)
                } else {
                    ContentUnavailableView(
                        attachment.fileName,
                        systemImage: "doc.questionmark",
                        description: Text(attachment.formattedSize)
                    )
                }
            }
            .navigationTitle(attachment.fileName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(store.tr("action_done")) {
                        store.previewingAttachment = nil
                        dismiss()
                    }
                }
                if let url = resolvedURL, FileManager.default.fileExists(atPath: url.path) {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
            }
        }
    }
}

private struct IOSQuickLookPreviewRepresentable: UIViewControllerRepresentable {
    let fileURL: URL

    func makeCoordinator() -> Coordinator {
        Coordinator(fileURL: fileURL)
    }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {
        context.coordinator.fileURL = fileURL
        uiViewController.reloadData()
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var fileURL: URL

        init(fileURL: URL) {
            self.fileURL = fileURL
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
            fileURL as NSURL
        }
    }
}
