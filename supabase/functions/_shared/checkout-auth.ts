/**
 * Extract a customer access token only from a non-empty Bearer authorization.
 * The token must still be verified with Supabase Auth before it is trusted.
 */
export function readBearerAccessToken(authorization: string | null): string | null {
  if (!authorization || !/^Bearer\s+/i.test(authorization)) return null;
  const token = authorization.replace(/^Bearer\s+/i, "").trim();
  return token.length > 0 ? token : null;
}
