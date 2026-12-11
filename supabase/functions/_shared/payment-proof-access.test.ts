import { isPaymentProofOrderOwner } from "./payment-proof-access.ts";

Deno.test("allows proof upload only for the authenticated order owner", () => {
  const allowed = isPaymentProofOrderOwner(
    { customer_user_id: "user-a", customer_phone: "081234567890" },
    "user-a",
    "081234567890",
  );
  if (!allowed) throw new Error("The authenticated order owner should be allowed");
});

Deno.test("normalizes Indonesian country code before comparing phone", () => {
  const allowed = isPaymentProofOrderOwner(
    { customer_user_id: "user-a", customer_phone: "081234567890" },
    "user-a",
    "+62 812-3456-7890",
  );
  if (!allowed) throw new Error("Equivalent Indonesian phone formats should match");
});

Deno.test("rejects an order owned by another authenticated account", () => {
  const allowed = isPaymentProofOrderOwner(
    { customer_user_id: "user-a", customer_phone: "081234567890" },
    "user-b",
    "081234567890",
  );
  if (allowed) throw new Error("A different account must not upload proof");
});

Deno.test("rejects legacy orders without a linked customer account", () => {
  const allowed = isPaymentProofOrderOwner(
    { customer_user_id: null, customer_phone: "081234567890" },
    "user-a",
    "081234567890",
  );
  if (allowed) throw new Error("Unlinked legacy orders must not be claimed by phone alone");
});

Deno.test("rejects a phone number that does not match the order", () => {
  const allowed = isPaymentProofOrderOwner(
    { customer_user_id: "user-a", customer_phone: "081234567890" },
    "user-a",
    "089999999999",
  );
  if (allowed) throw new Error("A mismatched phone number must be rejected");
});
