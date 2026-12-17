import SwiftUI
import FirebaseAuth
import FirebaseFunctions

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

                Section("Safety") {
                    NavigationLink {
                        LumoriSafetyView()
                    } label: {
                        Label(
                            "Safety & Blocked Accounts",
                            systemImage: "shield"
                        )
                    }
                }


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


// MARK: - Lumori Safety

/// Free safety controls available to every Lumori account.
/// All sensitive operations are validated by Cloud Functions.

private struct LumoriSafetyView: View {

    @EnvironmentObject
    private var connectionStore: ConnectionStore

    @EnvironmentObject
    private var partnerBeaconStore: PartnerBeaconStore

    @EnvironmentObject
    private var firebaseAuthService: FirebaseAuthService

    private struct BlockedPartner: Identifiable {
        let id: String
        let name: String
    }

    @State private var blockedPartners: [BlockedPartner] = []
    @State private var isBusy = false
    @State private var message: String?
    @State private var isReporting = false
    @State private var blockTarget: PartnerConnection?
    @State private var reportTarget: PartnerConnection?
    @State private var reportBeaconID: String?
    @State private var category = "harassment"
    @State private var details = ""
    @State private var includeBeacon = false

    private let categories = [
        "harassment",
        "threat",
        "sexual",
        "hate",
        "other"
    ]

    var body: some View {
        Form {

            Section("Community Safety") {
                Text(
                    "Threats, harassment, hate, sexual abuse and other abusive behavior are not permitted in Lumori."
                )
                .font(.footnote)

                Link(
                    "Contact Support",
                    destination: URL(
                        string: "https://lumori-e52bc.web.app/support"
                    )!
                )
            }

            if let partner = connectionStore.connection {

                Section("Current Partner") {

                    Text(partner.partnerName)

                    Button {
                        reportTarget = partner

                        reportBeaconID =
                            partnerBeaconStore.currentBeacon?
                                .id.uuidString

                        includeBeacon =
                            reportBeaconID != nil

                        category = "harassment"
                        details = ""
                        isReporting = true

                    } label: {
                        Label(
                            "Report a Concern",
                            systemImage: "flag"
                        )
                    }

                    Button(role: .destructive) {
                        blockTarget = partner
                    } label: {
                        Label(
                            "Block Partner",
                            systemImage: "hand.raised"
                        )
                    }
                }
            }

            Section("Blocked Accounts") {

                if blockedPartners.isEmpty {
                    Text("No blocked accounts")
                        .foregroundStyle(.secondary)
                }

                ForEach(blockedPartners) { partner in
                    HStack {
                        Text(partner.name)

                        Spacer()

                        Button("Unblock") {
                            Task {
                                await unblock(partner)
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            if isBusy {
                Section {
                    ProgressView()
                }
            }
        }
        .disabled(isBusy)
        .navigationTitle("Safety")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await reloadBlockedPartners()
        }
        .confirmationDialog(
            "Block this person?",
            isPresented: Binding(
                get: { blockTarget != nil },
                set: {
                    if !$0 { blockTarget = nil }
                }
            ),
            titleVisibility: .visible,
            presenting: blockTarget
        ) { partner in
            Button("Block Partner", role: .destructive) {
                Task {
                    await block(partner)
                }
            }

            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(
                "This ends your connection and prevents these accounts from pairing again unless the block is removed."
            )
        }
        .sheet(isPresented: $isReporting) {
            reportForm
        }
        .alert(
            "Lumori Safety",
            isPresented: Binding(
                get: { message != nil },
                set: {
                    if !$0 { message = nil }
                }
            )
        ) {
            Button("OK") {
                message = nil
            }
        } message: {
            Text(message ?? "")
        }
    }

    // MARK: - Report Form

    private var reportForm: some View {
        NavigationStack {
            Form {

                Section("Reason") {
                    Picker("Category", selection: $category) {
                        ForEach(categories, id: \.self) {
                            Text($0.capitalized)
                                .tag($0)
                        }
                    }
                }

                Section("Optional Details") {
                    TextField(
                        "Describe your concern",
                        text: $details,
                        axis: .vertical
                    )
                    .lineLimit(3...6)

                    Text("\(details.utf16.count)/500")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if reportBeaconID != nil {
                    Section("Evidence") {
                        Toggle(
                            "Include today's partner beacon",
                            isOn: $includeBeacon
                        )
                    }
                }

                Section {
                    Text(
                        "Your report and any included beacon will be available to Lumori's authorized moderator for review. The reported person cannot access the report."
                    )
                    .font(.footnote)
                }

                Section {
                    Button("Submit Report") {
                        Task {
                            await submitReport()
                        }
                    }
                    .disabled(
                        isBusy ||
                        details.utf16.count > 500 ||
                        reportTarget == nil
                    )
                }
            }
            .disabled(isBusy)
            .navigationTitle("Report a Concern")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        isReporting = false
                    }
                    .disabled(isBusy)
                }
            }
            .interactiveDismissDisabled(isBusy)
        }
    }

    // MARK: - Cloud Functions

    private func request(
        _ name: String,
        data: [String: Any] = [:]
    ) async throws -> [String: Any] {

        let result = try await Functions.functions(
            region: "us-central1"
        )
        .httpsCallable(name)
        .call(data)

        guard let response = result.data as? [String: Any] else {
            throw NSError(
                domain: "LumoriSafety",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Lumori received an unexpected response."
                ]
            )
        }

        return response
    }

    private func reloadBlockedPartners() async {
        guard !isBusy else { return }

        let uid = firebaseAuthService.currentUserID

        isBusy = true
        defer { isBusy = false }

        do {
            let response = try await request(
                "listLumoriBlockedPartners"
            )

            guard
                uid != nil,
                firebaseAuthService.currentUserID == uid
            else {
                blockedPartners = []
                return
            }

            guard let rows =
                response["blockedPartners"] as? [[String: Any]]
            else {
                throw NSError(
                    domain: "LumoriSafety",
                    code: 2,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Unable to load blocked accounts."
                    ]
                )
            }

            blockedPartners = rows.compactMap { row in

                guard let id =
                    row["partnerUID"] as? String
                else {
                    return nil
                }

                return BlockedPartner(
                    id: id,
                    name:
                        row["displayName"] as? String
                        ?? "Partner"
                )
            }

        } catch {
            message = error.localizedDescription
        }
    }

    private func block(_ partner: PartnerConnection) async {

        guard !isBusy else { return }

        let uid = firebaseAuthService.currentUserID

        isBusy = true

        do {
            let response = try await request(
                "blockLumoriPartner",
                data: ["partnerUID": partner.partnerID]
            )

            guard response["blocked"] as? Bool == true else {
                throw NSError(
                    domain: "LumoriSafety",
                    code: 3,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Block could not be confirmed."
                    ]
                )
            }

            guard
                uid != nil,
                firebaseAuthService.currentUserID == uid
            else {
                isBusy = false
                return
            }

            partnerBeaconStore.stopListening()
            connectionStore.disconnect()

            isBusy = false

            await reloadBlockedPartners()

            message = "Partner blocked."

        } catch {
            isBusy = false
            message = error.localizedDescription
        }
    }

    private func unblock(_ partner: BlockedPartner) async {

        guard !isBusy else { return }

        let uid = firebaseAuthService.currentUserID

        isBusy = true

        do {
            let response = try await request(
                "unblockLumoriPartner",
                data: ["partnerUID": partner.id]
            )

            guard response["unblocked"] as? Bool == true else {
                throw NSError(
                    domain: "LumoriSafety",
                    code: 4,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Unblock could not be confirmed."
                    ]
                )
            }

            guard
                uid != nil,
                firebaseAuthService.currentUserID == uid
            else {
                isBusy = false
                blockedPartners = []
                return
            }

            isBusy = false

            await reloadBlockedPartners()

            message =
                "Account unblocked. Your connection has not been restored."

        } catch {
            isBusy = false
            message = error.localizedDescription
        }
    }

    private func submitReport() async {

        guard
            !isBusy,
            let partner = reportTarget
        else {
            return
        }

        let uid = firebaseAuthService.currentUserID

        isBusy = true
        defer { isBusy = false }

        var data: [String: Any] = [
            "partnerUID": partner.partnerID,
            "category": category,
            "details": details
        ]

        if includeBeacon, let reportBeaconID {
            data["beaconID"] = reportBeaconID
        }

        do {
            let response = try await request(
                "reportLumoriPartner",
                data: data
            )

            guard response["accepted"] as? Bool == true else {
                throw NSError(
                    domain: "LumoriSafety",
                    code: 5,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Report could not be confirmed."
                    ]
                )
            }

            guard
                uid != nil,
                firebaseAuthService.currentUserID == uid
            else {
                return
            }

            isReporting = false
            reportTarget = nil
            details = ""

            message =
                "Your report has been submitted for review."

        } catch {
            isReporting = false
            message = error.localizedDescription
        }
    }
}
