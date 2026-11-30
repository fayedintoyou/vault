# Working on Vault

Vault is the guild bank's memory for WoW Forever guilds: a sister to muster and anvil, deployed on its
own. The brief is Faye's Vault spec; `docs/phase0/inspection.md` says what it takes from muster and anvil.

- **Phase 0 gate.** Nothing in Phase 1 (the collector, ingestion, the ledger) gets built until Faye has run
  `addon/VaultProbe` in the game (`docs/phase0/checklist.md`) and sent back the results. Then the ADR
  (`docs/adr/0001-collection-and-reconciliation.md`) is written from what the client actually did.
  Don't state Forever API behaviour as fact before then.
- VaultProbe only reads. It must never move items or gold, or send anything but its own test messages.
- Once code lands, the conventions are anvil's (see its AGENTS.md): `src/core/` free of React, the DOM
  and Worker APIs; the Worker's rules are the real ones; no `await` between a Durable Object change's reads
  and writes; Ed25519 check first on `/interactions`; the room's look; dependencies earn their way in.
