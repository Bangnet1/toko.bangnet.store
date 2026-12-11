import { readBoundedRequestBody } from "./bounded-body.ts";

Deno.test("bounded request body accepts payload at or below limit", async () => {
  const request = new Request("https://example.test/upload", {
    method: "POST",
    body: new Uint8Array([1, 2, 3, 4]),
  });
  const body = await readBoundedRequestBody(request, 4);
  if (!body || body.length !== 4 || body[3] !== 4) {
    throw new Error("Expected bounded payload to be returned intact");
  }
});

Deno.test("bounded request body rejects streamed payload over limit", async () => {
  const request = new Request("https://example.test/upload", {
    method: "POST",
    body: new Uint8Array([1, 2, 3, 4, 5]),
  });
  const body = await readBoundedRequestBody(request, 4);
  if (body !== null) throw new Error("Expected oversized payload to be rejected");
});

Deno.test("bounded request body rejects declared oversized content length", async () => {
  const request = new Request("https://example.test/upload", {
    method: "POST",
    headers: { "content-length": "100" },
    body: new Uint8Array([1, 2]),
  });
  const body = await readBoundedRequestBody(request, 4);
  if (body !== null) throw new Error("Expected declared oversized payload to be rejected");
});
