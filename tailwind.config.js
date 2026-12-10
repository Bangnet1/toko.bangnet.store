/** @type {import('tailwindcss').Config} */
export default { content: ["./index.html", "./src/**/*.{ts,tsx}"], theme: { extend: { fontFamily: { sans: ["DM Sans", "sans-serif"], display: ["Plus Jakarta Sans", "sans-serif"] }, colors: { ink: "#090d1b", panel: "#11182a", accent: "#8b5cf6", mint: "#31d6b0" }, boxShadow: { glow: "0 20px 80px rgba(139,92,246,.18)" } } }, plugins: [] };
