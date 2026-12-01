import { assertEquals } from "jsr:@std/assert@1";
import { cleanDeletionReason } from "../deletion_reason.ts";

Deno.test("a known reason is kept", () => {
  assertEquals(cleanDeletionReason({ reason: "found_match" }), { reason: "found_match", details: null });
  assertEquals(cleanDeletionReason({ reason: "other", details: "  too much time  " }), { reason: "other", details: "too much time" });
});

Deno.test("unknown, missing or malformed input becomes no_answer", () => {
  assertEquals(cleanDeletionReason({ reason: "because" }).reason, "no_answer");
  assertEquals(cleanDeletionReason({}).reason, "no_answer");
  assertEquals(cleanDeletionReason(null).reason, "no_answer");
  assertEquals(cleanDeletionReason("found_match").reason, "no_answer");
  assertEquals(cleanDeletionReason({ reason: ["found_match"] }).reason, "no_answer");
});

Deno.test("details are cleaned and cut to 300 characters", () => {
  assertEquals(cleanDeletionReason({ reason: "other", details: "a\u0000b\nc" }).details, "a b c");
  assertEquals(cleanDeletionReason({ reason: "other", details: "x".repeat(500) }).details?.length, 300);
  assertEquals(cleanDeletionReason({ reason: "other", details: "   " }).details, null);
  assertEquals(cleanDeletionReason({ reason: "other", details: 42 }).details, null);
});
