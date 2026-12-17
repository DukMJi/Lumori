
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


// MARK: - Free Beacon Sharing

const {
  shareLumoriBeacon,
  getLumoriDailyBeacon,
} = require("./sharing");

exports.shareLumoriBeacon =
  shareLumoriBeacon;

exports.getLumoriDailyBeacon =
  getLumoriDailyBeacon;

// MARK: - Secure Pairing

const {
  createLumoriPairingCode,
  joinLumoriPairingCode,
} = require("./pairing");

exports.createLumoriPairingCode =
  createLumoriPairingCode;

exports.joinLumoriPairingCode =
  joinLumoriPairingCode;



// MARK: - Content Safety

const safety = require("./safety");

exports.blockLumoriPartner =
  safety.blockLumoriPartner;

exports.unblockLumoriPartner =
  safety.unblockLumoriPartner;

exports.listLumoriBlockedPartners =
  safety.listLumoriBlockedPartners;

exports.reportLumoriPartner =
  safety.reportLumoriPartner;
