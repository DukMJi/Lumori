const { createHash } = require("node:crypto");

const {
  onCall,
  HttpsError,
} = require("firebase-functions/v2/https");

const {
  getFirestore,
  FieldValue,
  Timestamp,
} = require("firebase-admin/firestore");

const {
  requireUID,
  readActiveUser,
} = require("./security");

// MARK: - Configuration

const options = {
  timeoutSeconds: 30,
  memory: "256MiB",
  maxInstances: 3,
};

const reportCategories = new Set([
  "harassment",
  "threat",
  "sexual",
  "hate",
  "other",
]);

function hashKey(...values) {
  return createHash("sha256")
    .update(JSON.stringify(values))
    .digest("hex");
}

function blockReference(db, blockerUID, blockedUID) {
  return db.collection("safetyBlocks").doc(
    hashKey(blockerUID, blockedUID)
  );
}

function validatePartnerUID(uid, partnerUID) {
  if (
    typeof partnerUID !== "string" ||
    partnerUID.length < 1 ||
    partnerUID.length > 128 ||
    partnerUID.includes("/") ||
    partnerUID === "." ||
    partnerUID === ".." ||
    partnerUID === uid
  ) {
    throw new HttpsError(
      "invalid-argument",
      "Invalid partner account."
    );
  }
}

// MARK: - Bidirectional Block Validation

async function hasBlockBetween(
  db,
  transaction,
  firstUID,
  secondUID
) {
  const [first, second] = await Promise.all([
    transaction.get(
      blockReference(db, firstUID, secondUID)
    ),
    transaction.get(
      blockReference(db, secondUID, firstUID)
    ),
  ]);

  return first.exists || second.exists;
}

// MARK: - Validate Current Relationship

async function readRelationship(
  db,
  transaction,
  user,
  uid,
  partnerUID
) {
  const connectionID = user.data.connectionID;

  if (!connectionID) {
    throw new HttpsError(
      "failed-precondition",
      "You are not currently connected."
    );
  }

  const ref = db.collection("connections")
    .doc(connectionID);

  const snapshot = await transaction.get(ref);
  const connection = snapshot.data();

  if (
    !snapshot.exists ||
    connection.status !== "connected" ||
    !(
      (connection.userA === uid &&
       connection.userB === partnerUID) ||
      (connection.userB === uid &&
       connection.userA === partnerUID)
    )
  ) {
    throw new HttpsError(
      "permission-denied",
      "This partner connection is unavailable."
    );
  }

  const partner = await readActiveUser(
    db,
    transaction,
    partnerUID
  );

  if (partner.data.connectionID !== connectionID) {
    throw new HttpsError(
      "failed-precondition",
      "This partner connection has changed."
    );
  }

  return { ref, partner };
}

// MARK: - Block Partner

exports.blockLumoriPartner = onCall(
  options,
  async request => {
    const uid = requireUID(request);
    const partnerUID = request.data?.partnerUID;

    validatePartnerUID(uid, partnerUID);

    const db = getFirestore();

    return db.runTransaction(async transaction => {
      const user = await readActiveUser(
        db, transaction, uid
      );

      const blockRef = blockReference(
        db, uid, partnerUID
      );

      const existing = await transaction.get(blockRef);

      // Safely handle repeated requests.

      if (existing.exists) {
        return { blocked: true };
      }

      const relationship = await readRelationship(
        db, transaction, user, uid, partnerUID
      );

      const displayName =
        relationship.partner.data.displayName;

      transaction.create(blockRef, {
        blockerUID: uid,
        blockedUID: partnerUID,
        displayName:
          typeof displayName === "string"
            ? displayName.slice(0, 50)
            : "Partner",
        createdAt: Timestamp.now(),
      });

      // Block and disconnect as one atomic operation.

      transaction.update(relationship.ref, {
        status: "disconnected",
        disconnectedAt: Timestamp.now(),
      });

      transaction.update(user.ref, {
        connectionID: FieldValue.delete(),
      });

      transaction.update(
        relationship.partner.ref,
        {
          connectionID: FieldValue.delete(),
        }
      );

      return { blocked: true };
    });
  }
);

// MARK: - Unblock Partner

exports.unblockLumoriPartner = onCall(
  options,
  async request => {
    const uid = requireUID(request);
    const partnerUID = request.data?.partnerUID;

    validatePartnerUID(uid, partnerUID);

    const db = getFirestore();

    return db.runTransaction(async transaction => {
      await readActiveUser(db, transaction, uid);

      const ref = blockReference(
        db, uid, partnerUID
      );

      transaction.delete(ref);

      // Unblocking never restores a connection.

      return { unblocked: true };
    });
  }
);

// MARK: - Blocked Accounts

exports.listLumoriBlockedPartners = onCall(
  options,
  async request => {
    const uid = requireUID(request);
    const db = getFirestore();

    return db.runTransaction(async transaction => {
      await readActiveUser(db, transaction, uid);

      const snapshot = await transaction.get(
        db.collection("safetyBlocks")
          .where("blockerUID", "==", uid)
      );

      return {
        blockedPartners: snapshot.docs.map(doc => {
          const data = doc.data();

          return {
            partnerUID: data.blockedUID,
            displayName: data.displayName,
          };
        }),
      };
    });
  }
);

// MARK: - Private Safety Reports

exports.reportLumoriPartner = onCall(
  options,
  async request => {
    const uid = requireUID(request);
    const input = request.data ?? {};
    const partnerUID = input.partnerUID;
    const category = input.category;
    const details = input.details ?? "";
    const beaconID = input.beaconID ?? null;

    validatePartnerUID(uid, partnerUID);

    if (!reportCategories.has(category)) {
      throw new HttpsError(
        "invalid-argument",
        "Choose a valid report category."
      );
    }

    if (
      typeof details !== "string" ||
      details.length > 500
    ) {
      throw new HttpsError(
        "invalid-argument",
        "Report details must not exceed 500 characters."
      );
    }

    if (
      beaconID !== null &&
      (
        typeof beaconID !== "string" ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(beaconID)
      )
    ) {
      throw new HttpsError(
        "invalid-argument",
        "Invalid beacon identifier."
      );
    }

    const db = getFirestore();
    const now = Timestamp.now();
    const day = now.toDate()
      .toISOString().slice(0, 10);

    return db.runTransaction(async transaction => {
      const user = await readActiveUser(
        db, transaction, uid
      );

      const relationship = await readRelationship(
        db, transaction, user, uid, partnerUID
      );

      const reportRef = db
        .collection("safetyReports")
        .doc(hashKey(
          uid,
          relationship.ref.id,
          beaconID?.toUpperCase() ?? day
        ));

      const existing = await transaction.get(
        reportRef
      );

      if (existing.exists) {
        return { accepted: true };
      }

      // Rate-limit report creation per account.

      const stateRef = user.ref
        .collection("privateState")
        .doc("safetyReporting");

      const state = await transaction.get(stateRef);

      const count =
        state.data()?.day === day
          ? state.data()?.count ?? 0
          : 0;

      if (count >= 10) {
        throw new HttpsError(
          "resource-exhausted",
          "Report limit reached. Contact Lumori support."
        );
      }

      let evidence = null;

      // Only copy the specifically reported beacon.
      // Never include unrelated personal history.

      if (beaconID !== null) {
        const candidates = await transaction.get(
          relationship.ref.collection("beacons")
            .where("id", "in", [
              beaconID.toUpperCase(),
              beaconID.toLowerCase(),
            ])
        );

        const match = candidates.docs.find(
          doc => doc.data().ownerID === partnerUID
        );

        if (!match) {
          throw new HttpsError(
            "not-found",
            "The reported beacon is unavailable."
          );
        }

        const data = match.data();

        evidence = {
          id: data.id,
          feeling: data.feeling,
          reason: data.reason ?? null,
          contributions: data.contributions ?? [],
          dateKey: data.dateKey ?? null,
        };
      }

      transaction.create(reportRef, {
        reporterUID: uid,
        reportedUID: partnerUID,
        connectionID: relationship.ref.id,
        category,
        details: details.trim(),
        evidence,
        status: "pending",
        createdAt: now,
      });

      transaction.set(stateRef, {
        day,
        count: count + 1,
      });

      return { accepted: true };
    });
  }
);

exports.hasBlockBetween = hasBlockBetween;
