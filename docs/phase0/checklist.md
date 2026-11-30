# Phase 0: what to try in the game

About an hour at the bank, plus two quick check-ins later (one about an hour after, one the next day).
VaultProbe only reads: it never moves items or gold. Every deposit below is one you make by hand.

Each step says what to type. `/vprobe note <text>` stamps the time, so jot what you just did, in your own
words, as you go. When you're done, send back the SavedVariables file (step 12) and the answers table at
the end. Anything you can't do (no alt of a lower rank, nobody around) is fine to skip: say so.

## 0. Install

1. Copy `addon/VaultProbe` to
   `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\VaultProbe`.
2. At character select, AddOns: tick Vault Probe. If it says out of date, tick "Load out of date AddOns".
3. In game: `/vprobe status`. It should answer. If it lists events it "could not register", note them.
4. Open `docs/phase0/paste-check.html` in a browser on the same PC.

## 1. What the client has

Fresh login (log out to character select and back), **away from the bank**:

```
/vprobe api
/vprobe note fresh login, away from the bank
```

Note the build line and the missing list it prints.

## 2. Can it read the bank from afar?

Still away from the bank, before opening it this session:

```
/vprobe snap remote-cold
```

Wait for "saved". Then walk to the bank, open it, look at a tab or two and the log, close it, walk away:

```
/vprobe snap remote-after-visit
```

Then open the bank again and leave it open:

```
/vprobe snap at-bank
```

Q: did `remote-cold` find any items, log entries, or a balance? Did `remote-after-visit` (cached data)?

## 3. Order and timestamps

At the bank, bank open, on a tab you can deposit to:

```
/vprobe watch on
```

1. Deposit **1 Linen Cloth** (or any cheap item: "item A"). `/vprobe note deposited A`
2. Wait about 10 seconds. Deposit **1 of a different item** ("item B"). `/vprobe note deposited B`
3. Deposit **1 silver** to the bank. `/vprobe note deposited 1s`
4. Look at the in-game log for that tab: is B above A?
5. `/vprobe snap order`

Then later, without moving anything, open the bank and snap again:

- about **15 minutes** later: `/vprobe snap age-15m`
- about **70 minutes** later: `/vprobe snap age-70m`
- **next day**: `/vprobe snap age-1d`

Q: what does the in-game log say for A's time each time (e.g. "< 1 hour", "1 hour ago")?

## 4. Five identical deposits

Split five single Linen Cloth in your bags. Deposit them **one at a time**, five separate drags, to the
same tab. `/vprobe note five single linen`, then `/vprobe snap repeats`.

Q: does the log show five rows, or one row of 5?

## 5. Moving between tabs

If you can move items between two tabs: drag one stack from tab 1 to tab 2. `/vprobe note moved X tab1→tab2`,
`/vprobe snap move`.

Q: which tab's log shows the move, or both?

## 6. Someone else's change

With the bank open on your side and `watch` still on, ask a guildie to deposit or withdraw something from
a tab you're looking at. `/vprobe note <name> deposited <what>`. Then also a tab you're *not* looking at.
`/vprobe snap other`.

Q: did anything change on your screen while it happened, without you clicking?

## 7. Permissions

If you have an alt in the guild at a lower rank, log in on it, open the bank, `/vprobe snap low-rank`.
Note which tabs that rank can see and whether it can see the money log (Guild Control → Bank tab
permissions shows it).

## 8. The 25-entry cap

If any tab's log already looks full, nothing to do: the snapshots will show the count. If none is, skip.

Q: when a log is full, how many rows does it show?

## 9. Guild addon messages

```
/vprobe msg
```

Q: anything in chat? (An error is a useful answer.) If a guildie also runs Vault Probe, ask whether theirs
got it (`/vprobe status` counts events).

## 10. Copying out of the game

For each length: `/vprobe edit <length>`, wait for the box, Ctrl+A, Ctrl+C, paste into **a test string**
on the paste check page, type the same length, **check**. Note how long the box took to fill and
whether the game stuttered.

| length | intact? | game froze for |
| --- | --- | --- |
| 10000 | | |
| 100000 | | |
| 500000 | | |
| 1000000 | | |

Stop going bigger after the first that isn't intact or freezes badly.

Then the real thing: `/vprobe export`. Copy it out, paste it under **an export string**, **decode**.

Q: did it decode? What did the first line say (which method worked)?

## 11. Pasting into the game

On the page, set the length to 100000, **make a test string**. In game `/vprobe pastein`, Ctrl+V, press
**measure what's here**. Note what chat says. (Only matters for later addon-to-addon sync.)

## 12. SavedVariables and sending it back

```
/vprobe big 2048
/reload
/vprobe status
```

Note the "big string" line (should say 2048 KB). Then **log out fully** (not just /reload) and send:

- `C:\Program Files (x86)\World of Warcraft\_forever_\WTF\Account\<ACCOUNT>\SavedVariables\VaultProbe.lua`
- the table below.

## 13. Existing addons

From CurseForge, download (don't install) the zips of: **Guild Bank Ledger (Forever)**, **Guild Self
Forever 2.0**, **Forever Guild Hub**, **Forever Guild UI**, **Guildo**. Put them in one folder and say
where. I'll read their code and licences. If any of them is already what your guild uses, say so.

## Answers

| # | question | answer |
| --- | --- | --- |
| 1 | build line from `/vprobe api` | |
| 2 | remote-cold found anything? remote-after-visit? | |
| 3 | B above A? log's time for A at 0 / 15 m / 70 m / 1 d | |
| 4 | five rows or one? | |
| 5 | which log showed the move | |
| 6 | others' changes visible live? on another tab? | |
| 7 | low-rank tabs and money log visible? | |
| 8 | full log row count | |
| 9 | addon message result | |
| 10 | biggest intact copy; export decoded? method | |
| 11 | pastein measure | |
| 12 | big string after reload | |
| 13 | zips folder; does the guild already use one | |
