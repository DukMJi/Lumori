
const {
  onCall,
  HttpsError,
} = require("firebase-functions/v2/https");

const {
  onDocumentCreated,
} = require("firebase-functions/v2/firestore");

const {
  getFirestore,
  FieldValue,
} = require("firebase-admin/firestore");

const {
  getAuth,
} = require("firebase-admin/auth");

// MARK: - Configuration

const RECENT_AUTH_SECONDS = 300;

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

    // MARK: Existing Deletion Request

    const existingRequest =
      await deletionRef.get();

    if (existingRequest.exists) {

      return {
        accepted: true,
        status: existingRequest.data().status,
      };
    }

    // MARK: Verify Authentication

    try {

      await auth.getUser(uid);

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

    const provider =
      request.auth.token.firebase?.sign_in_provider;

    const authTime =
      request.auth.token.auth_time ?? 0;

    const now =
      Math.floor(Date.now() / 1000);

    if (
      provider !== "anonymous" &&
      now - authTime > RECENT_AUTH_SECONDS
    ) {

      throw new HttpsError(
        "failed-precondition",
        "Please verify your identity again."
      );
    }

    // MARK: Create Deletion Request

    await db.runTransaction(async (transaction) => {

      const snapshot =
        await transaction.get(deletionRef);

      if (snapshot.exists) {
        return;
      }

      transaction.create(deletionRef, {
        status: "pending",
        requestedAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      });
    });

    return {
      accepted: true,
      status: "pending",
    };
  }
);

// MARK: - Process Account Deletion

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

      const uid = event.params.uid;

      const db = getFirestore();
      const auth = getAuth();

      const deletionRef = db
        .collection("accountDeletions")
        .doc(uid);

      const userRef = db
        .collection("users")
        .doc(uid);

      const snapshot =
        await deletionRef.get();

      if (
        !snapshot.exists ||
        snapshot.data().status === "completed"
      ) {
        return;
      }

      try {

        // MARK: Begin Processing

        await deletionRef.set(
          {
            status: "processing",
            updatedAt: FieldValue.serverTimestamp(),
          },
          { merge: true }
        );

        // MARK: Find All Connections

        const connections =
          db.collection("connections");

        const [
          createdConnections,
          joinedConnections,
        ] = await Promise.all([
          connections.where("userA", "==", uid).get(),
          connections.where("userB", "==", uid).get(),
        ]);

        const connectionRefs = new Map();

        for (const document of [
          ...createdConnections.docs,
          ...joinedConnections.docs,
        ]) {

          connectionRefs.set(
            document.id,
            document.ref
          );
        }

        // MARK: Clean Connections

        for (const connectionRef of
          connectionRefs.values()) {

          await cleanConnection(
            db,
            connectionRef,
            uid
          );
        }

        // MARK: Remove Owned Beacon Documents

        const ownedBeacons = await db
          .collectionGroup("beacons")
          .where("ownerID", "==", uid)
          .get();

        for (const beacon of ownedBeacons.docs) {

          await db.recursiveDelete(beacon.ref);
        }

        // MARK: Remove Remaining View Receipts

        const viewReceipts = await db
          .collectionGroup("views")
          .where("viewerID", "==", uid)
          .get();

        for (const receipt of viewReceipts.docs) {

          await receipt.ref.delete();
        }

        // MARK: Remove User Profile And Devices

        await db.recursiveDelete(userRef);

        // MARK: Delete Authentication Account

        try {

          await auth.deleteUser(uid);

        } catch (error) {

          if (error.code !== "auth/user-not-found") {
            throw error;
          }
        }

        // MARK: Complete Deletion

        // Retain a minimal deletion marker so previously
        // issued authentication tokens cannot recreate data.

        await deletionRef.set(
          {
            status: "completed",
            completedAt: FieldValue.serverTimestamp(),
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

        await db.runTransaction(
          async (transaction) => {

            const current =
              await transaction.get(deletionRef);

            if (
              current.exists &&
              current.data().status !== "completed"
            ) {

              transaction.update(deletionRef, {
                status: "retryPending",
                updatedAt: FieldValue.serverTimestamp(),
              });
            }
          }
        );

        // Allow Firebase to retry the failed event.

        throw error;
      }
    }
  );

// MARK: - Connection Cleanup

async function cleanConnection(
  db,
  connectionRef,
  uid
) {

  // Disconnect and preserve the other user's profile.

  await db.runTransaction(async (transaction) => {

    const snapshot =
      await transaction.get(connectionRef);

    if (!snapshot.exists) {
      return;
    }

    const connection =
      snapshot.data();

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

    if (otherUID && otherUID !== uid) {

      const otherRef = db
        .collection("users")
        .doc(otherUID);

      const otherSnapshot =
        await transaction.get(otherRef);

      if (
        otherSnapshot.exists &&
        otherSnapshot.data().connectionID ===
          connectionRef.id
      ) {

        transaction.update(otherRef, {
          connectionID: FieldValue.delete(),
        });
      }
    }

    transaction.update(connectionRef, {
      status: "disconnected",
      disconnectedAt: FieldValue.serverTimestamp(),
    });
  });

  // MARK: Remove Personal Beacon Data

  const beacons = await connectionRef
    .collection("beacons")
    .get();

  for (const beacon of beacons.docs) {

    if (beacon.data().ownerID === uid) {

      await db.recursiveDelete(beacon.ref);

    } else {

      await beacon.ref
        .collection("views")
        .doc(uid)
        .delete();
    }
  }

  // MARK: Remove Personal Connection References

  const remainingBeacons =
    await connectionRef
      .collection("beacons")
      .limit(1)
      .get();

  if (remainingBeacons.empty) {

    await db.recursiveDelete(connectionRef);

    return;
  }

  // Preserve the other person's remaining beacons.

  await db.runTransaction(async (transaction) => {

    const snapshot =
      await transaction.get(connectionRef);

    if (!snapshot.exists) {
      return;
    }

    const connection =
      snapshot.data();

    const changes = {};

    if (connection.userA === uid) {
      changes.userA = FieldValue.delete();
    }

    if (connection.userB === uid) {
      changes.userB = FieldValue.delete();
    }

    if (Object.keys(changes).length > 0) {

      transaction.update(
        connectionRef,
        changes
      );
    }
  });
}
