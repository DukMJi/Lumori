import Foundation
import Combine
import UserNotifications
import UIKit
import FirebaseAuth
import FirebaseFirestore
import FirebaseMessaging

// MARK: - Notification Manager

/// Manages Lumori's notification preference, iOS permission,
/// Firebase Messaging token, and device registration.
///
/// Beacon notifications are reserved for Lumori+.
///
/// During the initial Free release, Lumori keeps notification
/// registrations disabled while preserving the notification
/// infrastructure for a future Lumori+ release.
@MainActor
final class NotificationManager: ObservableObject {

    // MARK: - Shared Instance

    static let shared =
        NotificationManager()

    // MARK: - Published Properties

    @Published private(set)
    var isEnabled: Bool

    @Published private(set)
    var authorizationStatus:
        UNAuthorizationStatus = .notDetermined

    @Published private(set)
    var errorMessage: String?

    // MARK: - Storage

    private let preferenceKey =
        "lumori.beaconNotificationsEnabled"

    private let deviceIDKey =
        "lumori.notificationDeviceID"

    // MARK: - Firebase

    private let db =
        Firestore.firestore()

    // MARK: - Token State

    private var latestFCMToken: String?

    // MARK: - Initialization

    init() {

        // Notifications are unavailable in the initial
        // Free release of Lumori.
        isEnabled = false

        UserDefaults.standard.set(
            false,
            forKey: preferenceKey
        )

        Task {
            await refreshAuthorizationStatus()
            await enforceFreeReleaseNotificationPolicy()
        }
    }

    // MARK: - Free Release Policy

    /// Ensures this device cannot receive beacon notifications
    /// while Lumori+ is still unavailable.
    func enforceFreeReleaseNotificationPolicy() async {

        isEnabled = false

        savePreference(false)

        guard Auth.auth().currentUser != nil else {
            print(
                "🔕 Free notification policy waiting for Firebase user"
            )
            return
        }

        if latestFCMToken == nil {
            latestFCMToken =
                await fetchCurrentFCMToken()
        }

        guard latestFCMToken != nil else {
            print(
                "🔕 Free notification policy waiting for FCM token"
            )
            return
        }

        let didUpdate =
            await updateDeviceRegistration(
                notificationsEnabled: false
            )

        if didUpdate {
            print(
                "🔕 Free notification policy applied"
            )
        }
    }

    // MARK: - FCM Token Fetch

    private func fetchCurrentFCMToken() async -> String? {

        await withCheckedContinuation { continuation in

            Messaging.messaging().token {
                token,
                error in

                if let error {
                    print(
                        "🔥 Unable to retrieve FCM token:",
                        error.localizedDescription
                    )

                    continuation.resume(
                        returning: nil
                    )

                    return
                }

                continuation.resume(
                    returning: token
                )
            }
        }
    }

    // MARK: - Toggle

    /// Retained for the future Lumori+ implementation.
    ///
    /// Free Lumori does not currently expose this action in Settings.
    func setEnabled(
        _ enabled: Bool
    ) async {

        errorMessage = nil

        if enabled {

            await enableNotifications()

        } else {

            await disableNotifications()
        }
    }

    // MARK: - Enable

    private func enableNotifications() async {

        let center =
            UNUserNotificationCenter
                .current()

        do {

            let granted =
                try await center
                    .requestAuthorization(
                        options: [
                            .alert
                        ]
                    )

            await refreshAuthorizationStatus()

            guard granted else {

                isEnabled = false

                savePreference(
                    false
                )

                _ =
                    await updateDeviceRegistration(
                        notificationsEnabled:
                            false
                    )

                return
            }

            isEnabled = true

            savePreference(
                true
            )

            UIApplication.shared
                .registerForRemoteNotifications()

            _ =
                await updateDeviceRegistration(
                    notificationsEnabled:
                        true
                )

        } catch {

            isEnabled = false

            savePreference(
                false
            )

            errorMessage =
                error.localizedDescription
        }
    }

    // MARK: - Disable

    private func disableNotifications() async {

        isEnabled = false

        savePreference(
            false
        )

        _ =
            await updateDeviceRegistration(
                notificationsEnabled:
                    false
            )
    }

    // MARK: - Authorization

    func refreshAuthorizationStatus() async {

        let settings =
            await UNUserNotificationCenter
                .current()
                .notificationSettings()

        authorizationStatus =
            settings.authorizationStatus

        if authorizationStatus == .denied {

            isEnabled = false

            savePreference(
                false
            )

            _ =
                await updateDeviceRegistration(
                    notificationsEnabled:
                        false
                )
        }
    }

    // MARK: - FCM Token

    /// Receives the latest Firebase Messaging token.
    ///
    /// During the Free release, every token refresh reinforces
    /// notificationsEnabled = false in Firestore.
    func handleFCMToken(
        _ token: String
    ) async {

        latestFCMToken =
            token

        await enforceFreeReleaseNotificationPolicy()
    }

    // MARK: - Device Registration

    /// Updates this device's notification registration.
    ///
    /// Returns true only when Firestore was successfully updated.
    @discardableResult
    private func updateDeviceRegistration(
        notificationsEnabled: Bool
    ) async -> Bool {

        guard let user =
                Auth.auth().currentUser
        else {
            return false
        }

        guard let token =
                latestFCMToken
        else {
            return false
        }

        let deviceID =
            persistentDeviceID()

        let deviceReference =
            db
                .collection(
                    "users"
                )
                .document(
                    user.uid
                )
                .collection(
                    "devices"
                )
                .document(
                    deviceID
                )

        do {

            try await deviceReference
                .setData(
                    [
                        "fcmToken":
                            token,

                        "notificationsEnabled":
                            notificationsEnabled,

                        "updatedAt":
                            FieldValue
                                .serverTimestamp()
                    ],
                    merge: true
                )

            print(
                "📡 Notification device registration updated"
            )

            return true

        } catch {

            print(
                "🔥 Unable to update notification device registration:",
                error.localizedDescription
            )

            return false
        }
    }

    // MARK: - Device ID

    private func persistentDeviceID()
        -> String {

        if let existing =
            UserDefaults.standard
                .string(
                    forKey:
                        deviceIDKey
                ) {

            return existing
        }

        let newID =
            UUID()
                .uuidString

        UserDefaults.standard
            .set(
                newID,
                forKey:
                    deviceIDKey
            )

        return newID
    }

    // MARK: - Open Settings

    func openSystemSettings() {

        guard let url =
                URL(
                    string:
                        UIApplication
                            .openSettingsURLString
                )
        else {
            return
        }

        UIApplication.shared
            .open(url)
    }

    // MARK: - Persistence

    private func savePreference(
        _ enabled: Bool
    ) {

        UserDefaults.standard
            .set(
                enabled,
                forKey:
                    preferenceKey
            )
    }
}
