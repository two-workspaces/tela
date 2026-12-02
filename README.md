# Deploy and Host Tela on Railway

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/new/template/tela?referralCode=sLjDXb&utm_medium=integration&utm_source=button&utm_campaign=tela)

Tela is an open-source markdown team wiki with live multiplayer editing, spaces and permissions, full-text search, comments, page history, public pages and share links, WebDAV sync, and a built-in MCP server, so AI agents such as Claude, Cursor or Codex can read, write and search your docs as teammates. It is written in Go and React and licensed AGPL-3.0. This template runs Tela 0.12.2 on Railway: the app and Postgres with pgvector, with the first admin created from variables and self-registration closed.

This is a community template, not made or supported by Tela's maintainer. "tela" and its logo are the maintainer's marks.

## About Hosting Tela

Deploy and wait for the green check (the first boot creates the database tables). Open the Railway domain of the **Tela** service and sign in with the username `admin` and the password from the service's `TELA_ADMIN_PASSWORD` variable. Set `TELA_ADMIN_EMAIL` before deploying if you also want to sign in by email.

**Adding your team:** self-registration starts closed, so a stranger who finds the address can't make an account. As the admin, add people under Settings, or open registration for a while in Settings > Instance and close it again once your team is in.

**Agents (MCP):** create a personal access token under Settings, then point your MCP client at `https://<your-domain>/api/mcp` with that token. `TELA_API_KEY_SECRET` signs the tokens; keep it, or every token stops working.

**Email:** without SMTP settings Tela writes its emails (password resets, confirmations, notifications) to the deploy logs. To send them, add `TELA_SMTP_HOST`, `TELA_SMTP_PORT`, `TELA_SMTP_USERNAME`, `TELA_SMTP_PASSWORD` and `TELA_SMTP_FROM` (any SMTP relay, for example Resend).

**Semantic search and "ask your docs":** these are off until you point Tela at an embedder and a model: `TELA_RAG_EMBED_URL` (an Ollama server or an OpenAI-compatible endpoint with a 1024-dimension model such as `qwen3-embedding:0.6b`) and `TELA_LLM_URL` / `TELA_LLM_MODEL` / `TELA_LLM_TOKEN`. Full-text search works without them.

**Your data:** pages, files and settings are in the Postgres service on its volume. Redeploys keep them, and new Tela versions migrate the database on start.

## Common Use Cases

- An internal wiki and handbook for a team, kept on your own infrastructure
- Engineering docs, runbooks and decision records that AI agents can read and update over MCP
- Public documentation or a knowledge base published from a space
- Meeting notes and project pages edited live by several people
- Obsidian-style markdown notes synced over WebDAV

## Dependencies for Tela Hosting

- Postgres with pgvector (included)
- Optional: an SMTP relay for email, an embedder and an LLM endpoint for semantic search and answers

### Deployment Dependencies

- [Tela on GitHub](https://github.com/zcag/tela)
- [Self-hosting docs](https://github.com/zcag/tela/blob/main/docs/self-hosting.md)
- [Template source](https://github.com/two-workspaces/tela)

### Implementation Details

- **Services:** Tela (on the Railway domain) and Postgres 17 with pgvector on Railway's private network.
- **One service for the app:** upstream ships three images (the Go backend, the nginx web app and a Caddy edge with the routing). This template builds one image from those three pinned release images, unmodified, and runs them together, so the app needs one service instead of three. Upstream's `:latest` moves weekly, so updates come as tested version bumps.
- **Left out:** upstream's optional PDF export (Gotenberg) and slide-deck renderer. Everything else, including live editing, search, MCP and WebDAV, works without them.
- **First admin:** created on the first boot from `TELA_ADMIN_USERNAME` and `TELA_ADMIN_PASSWORD`. Without a password Tela would open a setup page that whoever finds the address first could claim, so the template refuses to start that way. Changing the password variable later does nothing; change it in Tela.
- **Rate limits per visitor:** Tela limits sign-in attempts per IP address. Behind Railway's edge every request would come from the edge, so one person's failed sign-ins could lock out everyone; the template hands Tela the visitor's real address instead.
- **Never crash-looping on a variable:** with no or a short admin password, short secrets, a bad admin email, a missing public URL or a database that refuses the connection, Tela serves a page saying what to fix instead of restarting over and over. The deploy logs say the same.
- **Memory:** measured on Railway on 2026-12-02, the app uses about 140 MB after sign-ins, 20 new pages and a search (under 0.3 GB at its peak) and Postgres about 45 MB, so both run under a 0.5 GB limit.

## Why Deploy Tela on Railway?

Railway is a singular platform to deploy your infrastructure stack. Railway will host your infrastructure so you don't have to deal with configuration, while allowing you to vertically and horizontally scale it.

By deploying Tela on Railway, you are one step closer to supporting a complete full-stack application with minimal burden. Host your servers, databases, AI agents, and more on Railway.
