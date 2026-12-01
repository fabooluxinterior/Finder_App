// Why a person is deleting their account (asked in the app before the final confirmation). Stored anonymously: the row has
// no user id. Pure helper so it can be tested.

export const DELETION_REASONS = [
  "found_match",
  "taking_break",
  "not_enjoying",
  "privacy",
  "too_many_notifications",
  "other",
  "no_answer",
] as const;
export type DeletionReason = (typeof DELETION_REASONS)[number];

export interface CleanReason {
  reason: DeletionReason;
  details: string | null;
}

/** Anything unknown becomes "no_answer"; details are trimmed, control characters removed, and cut to 300 characters. */
export function cleanDeletionReason(body: unknown): CleanReason {
  const b = (body && typeof body === "object" ? body : {}) as Record<string, unknown>;
  const reason = typeof b.reason === "string" && (DELETION_REASONS as readonly string[]).includes(b.reason) ? (b.reason as DeletionReason) : "no_answer";
  let details: string | null = null;
  if (typeof b.details === "string") {
    // deno-lint-ignore no-control-regex
    const t = b.details.replace(/[\u0000-\u001f\u007f]+/g, " ").trim().slice(0, 300);
    details = t.length > 0 ? t : null;
  }
  return { reason, details };
}
