
const { randomUUID } = require("node:crypto");

const {
  onCall,
  HttpsError,
} = require("firebase-functions/v2/https");

const {
  onDocumentCreated,
} = require("firebase-functions/v2/firestore");

const {
  onSchedule,
} = require("firebase-functions/v2/scheduler");

const {
  getFirestore,
  FieldValue,
  Timestamp,
} = require("firebase-admin/firestore");

const {
  getAuth,
} = require("firebase-admin/auth");

// MARK: - Configuration

const RECENT_AUTH_SECONDS = 300;

const LEASE_MS = 11 * 60 * 1000;
const WORK_BUDGET_MS = 8 * 60 * 1000;
const RETRY_DELAY_MS = 60 * 1000;

const BATCH_SIZE = 50;

// MARK: - Request Account Deletion

exports.deleteLumoriAccount = onCall(
  {
    timeoutSeconds: 60,
    memory: "256MiB",
    maxInstances: 3,
  },
  async (request) => {

    if (!request.auth) {
      throw new HttpsError(
        "unauthenticated",
        "You must be signed in."
      );
    }

    const uid = request.auth.uid;
    const db = getFirestore();
    const auth = getAuth();

    const deletionRef = db
      .collection("accountDeletions")
      .doc(uid);

    // MARK: Existing Request

    const existing = await deletionRef.get();

    if (existing.exists) {
      return {
        accepted: true,
        status: existing.data().status,
      };
    }

    // MARK: Verify Authentication

    let user;

    try {
      user = await auth.getUser(uid);

    } catch (error) {

      if (error.code === "auth/user-not-found") {
        throw new HttpsError(
          "unauthenticated",
          "This account no longer exists."
        );
      }

      throw new HttpsError(
        "internal",
        "Lumori could not verify your account."
      );
    }

    if (user.disabled) {
      throw new HttpsError(
        "unauthenticated",
        "This account is disabled."
      );
    }

    const provider =
      request.auth.token.firebase?.sign_in_provider;

    const authTime =
      request.auth.token.auth_time ?? 0;

    const now = Math.floor(Date.now() / 1000);

    if (
      provider !== "anonymous" &&
      (
        !Number.isFinite(authTime) ||
        authTime <= 0 ||
        now - authTime > RECENT_AUTH_SECONDS ||
        authTime > now + 60
      )
    ) {
      throw new HttpsError(
        "failed-precondition",
        "Please verify your identity again."
      );
    }

    // MARK: Create Deletion Request

    const status = await db.runTransaction(
      async (transaction) => {

        const snapshot =
          await transaction.get(deletionRef);

        if (snapshot.exists) {
          return snapshot.data().status;
        }

        transaction.create(deletionRef, {
          status: "pending",
          attempts: 0,
          requestedAt: FieldValue.serverTimestamp(),
          updatedAt: FieldValue.serverTimestamp(),
          nextAttemptAt: Timestamp.now(),
        });

        return "pending";
      }
    );

    return {
      accepted: true,
      status,
    };
  }
);

// MARK: - Immediate Deletion Trigger

exports.processLumoriAccountDeletion =
  onDocumentCreated(
    {
      document: "accountDeletions/{uid}",
      timeoutSeconds: 540,
      memory: "256MiB",
      maxInstances: 3,
      retry: true,
    },
    async (event) => {

      await processDeletion(
        event.params.uid
      );
    }
  );

// MARK: - Scheduled Recovery

exports.recoverLumoriAccountDeletions =
  onSchedule(
    {
      schedule: "every 15 minutes",
      timeZone: "UTC",
      timeoutSeconds: 540,
      memory: "256MiB",
      maxInstances: 1,
    },
    async () => {

      const db = getFirestore();

      const deadline =
        Date.now() + WORK_BUDGET_MS;

      const requests = await db
        .collection("accountDeletions")
        .where(
          "nextAttemptAt",
          "<=",
          Timestamp.now()
        )
        .limit(20)
        .get();

      for (const document of requests.docs) {

        if (Date.now() >= deadline) {
          break;
        }

        try {
          await processDeletion(
            document.id,
            deadline
          );

        } catch (error) {

          console.error(
            "Scheduled deletion recovery failed:",
            error.code ?? "unknown"
          );
        }
      }
    }
  );

// MARK: - Acquire Processing Lease

async function acquireLease(db, ref) {

  const leaseID = randomUUID();

  return db.runTransaction(
    async (transaction) => {

      const snapshot =
        await transaction.get(ref);

      if (!snapshot.exists) {
        return null;
      }

      const data = snapshot.data();

      if (data.status === "completed") {
        return null;
      }

      const expiry =
        data.leaseExpiresAt?.toMillis() ?? 0;

      if (
        data.leaseID &&
        expiry > Date.now()
      ) {
        return null;
      }

      const leaseExpiresAt =
        Timestamp.fromMillis(
          Date.now() + LEASE_MS
        );

      transaction.update(ref, {
        status: "processing",
        leaseID,
        leaseExpiresAt,
        nextAttemptAt: leaseExpiresAt,
        attempts: FieldValue.increment(1),
        updatedAt: FieldValue.serverTimestamp(),
      });

      return leaseID;
    }
  );
}

// MARK: - Validate Processing Lease

function validateLease(
  snapshot,
  leaseID,
  deadline
) {

  if (Date.now() >= deadline) {
    throw new Error(
      "Deletion work budget exhausted."
    );
  }

  if (!snapshot.exists) {
    throw new Error(
      "Deletion request no longer exists."
    );
  }

  const data = snapshot.data();

  if (
    data.leaseID !== leaseID ||
    data.status !== "processing" ||
    (
      data.leaseExpiresAt?.toMillis() ?? 0
    ) <= Date.now()
  ) {
    throw new Error(
      "Deletion processing lease lost."
    );
  }
}

// MARK: - Process Account Deletion

async function processDeletion(
  uid,
  externalDeadline = Infinity
) {

  const db = getFirestore();
  const auth = getAuth();

  const deletionRef = db
    .collection("accountDeletions")
    .doc(uid);

  const deadline = Math.min(
    Date.now() + WORK_BUDGET_MS,
    externalDeadline
  );

  const leaseID =
    await acquireLease(db, deletionRef);

  if (!leaseID) {
    return;
  }

  // Validate ownership inside destructive
  // Firestore transactions.

  async function guardedTransaction(work) {

    return db.runTransaction(
      async (transaction) => {

        const marker =
          await transaction.get(deletionRef);

        validateLease(
          marker,
          leaseID,
          deadline
        );

        return work(transaction);
      }
    );
  }

  async function verifyLease() {

    const marker =
      await deletionRef.get();

    validateLease(
      marker,
      leaseID,
      deadline
    );
  }

  try {

    // MARK: Remove Owned Beacons

    while (true) {

      await verifyLease();

      const beacons = await db
        .collectionGroup("beacons")
        .where("ownerID", "==", uid)
        .limit(BATCH_SIZE)
        .get();

      if (beacons.empty) {
        break;
      }

      for (const beacon of beacons.docs) {

        let finished = false;

        while (!finished) {

          finished =
            await guardedTransaction(
              async (transaction) => {

                const current =
                  await transaction.get(
                    beacon.ref
                  );

                if (
                  !current.exists ||
                  current.data().ownerID !== uid
                ) {
                  return true;
                }

                const views =
                  await transaction.get(
                    beacon.ref
                      .collection("views")
                      .limit(BATCH_SIZE)
                  );

                for (const view of views.docs) {
                  transaction.delete(view.ref);
                }

                // Remove the parent only after
                // all nested receipts are gone.

                if (
                  views.size < BATCH_SIZE
                ) {
                  transaction.delete(
                    beacon.ref
                  );

                  return true;
                }

                return false;
              }
            );
        }
      }
    }

    // MARK: Remove Remaining View Receipts

    while (true) {

      await verifyLease();

      const receipts = await db
        .collectionGroup("views")
        .where("viewerID", "==", uid)
        .limit(BATCH_SIZE)
        .get();

      if (receipts.empty) {
        break;
      }

      for (const receipt of receipts.docs) {

        await guardedTransaction(
          async (transaction) => {

            const current =
              await transaction.get(
                receipt.ref
              );

            if (
              current.exists &&
              current.data().viewerID === uid
            ) {
              transaction.delete(receipt.ref);
            }
          }
        );
      }
    }

    // MARK: Clean All Connections

    const connections =
      db.collection("connections");

    const [created, joined] =
      await Promise.all([
        connections
          .where("userA", "==", uid)
          .get(),
        connections
          .where("userB", "==", uid)
          .get(),
      ]);

    const refs = new Map();

    for (const document of [
      ...created.docs,
      ...joined.docs,
    ]) {
      refs.set(document.id, document.ref);
    }

    for (const ref of refs.values()) {

      await guardedTransaction(
        async (transaction) => {

          const snapshot =
            await transaction.get(ref);

          if (!snapshot.exists) {
            return;
          }

          const connection = snapshot.data();

          // Never modify a reused connection
          // belonging to unrelated users.

          if (
            connection.userA !== uid &&
            connection.userB !== uid
          ) {
            return;
          }

          const otherUID =
            connection.userA === uid
              ? connection.userB
              : connection.userA;

          let otherRef = null;
          let otherSnapshot = null;

          if (otherUID && otherUID !== uid) {

            otherRef = db
              .collection("users")
              .doc(otherUID);

            otherSnapshot =
              await transaction.get(otherRef);
          }

          const remaining =
            await transaction.get(
              ref.collection("beacons").limit(1)
            );

          // All reads precede writes.

          if (
            otherSnapshot?.exists &&
            otherSnapshot.data().connectionID
              === ref.id
          ) {

            transaction.update(otherRef, {
              connectionID: FieldValue.delete(),
            });
          }

          if (remaining.empty) {

            // Delete only this connection document.
            // Never recursively delete a reusable
            // pairing-code path.

            transaction.delete(ref);

            return;
          }

          const changes = {
            status: "disconnected",
            disconnectedAt:
              FieldValue.serverTimestamp(),
          };

          if (connection.userA === uid) {
            changes.userA = FieldValue.delete();
          }

          if (connection.userB === uid) {
            changes.userB = FieldValue.delete();
          }

          transaction.update(ref, changes);
        }
      );
    }


    // MARK: Remove Temporary Pairing Codes

    const invitations = await db
      .collection("pairingCodes")
      .where("ownerID", "==", uid)
      .get();

    for (const invitation of invitations.docs) {

      await guardedTransaction(
        async transaction => {

          const current =
            await transaction.get(
              invitation.ref
            );

          // A temporary code may have been reused.
          // Never remove another user's invitation.

          if (
            current.exists &&
            current.data().ownerID === uid
          ) {
            transaction.delete(
              invitation.ref
            );
          }
        }
      );
    }

    // MARK: Remove Safety Blocks

    for (const field of ["blockerUID", "blockedUID"]) {

      while (true) {

        await verifyLease();

        const blocks = await db
          .collection("safetyBlocks")
          .where(field, "==", uid)
          .limit(BATCH_SIZE)
          .get();

        if (blocks.empty) {
          break;
        }

        for (const block of blocks.docs) {

          await guardedTransaction(
            async transaction => {

              const current =
                await transaction.get(block.ref);

              if (
                current.exists &&
                current.data()[field] === uid
              ) {
                transaction.delete(block.ref);
              }
            }
          );
        }
      }
    }

    // Safety reports are separate moderation records.
    // They require a documented retention process.

    // MARK: Remove User Profile And Devices

    await verifyLease();

    await db.recursiveDelete(
      db.collection("users").doc(uid)
    );

    // MARK: Remove Authentication Account

    await verifyLease();

    try {

      await auth.deleteUser(uid);

    } catch (error) {

      if (error.code !== "auth/user-not-found") {
        throw error;
      }
    }

    // MARK: Complete Deletion

    await guardedTransaction(
      async (transaction) => {

        transaction.set(deletionRef, {
          status: "completed",
          completedAt:
            FieldValue.serverTimestamp(),
        });
      }
    );

    console.log(
      "Lumori account deletion completed."
    );

  } catch (error) {

    console.error(
      "Lumori account deletion failed:",
      error.code ?? "unknown"
    );

    // MARK: Release Lease For Recovery

    await db.runTransaction(
      async (transaction) => {

        const current =
          await transaction.get(deletionRef);

        if (!current.exists) {
          return;
        }

        const data = current.data();

        if (
          data.status === "completed" ||
          data.leaseID !== leaseID
        ) {
          return;
        }

        transaction.update(deletionRef, {
          status: "retryPending",
          leaseID: FieldValue.delete(),
          leaseExpiresAt: FieldValue.delete(),
          nextAttemptAt: Timestamp.fromMillis(
            Date.now() + RETRY_DELAY_MS
          ),
          updatedAt:
            FieldValue.serverTimestamp(),
        });
      }
    );

    throw error;
  }
}

