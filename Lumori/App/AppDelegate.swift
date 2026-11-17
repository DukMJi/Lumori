import UIKit
import UserNotifications
import FirebaseCore
import FirebaseMessaging

// MARK: - App Delegate

/// Handles Apple Push Notification registration and Firebase Messaging.
///
/// Lumori uses SwiftUI for its app lifecycle, but APNs and FCM still rely
/// on UIApplicationDelegate callbacks for device-token registration.
final class AppDelegate:
    NSObject,
    UIApplicationDelegate,
    UNUserNotificationCenterDelegate,
    MessagingDelegate {

    // MARK: - Launch

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions:
            [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {

        UNUserNotificationCenter.current()
            .delegate = self

        Messaging.messaging()
            .delegate = self

        // Lumori does not request notification permission here.
        //
        // This only registers the app with APNs so Firebase Messaging
        // can obtain a valid device token. The user-facing notification
        // authorization remains separate.
        application.registerForRemoteNotifications()

        return true
    }

    // MARK: - APNs Registration

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {

        Messaging.messaging()
            .apnsToken = deviceToken

        print(
            "📲 APNs device token registered"
        )

        // Now that Firebase has the APNs token, explicitly request the
        // current FCM token. This avoids requesting it too early during
        // application startup.
        Messaging.messaging().token {
            token,
            error in

            if let error {
                print(
                    "🔥 Unable to retrieve FCM token after APNs registration:",
                    error.localizedDescription
                )

                return
            }

            guard let token else {
                return
            }

            print(
                "📨 FCM token received:"
            )

            print(token)

            Task {
                await NotificationManager
                    .shared
                    .handleFCMToken(
                        token
                    )
            }
        }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {

        print(
            "🔥 APNs registration failed:",
            error.localizedDescription
        )
    }

    // MARK: - Firebase Messaging

    func messaging(
        _ messaging: Messaging,
        didReceiveRegistrationToken fcmToken: String?
    ) {

        guard let fcmToken else {
            return
        }

        print(
            "📨 FCM token refreshed:"
        )

        print(
            fcmToken
        )

        Task {
            await NotificationManager
                .shared
                .handleFCMToken(
                    fcmToken
                )
        }
    }

    // MARK: - Foreground Notification Presentation

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler:
            @escaping (UNNotificationPresentationOptions) -> Void
    ) {

        /*
         Lumori notifications remain quiet while the app is open.

         We show the banner but do not request sound here.
         */

        completionHandler([
            .banner
        ])
    }
}
