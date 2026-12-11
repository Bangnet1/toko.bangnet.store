import { assertEquals } from "jsr:@std/assert";
import { canDiscloseDeliveryData } from "./order-status-access.ts";

Deno.test("allows delivery data for the authenticated order owner", () => {
  assertEquals(
    canDiscloseDeliveryData({ customer_user_id: "user-123" }, "user-123"),
    true,
  );
});

Deno.test("does not disclose delivery data to another signed-in customer", () => {
  assertEquals(
    canDiscloseDeliveryData({ customer_user_id: "user-123" }, "user-456"),
    false,
  );
});

Deno.test("does not disclose delivery data for legacy unlinked orders", () => {
  assertEquals(canDiscloseDeliveryData({ customer_user_id: null }, null), false);
  assertEquals(canDiscloseDeliveryData({ customer_user_id: null }, "user-123"), false);
});

Deno.test("does not disclose delivery data without a verified user", () => {
  assertEquals(canDiscloseDeliveryData({ customer_user_id: "user-123" }, null), false);
});
