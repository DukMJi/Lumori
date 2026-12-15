
const {
  initializeApp,
} = require("firebase-admin/app");

// MARK: - Firebase Initialization

initializeApp();

// MARK: - Account Deletion

const {
  deleteLumoriAccount,
  processLumoriAccountDeletion,
  recoverLumoriAccountDeletions,
} = require("./accountDeletion");

exports.deleteLumoriAccount =
  deleteLumoriAccount;

exports.processLumoriAccountDeletion =
  processLumoriAccountDeletion;

exports.recoverLumoriAccountDeletions =
  recoverLumoriAccountDeletions;

// MARK: - Lumori Plus

// Beacon notifications are reserved for Lumori+.
//
// The original notification implementation is
// preserved in beaconNotifications.plus.js.

