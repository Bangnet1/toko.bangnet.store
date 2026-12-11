import { assertEquals } from "jsr:@std/assert";
import { readBearerAccessToken } from "./checkout-auth.ts";

Deno.test("extracts a non-empty bearer token", () => {
  assertEquals(readBearerAccessToken("Bearer abc.def.ghi"), "abc.def.ghi");
  assertEquals(readBearerAccessToken("bearer   token-value  "), "token-value");
});

Deno.test("rejects missing, empty, or non-bearer authorization", () => {
  assertEquals(readBearerAccessToken(null), null);
  assertEquals(readBearerAccessToken(""), null);
  assertEquals(readBearerAccessToken("Bearer   "), null);
  assertEquals(readBearerAccessToken("Basic abc123"), null);
  assertEquals(readBearerAccessToken("abc123"), null);
});
