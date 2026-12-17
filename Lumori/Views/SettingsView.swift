import SwiftUI

// MARK: - Settings View

struct SettingsView: View {

    // MARK: - Environment

    @Environment(\.dismiss)
    private var dismiss

    @EnvironmentObject
    private var connectionStore: ConnectionStore

    @EnvironmentObject
    private var partnerBeaconStore: PartnerBeaconStore

    @EnvironmentObject
    private var firebaseAuthService: FirebaseAuthService

    @EnvironmentObject
    private var userService: UserService

    @EnvironmentObject
    private var beaconStore: BeaconStore

    @EnvironmentObject
    private var pairingService: PairingService

    @EnvironmentObject
    private var audioManager: AudioManager

    @EnvironmentObject
    private var lumoriPlusService: LumoriPlusService

    // MARK: - State

    @State
    private var isShowingDisconnectConfirmation = false

    @State
    private var isShowingSignOutConfirmation = false

    @State
    private var isShowingIntroduction = false

    @State
    private var isSigningOut = false

    @State
    private var signOutErrorMessage: String?

    // MARK: - Deletion State

    @State
    private var isShowingDeletionConfirmation = false

    @State
    private var isShowingDeletionPassword = false

    @State
    private var deletionPassword = ""

    @State
    private var deletionUID: String?

    @State
    private var deletionErrorMessage: String?

    @State
    private var isSubmittingDeletion = false

    // MARK: - Body

    var body: some View {
        NavigationStack {
            Form {

                connectionSection

                accountSection

                soundSection

                plusSection

                appearanceSection

                helpSection

                aboutSection

                #if DEBUG
                debugSection
                #endif
            }
            .disabled(
                isSubmittingDeletion ||
                firebaseAuthService.isDeletingAccount
            )
            .scrollContentBackground(.hidden)
            .background(Color.black)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)

            .toolbar {
                ToolbarItem(
                    placement: .topBarTrailing
                ) {
                    Button("Done") {
                        dismiss()
                    }
                    .disabled(
                        isSubmittingDeletion ||
                        firebaseAuthService.isDeletingAccount
                    )
                }
            }

            // MARK: Introduction

            .fullScreenCover(
                isPresented: $isShowingIntroduction
            ) {
                OnboardingView(
                    isReplay: true
                )
            }

            // MARK: Disconnect Confirmation

            .confirmationDialog(
                "Disconnect from this person?",
                isPresented:
                    $isShowingDisconnectConfirmation,
                titleVisibility: .visible
            ) {

                Button(
                    "Disconnect",
                    role: .destructive
                ) {
                    Task {
                        await disconnectPartner()
                    }
                }

                Button(
                    "Cancel",
                    role: .cancel
                ) {}

            } message: {
                Text(
                    "This ends the shared Lumori connection for both people. Your existing account is not deleted."
                )
            }

            // MARK: Sign Out Confirmation

            .confirmationDialog(
                "Sign out of Lumori?",
                isPresented:
                    $isShowingSignOutConfirmation,
                titleVisibility: .visible
            ) {

                Button(
                    "Sign Out",
                    role: .destructive
                ) {
                    Task {
                        await signOut()
                    }
                }

                Button(
                    "Cancel",
                    role: .cancel
                ) {}

            } message: {
                Text(
                    "Signing out only removes this account from this device. It will not disconnect the other person or delete your Lumori account."
                )
            }

            // MARK: Delete Account Confirmation

            .confirmationDialog(
                "Permanently delete your account?",
                isPresented:
                    $isShowingDeletionConfirmation,
                titleVisibility: .visible
            ) {

                Button(
                    "Delete Account",
                    role: .destructive
                ) {

                    deletionUID =
                        firebaseAuthService.currentUserID

                    if firebaseAuthService.isAnonymous {

                        Task {
                            await submitAccountDeletion(
                                password: ""
                            )
                        }

                    } else {

                        deletionPassword = ""

                        isShowingDeletionPassword = true
                    }
                }

                Button(
                    "Cancel",
                    role: .cancel
                ) {

                    deletionUID = nil
                }

            } message: {

                Text(
                    "Your account, personal beacons, and shared beacons will be permanently removed. Your partner will be disconnected. This cannot be undone."
                )
            }

            // MARK: Recent Authentication

            .alert(
                "Confirm Your Password",
                isPresented:
                    $isShowingDeletionPassword
            ) {

                SecureField(
                    "Password",
                    text: $deletionPassword
                )

                Button(
                    "Delete Account",
                    role: .destructive
                ) {

                    let password = deletionPassword

                    deletionPassword = ""

                    Task {

                        await submitAccountDeletion(
                            password: password
                        )
                    }
                }

                Button(
                    "Cancel",
                    role: .cancel
                ) {

                    deletionPassword = ""
                    deletionUID = nil
                }

            } message: {

                Text(
                    "Enter your current password to authorize permanent deletion."
                )
            }

            // MARK: Deletion Error

            .alert(
                "Account Deletion",
                isPresented: Binding(

                    get: {

                        deletionErrorMessage != nil
                    },

                    set: { presented in

                        if !presented {

                            deletionErrorMessage = nil
                        }
                    }
                )
            ) {

                Button("OK") {

                    deletionErrorMessage = nil
                }

            } message: {

                Text(
                    deletionErrorMessage ??
                    "Lumori could not confirm your request."
                )
            }

            // MARK: Sign Out Error

            .alert(
                "Unable to Sign Out",
                isPresented: Binding(
                    get: {
                        signOutErrorMessage != nil
                    },
                    set: { isPresented in
                        if !isPresented {
                            signOutErrorMessage = nil
                        }
                    }
                )
            ) {
                Button("OK") {
                    signOutErrorMessage = nil
                }
            } message: {
                Text(
                    signOutErrorMessage
                        ?? "Something went wrong."
                )
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(
            isSubmittingDeletion ||
            firebaseAuthService.isDeletingAccount
        )
    }

    // MARK: - Connection

    @ViewBuilder
    private var connectionSection: some View {
        Section {
            if let connection =
                connectionStore.connection {

                LabeledContent(
                    "Connected With",
                    value: connection.partnerName
                )

                LabeledContent(
                    "Status",
                    value: "Connected"
                )

                LabeledContent(
                    "Connected",
                    value:
                        connection.connectedDate
                            .formatted(
                                date: .abbreviated,
                                time: .omitted
                            )
                )

                Button(
                    role: .destructive
                ) {
                    isShowingDisconnectConfirmation =
                        true
                } label: {
                    Label(
                        "Disconnect",
                        systemImage:
                            "person.crop.circle.badge.minus"
                    )
                }
                .disabled(
                    connectionStore.isDisconnecting
                )

                if connectionStore.isDisconnecting {
                    HStack(spacing: 10) {
                        ProgressView()
                            .tint(.white)

                        Text(
                            "Disconnecting…"
                        )
                        .foregroundStyle(
                            .secondary
                        )
                    }
                }

                if let errorMessage =
                    connectionStore
                        .disconnectErrorMessage {

                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

            } else {

                LabeledContent(
                    "Status",
                    value: "Not connected"
                )
            }

        } header: {
            Text("Connection")
        } footer: {
            if connectionStore.isConnected {
                Text(
                    "Disconnecting ends the shared Lumori connection for both people."
                )
            }
        }
    }

    // MARK: - Account

    @ViewBuilder
    private var accountSection: some View {

        Section {

            if firebaseAuthService.isAnonymous {

                LabeledContent(
                    "Account",
                    value: "Anonymous"
                )

            } else {

                if let email =
                    firebaseAuthService.emailAddress {

                    LabeledContent(
                        "Email",
                        value: email
                    )
                }

                Button(role: .destructive) {

                    isShowingSignOutConfirmation = true

                } label: {

                    if isSigningOut {

                        HStack(spacing: 10) {

                            ProgressView()

                            Text("Signing Out…")
                        }

                    } else {

                        Label(
                            "Sign Out",
                            systemImage:
                                "rectangle.portrait.and.arrow.right"
                        )
                    }
                }
                .disabled(
                    isSigningOut ||
                    firebaseAuthService.isSigningOut ||
                    firebaseAuthService.hasAcceptedDeletion
                )
            }

            Button(role: .destructive) {

                if firebaseAuthService.hasAcceptedDeletion {

                    Task {

                        await finishDeletionTransition()
                    }

                } else {

                    isShowingDeletionConfirmation = true
                }

            } label: {

                if isSubmittingDeletion ||
                    firebaseAuthService.isDeletingAccount {

                    HStack(spacing: 10) {

                        ProgressView()

                        Text("Requesting Deletion…")
                    }

                } else if firebaseAuthService.hasAcceptedDeletion {

                    Label(
                        "Finish Account Deletion",
                        systemImage: "arrow.clockwise"
                    )

                } else {

                    Label(
                        "Delete Account",
                        systemImage: "trash"
                    )
                }
            }
            .disabled(
                isSigningOut ||
                firebaseAuthService.isSigningOut ||
                isSubmittingDeletion ||
                firebaseAuthService.isDeletingAccount
            )

        } header: {

            Text("Account")

        } footer: {

            Text(
                "Deleting your account permanently removes your Lumori data. Signing out does not delete your account."
            )
        }
    }

    // MARK: - Sound

    private var soundSection: some View {
        Section {

            Toggle(
                "Ambient Music",
                isOn: Binding(
                    get: {
                        audioManager.isMusicEnabled
                    },
                    set: { newValue in
                        audioManager.setMusicEnabled(
                            newValue
                        )
                    }
                )
            )

        } header: {
            Text("Sound")
        } footer: {
            Text(
                "Play Lumori's ambient soundtrack while the app is open."
            )
        }
    }

    // MARK: - Lumori Plus

    private var plusSection: some View {
        Section {

            NavigationLink {
                LumoriPlusView()
            } label: {
                HStack(spacing: 12) {

                    Image(systemName: "sparkles")
                        .foregroundStyle(.white)

                    VStack(
                        alignment: .leading,
                        spacing: 3
                    ) {

                        Text("Lumori+")
                            .foregroundStyle(.primary)

                        Text("In Development")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()
                }
            }

        } header: {
            Text("Lumori+")
        } footer: {
            Text(
                "Sea & beacon history, seen indicators, notifications, themes, soundtracks, unlimited sharing, and more are planned for Lumori+."
            )
        }
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        Section("Appearance") {

            LabeledContent(
                "Theme",
                value: "Dark"
            )
        }
    }

    // MARK: - Help

    private var helpSection: some View {
        Section("Help") {

            Link(destination: URL(
                string: "https://lumori-e52bc.web.app/privacy"
            )!) {
                Label(
                    "Privacy Policy",
                    systemImage: "hand.raised"
                )
            }

            Link(destination: URL(
                string: "https://lumori-e52bc.web.app/support"
            )!) {
                Label(
                    "Support",
                    systemImage: "questionmark.circle"
                )
            }


            Button {
                isShowingIntroduction = true
            } label: {
                Label(
                    "View Introduction",
                    systemImage: "book.closed"
                )
            }
        }
    }

    // MARK: - About

    private var aboutSection: some View {
        Section("About") {

            LabeledContent(
                "App",
                value: "Lumori"
            )

            LabeledContent(
                "Version",
                value: appVersion
            )
        }
    }

    // MARK: - Debug

    #if DEBUG

    private var debugSection: some View {
        Section("Debug") {

            if let uid =
                firebaseAuthService.currentUserID {

                VStack(
                    alignment: .leading,
                    spacing: 4
                ) {
                    Text("Firebase UID")
                        .font(.caption)
                        .foregroundStyle(
                            .secondary
                        )

                    Text(uid)
                        .font(
                            .system(
                                .caption,
                                design: .monospaced
                            )
                        )
                        .textSelection(
                            .enabled
                        )
                }
                .padding(
                    .vertical,
                    4
                )
            }
        }
    }

    #endif

    // MARK: - Disconnect

    private func disconnectPartner() async {

        await connectionStore
            .disconnectFromFirebase()

        guard
            connectionStore
                .disconnectErrorMessage == nil
        else {
            return
        }

        partnerBeaconStore
            .stopListening()

        dismiss()
    }

    // MARK: - Sign Out

    private func signOut() async {

        guard !isSigningOut else {
            return
        }

        isSigningOut = true
        signOutErrorMessage = nil

        partnerBeaconStore
            .stopListening()

        let success =
            await firebaseAuthService
                .signOutToAnonymous()

        guard success else {

            signOutErrorMessage =
                firebaseAuthService.errorMessage
                ?? "Lumori could not sign out."

            isSigningOut = false

            if connectionStore.isConnected {
                await partnerBeaconStore
                    .startListening()
            }

            return
        }

        // AppRootView restores the new account.

        isSigningOut = false

        dismiss()
    }

    // MARK: - Account Deletion Actions

    private func submitAccountDeletion(
        password: String
    ) async {

        guard !isSubmittingDeletion,
              let uid = deletionUID,
              firebaseAuthService.currentUserID == uid
        else {
            return
        }

        isSubmittingDeletion = true

        defer {

            isSubmittingDeletion = false

            deletionPassword = ""
        }

        let accepted =
            await firebaseAuthService
                .requestAccountDeletion(
                    expectedUID: uid,
                    password: password
                )

        guard accepted else {

            deletionErrorMessage =
                firebaseAuthService.deletionErrorMessage ??
                "Lumori could not confirm your deletion request."

            return
        }

        await finishDeletionTransition()
    }

    private func finishDeletionTransition() async {

        guard firebaseAuthService.hasAcceptedDeletion
        else {
            return
        }

        // Clear in-memory state before starting
        // another authenticated session.

        beaconStore.resetSession(
            removeLocalData: true
        )

        partnerBeaconStore.resetSession()

        pairingService.resetSession()

        connectionStore.resetSession()

        userService.resetSession()

        let success =
            await firebaseAuthService
                .finishAcceptedDeletion()

        if success {

            dismiss()

        } else {

            deletionErrorMessage =
                firebaseAuthService.deletionErrorMessage
        }
    }

    // MARK: - Version

    private var appVersion: String {
        let version =
            Bundle.main.object(
                forInfoDictionaryKey:
                    "CFBundleShortVersionString"
            ) as? String

        return version ?? "1.0"
    }
}

// MARK: - Preview

#Preview {
    SettingsView()
        .environmentObject(BeaconStore())
        .environmentObject(PairingService())
        .environmentObject(
            ConnectionStore()
        )
        .environmentObject(
            PartnerBeaconStore()
        )
        .environmentObject(
            FirebaseAuthService()
        )
        .environmentObject(
            UserService()
        )
        .environmentObject(
            AudioManager()
        )
        .environmentObject(
            LumoriPlusService.shared
        )
}
