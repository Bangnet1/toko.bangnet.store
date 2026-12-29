export function canAccessOrder(
  authenticatedUserId: string | null,
  orderUserId: string | null,
): boolean {
  // Anonymous tracking keeps the existing order-code + phone verification path.
  if (authenticatedUserId === null) return true;
  return orderUserId !== null && authenticatedUserId === orderUserId;
}
