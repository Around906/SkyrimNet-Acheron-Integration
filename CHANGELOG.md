# Changelog

## v1.0.0

First tagged release.

**Added:** native AcheronNG "Hunter's Pride" option menu integration. Baka Integration's downed-victim
actions (Escalate / Investigate / Inspect / Stand Back / Help Up) previously only showed up in its own
separate PrismaUI power menu — plain vanilla Activate (E) on a defeated actor never offered them at all.
Registers the same five actions into AcheronNG's own native menu (the one other consequence mods like
OSimpleAssault already plug into), so they show up on ordinary E/activate too. Only registers if Baka
Integration is actually present (`SNBaka.Present`); a no-op otherwise. Companion fix: a combat-downed
actor stays `IsInCombat()=True` the instant they hit the ground, which silently blocks vanilla Activate
from prompting at all — `_CueDowned` now calls `StopCombat()` on them at down-time so the menu can
actually appear.

**Fixed:** repeated "downing" replay. `OnActorRescued`'s two premature-rescue paths (still `SNBaka.Captive`,
or someone able still nearby) call `_DownActor` every time AcheronNG's own clock retries — which used to
replay the *entire* down sequence each time (re-queuing Baka's creature-pounce check, re-firing the
SkyrimNet "acheron_downed" narration, re-tracking the aggressor), even though the victim never actually
got up in between. In testing this looked like the player repeatedly collapsing over and over while a
creature simply loitered nearby. `_DownActor` now only replays the full cue on a genuinely fresh down;
a re-assert on someone already held just refreshes AcheronNG's own state/timer silently.

**Fixed:** `OnActorRescued` only ever checked `SNBaka.Captive` before honoring AcheronNG's own auto-release
timer. A follower adopted via `_ScanForUntrackedBleedout` (a plain vanilla bleedout, never flagged
Captive) could get released by that timer while a live creature stood right next to her. Now applies the
same "is anyone able still nearby" witness check (`_NearbyThreat`) here too, regardless of which of the
two clocks (ours or AcheronNG's own) fires first.

**Fixed:** `_NearbyThreat`'s witness check is blind past the actor's own cell. Dungeon/den layouts are
almost always split across multiple linked cells, so a downed victim could get auto-recovered with
several witnesses standing just out of the same-cell sweep's reach. Added a `Game.FindClosestActorFromRef`
cross-cell fallback (`_ScanNearbyThreat`), mirroring the same technique Baka Integration's own creature
search already used for this exact blind spot.

**Changed:** vanilla-bleedout victims adopted by `_ScanForUntrackedBleedout` are now handed to AcheronNG
proper (`Acheron.DefeatActor`) instead of being tracked in a separate parallel `SNAcheron.AdoptedHeld`
list. That side list made this whole class of actor invisible to `Acheron.GetDefeated()` — precisely how
one slipped past the `OnActorRescued` witness check above before that fix existed. Folding them into real
AcheronNG-defeated state means every tick/rescue/witness-check path that already covers everyone else now
covers them too, automatically. Also gave this scan its own fixed cadence (`fBleedoutScanSeconds`, 3s)
instead of piggybacking on the "someone's already held" fast/slow toggle, so a fresh bleedout with nobody
else currently tracked doesn't sit unnoticed for up to the old 15s idle interval.

**Fixed:** a captive could get silently freed out from under an intended captivity. AcheronNG fires
`OnActorRescued` on its own internal defeat-duration clock, completely independent of what Baka
Integration (or this mod's own narrative) is doing with that victim at the time. If Baka still
considered them a captive (`SNBaka.Captive`) — set after an escalation scene or a Capture, meant to
only end via Release, HelpUp, or a genuine struggle-escape — AcheronNG's own clock could still rescue
them regardless, undoing the captivity for no narrative reason. `OnActorRescued` now checks that flag
and re-establishes the hold immediately if it's still set, so AcheronNG's own clock can no longer cut
a captive loose mid-scene-aftermath. (Companion fix on the Baka Integration side: `_ForceRecover` — the
function behind Release/HelpUp/Stand Back — now actually clears `SNBaka.Captive`, which previously only
a genuine struggle-escape did; without that, a legitimate release would have looked identical to "still
captive" to this same check.)

**Fixed:** the get-up hotkey (default `,`) used to refuse to even attempt its self-rescue QTE whenever
`SNBaka.Locked` was set on the player — which stays set for the player's *entire* time in a Baka
ground window or escalation scene, not just during active animation. In practice this meant the key
didn't work during ordinary narrative beats (an aggressor deciding what to do, a follower negotiating,
etc.) — exactly when a player might reasonably want an escape valve. It now only defers to an
*actively running* menu/QTE (`Utility.IsInMenuMode()`), and otherwise works any time the player is
genuinely downed, regardless of what else is happening narratively. This key is a deliberate wildcard:
it's the one way past "nobody recovers with a threat still around" (see `_NearbyThreat` above) — a skill
check the player can always attempt, not something a lingering threat or a slow-to-resolve scene should
be able to withhold.

**Core behavior in this release** (present since the mod's initial write-up, not new in v1.0.0, but
worth stating for a first release):
- Registers as a proper AcheronNG consequence — competes fairly with other consequence mods (e.g.
  YameteKudasai) by priority/weight, never monopolizes Acheron's own selection.
- Holds and narrates a defeated actor through SkyrimNet: an initial "X is down" cue naming concrete
  follow-up actions, then periodic reminders so a slow LLM turn doesn't let the moment go silent.
- Player aggressor tracking uses a real `OnHit` hook (ground truth) rather than an AI-state snapshot.
- Temporarily forces `Essential` for the duration of a hold so a stray hit doesn't kill the victim
  mid-scene, restored the moment they're released.
- Recovery strictly via one of three conditions (no blanket time cap): HelpUp, the area clearing out
  and staying clear for a configurable window, or the get-up hotkey.
- Optional creature hand-off with a configurable engagement chance, when Baka Integration is present.
- Fully standalone: every cross-mod check (with Baka) is a soft StorageUtil key or mod event, never a
  hard script reference either direction.
