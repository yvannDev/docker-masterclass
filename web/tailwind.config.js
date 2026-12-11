/** @type {import('tailwindcss').Config} */
export default {
  content: ["./index.html", "./src/**/*.ts"],
  theme: {
    extend: {
      colors: {
        paper: "#F5F7FA",
        ink: "#11243A",
        muted: "#4F6174",
        line: "#D3DBE4",
        alert: "#B42318",
        // Une couleur par instance (palette Okabe-Ito : lisible aussi en cas de daltonisme).
        i1: "#0072B2",
        i2: "#E69F00",
        i3: "#009E73",
        i4: "#D55E00",
        i5: "#CC79A7",
        i6: "#56B4E9",
      },
      fontFamily: {
        // Aucune police externe : la CSP du proxy (default-src 'self') les bloquerait.
        display: ['"Iowan Old Style"', '"Palatino Linotype"', "Palatino", "Georgia", "serif"],
        sans: ["ui-sans-serif", "system-ui", "-apple-system", '"Segoe UI"', "Roboto", "sans-serif"],
        mono: ["ui-monospace", "SFMono-Regular", "Menlo", "Consolas", "monospace"],
      },
    },
  },
  plugins: [],
};
