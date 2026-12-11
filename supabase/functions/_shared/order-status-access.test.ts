import { assertEquals } from "jsr:@std/assert";
import { canDiscloseDeliveryData } from "./order-status-access.ts";

Deno.test("allows delivery data for the authenticated order owner", () => {
  assertEquals(canDiscloseDeliveryData({ customer_user_id: "user-123" }, "user-123"), true);
});

Deno.test("denies delivery data to a different signed-in customer", () => {
  assertEquals(canDiscloseDeliveryData({ customer_user_id: "user-123" }, "user-456"), false);
});

Deno.test("denies delivery data for legacy unlinked orders", () => {
  assertEquals(canDiscloseDeliveryData({ customer_user_id: null }, null), false);
  assertEquals(canDiscloseDeliveryData({ customer_user_id: null }, "user-123"), false);
});

Deno.test("denies delivery data when no verified user is present", () => {
  assertEquals(canDiscloseDeliveryData({ customer_user_id: "user-123" }, null), false);
});
