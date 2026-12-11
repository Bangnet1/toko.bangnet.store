import { matchesPaymentProofSignature } from "./file-signature.ts";

const bytes = (...values: number[]) => new Uint8Array(values);

Deno.test("accepts JPEG signature", () => {
  if (!matchesPaymentProofSignature("image/jpeg", bytes(0xff, 0xd8, 0xff, 0xe0))) {
    throw new Error("JPEG signature should be accepted");
  }
});

Deno.test("accepts PNG signature", () => {
  if (!matchesPaymentProofSignature("image/png", bytes(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a))) {
    throw new Error("PNG signature should be accepted");
  }
});

Deno.test("accepts WEBP signature", () => {
  if (!matchesPaymentProofSignature("image/webp", bytes(0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50))) {
    throw new Error("WEBP signature should be accepted");
  }
});

Deno.test("accepts PDF signature", () => {
  if (!matchesPaymentProofSignature("application/pdf", bytes(0x25, 0x50, 0x44, 0x46, 0x2d, 0x31))) {
    throw new Error("PDF signature should be accepted");
  }
});

Deno.test("rejects MIME spoofing and truncated signatures", () => {
  if (matchesPaymentProofSignature("image/png", bytes(0x25, 0x50, 0x44, 0x46, 0x2d))) {
    throw new Error("Mismatched signature should be rejected");
  }
  if (matchesPaymentProofSignature("image/jpeg", bytes(0xff, 0xd8))) {
    throw new Error("Truncated JPEG signature should be rejected");
  }
  if (matchesPaymentProofSignature("text/plain", bytes(0x41, 0x42, 0x43))) {
    throw new Error("Unsupported MIME should be rejected");
  }
});
