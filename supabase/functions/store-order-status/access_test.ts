import { assertEquals } from "jsr:@std/assert@1";
import { canAccessOrder } from "./access.ts";

Deno.test("authenticated owner can access their order", () => {
  assertEquals(canAccessOrder("user-123", "user-123"), true);
});

Deno.test("different authenticated user cannot access order", () => {
  assertEquals(canAccessOrder("user-456", "user-123"), false);
});

Deno.test("authenticated user cannot access an unlinked order", () => {
  assertEquals(canAccessOrder("user-123", null), false);
});

Deno.test("anonymous tracking remains on the existing verification path", () => {
  assertEquals(canAccessOrder(null, "user-123"), true);
  assertEquals(canAccessOrder(null, null), true);
});
