import { defineConfig } from "vite";

export default defineConfig({
  server: {
    // En développement local (npm run dev), on relaie /api vers une API lancée à la main sur :3000.
    // En Docker, c'est le reverse proxy nginx qui joue ce rôle (voir proxy/nginx.conf).
    proxy: { "/api": "http://localhost:3000" },
  },
  build: { target: "es2022", sourcemap: false },
});
