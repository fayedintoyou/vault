# Phase 0: what Vault takes from muster and anvil

Read on 2026-11-30 from the local checkouts (`~/muster-import-AYsAwa/muster` at `12ed669`, `~/anvil` at
`a5434fc`). Vault copies these conventions; it shares no code or package with them.

## Stack and layout

| | muster | anvil | Vault |
| --- | --- | --- | --- |
| Runtime | one Worker, static `dist/` as assets, `run_worker_first` for API routes | same | same, `vault.fayelore.com` custom domain in `wrangler.jsonc` |
| State | SQLite Durable Objects (`PollObject`, `GuildObject`) | one `GuildObject` per Discord server, `getByName(guildId)` | one `GuildObject` per Discord server |
| Domain | `src/core/`: plain TS, no React/DOM/Worker APIs, imported by both sides | same; `worker/commands.ts` + `src/core/types.ts` also load in plain Node for `npm run register` | same; ledger/reconciliation/coverage live here |
| UI | React 19 + Vite 8, no router or state library | same | same |
| Deps | react, react-dom, two @fontsource fonts; vitest, playwright-core, wrangler, TS 7 | identical pins | identical pins; anything more must earn its place |
| Node | `>=22.12` | `>=22.18` (runs `.ts` scripts natively) | `>=22.18` |

## Habits worth keeping

- **The Worker's rules are the real ones.** Discord options and the page only explain rules early; the
  Durable Object re-checks everything. In the DO, a change's reads and writes have no `await` between
  them, so two people at once can't lose a change. For Vault that covers ingestion: one upload is one
  synchronous merge.
- **Discord**: `/interactions` checks the Ed25519 signature before anything else (`worker/discord.ts`
  `verify`, WebCrypto, no library). Replies are ephemeral by default, mentions are opt-in, and messages are
  cut at the last whole line under 2,000 chars. Manage Server (`1n << 5n`) is the "officer" check. Bot calls
  (`DISCORD_BOT_TOKEN`) happen only in the DO alarm, and a burst of changes becomes one board edit.
- **Commands register on every deploy of `main`** (a PUT of the whole list, from `.github/workflows/deploy.yml`).
- **Pages**: `/g/<server>/<key>` with a random 12-char key made by the first `/anvil`. Anyone with the link
  can read; nobody can write. `noindex`, `no-store`, and HTMLRewriter fills in the unfurl. Private
  write links (`/e/<server>/<token>`) act as the asker for two hours and are treated like passwords.
- **Worker to Worker**: anvil reaches muster through a `services` binding (`MUSTER`), reading muster's
  public poll API. Vault ↔ anvil will use the same mechanism, with a versioned, read-only surface.
- **Tests**: `vitest` only for things e2e can't show well (anvil uses it to check generated data). Behaviour
  is proven in `e2e/run.mjs`: it starts `wrangler dev` on a fresh store, plays Discord by signing
  interactions with its own key for several people, fakes Discord's REST API with a small local server,
  then drives real Chrome at phone and desktop sizes into `e2e/shots/`. Before pushing: `npm test`,
  `npm run typecheck`, `npm run test:e2e`.
  Vault's reconciliation is the exception that earns unit tests: deterministic logic over many orderings
  that e2e can't enumerate (spec §8's eleven scenarios). Ingestion → ledger → page/Discord still gets e2e.
- **CI/deploy**: public repo, GitHub-hosted `ubuntu-latest`, `npm ci` → test → typecheck → e2e →
  deploy on `main` only with the Keychain-sourced `CLOUDFLARE_API_TOKEN`/`CLOUDFLARE_ACCOUNT_ID` repo
  secrets, then a curl of the live site. `.context-kit/landing.json` names the expected check.
- **Look**: the room's tokens (`--night`, `--lamp`, `--moon`, `--wall*`, `--ink`, `--muted`), Fraunces +
  IBM Plex Mono, lowercase controls, one loud thing per page. Taste calls go in the PR for Faye.
- **Docs voice**: short plain sentences; `docs/deploy.md` and `docs/discord.md` per app; README says what it
  does before how it's built.
- **Data generation**: anything generated (`recipes.json`, `wowhead.json`) comes from a pinned script and is
  never edited by hand. Item names and tooltips come from Wowhead's Forever tooltip endpoint
  (`nether.wowhead.com/forever/tooltip/item/<id>`, `scripts/sources.mjs`).
- **Identity**: anvil keys characters by name within a Discord server and stores the Discord id of who
  logged them; names may have a surname. It has `/alt`, but no main/alt *mapping* API yet. Vault's identity
  lookup in Phase 3 needs anvil to grow one.

## What the client is

Recipe Registry's Forever TOC (an MIT addon anvil already uses for data) says Forever is **"vanilla content
behind a retail-shaped API"**, `## Interface: 16001`, build 1.60.1 / 69913 read from `GetBuildInfo()` on
2026-09-18. So the guild bank calls most likely follow Retail's shapes (relative year/month/day/hour ages,
`PLAYER_INTERACTION_MANAGER_FRAME_SHOW`, possibly `C_EncodingUtil` for deflate + base64). That is a guess
until VaultProbe answers it.

## Existing Forever guild bank addons (not yet read)

Found on CurseForge, 2026-11-30. None is on GitHub, so their code and licences need the zips:

- **Guild Bank Ledger (Forever)** (enlinks): scans the log on bank open, one running total per guild.
- **Guild Self Forever 2.0** (G3nkidan, v0.24.1-forever): "trusted collectors" read the bank log; notes the
  log's field order on Forever is unconfirmed.
- **Forever Guild Hub** (FrajerZ), **Forever Guild UI** (Zeroa), **Guildo**: wider guild windows with bank
  views and logs; Guildo claims history past 25 entries and run grouping.
- **Forever Guild Bank** (Kushen): requests and handouts, not logging.
- Not found under those names: "Guildbank Logbook Forever", "Guild Bank Export", "Forever Guildhall". The
  Retail **GuildBankLedger** (12.0.5) exists but targets Retail.

How each dedupes and whether its licence allows reuse decide reuse vs. our own collector (ADR).
