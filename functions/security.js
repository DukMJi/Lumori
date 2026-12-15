
const {
  HttpsError,
} = require("firebase-functions/v2/https");

function requireUID(request) {

  if (!request.auth?.uid) {
    throw new HttpsError(
      "unauthenticated",
      "You must be signed in."
    );
  }

  return request.auth.uid;
}

async function readActiveUser(
  db,
  transaction,
  uid
) {

  const profileRef =
    db.collection("users").doc(uid);

  const deletionRef =
    db.collection("accountDeletions").doc(uid);

  const [profile, deletion] =
    await Promise.all([
      transaction.get(profileRef),
      transaction.get(deletionRef),
    ]);

  if (deletion.exists) {
    throw new HttpsError(
      "failed-precondition",
      "This account is being deleted."
    );
  }

  if (!profile.exists) {
    throw new HttpsError(
      "failed-precondition",
      "Lumori could not find your profile."
    );
  }

  return {
    ref: profileRef,
    data: profile.data(),
  };
}

function validTimeZone(value) {

  if (
    typeof value !== "string" ||
    value.length > 100
  ) {
    throw new HttpsError(
      "invalid-argument",
      "Invalid time zone."
    );
  }

  try {

    return new Intl.DateTimeFormat(
      "en-US",
      { timeZone: value }
    ).resolvedOptions().timeZone;

  } catch {

    throw new HttpsError(
      "invalid-argument",
      "Invalid time zone."
    );
  }
}

function calendarDay(date, timeZone) {

  const parts = new Intl.DateTimeFormat(
    "en-US",
    {
      timeZone,
      calendar: "gregory",
      numberingSystem: "latn",
      year: "numeric",
      month: "2-digit",
      day: "2-digit",
    }
  ).formatToParts(date);

  const values = Object.fromEntries(
    parts.map(part => [
      part.type,
      part.value,
    ])
  );

  return (
    values.year + "-" +
    values.month + "-" +
    values.day
  );
}

module.exports = {
  requireUID,
  readActiveUser,
  validTimeZone,
  calendarDay,
};

