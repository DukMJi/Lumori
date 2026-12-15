
import Foundation
import Combine
import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions

// MARK: - Pairing Service

@MainActor
final class PairingService: ObservableObject {

    // MARK: - Published State

    @Published var pairingCode: String?
    @Published var isCreatingCode = false
    @Published var isJoiningCode = false
    @Published var isConnected = false
    @Published var errorMessage: String?

    @Published private(set)
    var expiresAt: Date?

    @Published private(set)
    var connectionID: String?

    // MARK: - Firebase

    private let db =
        Firestore.firestore()

    private let functions =
        Functions.functions(
            region: "us-central1"
        )

    // MARK: - Listener

    private var connectionListener:
        ListenerRegistration?

    private var expirationTask:
        Task<Void, Never>?

    private var sessionGeneration = UUID()

    // MARK: - Cleanup

    deinit {

        connectionListener?.remove()

        expirationTask?.cancel()
    }

    // MARK: - Create Pairing Code

    func createPairingCode() async {

        guard !isCreatingCode,
              !isJoiningCode
        else {
            return
        }

        guard let uid =
                Auth.auth().currentUser?.uid
        else {

            errorMessage =
                "No authenticated Lumori user was found."

            return
        }

        let generation = sessionGeneration

        isCreatingCode = true
        errorMessage = nil

        defer {

            if sessionGeneration == generation {

                isCreatingCode = false
            }
        }

        do {

            let response =
                try await functions
                    .httpsCallable(
                        "createLumoriPairingCode"
                    )
                    .call()

            guard isCurrentSession(
                uid: uid,
                generation: generation
            ) else {
                return
            }

            guard let data =
                    response.data as? [String: Any],

                  let code =
                    data["code"] as? String,

                  let newConnectionID =
                    data["connectionID"] as? String,

                  let expiresAtMs =
                    data["expiresAtMs"] as? NSNumber
            else {

                throw PairingError.invalidResponse
            }

            guard code.count == 6,
                  !newConnectionID.isEmpty
            else {

                throw PairingError.invalidResponse
            }

            pairingCode = code
            connectionID = newConnectionID
            isConnected = false

            expiresAt = Date(
                timeIntervalSince1970:
                    expiresAtMs.doubleValue / 1000
            )

            listenForConnection(
                code: newConnectionID
            )

            scheduleExpiration()

        } catch {

            guard isCurrentSession(
                uid: uid,
                generation: generation
            ) else {
                return
            }

            errorMessage =
                pairingMessage(for: error)
        }
    }

    // MARK: - Join Pairing Code

    func joinPairingCode(
        _ rawCode: String
    ) async {

        guard !isCreatingCode,
              !isJoiningCode
        else {
            return
        }

        guard let uid =
                Auth.auth().currentUser?.uid
        else {

            errorMessage =
                "No authenticated Lumori user was found."

            return
        }

        let code =
            normalizedCode(rawCode)

        guard code.count == 6
        else {

            errorMessage =
                "Enter the 6-digit pairing code."

            return
        }

        let generation = sessionGeneration

        isJoiningCode = true
        errorMessage = nil

        defer {

            if sessionGeneration == generation {

                isJoiningCode = false
            }
        }

        do {

            let response =
                try await functions
                    .httpsCallable(
                        "joinLumoriPairingCode"
                    )
                    .call([
                        "code": code
                    ])

            guard isCurrentSession(
                uid: uid,
                generation: generation
            ) else {
                return
            }

            guard let data =
                    response.data as? [String: Any],

                  data["success"] as? Bool == true,

                  let newConnectionID =
                    data["connectionID"] as? String,

                  !newConnectionID.isEmpty
            else {

                throw PairingError.invalidResponse
            }

            stopListening()

            pairingCode = code
            connectionID = newConnectionID
            expiresAt = nil
            isConnected = true

        } catch {

            guard isCurrentSession(
                uid: uid,
                generation: generation
            ) else {
                return
            }

            errorMessage =
                pairingMessage(for: error)
        }
    }

    // MARK: - Connection Listener

    /// The temporary pairing code and permanent
    /// Firestore connection ID are now separate.
    ///
    /// The existing method name is preserved
    /// for compatibility with the pairing UI.

    func listenForConnection(
        code: String
    ) {

        guard let uid =
                Auth.auth().currentUser?.uid
        else {
            return
        }

        connectionListener?.remove()

        let generation = sessionGeneration

        let targetConnectionID =
            code == pairingCode
            ? connectionID ?? code
            : code

        let reference = db
            .collection("connections")
            .document(targetConnectionID)

        connectionListener =
            reference.addSnapshotListener {

                [weak self] snapshot, error in

                Task { @MainActor in

                    guard let self,

                          self.isCurrentSession(
                            uid: uid,
                            generation: generation
                          ),

                          self.connectionID ==
                            targetConnectionID
                    else {
                        return
                    }

                    if let error {

                        self.errorMessage =
                            error.localizedDescription

                        return
                    }

                    guard let snapshot,
                          snapshot.exists,

                          let data = snapshot.data()
                    else {
                        return
                    }

                    guard
                        data["userA"] as? String == uid ||
                        data["userB"] as? String == uid
                    else {
                        return
                    }

                    if data["status"] as? String
                        == "connected",

                       data["userB"] as? String != nil {

                        self.isConnected = true
                        self.expiresAt = nil

                        self.stopListening()
                    }
                }
            }
    }

    // MARK: - Invitation Expiration

    private func scheduleExpiration() {

        expirationTask?.cancel()

        guard let expiresAt
        else {
            return
        }

        let generation = sessionGeneration
        let expectedConnectionID = connectionID

        let seconds = max(
            expiresAt.timeIntervalSinceNow,
            0
        )

        expirationTask = Task {

            [weak self] in

            do {

                try await Task.sleep(
                    for: .seconds(seconds)
                )

            } catch {

                return
            }

            guard let self,

                  !Task.isCancelled,

                  self.sessionGeneration ==
                    generation,

                  self.connectionID ==
                    expectedConnectionID,

                  !self.isConnected
            else {
                return
            }

            self.connectionListener?.remove()
            self.connectionListener = nil

            self.pairingCode = nil
            self.connectionID = nil
            self.expiresAt = nil

            self.errorMessage =
                "Your pairing code expired. Create a new one."
        }
    }

    // MARK: - Stop Listening

    func stopListening() {

        connectionListener?.remove()
        connectionListener = nil

        expirationTask?.cancel()
        expirationTask = nil
    }

    // MARK: - Session Cleanup

    func resetSession() {

        sessionGeneration = UUID()

        stopListening()

        pairingCode = nil
        connectionID = nil
        expiresAt = nil

        isCreatingCode = false
        isJoiningCode = false
        isConnected = false

        errorMessage = nil
    }

    private func isCurrentSession(
        uid: String,
        generation: UUID
    ) -> Bool {

        Auth.auth().currentUser?.uid == uid
            && sessionGeneration == generation
    }

    // MARK: - Code Normalization

    private func normalizedCode(
        _ code: String
    ) -> String {

        String(
            code
                .filter {
                    "0123456789".contains($0)
                }
                .prefix(6)
        )
    }

    // MARK: - Error Messages

    private func pairingMessage(
        for error: Error
    ) -> String {

        let nsError = error as NSError

        guard nsError.domain ==
                FunctionsErrorDomain
        else {

            return error.localizedDescription
        }

        switch FunctionsErrorCode(
            rawValue: nsError.code
        ) {

        case .resourceExhausted:

            return """
            Too many pairing attempts. Please try again later.
            """

        case .notFound:

            return """
            This pairing code is invalid, expired, or already used.
            """

        case .unauthenticated:

            return """
            Please sign in again before pairing.
            """

        case .failedPrecondition:

            return nsError.localizedDescription

        case .unavailable, .deadlineExceeded:

            return """
            Lumori couldn't reach the server. Please try again.
            """

        default:

            return nsError.localizedDescription
        }
    }
}

// MARK: - Pairing Errors

private enum PairingError: LocalizedError {

    case invalidResponse

    var errorDescription: String? {

        switch self {

        case .invalidResponse:

            return """
            Lumori received an unexpected pairing response.
            """
        }
    }
}
