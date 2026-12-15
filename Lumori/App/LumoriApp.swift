import SwiftUI
import FirebaseCore
import FirebaseAppCheck
import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions

// Reduce the effort required to emotionally understand
// someone you care about.


// MARK: - App Check Provider

final class LumoriAppCheckProviderFactory:
    NSObject,
    AppCheckProviderFactory {

    func createProvider(
        with app: FirebaseApp
    ) -> AppCheckProvider? {

        #if DEBUG
        #if targetEnvironment(simulator)

        return AppCheckDebugProvider(
            app: app
        )

        #else

        return AppAttestProvider(
            app: app
        )

        #endif
        #else

        return AppAttestProvider(
            app: app
        )

        #endif
    }
}

@main
struct LumoriApp: App {

    // MARK: - App Delegate

    @UIApplicationDelegateAdaptor(
        AppDelegate.self
    )
    private var appDelegate

    // MARK: - Initialization

    init() {
        #if DEBUG

        if ProcessInfo.processInfo.arguments.contains(
            "-LumoriUseEmulators"
        ) {

            let options = FirebaseOptions(
                googleAppID:
                    "1:1234567890:ios:1234567890abcdef",
                gcmSenderID:
                    "1234567890"
            )

            options.projectID = "demo-lumori"
            options.apiKey = "A" + String(repeating: "0", count: 38)

            FirebaseApp.configure(options: options)

            Auth.auth().useEmulator(
                withHost: "127.0.0.1",
                port: 9099
            )

            let db = Firestore.firestore()

            let settings = db.settings

            settings.host = "127.0.0.1:8080"
            settings.isSSLEnabled = false

            settings.cacheSettings =
                MemoryCacheSettings()

            db.settings = settings

            Functions.functions(
                region: "us-central1"
            ).useEmulator(
                withHost: "127.0.0.1",
                port: 5001
            )

            print("Lumori: LOCAL EMULATOR MODE")

            return
        }

        #endif

        // MARK: Production App Check

        AppCheck.setAppCheckProviderFactory(
            LumoriAppCheckProviderFactory()
        )

        FirebaseApp.configure()
    }

    // MARK: - App State

    @StateObject
    private var beaconStore =
        BeaconStore()

    @StateObject
    private var partnerBeaconStore =
        PartnerBeaconStore()

    @StateObject
    private var connectionStore =
        ConnectionStore()

    @StateObject
    private var firebaseAuthService =
        FirebaseAuthService()

    @StateObject
    private var userService =
        UserService()

    @StateObject
    private var pairingService =
        PairingService()

    @StateObject
    private var audioManager =
        AudioManager()

    @StateObject
    private var notificationManager =
        NotificationManager.shared

    @StateObject
    private var lumoriPlusService =
        LumoriPlusService.shared

    // MARK: - Scene

    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environmentObject(
                    beaconStore
                )
                .environmentObject(
                    partnerBeaconStore
                )
                .environmentObject(
                    connectionStore
                )
                .environmentObject(
                    firebaseAuthService
                )
                .environmentObject(
                    userService
                )
                .environmentObject(
                    pairingService
                )
                .environmentObject(
                    audioManager
                )
                .environmentObject(
                    notificationManager
                )
                .environmentObject(
                    lumoriPlusService
                )
        }
    }
}
