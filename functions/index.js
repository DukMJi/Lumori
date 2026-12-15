const { initializeApp } = require("firebase-admin/app");

// MARK: - Firebase Initialization

initializeApp();

// MARK: - Account Deletion

const {
  deleteLumoriAccount,
  processLumoriAccountDeletion,
} = require("./accountDeletion");

exports.deleteLumoriAccount =
  deleteLumoriAccount;

exports.processLumoriAccountDeletion =
  processLumoriAccountDeletion;

// MARK: - Lumori Plus

// Beacon notifications are reserved for Lumori+.
//
// The original notification implementation is
// preserved in beaconNotifications.plus.js.

