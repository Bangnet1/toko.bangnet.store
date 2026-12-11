type PaymentProofOrderIdentity = {
  customer_user_id?: string | null;
  customer_phone?: string | null;
};

const normalizePhone = (value: string) =>
  value.replace(/\D/g, "").replace(/^62/, "0");

/**
 * A payment proof can only be attached to an order created by the
 * authenticated customer. Legacy orders without customer_user_id must be
 * handled by an administrator; order code + phone are not an ownership proof.
 */
export function isPaymentProofOrderOwner(
  order: PaymentProofOrderIdentity,
  authenticatedUserId: string,
  submittedPhone: string,
): boolean {
  if (!authenticatedUserId || !order.customer_user_id) return false;
  if (order.customer_user_id !== authenticatedUserId) return false;

  const storedPhone = normalizePhone(String(order.customer_phone || ""));
  const suppliedPhone = normalizePhone(submittedPhone);
  return storedPhone.length >= 8 && storedPhone === suppliedPhone;
}
