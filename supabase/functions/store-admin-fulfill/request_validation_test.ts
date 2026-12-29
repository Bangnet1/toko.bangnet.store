import { assertEquals } from "jsr:@std/assert@1";
import { validateFulfillmentInput } from "./request_validation.ts";

const valid = {
  order_id: "123e4567-e89b-12d3-a456-426614174000",
  item_index: 0,
  delivery_type: "voucher_code",
  delivery_data: "  CODE-123  ",
};

Deno.test("accepts valid input and normalizes strings/defaults", () => {
  assertEquals(validateFulfillmentInput(valid), {
    orderId: valid.order_id,
    itemIndex: 0,
    deliveryType: "voucher_code",
    deliveryData: "CODE-123",
    notes: "",
    resend: false,
  });
});

Deno.test("accepts each supported delivery type", () => {
  for (const delivery_type of ["voucher_code", "serial_number", "account", "manual"]) {
    assertEquals(validateFulfillmentInput({ ...valid, delivery_type })?.deliveryType, delivery_type);
  }
});

Deno.test("accepts maximum permitted delivery data and notes lengths", () => {
  assertEquals(validateFulfillmentInput({
    ...valid, delivery_data: "x".repeat(10000), notes: "n".repeat(1000),
  })?.notes.length, 1000);
});

Deno.test("rejects invalid UUIDs", () => {
  for (const order_id of ["", "not-a-uuid", "00000000-0000-0000-0000-000000000000"]) {
    assertEquals(validateFulfillmentInput({ ...valid, order_id }), null);
  }
});

Deno.test("rejects non-integer, negative, and coerced item indexes", () => {
  for (const item_index of [-1, 1.5, "0", Number.MAX_SAFE_INTEGER + 1, null]) {
    assertEquals(validateFulfillmentInput({ ...valid, item_index }), null);
  }
});

Deno.test("rejects unsupported delivery types and empty/oversized delivery data", () => {
  for (const body of [
    { ...valid, delivery_type: "other" },
    { ...valid, delivery_data: "  " },
    { ...valid, delivery_data: "x".repeat(10001) },
  ]) assertEquals(validateFulfillmentInput(body), null);
});

Deno.test("rejects invalid notes and resend types", () => {
  for (const body of [
    { ...valid, notes: 123 },
    { ...valid, notes: "n".repeat(1001) },
    { ...valid, resend: "true" },
  ]) assertEquals(validateFulfillmentInput(body), null);
});

Deno.test("accepts explicit resend boolean", () => {
  assertEquals(validateFulfillmentInput({ ...valid, resend: true })?.resend, true);
});
