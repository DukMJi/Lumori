const {
  HttpsError,
} = require("firebase-functions/v2/https");

// MARK: - Content Safety

// Screen explicit threats and targeted abusive language.
// Difficult emotions are not inherently inappropriate.

const prohibitedPatterns = [
  /\bi\s+(?:will|shall|am going to)\s+(?:kill|murder|rape)\s+you\b/i,
  /\b(?:go|please)\s+kill\s+yourself\b/i,
  /\byou\s+should\s+kill\s+yourself\b/i,
  /\bi\s+hope\s+you\s+die\b/i,
];

// Normalize common Unicode formatting differences.

function normalizeText(value) {
  return String(value ?? "")
    .normalize("NFKC")
    .replace(/[\u200B-\u200D\uFEFF]/g, "")
    .replace(/\s+/g, " ")
    .trim();
}

function containsProhibitedContent(value) {
  const text = normalizeText(value);

  return prohibitedPatterns.some(
    pattern => pattern.test(text)
  );
}

function validateSharedContent(beacon) {
  const fields = [
    beacon.feeling,
    beacon.reason,
    ...(beacon.contributions ?? []),
  ];

  if (
    fields.some(containsProhibitedContent) ||
    containsProhibitedContent(fields.join(" "))
  ) {
    throw new HttpsError(
      "invalid-argument",
      "Please revise language that may threaten or harm another person."
    );
  }
}

module.exports = {
  containsProhibitedContent,
  validateSharedContent,
};
