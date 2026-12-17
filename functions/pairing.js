
const {
  randomInt,
  randomUUID,
} = require("node:crypto");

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
} = require("./security");

const { hasBlockBetween } = require("./safety");

// MARK: - Configuration

const WINDOW_MS = 15 * 60 * 1000;
const MAX_FAILED_ATTEMPTS = 5;

// MARK: - Generate Pairing Code

exports.createLumoriPairingCode = onCall(
  {
    timeoutSeconds: 30,
    memory: "256MiB",
    maxInstances: 3,
  },
  async request => {

    const uid = requireUID(request);
    const db = getFirestore();

    for (let attempt = 0; attempt < 10; attempt++) {

      const code = String(
        randomInt(100000, 1000000)
      );

      const connectionID = randomUUID();

      const result = await db.runTransaction(
        async transaction => {

          const user = await readActiveUser(
            db,
            transaction,
            uid
          );

          if (user.data.connectionID) {

            throw new HttpsError(
              "failed-precondition",
              "You are already connected."
            );
          }

          const now = Timestamp.now();

          const stateRef = user.ref
            .collection("privateState")
            .doc("invitation");

          const state =
            await transaction.get(stateRef);

          const previous = state.data();

          // Return an existing valid invitation
          // instead of generating unlimited codes.

          if (
            previous?.expiresAt?.toMillis()
              > now.toMillis()
          ) {

            return {
              code: previous.code,
              connectionID:
                previous.connectionID,
              expiresAtMs:
                previous.expiresAt.toMillis(),
            };
          }

          const codeRef = db
            .collection("pairingCodes")
            .doc(code);

          const candidate =
            await transaction.get(codeRef);

          if (
            candidate.exists &&
            candidate.data().expiresAt
              .toMillis() > now.toMillis()
          ) {
            return null;
          }

          // Remove the creator's previous
          // expired waiting connection safely.

          let oldRef = null;
          let oldSnapshot = null;

          if (previous?.connectionID) {

            oldRef = db
              .collection("connections")
              .doc(previous.connectionID);

            oldSnapshot =
              await transaction.get(oldRef);
          }

          const expiresAt =
            Timestamp.fromMillis(
              now.toMillis() + WINDOW_MS
            );

          const connectionRef = db
            .collection("connections")
            .doc(connectionID);

          if (
            oldSnapshot?.exists &&
            oldSnapshot.data().userA === uid &&
            oldSnapshot.data().status
              === "waiting"
          ) {
            transaction.delete(oldRef);
          }

          transaction.set(codeRef, {
            ownerID: uid,
            connectionID,
            expiresAt,
          });

          transaction.create(
            connectionRef,
            {
              id: connectionID,
              userA: uid,
              status: "waiting",
              createdAt: now,
              expiresAt,
            }
          );

          transaction.set(stateRef, {
            code,
            connectionID,
            expiresAt,
          });

          return {
            code,
            connectionID,
            expiresAtMs:
              expiresAt.toMillis(),
          };
        }
      );

      if (result) {
        return result;
      }
    }

    throw new HttpsError(
      "resource-exhausted",
      "Unable to generate a pairing code."
    );
  }
);

// MARK: - Join Pairing Code

exports.joinLumoriPairingCode = onCall(
  {
    timeoutSeconds: 30,
    memory: "256MiB",
    maxInstances: 3,
  },
  async request => {

    const uid = requireUID(request);
    const code = request.data?.code;

    if (
      typeof code !== "string" ||
      !/^[0-9]{6}$/.test(code)
    ) {

      throw new HttpsError(
        "invalid-argument",
        "Enter a six-digit pairing code."
      );
    }

    const db = getFirestore();

    const result = await db.runTransaction(
      async transaction => {

        const user = await readActiveUser(
          db,
          transaction,
          uid
        );

        if (user.data.connectionID) {

          throw new HttpsError(
            "failed-precondition",
            "You are already connected."
          );
        }

        const now = Timestamp.now();

        // MARK: Rate Limit

        const attemptsRef = user.ref
          .collection("privateState")
          .doc("pairingAttempts");

        const attemptSnapshot =
          await transaction.get(attemptsRef);

        const previous =
          attemptSnapshot.data();

        const windowActive =
          previous?.resetAt?.toMillis()
            > now.toMillis();

        const failures =
          windowActive
            ? previous.failures ?? 0
            : 0;

        const resetAt =
          windowActive
            ? previous.resetAt
            : Timestamp.fromMillis(
                now.toMillis() + WINDOW_MS
              );

        if (failures >= MAX_FAILED_ATTEMPTS) {

          return {
            success: false,
            limited: true,
          };
        }

        function reject() {

          transaction.set(attemptsRef, {
            failures: failures + 1,
            resetAt,
          });

          return {
            success: false,
            limited:
              failures + 1 >=
              MAX_FAILED_ATTEMPTS,
          };
        }

        // MARK: Resolve Temporary Code

        const codeRef = db
          .collection("pairingCodes")
          .doc(code);

        const codeSnapshot =
          await transaction.get(codeRef);

        const invitation =
          codeSnapshot.data();

        if (
          !codeSnapshot.exists ||
          invitation.ownerID === uid ||
          invitation.expiresAt.toMillis()
            <= now.toMillis()
        ) {
          return reject();
        }

        // MARK: Validate Creator

        let creator;

        try {

          creator = await readActiveUser(
            db,
            transaction,
            invitation.ownerID
          );

        } catch (error) {

          if (
            error.code ===
            "failed-precondition"
          ) {
            return reject();
          }

          throw error;
        }

        if (creator.data.connectionID) {
          return reject();
        }

        const creatorStateRef = creator.ref
          .collection("privateState")
          .doc("invitation");

        const creatorState =
          await transaction.get(
            creatorStateRef
          );

        const connectionRef = db
          .collection("connections")
          .doc(invitation.connectionID);

        const connectionSnapshot =
          await transaction.get(
            connectionRef
          );

        const connection =
          connectionSnapshot.data();

        if (
          !connectionSnapshot.exists ||
          connection.status !== "waiting" ||
          connection.userA !==
            invitation.ownerID ||
          connection.userB != null ||
          creatorState.data()?.code !== code ||
          creatorState.data()?.connectionID !==
            connectionRef.id
        ) {
          return reject();
        }

        // Reject pairing if either account blocked the other.

        if (await hasBlockBetween(
          db,
          transaction,
          uid,
          invitation.ownerID
        )) {
          return reject();
        }

        // MARK: Complete Pairing Atomically

        transaction.update(connectionRef, {
          userB: uid,
          status: "connected",
          connectedAt: now,
        });

        transaction.update(user.ref, {
          connectionID: connectionRef.id,
        });

        transaction.update(creator.ref, {
          connectionID: connectionRef.id,
        });

        transaction.delete(codeRef);
        transaction.delete(creatorStateRef);
        transaction.delete(attemptsRef);

        return {
          success: true,
          connectionID: connectionRef.id,
        };
      }
    );

    // Throw outside the transaction so failed
    // attempt counters are actually committed.

    if (!result.success) {

      if (result.limited) {

        throw new HttpsError(
          "resource-exhausted",
          "Too many attempts. Try again later."
        );
      }

      throw new HttpsError(
        "not-found",
        "This pairing code is unavailable."
      );
    }

    return result;
  }
);

