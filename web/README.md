# HuaiNian web app

The phone-first web version of HuaiNian. Add it to the Home Screen and it behaves like an app.

- **Always-on site:** Cloudflare Pages builds this folder on every push (`npm run build`, output `dist`).
- **Album storage:** Supabase (project `huainian`). Anyone with the link can view and scan; only the owner account set in `src/config.ts` can add, edit or delete. `supabase/setup.sql` creates the table, storage bucket and rules.
- **Keep-alive:** `.github/workflows/keepalive.yml` reads Supabase every 3 days so the free project never pauses.
- **AI:** the laptop's HuaiNian AI Server. Forward port 8765 in VS Code (Ports tab, visibility Public) and paste the https address plus the pairing code in Settings.

## Run it on the laptop (optional)

```
cd web
npm install
npm run dev
```

Then forward port 5173 in VS Code's Ports tab and set its visibility to Public to share it. The always-on Cloudflare link does the same job without the laptop.
