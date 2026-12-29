export type FulfillmentInput = {
  orderId: string;
  itemIndex: number;
  deliveryType: "voucher_code" | "serial_number" | "account" | "manual";
  deliveryData: string;
  notes: string;
  resend: boolean;
};

export function validateFulfillmentInput(body: Record<string, unknown>): FulfillmentInput | null {
  const orderId = typeof body.order_id === "string" ? body.order_id.trim() : "";
  const itemIndex = body.item_index;
  const deliveryType = body.delivery_type === undefined ? "voucher_code" : body.delivery_type;
  const deliveryData = typeof body.delivery_data === "string" ? body.delivery_data.trim() : "";
  const notes = body.notes === undefined ? "" : typeof body.notes === "string" ? body.notes.trim() : null;

  if (
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(orderId) ||
    typeof itemIndex !== "number" || !Number.isSafeInteger(itemIndex) || itemIndex < 0 ||
    typeof deliveryType !== "string" ||
    !["voucher_code", "serial_number", "account", "manual"].includes(deliveryType) ||
    !deliveryData || deliveryData.length > 10000 || notes === null || notes.length > 1000 ||
    (body.resend !== undefined && typeof body.resend !== "boolean")
  ) return null;

  return {
    orderId,
    itemIndex,
    deliveryType: deliveryType as FulfillmentInput["deliveryType"],
    deliveryData,
    notes,
    resend: body.resend === true,
  };
}
