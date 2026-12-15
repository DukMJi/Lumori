const { onDocumentWritten } = require("firebase-functions/v2/firestore");
const { initializeApp } = require("firebase-admin/app");
const { getFirestore } = require("firebase-admin/firestore");
const { getMessaging } = require("firebase-admin/messaging");

initializeApp();

const db = getFirestore();

// MARK: - Beacon Notifications

exports.sendBeaconNotification = onDocumentWritten(
  "connections/{connectionId}/beacons/{beaconId}",
  async (event) => {
    const after = event.data?.after;

    // Ignore deletes.
    if (!after || !after.exists) {
      return;
    }

    const beacon = after.data();

    if (!beacon) {
      return;
    }

    const ownerID = beacon.ownerID;
    const connectionId = event.params.connectionId;

    if (!ownerID || !connectionId) {
      console.log("Missing ownerID or connectionId.");
      return;
    }

    // MARK: - Resolve Recipient

    const connectionSnapshot = await db
      .collection("connections")
      .doc(connectionId)
      .get();

    if (!connectionSnapshot.exists) {
      console.log("Connection not found.");
      return;
    }

    const connection = connectionSnapshot.data();

    if (!connection || connection.status !== "connected") {
      console.log("Connection is not active.");
      return;
    }

    let recipientID = null;

    if (connection.userA === ownerID) {
      recipientID = connection.userB;
    } else if (connection.userB === ownerID) {
      recipientID = connection.userA;
    }

    if (!recipientID) {
      console.log("Could not resolve notification recipient.");
      return;
    }

    // MARK: - Enabled Devices

    const devicesSnapshot = await db
      .collection("users")
      .doc(recipientID)
      .collection("devices")
      .where("notificationsEnabled", "==", true)
      .get();

    if (devicesSnapshot.empty) {
      console.log("Recipient has no enabled notification devices.");
      return;
    }

    const deviceRecords = devicesSnapshot.docs
      .map((document) => ({
        ref: document.ref,
        token: document.data().fcmToken,
      }))
      .filter(
        (device) =>
          typeof device.token === "string" &&
          device.token.length > 0
      );

    if (deviceRecords.length === 0) {
      console.log("No valid FCM tokens found.");
      return;
    }

    const tokens = deviceRecords.map(
      (device) => device.token
    );

    // MARK: - Send Notification

    const message = {
      tokens,

      notification: {
        title: "Lumori",
        body: "A new beacon was shared.",
      },

      apns: {
        payload: {
          aps: {},
        },
      },

      data: {
        type: "beaconUpdate",
        connectionID: connectionId,
      },
    };

    const response = await getMessaging()
      .sendEachForMulticast(message);

    console.log(
      `Beacon notification sent. Success: ${response.successCount}, Failed: ${response.failureCount}`
    );

    // MARK: - Remove Invalid Tokens

    const batch = db.batch();
    let hasInvalidTokens = false;

    response.responses.forEach(
      (result, index) => {
        if (result.success) {
          return;
        }

        const code =
          result.error?.code;

        if (
          code ===
            "messaging/registration-token-not-registered" ||
          code ===
            "messaging/invalid-registration-token"
        ) {
          batch.delete(
            deviceRecords[index].ref
          );

          hasInvalidTokens = true;
        }
      }
    );

    if (hasInvalidTokens) {
      await batch.commit();

      console.log(
        "Removed stale notification device registration."
      );
    }
  }
);