
import Foundation
import Combine
import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions

// MARK: - Beacon Store

@MainActor
final class BeaconStore: ObservableObject {

    // MARK: - Published Properties

    @Published private(set)
    var entries: [BeaconEntry] = []

    @Published private(set)
    var dayReference = Date()

    @Published private(set)
    var syncErrorMessage: String?

    @Published private(set)
    var isSaving = false

    @Published private(set)
    var isLoading = false

    @Published private(set)
    var accountTimeZone =
        TimeZone.autoupdatingCurrent.identifier

    // MARK: - Firebase

    private let db = Firestore.firestore()

    private let functions =
        Functions.functions(region: "us-central1")

    private var beaconListener:
        ListenerRegistration?

    private var legacyListener:
        ListenerRegistration?

    // MARK: - Session State

    private var sessionUID: String?

    private var sessionGeneration = UUID()

    private var personalEntries:
        [BeaconEntry] = []

    private var legacyEntries:
        [BeaconEntry] = []

    private var midnightRefreshTask:
        Task<Void, Never>?

    private var pendingEntry: BeaconEntry?

    #if DEBUG

    private var debugDayOffset = 0

    #endif

    // MARK: - Initialization

    init() {

        scheduleMidnightRefresh()
    }

    deinit {

        beaconListener?.remove()
        legacyListener?.remove()
        midnightRefreshTask?.cancel()
    }

    // MARK: - Account Calendar

    private var accountCalendar: Calendar {

        var calendar =
            Calendar(identifier: .gregorian)

        calendar.timeZone =
            TimeZone(identifier: accountTimeZone)
            ?? .autoupdatingCurrent

        return calendar
    }

    private var effectiveDayReference: Date {

        #if DEBUG

        return accountCalendar.date(
            byAdding: .day,
            value: debugDayOffset,
            to: dayReference
        ) ?? dayReference

        #else

        return dayReference

        #endif
    }

    // MARK: - Computed Properties

    var currentMyBeacon: BeaconEntry? {

        entries.first {

            accountCalendar.isDate(
                $0.date,
                inSameDayAs: effectiveDayReference
            )
        }
    }

    var historicalEntries: [BeaconEntry] {

        entries.filter {

            !accountCalendar.isDate(
                $0.date,
                inSameDayAs: effectiveDayReference
            )
        }
    }

    var previousFeelings: [String] {

        var seen = Set<String>()

        return entries.compactMap { entry in

            let normalized =
                entry.feeling
                    .trimmingCharacters(
                        in: .whitespacesAndNewlines
                    )
                    .lowercased()

            guard !normalized.isEmpty,
                  seen.insert(normalized).inserted
            else {
                return nil
            }

            return entry.feeling
        }
    }

    // MARK: - Account Session

    private func activateSession(
        uid: String
    ) {

        guard sessionUID != uid else {
            return
        }

        resetSession()

        sessionUID = uid

        loadEntries()
    }

    func resetSession(
        removeLocalData: Bool = false
    ) {

        if removeLocalData,
           let uid = sessionUID {

            UserDefaults.standard.removeObject(
                forKey: storageKey(for: uid)
            )

            UserDefaults.standard.removeObject(
                forKey: pendingKey(for: uid)
            )

            UserDefaults.standard.removeObject(
                forKey: timeZoneKey(for: uid)
            )
        }

        sessionGeneration = UUID()

        stopListening()

        sessionUID = nil

        entries = []
        personalEntries = []
        legacyEntries = []
        pendingEntry = nil

        isSaving = false
        isLoading = false
        syncErrorMessage = nil

        accountTimeZone =
            TimeZone.autoupdatingCurrent.identifier

        #if DEBUG

        debugDayOffset = 0

        #endif

        refreshDailyState()
    }

    private func isCurrentSession(
        uid: String,
        generation: UUID
    ) -> Bool {

        Auth.auth().currentUser?.uid == uid
            && sessionUID == uid
            && sessionGeneration == generation
    }

    // MARK: - Server-Controlled Saving

    // Compatibility wrapper for existing callers.

    func saveBeacon(
        feeling: String,
        reason: String?,
        contributions: [String],
        colorHex: String
    ) {

        Task {

            _ = await saveBeaconConfirmed(
                feeling: feeling,
                reason: reason,
                contributions: contributions,
                colorHex: colorHex
            )
        }
    }

    @discardableResult
    func saveBeaconConfirmed(
        feeling: String,
        reason: String?,
        contributions: [String],
        colorHex: String
    ) async -> Bool {

        guard let uid =
                Auth.auth().currentUser?.uid
        else {

            syncErrorMessage =
                "Please sign in before saving."

            return false
        }

        activateSession(uid: uid)

        guard !isSaving else {
            return false
        }

        let cleanedFeeling =
            feeling.trimmingCharacters(
                in: .whitespacesAndNewlines
            )

        guard !cleanedFeeling.isEmpty else {
            return false
        }

        let cleanedReason =
            reason?.trimmingCharacters(
                in: .whitespacesAndNewlines
            )

        let finalReason =
            cleanedReason?.isEmpty == false
            ? cleanedReason
            : nil

        let cleanedContributions =
            Array(
                contributions
                    .map {

                        $0.trimmingCharacters(
                            in: .whitespacesAndNewlines
                        )
                    }
                    .filter { !$0.isEmpty }
                    .prefix(3)
            )

        let generation = sessionGeneration

        isSaving = true
        syncErrorMessage = nil

        defer {

            if isCurrentSession(
                uid: uid,
                generation: generation
            ) {

                isSaving = false
            }
        }

        // MARK: Restore Pending Network Retry

        let entry: BeaconEntry

        if let pending = pendingEntry,

           accountCalendar.isDate(
               pending.date,
               inSameDayAs: Date()
           ),

           pending.feeling == cleanedFeeling,

           pending.reason == finalReason,

           pending.contributions ==
               cleanedContributions,

           pending.colorHex == colorHex {

            entry = pending

        } else {

            entry = BeaconEntry(
                feeling: cleanedFeeling,
                reason: finalReason,
                contributions: cleanedContributions,
                colorHex: colorHex
            )
        }

        pendingEntry = entry

        persistPendingEntry()

        var payload: [String: Any] = [
            "id": entry.id.uuidString,
            "feeling": entry.feeling,
            "contributions": entry.contributions,
            "colorHex": entry.colorHex,
            "timeZone": accountTimeZone
        ]

        if let reason = entry.reason {

            payload["reason"] = reason
        }

        do {

            let response =
                try await functions
                    .httpsCallable(
                        "shareLumoriBeacon"
                    )
                    .call(payload)

            guard isCurrentSession(
                uid: uid,
                generation: generation
            ) else {
                return false
            }

            guard let data =
                    response.data as? [String: Any],

                  data["accepted"] as? Bool == true,

                  let savedBeacon =
                    data["beacon"] as? [String: Any],

                  let confirmed =
                    decodeBeacon(savedBeacon)
            else {

                throw BeaconStoreError.invalidResponse
            }

            // Only confirmed entries are published.

            insertPersonalEntry(confirmed)

            pendingEntry = nil

            persistPendingEntry()

            refreshDailyState()

            return true

        } catch {

            guard isCurrentSession(
                uid: uid,
                generation: generation
            ) else {
                return false
            }

            let nsError = error as NSError

            if nsError.domain == FunctionsErrorDomain {

                switch FunctionsErrorCode(
                    rawValue: nsError.code
                ) {

                case .alreadyExists:

                    pendingEntry = nil
                    persistPendingEntry()

                    await refreshConfirmedBeacon()

                    syncErrorMessage =
                        "You have already saved your beacon today."

                case .invalidArgument:

                    pendingEntry = nil
                    persistPendingEntry()

                    syncErrorMessage =
                        error.localizedDescription

                default:

                    syncErrorMessage =
                        error.localizedDescription
                }

            } else {

                syncErrorMessage =
                    error.localizedDescription
            }

            return false
        }
    }

    // MARK: - Restore Today's Confirmed Beacon

    func refreshConfirmedBeacon() async {

        guard let uid =
                Auth.auth().currentUser?.uid
        else {
            return
        }

        activateSession(uid: uid)

        let generation = sessionGeneration

        do {

            let response =
                try await functions
                    .httpsCallable(
                        "getLumoriDailyBeacon"
                    )
                    .call([
                        "timeZone": accountTimeZone
                    ])

            guard isCurrentSession(
                uid: uid,
                generation: generation
            ) else {
                return
            }

            guard let data =
                    response.data as? [String: Any]
            else {

                throw BeaconStoreError.invalidResponse
            }

            if let zone =
                    data["timeZone"] as? String,

               TimeZone(identifier: zone) != nil {

                accountTimeZone = zone

                UserDefaults.standard.set(
                    zone,
                    forKey: timeZoneKey(for: uid)
                )
            }

            if let beacon =
                    data["beacon"] as? [String: Any],

               let confirmed = decodeBeacon(beacon) {

                insertPersonalEntry(confirmed)

                if pendingEntry?.id == confirmed.id {

                    pendingEntry = nil

                    persistPendingEntry()
                }
            }

            refreshDailyState()

        } catch {

            guard isCurrentSession(
                uid: uid,
                generation: generation
            ) else {
                return
            }

            syncErrorMessage =
                error.localizedDescription
        }
    }

    // MARK: - Personal History Listener

    func startListening() async {

        guard let uid =
                Auth.auth().currentUser?.uid
        else {

            resetSession()

            return
        }

        activateSession(uid: uid)

        stopListening()

        let generation = sessionGeneration

        isLoading = true

        defer {

            if isCurrentSession(
                uid: uid,
                generation: generation
            ) {

                isLoading = false
            }
        }

        let userRef =
            db.collection("users").document(uid)

        beaconListener =
            userRef
                .collection("dailyBeacons")
                .addSnapshotListener {

                    [weak self] snapshot, error in

                    Task { @MainActor in

                        guard let self,

                              self.isCurrentSession(
                                uid: uid,
                                generation: generation
                              )
                        else {
                            return
                        }

                        if let error {

                            self.syncErrorMessage =
                                error.localizedDescription

                            return
                        }

                        guard let snapshot else {
                            return
                        }

                        self.personalEntries =
                            snapshot.documents
                                .compactMap {

                                    try? $0.data(
                                        as: FirestoreBeaconEntry.self
                                    ).asBeaconEntry()
                                }

                        self.rebuildHistory()
                    }
                }

        // MARK: Existing TestFlight History

        do {

            let snapshot =
                try await userRef.getDocument()

            guard isCurrentSession(
                uid: uid,
                generation: generation
            ) else {
                return
            }

            if let connectionID =
                    snapshot.data()?["connectionID"]
                        as? String {

                legacyListener =
                    db.collection("connections")
                        .document(connectionID)
                        .collection("beacons")
                        .whereField(
                            "ownerID",
                            isEqualTo: uid
                        )
                        .addSnapshotListener {

                            [weak self] snapshot, error in

                            Task { @MainActor in

                                guard let self,

                                      self.isCurrentSession(
                                        uid: uid,
                                        generation: generation
                                      )
                                else {
                                    return
                                }

                                guard error == nil,
                                      let snapshot
                                else {
                                    return
                                }

                                self.legacyEntries =
                                    snapshot.documents
                                        .compactMap {

                                            try? $0.data(
                                                as: FirestoreBeaconEntry.self
                                            ).asBeaconEntry()
                                        }

                                self.rebuildHistory()
                            }
                        }
            }

        } catch {

            if isCurrentSession(
                uid: uid,
                generation: generation
            ) {

                syncErrorMessage =
                    error.localizedDescription
            }
        }

        await refreshConfirmedBeacon()
    }

    func stopListening() {

        beaconListener?.remove()
        beaconListener = nil

        legacyListener?.remove()
        legacyListener = nil
    }

    // MARK: - Response Decoding

    private func decodeBeacon(
        _ data: [String: Any]
    ) -> BeaconEntry? {

        guard let rawID = data["id"] as? String,

              let id = UUID(uuidString: rawID),

              let feeling = data["feeling"] as? String,

              let colorHex = data["colorHex"] as? String,

              let dateMs = data["dateMs"] as? NSNumber
        else {
            return nil
        }

        return BeaconEntry(
            id: id,
            feeling: feeling,
            reason: data["reason"] as? String,
            contributions:
                data["contributions"] as? [String] ?? [],
            colorHex: colorHex,
            date: Date(
                timeIntervalSince1970:
                    dateMs.doubleValue / 1000
            )
        )
    }

    // MARK: - History Management

    private func insertPersonalEntry(
        _ entry: BeaconEntry
    ) {

        personalEntries.removeAll {

            $0.id == entry.id
        }

        personalEntries.append(entry)

        rebuildHistory()
    }

    private func rebuildHistory() {

        var merged: [UUID: BeaconEntry] = [:]

        for entry in legacyEntries {

            merged[entry.id] = entry
        }

        for entry in personalEntries {

            merged[entry.id] = entry
        }

        entries = merged.values.sorted {

            $0.date > $1.date
        }

        saveEntries()

        dayReference = Date()
    }

    // MARK: - Account-Specific Storage

    private func storageKey(
        for uid: String
    ) -> String {

        "lumori.myBeaconEntries.v2.\(uid)"
    }

    private func pendingKey(
        for uid: String
    ) -> String {

        "lumori.pendingBeacon.v2.\(uid)"
    }

    private func timeZoneKey(
        for uid: String
    ) -> String {

        "lumori.beaconTimeZone.v2.\(uid)"
    }

    private func saveEntries() {

        guard let uid = sessionUID,

              Auth.auth().currentUser?.uid == uid,

              let data =
                try? JSONEncoder().encode(entries)
        else {
            return
        }

        UserDefaults.standard.set(
            data,
            forKey: storageKey(for: uid)
        )
    }

    private func loadEntries() {

        guard let uid = sessionUID else {
            return
        }

        if let zone =
            UserDefaults.standard.string(
                forKey: timeZoneKey(for: uid)
            ),

           TimeZone(identifier: zone) != nil {

            accountTimeZone = zone
        }

        if let data =
            UserDefaults.standard.data(
                forKey: storageKey(for: uid)
            ),

           let saved =
            try? JSONDecoder().decode(
                [BeaconEntry].self,
                from: data
            ) {

            entries = saved.sorted {

                $0.date > $1.date
            }
        }

        if let data =
            UserDefaults.standard.data(
                forKey: pendingKey(for: uid)
            ) {

            pendingEntry =
                try? JSONDecoder().decode(
                    BeaconEntry.self,
                    from: data
                )
        }
    }

    private func persistPendingEntry() {

        guard let uid = sessionUID,

              Auth.auth().currentUser?.uid == uid
        else {
            return
        }

        let key = pendingKey(for: uid)

        if let pendingEntry,

           let data =
            try? JSONEncoder().encode(pendingEntry) {

            UserDefaults.standard.set(
                data,
                forKey: key
            )

        } else {

            UserDefaults.standard.removeObject(
                forKey: key
            )
        }
    }

    // MARK: - Daily Reset

    func refreshDailyState() {

        dayReference = Date()

        scheduleMidnightRefresh()
    }

    private func scheduleMidnightRefresh() {

        midnightRefreshTask?.cancel()

        let calendar = accountCalendar

        let today =
            calendar.startOfDay(for: Date())

        guard let tomorrow =
            calendar.date(
                byAdding: .day,
                value: 1,
                to: today
            )
        else {
            return
        }

        let seconds = max(
            tomorrow.timeIntervalSinceNow,
            1
        )

        midnightRefreshTask = Task {

            [weak self] in

            do {

                try await Task.sleep(
                    for: .seconds(seconds)
                )

            } catch {

                return
            }

            guard !Task.isCancelled else {
                return
            }

            self?.refreshDailyState()

            await self?.refreshConfirmedBeacon()
        }
    }

    // MARK: - Debug Tools

    #if DEBUG

    func clearAllEntries() {

        entries = []
        personalEntries = []
        legacyEntries = []
        debugDayOffset = 0

        if let uid = sessionUID {

            UserDefaults.standard.removeObject(
                forKey: storageKey(for: uid)
            )
        }

        refreshDailyState()
    }

    func simulateNewDay() {

        debugDayOffset += 1

        objectWillChange.send()
    }

    func restoreCurrentDay() {

        debugDayOffset = 0

        refreshDailyState()
    }

    #endif
}

// MARK: - Beacon Store Errors

private enum BeaconStoreError: LocalizedError {

    case invalidResponse

    var errorDescription: String? {

        "Lumori received an unexpected beacon response."
    }
}
