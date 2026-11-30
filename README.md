# Vault

The guild bank's memory, for WoW Forever guilds. The game's bank log keeps only the newest 25 entries per
tab, so history disappears as the guild uses the bank. Vault keeps what officers' clients observed, says
plainly where it couldn't see, and makes the bank searchable from Discord and the web. A sister to
[muster](https://github.com/fayedintoyou/muster) and [anvil](https://github.com/fayedintoyou/anvil).

What's observed by a game client is not Blizzard's server record. Vault shows where each entry came from
and where coverage has gaps; it is never a guaranteed complete audit.

## Where it is

Phase 0: finding out what Forever's guild bank API actually allows.

- `addon/VaultProbe/`: a read-only diagnostic addon. `/vprobe help` in game.
- `docs/phase0/checklist.md`: what to try in the game, and the answers to send back.
- `docs/phase0/paste-check.html`: checks what survives copying out of the game.
- `docs/phase0/inspection.md`: what Vault takes from muster and anvil.
