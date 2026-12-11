export const matchesPaymentProofSignature = (mime: string, bytes: Uint8Array) => {
  const startsWith = (signature: number[]) =>
    signature.every((byte, index) => bytes[index] === byte);

  switch (mime) {
    case "image/jpeg":
      return bytes.length >= 3 && startsWith([0xff, 0xd8, 0xff]);
    case "image/png":
      return bytes.length >= 8 &&
        startsWith([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    case "image/webp":
      return bytes.length >= 12 &&
        String.fromCharCode(...bytes.slice(0, 4)) === "RIFF" &&
        String.fromCharCode(...bytes.slice(8, 12)) === "WEBP";
    case "application/pdf":
      return bytes.length >= 5 &&
        String.fromCharCode(...bytes.slice(0, 5)) === "%PDF-";
    default:
      return false;
  }
};
