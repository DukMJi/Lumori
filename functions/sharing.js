
const {
  onCall,
  HttpsError,
} = require("firebase-functions/v2/https");

const {
  getFirestore,
  Timestamp,
} = require("firebase-admin/firestore");

const {
  requireUID,
  readActiveUser,
  validTimeZone,
  calendarDay,
} = require("./security");

const { validateSharedContent } = require("./contentSafety");

const { hasBlockBetween } = require("./safety");

// MARK: - Input Validation

function cleanText(value, maximum) {

  if (typeof value !== "string") {
    throw new HttpsError(
      "invalid-argument",
      "Invalid beacon text."
    );
  }

  const cleaned = value.trim();

  if (cleaned.length > maximum) {
    throw new HttpsError(
      "invalid-argument",
      "Beacon text is too long."
    );
  }

  return cleaned;
}

function validateBeacon(data) {

  const id = data.id;

  if (
    typeof id !== "string" ||
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)
  ) {
    throw new HttpsError(
      "invalid-argument",
      "Invalid beacon identifier."
    );
  }

  const feeling =
    cleanText(data.feeling, 100);

  if (!feeling) {
    throw new HttpsError(
      "invalid-argument",
      "Enter a feeling first."
    );
  }

  const reason =
    data.reason == null
      ? null
      : cleanText(data.reason, 1000) || null;

  const contributions =
    data.contributions ?? [];

  if (
    !Array.isArray(contributions) ||
    contributions.length > 3
  ) {
    throw new HttpsError(
      "invalid-argument",
      "Choose up to three contributions."
    );
  }

  const cleanedContributions =
    contributions
      .map(value => cleanText(value, 100))
      .filter(Boolean);

  if (
    typeof data.colorHex !== "string" ||
    !/^#?[0-9a-f]{6}$/i.test(data.colorHex)
  ) {
    throw new HttpsError(
      "invalid-argument",
      "Invalid beacon color."
    );
  }

  return {
    id: id.toUpperCase(),
    feeling,
    reason,
    contributions: cleanedContributions,
    colorHex: data.colorHex,
  };
}

// MARK: - Response Serialization

function responseFor(beacon, shared) {

  return {
    accepted: true,
    sharedWithPartner: shared,
    beacon: {
      id: beacon.id,
      ownerID: beacon.ownerID,
      feeling: beacon.feeling,
      reason: beacon.reason ?? null,
      contributions: beacon.contributions,
      colorHex: beacon.colorHex,
      dateKey: beacon.dateKey,
      dateMs: beacon.date.toMillis(),
    },
  };
}

// MARK: - Share Beacon

exports.shareLumoriBeacon = onCall(
  {
    timeoutSeconds: 60,
    memory: "256MiB",
    maxInstances: 3,
  },
  async request => {

    const uid = requireUID(request);
    const input = request.data ?? {};
    const beaconInput = validateBeacon(input);

    const db = getFirestore();
    const serverNow = Timestamp.now();

    return db.runTransaction(
      async transaction => {

        const user =
          await readActiveUser(
            db,
            transaction,
            uid
          );

        // MARK: Account Time Zone

        const stateRef = user.ref
          .collection("privateState")
          .doc("sharing");

        const state =
          await transaction.get(stateRef);

        const timeZone =
          state.data()?.timeZone ??
          validTimeZone(input.timeZone);

        const dateKey = calendarDay(
          serverNow.toDate(),
          timeZone
        );

        // MARK: Daily Allowance

        const dailyRef = user.ref
          .collection("dailyBeacons")
          .doc(dateKey);

        const existing =
          await transaction.get(dailyRef);

        if (existing.exists) {

          const saved = existing.data();

          // Repeated network requests for the
          // same beacon return the original save.

          if (saved.id === beaconInput.id) {

            return responseFor(
              saved,
              saved.sharedWithPartner === true
            );
          }

          throw new HttpsError(
            "already-exists",
            "You have already shared today."
          );
        }

        // MARK: Existing TestFlight Beacons

        // Check legacy history so upgrading
        // does not grant a second daily share.

        const legacy = await transaction.get(
          db.collectionGroup("beacons")
            .where("ownerID", "==", uid)
        );

        const alreadyShared = legacy.docs.some(
          document => {

            const saved = document.data();

            return (
              saved.dateKey === dateKey ||
              (
                saved.date?.toDate &&
                calendarDay(
                  saved.date.toDate(),
                  timeZone
                ) === dateKey
              )
            );
          }
        );

        if (alreadyShared) {

          throw new HttpsError(
            "already-exists",
            "You have already shared today."
          );
        }

        // MARK: Validate Active Connection

        let connectionRef = null;

        if (user.data.connectionID) {

          connectionRef = db
            .collection("connections")
            .doc(user.data.connectionID);

          const snapshot =
            await transaction.get(
              connectionRef
            );

          const connection = snapshot.data();

          if (
            !snapshot.exists ||
            connection.status !== "connected" ||
            (
              connection.userA !== uid &&
              connection.userB !== uid
            )
          ) {

            throw new HttpsError(
              "failed-precondition",
              "Your connection is unavailable."
            );
          }

          const partnerUID =
            connection.userA === uid
              ? connection.userB
              : connection.userA;

          if (
            !partnerUID ||
            partnerUID === uid
          ) {
            throw new HttpsError(
              "failed-precondition",
              "Invalid Lumori connection."
            );
          }

          const partner =
            await readActiveUser(
              db,
              transaction,
              partnerUID
            );

          if (
            await hasBlockBetween(
              db,
              transaction,
              uid,
              partnerUID
            ) ||
            partner.data.connectionID !==
            connectionRef.id
          ) {

            throw new HttpsError(
              "failed-precondition",
              "Your connection is unavailable."
            );
          }
        }

        // Screen partner-facing content before saving.
        // Rejected content does not consume the daily allowance.
        // Unpaired personal entries remain private.

        if (connectionRef !== null) {
          validateSharedContent(beaconInput);
        }

        // MARK: Build Canonical Beacon

        const beacon = {
          ...beaconInput,
          ownerID: uid,
          date: serverNow,
          dateKey,
          updatedAt: serverNow,
        };

        if (beacon.reason === null) {
          delete beacon.reason;
        }

        const shared =
          connectionRef !== null;

        // MARK: Atomic Save

        transaction.set(
          stateRef,
          { timeZone },
          { merge: true }
        );

        transaction.create(dailyRef, {
          ...beacon,
          sharedWithPartner: shared,
        });

        if (connectionRef) {

          const sharedRef = connectionRef
            .collection("beacons")
            .doc(dateKey + "_" + uid);

          transaction.create(
            sharedRef,
            beacon
          );
        }

        return responseFor(
          beacon,
          shared
        );
      }
    );
  }
);

// MARK: - Today's Confirmed Beacon

exports.getLumoriDailyBeacon = onCall(
  {
    timeoutSeconds: 30,
    memory: "256MiB",
    maxInstances: 3,
  },
  async request => {

    const uid = requireUID(request);
    const db = getFirestore();

    return db.runTransaction(
      async transaction => {

        const user = await readActiveUser(
          db,
          transaction,
          uid
        );

        const state =
          await transaction.get(
            user.ref
              .collection("privateState")
              .doc("sharing")
          );

        const timeZone =
          state.data()?.timeZone ??
          validTimeZone(
            request.data?.timeZone
          );

        const dateKey = calendarDay(
          new Date(),
          timeZone
        );

        const daily =
          await transaction.get(
            user.ref
              .collection("dailyBeacons")
              .doc(dateKey)
          );

        if (!daily.exists) {
          return {
            beacon: null,
            dateKey,
            timeZone,
          };
        }

        return {
          ...responseFor(
            daily.data(),
            daily.data()
              .sharedWithPartner === true
          ),
          dateKey,
          timeZone,
        };
      }
    );
  }
);

