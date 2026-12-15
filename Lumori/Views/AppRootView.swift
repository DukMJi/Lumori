import SwiftUI
import FirebaseAuth

// MARK: - App Root View

/// Chooses between Lumori's onboarding, unpaired, and connected experiences.
///
/// Every user begins with an anonymous Firebase identity.
/// Account creation is only required when the user chooses to connect.
///
/// AppRootView also coordinates:
/// - one-time onboarding
/// - Firebase profile restoration
/// - partner connection restoration
/// - live partner beacon synchronization
/// - daily state refresh
/// - Lumori's ambient soundtrack
struct AppRootView: View {

    // MARK: - Environment

    @Environment(\.scenePhase)
    private var scenePhase

    @EnvironmentObject
    private var beaconStore: BeaconStore

    @EnvironmentObject
    private var connectionStore: ConnectionStore

    @EnvironmentObject
    private var partnerBeaconStore: PartnerBeaconStore

    @EnvironmentObject
    private var firebaseAuthService: FirebaseAuthService

    @EnvironmentObject
    private var userService: UserService

    @EnvironmentObject
    private var audioManager: AudioManager

    @EnvironmentObject
    private var pairingService: PairingService

    // MARK: - Onboarding

    /// Stored locally on the device.
    ///
    /// Once the user reaches the final onboarding page and taps
    /// "Enter Lumori", the introduction will no longer appear automatically.
    @AppStorage("lumori.hasCompletedOnboarding")
    private var hasCompletedOnboarding = false

    // MARK: - State

    @State
    private var hasAttemptedConnectionRestore = false

    @State
    private var restoredUserID: String?

    // MARK: - Body

    var body: some View {
        LaunchContainerView {
            rootContent
                .id(firebaseAuthService.currentUserID)
        }

        // MARK: Soundtrack Startup

        .task {
            audioManager.resumeIfNeeded()
        }

        // MARK: Firebase Startup

        .task(
            id: firebaseAuthService.currentUserID
        ) {
            await restoreApplicationState()
        }

        // MARK: Connection Changes

        .onChange(
            of: connectionStore.isConnected
        ) {
            Task {
                await handleConnectionChange()
            }
        }

        // MARK: Scene Changes

        .onChange(of: scenePhase) {
            switch scenePhase {

            case .active:
                audioManager.resumeIfNeeded()

                beaconStore
                    .refreshDailyState()

                partnerBeaconStore
                    .refreshDailyState()

                Task {
                    await refreshFirebaseState()
                }

            case .inactive,
                 .background:
                audioManager.stop()

            @unknown default:
                break
            }
        }
    }

    // MARK: - Root Content

    @ViewBuilder
    private var rootContent: some View {

        if !hasCompletedOnboarding {

            OnboardingView()

        } else if firebaseAuthService.hasAcceptedDeletion {

            deletionRecoveryView

        } else if shouldShowLoadingState {

            loadingView

        } else if connectionStore.isConnected {

            ConnectedContentView()

        } else {

            UnpairedContentView()
        }
    }

    // MARK: - Loading

    private var shouldShowLoadingState: Bool {
        firebaseAuthService.currentUserID == nil ||
        connectionStore.isRestoringConnection ||
        !hasAttemptedConnectionRestore ||
        restoredUserID != firebaseAuthService.currentUserID
    }

    private var loadingView: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            ProgressView()
                .tint(.white)
                .scaleEffect(0.9)
        }
    }

    // MARK: - Deletion Recovery

    private var deletionRecoveryView: some View {

        ZStack {

            Color.black
                .ignoresSafeArea()

            VStack(spacing: 16) {

                if firebaseAuthService.isDeletingAccount {

                    ProgressView()
                        .tint(.white)

                    Text("Preparing a fresh session…")

                } else {

                    Image(systemName: "checkmark.circle")
                        .font(.largeTitle)

                    Text("Deletion requested")
                        .font(.headline)

                    Text(
                        "Your deletion request has been accepted. The server will continue processing it."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                    Button("Continue") {

                        Task {

                            await firebaseAuthService
                                .finishAcceptedDeletion()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .foregroundStyle(.white)
            .padding(30)
        }
    }

    // MARK: - Startup

    private func restoreApplicationState() async {

        let uid = firebaseAuthService.currentUserID

        hasAttemptedConnectionRestore = false

        if restoredUserID != uid {

            beaconStore.resetSession()

            pairingService.resetSession()

            partnerBeaconStore.resetSession()

            connectionStore.resetSession()

            userService.resetSession()

            restoredUserID = nil
        }

        guard let uid else {
            return
        }

        await userService.createOrLoadUser()

        guard !Task.isCancelled,
              Auth.auth().currentUser?.uid == uid
        else {
            return
        }

        await connectionStore.restoreConnectionFromFirebase()

        guard !Task.isCancelled,
              Auth.auth().currentUser?.uid == uid
        else {
            return
        }

        // Personal history is available when unpaired.

        await beaconStore.startListening()

        guard !Task.isCancelled,
              Auth.auth().currentUser?.uid == uid
        else {
            return
        }

        if connectionStore.isConnected {

            await partnerBeaconStore.startListening()

        } else {

            partnerBeaconStore.stopListening()
        }

        guard !Task.isCancelled,
              Auth.auth().currentUser?.uid == uid
        else {
            return
        }

        restoredUserID = uid

        hasAttemptedConnectionRestore = true
    }

    // MARK: - Connection Change

    private func handleConnectionChange() async {

        guard let uid = restoredUserID,

              Auth.auth().currentUser?.uid == uid
        else {
            return
        }

        if connectionStore.isConnected {

            await partnerBeaconStore.startListening()

        } else {

            partnerBeaconStore.stopListening()

            partnerBeaconStore.replaceEntries(with: [])
        }

        await beaconStore.startListening()
    }

    // MARK: - Foreground Refresh

    private func refreshFirebaseState() async {

        guard let uid = restoredUserID,

              Auth.auth().currentUser?.uid == uid,

              hasAttemptedConnectionRestore
        else {
            return
        }

        await userService.createOrLoadUser()

        guard Auth.auth().currentUser?.uid == uid
        else {
            return
        }

        await connectionStore.restoreConnectionFromFirebase()

        guard Auth.auth().currentUser?.uid == uid
        else {
            return
        }

        await beaconStore.refreshConfirmedBeacon()

        if connectionStore.isConnected {

            await partnerBeaconStore.startListening()

        } else {

            partnerBeaconStore.stopListening()

            partnerBeaconStore.replaceEntries(with: [])
        }
    }
}


// MARK: - Preview

#Preview {
    AppRootView()
        .environmentObject(
            BeaconStore()
        )
        .environmentObject(
            PartnerBeaconStore()
        )
        .environmentObject(
            ConnectionStore()
        )
        .environmentObject(
            FirebaseAuthService()
        )
        .environmentObject(
            UserService()
        )
        .environmentObject(
            PairingService()
        )
        .environmentObject(
            AudioManager()
        )
}
