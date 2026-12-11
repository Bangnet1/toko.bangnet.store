type OrderStatusIdentity = {
  customer_user_id?: string | null;
};

/**
 * Delivery credentials are disclosed only to the account that owns the order.
 * Legacy orders without an account link may still show non-sensitive tracking
 * information, but must never return delivery_data to phone/code-only callers.
 */
export function canDiscloseDeliveryData(
  order: OrderStatusIdentity,
  authenticatedUserId: string | null,
): boolean {
  return Boolean(
    authenticatedUserId &&
    order.customer_user_id &&
    order.customer_user_id === authenticatedUserId
  );
}
